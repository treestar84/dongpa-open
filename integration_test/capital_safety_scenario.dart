import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
// Shared by native Android E2E and desktop SQLite. No broker or network object.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/live_capital_guard.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/policy/account_policy_documents.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

Future<void> runCapitalSafetyScenario(Database db, String noLegacyPath) async {
  DateTime now = tz.TZDateTime(etZone, 2026, 10, 5, 15, 40);
  final scope = OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'c' * 64,
    environment: 'live',
  );
  final docs = AccountPolicyDocuments(
    scope: () async => scope,
    database: () async => db,
  );
  final settings = StrategySettingsStore(documents: docs);
  final operating = DongpaOperatingStore(
    scope: () async => scope,
    database: () async => db,
    clock: () => now,
  );
  final observations = BrokerObservationStore(
    scope: () async => scope,
    database: () async => db,
  );
  final tracked = SqliteTrackedOrderStore(
    scope: () async => scope,
    database: () async => db,
    legacyPath: () async => noLegacyPath,
  );
  final config = DongpaConfig.defaultConfig;
  Future<void> budget(double total) => settings.saveAllocations([
    StrategyAllocation(
      strategyId: 'dongpa_soxl',
      enabled: true,
      maxNotional: total,
      maxSingleOrderNotional: 90,
      notes: const [],
    ),
  ]);
  await budget(200);
  await settings.saveRunStates(const [
    StrategyRunState(strategyId: 'dongpa_soxl', mode: 'operating', notes: []),
  ]);
  await observations.saveEvidence(
    BrokerObservation(
      fromDate: '20260901',
      toDate: '20261005',
      observedAt: now,
      balance: const AccountBalance(
        cashUsd: 1000,
        totalEvalUsd: 80,
        unrealizedPnlUsd: 0,
        positions: [
          Position(
            symbol: 'SOXL',
            exchange: 'AMEX',
            qty: '2',
            avgPrice: 40,
            evalUsd: 80,
            pnlUsd: 0,
          ),
        ],
      ),
      fills: const [],
      pending: const [],
      reservationsChecked: true,
    ),
  );
  await operating.confirm(
    basis: await operating.reviewBasis(),
    state: DongpaOperatingState(
      asOf: '20261002',
      capital: 13000,
      cash: 90,
      completedDays: 3,
      season: 1,
      outsideQty: 0,
      lots: const [
        DongpaOperatingLot(
          id: 'lot',
          buyDate: '20261002',
          qty: 2,
          costBasis: 80.15,
          targetPrice: 41,
          stopDate: '20261012',
          evidence: 'offline statement',
        ),
      ],
      note: 'offline confirmed basis',
    ),
    config: config,
    costsAndAllocationConfirmed: true,
    terminalOrdersConfirmed: true,
  );
  await operating.savePlan(
    config: config,
    tradingDate: '20261005',
    previousClose: 40,
    mode: DongpaMode.safe,
  );
  TrackedOrder order(String id) => TrackedOrder(
    id: id,
    phase: OrderPhase.submitted,
    method: 'LOC',
    side: OrderSide.buy,
    qty: 2,
    price: 41.2,
    createdAt: now,
    tradingDate: '20261005',
    symbol: 'SOXL',
    exchange: 'AMEX',
    strategyId: 'dongpa_soxl',
  );
  Future<void> submit(String id) async => tracked.prepareApprovedSubmission(
    order(id),
    ManualOrderApproval(
      symbol: 'SOXL',
      exchange: 'AMEX',
      side: 'buy',
      qty: '2',
      price: '41.2',
      approvedAt: now,
    ),
    now: now,
    funding: OrderFundingEvidence(
      revision: await tracked.fundingRevision(),
      availableCents: 100000,
      maxQty: 100,
    ),
  );

  // Check the two live evidence gates independently of plan/approval expiry.
  final justBefore = now.add(const Duration(milliseconds: 119999));
  final boundary = now.add(const Duration(minutes: 2));
  await enforceLiveCapitalGuard(
    db,
    scope.key,
    order('current'),
    [],
    justBefore,
  );
  await liveCapitalEvidenceDigest(db, scope.key, now: justBefore);
  for (final invalid in [now.subtract(const Duration(seconds: 1)), boundary]) {
    await expectLater(
      enforceLiveCapitalGuard(db, scope.key, order('invalid'), [], invalid),
      throwsA(isA<BusinessError>()),
    );
    await expectLater(
      liveCapitalEvidenceDigest(db, scope.key, now: invalid),
      throwsA(isA<BusinessError>()),
    );
  }
  expect(await db.query('order_approvals'), isEmpty);
  expect(await tracked.heldCashReservations(), isEmpty);

  // Holdings 80 + order 82.40 + costs exceed revised cap; no partial intent.
  await budget(100);
  await expectLater(submit('reduced-budget'), throwsA(isA<BusinessError>()));
  expect(await tracked.load(), isEmpty);
  expect(await db.query('order_approvals'), isEmpty);
  await budget(200);
  // Disk/SQL failure AFTER checks must rollback approval, lot link and reserve.
  await db.execute(
    "CREATE TRIGGER offline_capital_fault BEFORE INSERT ON order_journal BEGIN SELECT RAISE(ABORT, 'injected disk failure'); END",
  );
  await expectLater(submit('disk-fault'), throwsA(isA<DatabaseException>()));
  expect(await tracked.load(), isEmpty);
  expect(await db.query('order_approvals'), isEmpty);
  expect(await tracked.heldCashReservations(), isEmpty);
  expect(await db.query('dongpa_operating_order_links'), isEmpty);
  await db.execute('DROP TRIGGER offline_capital_fault');
  await submit('accepted-intent');
  expect(await tracked.load(), hasLength(1));
  expect((await tracked.heldCashReservations())['accepted-intent'], 8240);
  await tracked.validatePreparedSubmission(order('accepted-intent'), now: now);
  await budget(150);
  await expectLater(
    tracked.validatePreparedSubmission(order('accepted-intent'), now: now),
    throwsA(isA<BusinessError>()),
  );
  await expectLater(submit('duplicate'), throwsA(isA<BusinessError>()));
  expect(await tracked.load(), hasLength(1));
  // Restore/restart cannot treat a receipt-less intent as permission to resend.
  final backup = await OrderJournalBackup.export(db);
  await OrderJournalBackup.restore(db, backup);
  await expectLater(submit('after-restore'), throwsA(isA<BusinessError>()));
  expect((await settings.loadRunStates()).first.mode, 'preview_only');
  now = now.add(const Duration(minutes: 3));
  await expectLater(submit('stale'), throwsA(isA<BusinessError>()));
  expect(await tracked.load(), hasLength(1));
}
