import 'dart:convert';
import 'dart:io';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/domain/orders/order_execution_policy.dart';
import 'package:trade_bot/domain/dongpa/dongpa_holding_adjustment.dart';
import 'package:trade_bot/domain/dongpa/dongpa_settlement.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Database db;
  late DongpaOperatingStore store;
  late BrokerObservationStore observations;
  late SqliteTrackedOrderStore tracked;
  late DateTime now;
  final account = OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'a' * 64,
    environment: 'live',
  );
  final config = DongpaConfig.defaultConfig;
  FilledOrder fill({String qty = '2', double price = 40}) => FilledOrder(
    orderNo: 'B1',
    symbol: 'SOXL',
    exchange: 'AMEX',
    side: 'buy',
    ordQty: '3',
    filledQty: qty,
    filledPrice: price,
    orderTime: '155000',
    tradingDate: '20261002',
  );
  BrokerObservation observation({
    double cash = 1000,
    bool cashVerified = true,
    String shares = '2',
    List<FilledOrder>? fills,
    List<PendingOrder> pending = const [],
  }) => BrokerObservation(
    fromDate: '20260901',
    toDate: '20261005',
    observedAt: now,
    balance: AccountBalance(
      cashUsd: cash,
      cashUsdVerified: cashVerified,
      totalEvalUsd: 80,
      unrealizedPnlUsd: 0,
      positions: [
        Position(
          symbol: 'SOXL',
          exchange: 'AMEX',
          qty: shares,
          avgPrice: 40,
          evalUsd: 80,
          pnlUsd: 0,
        ),
      ],
    ),
    fills: fills ?? [fill()],
    pending: pending,
  );
  DongpaOperatingState state({
    double cash = 90,
    int qty = 2,
    int outside = 0,
    String asOf = '20261002',
  }) => DongpaOperatingState(
    asOf: asOf,
    capital: 13000,
    cash: cash,
    completedDays: 3,
    season: 1,
    outsideQty: outside,
    note: '대금·비용·회차 대조',
    lots: [
      DongpaOperatingLot(
        id: 'lot-20261002',
        buyDate: '20261002',
        qty: qty,
        costBasis: 80.15,
        targetPrice: 41,
        stopDate: '20261012',
        evidence: '브로커 거래명세 B1',
      ),
    ],
  );
  Future<void> confirm({
    DongpaOperatingReviewBasis? basis,
    DongpaOperatingState? value,
    bool costs = true,
    bool terminal = true,
  }) => store.confirm(
    basis: basis!,
    state: value ?? state(),
    config: config,
    costsAndAllocationConfirmed: costs,
    terminalOrdersConfirmed: terminal,
  );
  TrackedOrder order(
    String id, {
    int qty = 2,
    double price = 41.2,
    OrderSide side = OrderSide.buy,
  }) => TrackedOrder(
    id: id,
    phase: OrderPhase.draft,
    method: 'LOC',
    side: side,
    qty: qty,
    price: price,
    createdAt: now,
    symbol: 'SOXL',
    exchange: 'AMEX',
    strategyId: 'dongpa_soxl',
  ).transition(OrderPhase.validated, now).transition(OrderPhase.submitted, now);
  Future<void> submit(TrackedOrder o, {String? lineId}) async =>
      tracked.prepareApprovedSubmission(
        o,
        ManualOrderApproval(
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: o.side.name,
          qty: '${o.qty}',
          price: '${o.price}',
          approvedAt: now,
          operatingLineId: lineId,
        ),
        now: now,
        funding: OrderFundingEvidence(
          revision: await tracked.fundingRevision(),
          availableCents: 100000,
          maxQty: 100,
        ),
      );
  setUp(() async {
    now = DateTime.utc(2026, 10, 5, 10);
    dir = await Directory.systemTemp.createTemp('dongpa-operating-');
    db = await AppDatabase.open(
      path: '${dir.path}/test.sqlite',
      factory: databaseFactoryFfi,
    );
    store = DongpaOperatingStore(
      scope: () async => account,
      database: () async => db,
      clock: () => now,
    );
    observations = BrokerObservationStore(
      scope: () async => account,
      database: () async => db,
    );
    tracked = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => account,
      database: () async => db,
      legacyPath: () async => '${dir.path}/no-legacy.json',
    );
    await observations.save(
      observation(),
      reviewFindings: const [
        ReconcileFinding(
          type: ReconcileDeltaType.unknownFill,
          detail: 'external SOXL B1',
        ),
      ],
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'statement amounts use explicit costs and only verified spendable cash',
    () {
      expect(
        cashAfterOutsideAllocation(
          observation(cash: 424.88).balance,
          '200',
        ).toString(),
        '224.88',
      );
      expect(
        () => cashAfterOutsideAllocation(
          observation(cashVerified: false).balance,
          '0',
        ),
        throwsA(isA<BusinessError>()),
      );
      expect(
        () => cashAfterOutsideAllocation(observation().balance, '1001'),
        throwsA(isA<BusinessError>()),
      );
      expect(
        cashAfterOutsideAllocation(
          observation(cash: 0.0000001).balance,
          '0',
        ).toString(),
        '0.0000001',
      );
      expect(statementLotCost('0.10', feesUsd: '0.20').toString(), '0.3');
      expect(statementLotCost('280.35').toString(), '280.35');
      expect(reviewedOperatingUsd('280.3500'), 280.35);
      expect(
        () => reviewedOperatingUsd('1000000000.00000001'),
        throwsA(isA<BusinessError>()),
      );
      expect(
        () => statementLotCost('280', feesUsd: ''),
        throwsA(isA<SettlementReviewRequired>()),
      );
      expect(
        () => statementLotCost('280', feesUsd: '-1'),
        throwsA(isA<SettlementReviewRequired>()),
      );
      expect(confirmedSoxlShares(observation(shares: '7.0000').balance), 7);
      expect(
        () => confirmedSoxlShares(observation(shares: '7.25').balance),
        throwsA(isA<BusinessError>()),
      );
    },
  );

  test(
    'a manual sale preserves the old checkpoint and sells only the corrected shares next day',
    () async {
      DongpaOperatingState closing(
        int qty,
        double cost,
        double cash,
        String note,
      ) => DongpaOperatingState(
        asOf: '20261002',
        capital: 500,
        cash: cash,
        completedDays: 2,
        season: 1,
        outsideQty: 2,
        note: note,
        lots: [
          DongpaOperatingLot(
            id: 'original-lot',
            buyDate: '20261001',
            qty: qty,
            costBasis: cost,
            targetPrice: 45,
            stopDate: '20261012',
            evidence: note,
          ),
        ],
      );
      final bought = FilledOrder(
        orderNo: 'SIM-B1',
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        ordQty: '10',
        filledQty: '10',
        filledPrice: 40,
        orderTime: '143000',
        tradingDate: '20261001',
      );
      final sold = FilledOrder(
        orderNo: 'SIM-S1',
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'sell',
        ordQty: '3',
        filledQty: '3',
        filledPrice: 45,
        orderTime: '154500',
        tradingDate: '20261002',
      );
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        observation(shares: '12', cash: 290, fills: [bought]),
        reviewFindings: [],
      );
      final original = closing(10, 400.50, 90, '매수 명세');
      await confirm(basis: await store.reviewBasis(), value: original);
      final before = (await store.latest())!;
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        observation(shares: '9', cash: 424.88, fills: [bought, sold]),
        reviewFindings: [],
      );
      final basis = await store.reviewBasis();
      final remaining =
          confirmedSoxlShares(basis.observation.balance) - original.outsideQty;
      final cost = statementLotCost('280', feesUsd: '0.35');
      final cash = cashAfterOutsideAllocation(basis.observation.balance, '200');
      await confirm(
        basis: basis,
        value: closing(
          remaining,
          cost.toDouble(),
          cash.toDouble(),
          '3주 매도·매도비용 0.12 차감 후 종가 명세',
        ),
      );
      final saved = (await store.latest())!;
      expect(saved.id, isNot(before.id));
      expect(
        (
          saved.state.cash,
          saved.state.holdingQty,
          saved.state.outsideQty,
          saved.state.lots.single.costBasis,
        ),
        (224.88, 7, 2, 280.35),
      );
      final prior = await db.query(
        'dongpa_operating_checkpoints',
        where: 'id = ?',
        whereArgs: [before.id],
      );
      expect(
        jsonDecode(prior.single['payload'] as String)['state'],
        original.toJson(),
      );
      final lines = await store.savePlan(
        config: config,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
      );
      final sell = lines.singleWhere((line) => line.side == 'sell');
      expect((sell.lotId, sell.qty, sell.price), ('original-lot', 7, 45));
      expect(await db.query('order_journal'), isEmpty);
      expect(await db.query('order_cash_reservations'), isEmpty);
    },
  );

  test(
    'actual excess lots survive restart and backup; next plan sells only the confirmed holdings',
    () async {
      final oneSlot = config.copyWith(seedSplit: 1);
      final corrected = DongpaOperatingState(
        asOf: '20261002',
        capital: 500,
        cash: 90,
        completedDays: 2,
        season: 1,
        outsideQty: 0,
        note: '두 매수일의 실제 명세 확인',
        lots: [
          for (final date in ['20261001', '20261002'])
            DongpaOperatingLot(
              id: 'lot-$date',
              buyDate: date,
              qty: 1,
              costBasis: 40.15,
              targetPrice: 43,
              stopDate: '20261012',
              evidence: '실제 매입·비용',
            ),
        ],
      );
      await store.confirm(
        basis: await store.reviewBasis(),
        state: corrected,
        config: oneSlot,
        costsAndAllocationConfirmed: true,
        terminalOrdersConfirmed: true,
      );
      final reopened = DongpaOperatingStore(
        scope: () async => account,
        database: () async => db,
        clock: () => now,
      );
      final next = await reopened.savePlan(
        config: oneSlot,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
      );
      expect(next.map((l) => (l.id, l.side, l.qty)), [
        ('sell:20261001', 'sell', 1),
        ('sell:20261002', 'sell', 1),
      ]);
      expect((await reopened.latest())!.state.lots.last.costBasis, 40.15);
      expect(await db.query('order_journal'), isEmpty);
      expect(await db.query('order_cash_reservations'), isEmpty);
      final snapshot = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(snapshot);
      await OrderJournalBackup.restore(db, snapshot);
      expect((await reopened.latest())!.state.holdingQty, 2);
      expect(await reopened.readyForReviewedBuy(), isFalse);
    },
  );

  test(
    'rebase revokes this account approval atomically and rejects stale or cross-account review',
    () async {
      await confirm(basis: await store.reviewBasis());
      final policies = OrderExecutionPolicyStore(() async => db);
      final policy = OrderExecutionPolicy(
        scope: account.key,
        configHash: operatingDigest(config.toJson()),
        firstDate: '20261005',
        lastDate: '20261007',
        dailyBuyCents: 50000,
        maxQty: 10,
        dailyOrders: 5,
        approvedAt: now,
      );
      final session = newExecutionSessionId();
      final id = await policies.approve(policy, session);
      final fresh = await store.reviewBasis();
      for (final invalid in [
        DongpaOperatingReviewBasis(
          fresh.observation,
          fresh.digest,
          fresh.revision,
          scope: 'other',
          checkpoint: fresh.checkpoint,
        ),
        DongpaOperatingReviewBasis(
          fresh.observation,
          fresh.digest,
          fresh.revision,
          scope: fresh.scope,
          checkpoint: null,
        ),
      ]) {
        await expectLater(
          confirm(basis: invalid),
          throwsA(isA<BusinessError>()),
        );
      }
      await policies.checkActive(account.key, id, session);
      await confirm(basis: fresh, value: state(cash: 80));
      expect((await store.latest())!.state.cash, 80);
      await expectLater(
        policies.checkActive(account.key, id, session),
        throwsA(isA<BusinessError>()),
      );
      expect(await db.query('order_execution_policies'), hasLength(1));
      expect(await db.query('order_journal'), isEmpty);
      await expectLater(confirm(basis: fresh), throwsA(isA<BusinessError>()));
    },
  );

  test('quantity and cash review errors show the actual discrepancy', () async {
    final basis = await store.reviewBasis();
    await expectLater(
      confirm(basis: basis, value: state(qty: 3)),
      throwsA(
        isA<BusinessError>().having(
          (e) => e.message,
          'quantity',
          allOf(contains('실제 계좌 2주'), contains('동파 3주 + 동파 외 0주')),
        ),
      ),
    );
    await expectLater(
      confirm(basis: basis, value: state(cash: 1001)),
      throwsA(
        isA<BusinessError>().having(
          (e) => e.message,
          'cash',
          allOf(contains('동파 배정 USD 1001.00'), contains('실제 계좌 USD 1000.00')),
        ),
      ),
    );
    expect(await store.latest(), isNull);
  });

  test(
    'RP-like cash changes explain the review block and preserve history',
    () async {
      await confirm(basis: await store.reviewBasis());
      final before = await store.latest();
      await observations.save(observation(cash: 1001));
      await expectLater(
        db.transaction(
          (tx) => requireCurrentOperatingCheckpoint(tx, account.key, now),
        ),
        throwsA(
          isA<BusinessError>().having(
            (e) => e.message,
            'reason',
            allOf(
              contains('현금 또는 보유 내역'),
              contains('RP 매도·이자'),
              contains('1001.00'),
            ),
          ),
        ),
      );
      expect(await store.readyForReviewedBuy(), isFalse);
      expect((await store.latest())!.id, before!.id);
      await confirm(basis: await store.reviewBasis());
      expect(await store.readyForReviewedBuy(), isTrue);
      expect((await db.query('dongpa_operating_checkpoints')).length, 2);
      expect((await store.latest())!.state.holdingQty, 2);
      expect(
        (await store.latest())!.state.cash,
        90,
      ); // not silently replaced by bank cash
    },
  );

  test(
    'unknown USD cash revokes buy readiness even when quantity and numeric cash are unchanged',
    () async {
      await observations.save(observation());
      await confirm(basis: await store.reviewBasis());
      expect(await store.readyForReviewedBuy(), isTrue);
      await observations.save(observation(cashVerified: false));
      expect(await store.readyForReviewedBuy(), isFalse);
      expect(await store.latest(), isNotNull); // Preserve the confirmed ledger.
    },
  );

  test(
    'unknown USD cash cannot confirm an opening even with zero allocated cash',
    () async {
      await observations.save(observation(cash: 0, cashVerified: false));
      final basis = await store.reviewBasis();
      await expectLater(
        confirm(basis: basis, value: state(cash: 0)),
        throwsA(isA<BusinessError>()),
      );
      expect(await store.latest(), isNull);
    },
  );

  test(
    'duplicate cumulative fills add no cash/quantity twice; price correction is a separate delta',
    () async {
      await observations.save(observation());
      expect((await db.query('actual_execution_events')).length, 1);
      now = now.add(const Duration(seconds: 1));
      await observations.save(observation(fills: [fill(qty: '3', price: 41)]));
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        observation(fills: [fill(qty: '3', price: 40.5)]),
      );
      final events = await db.query('actual_execution_events', orderBy: 'seq');
      expect(events.map((r) => r['delta_qty']), [2, 1, 0]);
      expect(events.map((r) => r['delta_gross']), ['80', '43', '-1.5']);
      expect(events.every((r) => r['strategy_id'] == null), isTrue);
      await expectLater(
        observations.save(observation()),
        throwsFormatException,
      );
      expect((await db.query('actual_execution_events')).length, 3);
    },
  );
  test(
    'human review needs exact account allocation, costs and terminal attestation',
    () async {
      final basis = await store.reviewBasis();
      await expectLater(
        confirm(basis: basis, costs: false),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        confirm(basis: basis, terminal: false),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        confirm(basis: basis, value: state(qty: 3)),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        confirm(basis: basis, value: state(cash: 1001)),
        throwsA(isA<BusinessError>()),
      );
      await confirm(basis: basis);
      expect(await store.readyForReviewedBuy(), isTrue);
      expect(
        await observations.reviewHolds(),
        isNotEmpty,
      ); // other strategies stay held
      expect((await store.latest())!.state.holdingQty, 2);
      expect(
        await observations.reviewedOperatingFillKeys(),
        contains(reconcileKeyForFill(fill())),
      );
    },
  );
  test(
    'changed observation or concurrent intent rejects stale review atomically',
    () async {
      final basis = await store.reviewBasis();
      now = now.add(const Duration(seconds: 1));
      await observations.save(observation(cash: 900));
      await expectLater(confirm(basis: basis), throwsA(isA<BusinessError>()));
      expect(await store.latest(), isNull);
      final refreshed = await store.reviewBasis();
      await tracked.append(order('unknown'));
      await expectLater(
        confirm(basis: refreshed),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        confirm(basis: await store.reviewBasis()),
        throwsA(isA<BusinessError>()),
      );
      expect(await store.latest(), isNull);
    },
  );
  test(
    'a fully filled receipted order is preserved as filled during manual review',
    () async {
      final submittedAt = now;
      now = DateTime.utc(2026, 10, 2, 15);
      final open = order(
        'full-review',
        qty: 3,
      ).attachOrderNo('B1').transition(OrderPhase.partiallyFilled, now);
      await tracked.append(open);
      now = submittedAt.add(const Duration(seconds: 1));
      await observations.save(
        observation(
          shares: '3',
          fills: [fill(qty: '3')],
        ),
      );
      await confirm(basis: await store.reviewBasis(), value: state(qty: 3));
      final saved = (await tracked.load()).single;
      expect(saved.phase, OrderPhase.filled);
      expect(saved.history.last.note, contains('전량 체결'));
      expect(await db.query('order_cash_reservations'), isEmpty);
    },
  );

  test(
    'receipted partial is closed only by explicit human terminal attestation',
    () async {
      final partial = order(
        'partial',
        qty: 3,
      ).attachOrderNo('B1').transition(OrderPhase.partiallyFilled, now);
      await tracked.append(partial);
      await confirm(basis: await store.reviewBasis());
      expect((await tracked.load()).single.phase, OrderPhase.cancelled);
      expect((await tracked.load()).single.orderNo, 'B1');
      expect(await store.readyForReviewedBuy(), isTrue);
    },
  );
  test(
    'new execution, cash change and stale observation invalidate the confirmed state',
    () async {
      await confirm(basis: await store.reviewBasis());
      now = now.add(const Duration(seconds: 1));
      await observations.save(observation(cash: 999));
      expect(await store.readyForReviewedBuy(), isFalse);
      await confirm(basis: await store.reviewBasis());
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        observation(fills: [fill(price: 39.9)], cash: 999),
      );
      expect(await store.readyForReviewedBuy(), isFalse);
      await confirm(basis: await store.reviewBasis());
      now = now.add(const Duration(minutes: 5));
      expect(await store.readyForReviewedBuy(), isFalse);
    },
  );
  test(
    'plan approval, reservation and semantic line consumption are atomic',
    () async {
      await confirm(basis: await store.reviewBasis());
      final plan = await store.savePlan(
        config: config,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
      );
      expect(plan.first.qty, 2);
      await expectLater(
        submit(order('wrong', qty: 3)),
        throwsA(isA<BusinessError>()),
      );
      expect(await db.query('dongpa_operating_order_links'), isEmpty);
      expect(await db.query('order_cash_reservations'), isEmpty);
      await submit(order('right'));
      expect(
        (await db.query('dongpa_operating_order_links')).single['line_id'],
        'buy:20261005',
      );
      expect((await tracked.heldCashReservations())['right'], 8240);
      final source = await store.sourceForOrder('right');
      expect(source?.line.id, 'buy:20261005');
      expect(source?.previousClose, 40);
      expect(source?.mode, DongpaMode.safe);
      expect(await store.sourceForOrder('wrong'), isNull);
      final otherAccount = DongpaOperatingStore(
        scope: () async => OrderAccountScope(
          broker: BrokerId.kis,
          environment: 'mock',
          accountId: account.accountId,
        ),
        database: () async => db,
      );
      expect(await otherAccount.sourceForOrder('right'), isNull);
      // A pre-send rejection doesn't authorize an automatic daily retry.
      await tracked.updateOrder(
        (await tracked.load()).single.transition(OrderPhase.rejected, now),
      );
      await confirm(basis: await store.reviewBasis());
      await store.savePlan(
        config: config,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
      );
      await expectLater(submit(order('retry')), throwsA(isA<BusinessError>()));
      expect((await db.query('order_approvals')).length, 1);
    },
  );
  test(
    'config edits and future-day replay cannot become operating orders',
    () async {
      await confirm(basis: await store.reviewBasis());
      await expectLater(
        store.savePlan(
          config: config.copyWith(seedSplit: 10),
          tradingDate: '20261005',
          previousClose: 40,
          mode: DongpaMode.safe,
        ),
        throwsA(isA<BusinessError>()),
      );
      await store.savePlan(
        config: config,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
      );
      now = DateTime.utc(2026, 10, 6, 10);
      await observations.save(observation());
      await expectLater(
        submit(order('tomorrow')),
        throwsA(isA<BusinessError>()),
      );
    },
  );
  test(
    'backup preserves reviewed state, not active trading permission; old backups rebuild executions',
    () async {
      await confirm(basis: await store.reviewBasis());
      final snapshot = Map<String, dynamic>.from(
        await OrderJournalBackup.export(db),
      );
      OrderJournalBackup.validate(snapshot);
      await OrderJournalBackup.restore(db, snapshot);
      expect(await store.latest(), isNotNull);
      expect(await store.readyForReviewedBuy(), isFalse);
      expect((await db.query('actual_execution_events')).length, 1);
      final altered = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;
      altered['operatingCheckpoints'][0]['id'] = '0' * 64;
      expect(() => OrderJournalBackup.validate(altered), throwsA(anything));
    },
  );
  test('other account cannot use checkpoint, executions or approval', () async {
    await confirm(basis: await store.reviewBasis());
    final other = DongpaOperatingStore(
      scope: () async => OrderAccountScope(
        broker: BrokerId.kis,
        accountId: 'b' * 64,
        environment: 'live',
      ),
      database: () async => db,
      clock: () => now,
    );
    expect(await other.latest(), isNull);
    expect(await other.readyForReviewedBuy(), isFalse);
  });
  test(
    'receipted pending sells allow remaining lots but never the same lot twice',
    () async {
      await confirm(basis: await store.reviewBasis());
      await store.savePlan(
        config: config,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
      );
      await submit(
        order('sell', price: 41, side: OrderSide.sell),
        lineId: 'sell:20261002',
      );
      await tracked.updateOrder(
        (await tracked.load()).single.attachOrderNo('S1'),
      );
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        observation(
          pending: [
            PendingOrder(
              orderNo: 'S1',
              symbol: 'SOXL',
              exchange: 'AMEX',
              side: 'sell',
              qty: '2',
              remainingQty: '2',
              price: 41,
              orderTime: '100000',
              tradingDate: '20261005',
            ),
          ],
        ),
      );
      expect(await store.readyForReviewedBuy(), isTrue);
      await expectLater(
        submit(order('buy-opposite')),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        submit(order('sell-again', price: 41, side: OrderSide.sell)),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        confirm(basis: await store.reviewBasis()),
        throwsA(isA<BusinessError>()),
      );
    },
  );
  test(
    'stale observation review and same-day unclosed fills cannot establish yesterday state',
    () async {
      now = now.add(const Duration(minutes: 5));
      await expectLater(store.reviewBasis(), throwsA(isA<BusinessError>()));
      await observations.save(
        observation(
          fills: [
            FilledOrder(
              orderNo: 'new',
              symbol: 'SOXL',
              exchange: 'AMEX',
              side: 'buy',
              ordQty: '2',
              filledQty: '2',
              filledPrice: 40,
              orderTime: '100000',
              tradingDate: '20261005',
            ),
          ],
        ),
      );
      await expectLater(
        confirm(basis: await store.reviewBasis()),
        throwsA(isA<BusinessError>()),
      );
    },
  );
  test(
    'one of two simultaneous submissions consumes daily approval; other rolls back',
    () async {
      await confirm(basis: await store.reviewBasis());
      await store.savePlan(
        config: config,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
      );
      final results = await Future.wait([
        for (final id in ['one', 'two'])
          submit(order(id)).then((_) => true, onError: (_) => false),
      ]);
      expect(results.where((r) => r).length, 1);
      expect((await db.query('dongpa_operating_order_links')).length, 1);
      expect((await db.query('order_approvals')).length, 1);
      expect((await db.query('order_cash_reservations')).length, 1);
    },
  );
  test(
    'checkpoint write failure rolls back terminal review and released money',
    () async {
      await submit(order('review-failure', qty: 3, price: 40));
      await tracked.updateOrder(
        (await tracked.load()).single
            .attachOrderNo('B1')
            .transition(OrderPhase.partiallyFilled, now),
      );
      await db.execute(
        "CREATE TRIGGER fail_checkpoint BEFORE INSERT ON dongpa_operating_checkpoints BEGIN SELECT RAISE(ABORT, 'disk write failed'); END",
      );
      await expectLater(
        confirm(basis: await store.reviewBasis()),
        throwsA(anything),
      );
      expect((await tracked.load()).single.phase, OrderPhase.partiallyFilled);
      expect((await tracked.heldCashReservations())['review-failure'], 12000);
      expect(await store.latest(), isNull);
      expect(await db.query('dongpa_operating_active'), isEmpty);
    },
  );
}
