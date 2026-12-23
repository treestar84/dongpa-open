import 'dart:convert';
import 'package:trade_bot/domain/orders/order_execution_policy.dart';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/domain/orders/broker_order_outcome.dart';
import 'dart:io';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/data/orders/execution_cost_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/broker_cost_statement.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late DongpaOperatingStore store;
  late BrokerObservationStore observations;
  late SqliteTrackedOrderStore tracked;
  late DateTime now;
  late DongpaConfig config;
  late OrderAccountScope scope;
  late String parentId, batchId;
  late int qty;
  late double gross;
  BrokerObservation observation({
    required double cash,
    bool cashVerified = true,
    int shares = 0,
    List<FilledOrder> fills = const [],
  }) => BrokerObservation(
    fromDate: '20261002',
    toDate: '20261005',
    observedAt: now,
    balance: AccountBalance(
      cashUsd: cash,
      cashUsdVerified: cashVerified,
      totalEvalUsd: shares * 40,
      unrealizedPnlUsd: 0,
      positions: [
        if (shares > 0)
          Position(
            symbol: 'SOXL',
            exchange: 'AMEX',
            qty: '$shares',
            avgPrice: 40,
            evalUsd: shares * 40,
            pnlUsd: 0,
          ),
      ],
    ),
    fills: fills,
    pending: const [],
  );
  FilledOrder fill({String no = 'B1', int? filled, double price = 40}) =>
      FilledOrder(
        orderNo: no,
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        ordQty: '$qty',
        filledQty: '${filled ?? qty}',
        filledPrice: price,
        orderTime: '160000',
        tradingDate: '20261005',
      );
  BrokerCostRow cost({int? shares, double? amount}) => BrokerCostRow(
    api: scope.broker == BrokerId.kis ? 'CTOS4001R' : 'ust21100',
    date: '20261005',
    symbol: 'SOXL',
    side: 'buy',
    qty: shares ?? qty,
    grossUsd: '${amount ?? gross}',
    netUsd: '${(amount ?? gross) + 1.5}',
    components: scope.broker == BrokerId.kis
        ? {'dmst_frcr_fee1': '1.4', 'frcr_fee1': '0.1'}
        : {'fc_cmsn': '1.4', 'fc_deal_tax': '0.1', 'frgn_pay_txam': '0'},
    reference: 'fixture-cost',
    currency: 'USD',
  );
  Future<void> seed({
    int renewal = 10,
    int completedDays = 0,
    int split = 5,
    bool submitBuy = true,
  }) async {
    config = DongpaConfig.defaultConfig.copyWith(
      renewalPeriod: renewal,
      seedSplit: split,
    );
    await observations.save(observation(cash: 13200));
    await store.confirm(
      basis: await store.reviewBasis(),
      state: DongpaOperatingState(
        asOf: '20261002',
        capital: 13000,
        cash: 13000,
        completedDays: completedDays,
        season: 1,
        outsideQty: 0,
        lots: [],
        note: 'fixture confirmation',
      ),
      config: config,
      costsAndAllocationConfirmed: true,
      terminalOrdersConfirmed: true,
    );
    parentId = (await store.latest())!.id;
    final lines = await store.savePlan(
      config: config,
      tradingDate: '20261005',
      previousClose: 40,
      mode: DongpaMode.safe,
      marketDataDigest: 'fixture-market',
    );
    final line = lines.single;
    qty = line.qty;
    gross = qty * 40.0;
    final plans = await db.query('dongpa_operating_plans');
    if (submitBuy) {
      await tracked.append(
        TrackedOrder(
          id: 'order',
          phase: OrderPhase.filled,
          method: 'LOC',
          side: OrderSide.buy,
          qty: qty,
          price: line.price,
          createdAt: now,
          history: [],
          orderNo: 'B1',
          symbol: 'SOXL',
          exchange: 'AMEX',
          strategyId: 'dongpa_soxl',
          tradingDate: '20261005',
        ),
      );
      await db.insert('dongpa_operating_order_links', {
        'scope': scope.key,
        'order_id': 'order',
        'checkpoint_id': parentId,
        'trading_date': '20261005',
        'line_id': line.id,
        'plan_payload': plans.single['payload'],
        'plan_created_at': plans.single['created_at'],
      });
    }
    now = tz.TZDateTime(etZone, 2026, 10, 5, 16, 1);
    batchId = await store.saveCostBatch(
      expectedScope: scope.key,
      date: '20261005',
      rows: [if (submitBuy) cost()],
      fetchedAt: now,
    );
    now = now.add(const Duration(seconds: 1));
    await observations.save(
      submitBuy
          ? observation(cash: 13200 - gross - 1.5, shares: qty, fills: [fill()])
          : observation(cash: 13200),
    );
  }

  Future<DongpaOperatingCheckpoint> close({bool active = true}) =>
      store.settleFromBroker(
        expectedCheckpointId: parentId,
        batchId: batchId,
        config: config,
        active: () => active,
      );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('actual-close-');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    scope = OrderAccountScope(
      broker: BrokerId.kis,
      accountId: 'a' * 64,
      environment: 'live',
    );
    now = tz.TZDateTime(etZone, 2026, 10, 5, 10);
    store = DongpaOperatingStore(
      scope: () async => scope,
      database: () async => db,
      clock: () => now,
    );
    observations = BrokerObservationStore(
      scope: () async => scope,
      database: () async => db,
    );
    tracked = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => scope,
      database: () async => db,
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<String> notSubmitted() async {
    final plan = (await store.pendingArchivedPlan())!;
    return store.confirmBuyNotSubmitted(
      expectedCheckpointId: parentId,
      expectedPlanId: plan.id,
      brokerHistoryChecked: true,
    );
  }

  UsdCashMovement movement(
    String id,
    UsdMovementKind kind,
    String amount, {
    UsdMovementOwner owner = UsdMovementOwner.outside,
    int hour = 11,
    String cycle = '',
    String interest = '0',
    String tax = '0',
    String fee = '0',
  }) => UsdCashMovement(
    id: id,
    kind: kind,
    owner: owner,
    principalUsd: amount,
    postedAt: tz.TZDateTime(etZone, 2026, 10, 5, hour),
    cycleId: cycle,
    interestUsd: interest,
    taxUsd: tax,
    feeUsd: fee,
  );
  Future<String> movements(List<UsdCashMovement> rows) async =>
      store.recordUsdMovements(
        expectedCheckpointId: parentId,
        expectedObservationDigest: (await store.reviewBasis()).digest,
        movements: rows,
        statementReference: 'fixture-statement',
        completePeriodChecked: true,
      );

  test(
    'user no-submission is immutable and concurrent close advances only once',
    () async {
      await seed(submitBuy: false);
      final planBefore = (await db.query(
        'dongpa_operating_plans',
      )).single['payload'];
      final ids = await Future.wait([notSubmitted(), notSubmitted()]);
      expect(ids.toSet(), hasLength(1));
      expect(await db.query('order_journal'), isEmpty);
      expect(await db.query('actual_execution_events'), isEmpty);
      expect(
        (await db.query('dongpa_operating_plans')).single['payload'],
        planBefore,
      );
      final results = await Future.wait([close(), close()]);
      expect(results.map((r) => r.id).toSet(), hasLength(1));
      final result = results.first;
      expect(result.state.asOf, '20261005');
      expect(result.state.cash, 13000);
      expect(result.state.capital, 13000);
      expect(result.state.completedDays, 1);
      expect(result.state.lots, isEmpty);
      expect((result.payload['automaticClose'] as Map)['dispositionIds'], [
        ids.first,
      ]);
      final exported = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(exported);
      expect(
        () => OrderJournalBackup.validate({...exported, 'version': 8}),
        throwsA(anything),
      );
      final other = await AppDatabase.open(
        path: '${dir.path}/restored',
        factory: databaseFactoryFfi,
      );
      try {
        await OrderJournalBackup.restore(
          other,
          Map<String, dynamic>.from(exported),
        );
        expect(await other.query('dongpa_line_dispositions'), hasLength(1));
        expect(await other.query('dongpa_operating_active'), isEmpty);
        OrderJournalBackup.validate(await OrderJournalBackup.export(other));
      } finally {
        await other.close();
      }
      now = tz.TZDateTime(etZone, 2026, 10, 6, 10);
      await observations.save(
        BrokerObservation(
          fromDate: '20261002',
          toDate: '20261006',
          observedAt: now,
          balance: observation(cash: 13200).balance,
          fills: [],
          pending: [],
        ),
      );
      final next = await store.savePlan(
        config: config,
        tradingDate: '20261006',
        previousClose: 40,
        mode: DongpaMode.safe,
        marketDataDigest: 'next-market',
      );
      expect(next.single.qty, qty); // no catch-up or doubled buy
    },
  );

  test(
    'user confirmation cannot replace submitted, filled, unknown or stale evidence',
    () async {
      await seed(submitBuy: false);
      now = now.add(const Duration(minutes: 5));
      await expectLater(notSubmitted(), throwsA(anything));
      await observations.save(observation(cash: 13200));
      await tracked.append(
        TrackedOrder(
          id: 'unknown-buy',
          phase: OrderPhase.submitted,
          method: 'LOC',
          side: OrderSide.buy,
          qty: qty,
          price: 40,
          createdAt: now,
          history: [],
          symbol: 'SOXL',
          exchange: 'AMEX',
          tradingDate: '20261005',
        ),
      );
      await expectLater(notSubmitted(), throwsA(anything));
      expect(await db.query('dongpa_line_dispositions'), isEmpty);
    },
  );
  test(
    'user confirmation before market close never advances the ledger early',
    () async {
      await seed(submitBuy: false);
      await db.delete(
        'broker_observations',
        where: 'digest != ?',
        whereArgs: [(await store.latest())!.payload['sourceDigest']],
      );

      now = tz.TZDateTime(etZone, 2026, 10, 5, 10, 1);
      await observations.save(observation(cash: 13200));
      await notSubmitted();
      batchId = await store.saveCostBatch(
        expectedScope: scope.key,
        date: '20261005',
        rows: [],
        fetchedAt: now,
      );
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, parentId);
      expect(await db.query('dongpa_line_dispositions'), hasLength(1));
    },
  );
  test(
    'repeat close cannot reaffirm a user-skip ledger after a late external fill',
    () async {
      await seed(submitBuy: false);
      await notSubmitted();
      final result = await close();
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        observation(cash: 13200 - gross, shares: qty, fills: [fill()]),
      );
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, result.id);
      expect(await store.readyForReviewedBuy(), isFalse);
    },
  );

  test(
    'late external buy after user confirmation blocks close and same-day re-post',
    () async {
      await seed(submitBuy: false);
      await notSubmitted();
      final plan = (await db.query('dongpa_operating_plans')).single;
      final price =
          ((jsonDecode(plan['payload'] as String) as Map)['lines'] as List)
                  .single['price']
              as num;
      await db.update('dongpa_operating_plans', {
        'created_at': now.toUtc().toIso8601String(),
      });
      await expectLater(
        linkOperatingOrder(
          db,
          scope.key,
          TrackedOrder(
            id: 'retry',
            phase: OrderPhase.submitted,
            method: 'LOC',
            side: OrderSide.buy,
            qty: qty,
            price: price.toDouble(),
            createdAt: now,
            history: [],
            symbol: 'SOXL',
            exchange: 'AMEX',
            strategyId: 'dongpa_soxl',
            tradingDate: '20261005',
          ),
          ManualOrderApproval(
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'buy',
            qty: '$qty',
            price: '$price',
            approvedAt: now,
          ),
          now,
        ),
        throwsA(anything),
      );
      await observations.save(
        observation(cash: 13200 - gross, shares: qty, fills: [fill()]),
      );
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, parentId);
      expect(
        (await db.query('dongpa_operating_plans')).single['payload'],
        plan['payload'],
      );
    },
  );

  test(
    'complete owned RP round trip excludes net interest from Dongpa profit',
    () async {
      await seed(submitBuy: false);
      await notSubmitted();
      await observations.save(observation(cash: 13200.35));
      final rows = [
        movement(
          'rp-buy',
          UsdMovementKind.rpPurchase,
          '1000',
          owner: UsdMovementOwner.dongpa,
          cycle: 'cycle',
        ),
        movement(
          'rp-return',
          UsdMovementKind.rpRedemption,
          '1000',
          owner: UsdMovementOwner.dongpa,
          cycle: 'cycle',
          hour: 15,
          interest: '0.5',
          tax: '0.1',
          fee: '0.05',
        ),
      ];
      final id = await movements(rows);
      expect(await movements(rows), id);
      expect(await store.readyForReviewedBuy(), isTrue);
      final result = await close();
      expect(result.state.cash, 13000);
      expect(result.state.capital, 13000);
      expect(
        (result.payload['automaticClose'] as Map)['cashMovementBatchId'],
        id,
      );
      expect(result.settledReturn?.realized, '0');
      final exported = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(exported);
      final other = await AppDatabase.open(
        path: '${dir.path}/rp-restored',
        factory: databaseFactoryFfi,
      );
      try {
        await OrderJournalBackup.restore(
          other,
          Map<String, dynamic>.from(exported),
        );
        OrderJournalBackup.validate(await OrderJournalBackup.export(other));
        expect(await other.query('dongpa_cash_movement_batches'), hasLength(1));
        expect(await other.query('dongpa_operating_active'), isEmpty);
      } finally {
        await other.close();
      }
    },
  );

  test(
    'outside deposit and RP purchase alter outside cash without resetting lots',
    () async {
      await seed(submitBuy: false);
      await notSubmitted();
      await observations.save(observation(cash: 13150));
      await movements([
        movement('deposit', UsdMovementKind.deposit, '100'),
        movement('external-rp', UsdMovementKind.rpPurchase, '150', hour: 12),
      ]);
      expect(await store.readyForReviewedBuy(), isTrue);
      expect((await close()).state.cash, 13000);
    },
  );

  test(
    'unreturned Dongpa RP blocks trading and close even when evidence was saved',
    () async {
      await seed(submitBuy: false);
      await notSubmitted();
      await observations.save(observation(cash: 12200));
      await movements([
        movement(
          'rp-buy',
          UsdMovementKind.rpPurchase,
          '1000',
          owner: UsdMovementOwner.dongpa,
          cycle: 'cycle',
        ),
      ]);
      expect(await store.readyForReviewedBuy(), isFalse);
      await expectLater(close(), throwsA(anything));
      OrderJournalBackup.validate(await OrderJournalBackup.export(db));
    },
  );

  test(
    'partial RP, outside overdraft, duplicate and out-of-period movements fail closed',
    () async {
      await seed(submitBuy: false);
      for (final rows in [
        [
          movement(
            'buy',
            UsdMovementKind.rpPurchase,
            '1000',
            owner: UsdMovementOwner.dongpa,
            cycle: 'c',
          ),
          movement(
            'return',
            UsdMovementKind.rpRedemption,
            '900',
            owner: UsdMovementOwner.dongpa,
            cycle: 'c',
            hour: 15,
          ),
        ],
        [movement('outside-overdraft', UsdMovementKind.rpPurchase, '201')],
        [
          movement('same', UsdMovementKind.deposit, '1'),
          movement('same', UsdMovementKind.deposit, '1', hour: 12),
        ],
        [movement('before-basis', UsdMovementKind.deposit, '1', hour: 9)],
      ]) {
        await expectLater(movements(rows), throwsA(anything));
      }
      expect(await db.query('dongpa_cash_movement_batches'), isEmpty);
    },
  );

  test(
    'USD evidence revisions preserve rows and changed account never reuses old proof',
    () async {
      await seed(submitBuy: false);
      final row = movement('deposit', UsdMovementKind.deposit, '100');
      await observations.save(observation(cash: 13300));
      await movements([row]);
      await expectLater(
        movements([movement('deposit', UsdMovementKind.deposit, '101')]),
        throwsA(anything),
      );
      await observations.save(observation(cash: 13301));
      expect(await store.readyForReviewedBuy(), isFalse);
      await movements([
        row,
        movement('interest-deposit', UsdMovementKind.deposit, '1', hour: 12),
      ]);
      expect(await store.readyForReviewedBuy(), isTrue);
      final snapshot = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(snapshot);
      final corrupted = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(snapshot)) as Map,
      );
      final r = (corrupted['cashMovementBatches'] as List).first as Map;
      final p = jsonDecode(r['payload'] as String) as Map;
      p['rows'][0]['principal'] = '99';
      r['payload'] = jsonEncode(p);
      expect(() => OrderJournalBackup.validate(corrupted), throwsA(anything));
    },
  );

  test(
    'schema 10 migration archives existing links without changing their payload',
    () async {
      await seed();
      final original = (await db.query('dongpa_operating_order_links')).single;
      for (final table in [
        'dongpa_plan_archive',
        'dongpa_line_dispositions',
        'dongpa_cash_movement_batches',
      ]) {
        await db.execute('DROP TABLE $table');
      }
      await db.execute('DROP TABLE account_policy_documents');
      await db.setVersion(10);
      final path = db.path;
      await db.close();
      db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      expect(await db.getVersion(), 13);
      expect((await db.query('dongpa_operating_order_links')).single, original);
      expect(await db.query('dongpa_plan_archive'), hasLength(1));
      expect(await db.query('dongpa_line_dispositions'), isEmpty);
      expect((await close()).state.holdingQty, qty);
      OrderJournalBackup.validate(await OrderJournalBackup.export(db));
    },
  );
  test(
    'unknown USD cash blocks automatic close despite otherwise matching ledger',
    () async {
      await seed();
      await observations.save(
        observation(
          cash: 13200 - gross - 1.5,
          cashVerified: false,
          shares: qty,
          fills: [fill()],
        ),
      );
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, parentId);
      expect(await db.query('dongpa_operating_checkpoints'), hasLength(1));
    },
  );

  test(
    'preview uses actual settlement rules without changing any financial table',
    () async {
      await seed();
      const tables = [
        'dongpa_operating_checkpoints',
        'dongpa_operating_active',
        'dongpa_operating_plans',
        'order_journal',
        'order_journal_events',
        'order_cash_reservations',
        'order_funding_state',
      ];
      final before = {
        for (final name in tables) name: jsonEncode(await db.query(name)),
      };
      final preview = await store.settleFromBroker(
        expectedCheckpointId: parentId,
        batchId: batchId,
        config: config,
        active: () => true,
        previewOnly: true,
      );
      for (final name in tables) {
        expect(jsonEncode(await db.query(name)), before[name], reason: name);
      }
      expect(preview.state.cash, 13000 - gross - 1.5);
      expect((await store.latest())!.id, parentId);
      expect((await close()).state.toJson(), preview.state.toJson());
    },
  );
  test(
    'API costs close real ledger once and preserve external allocation',
    () async {
      await seed();
      final oldOrders = jsonEncode(await db.query('order_journal'));
      final results = await Future.wait(List.generate(5, (_) => close()));
      expect(results.map((c) => c.id).toSet(), hasLength(1));
      final value = results.first;
      expect(value.state.cash, 13000 - gross - 1.5);
      expect(value.state.holdingQty, qty);
      expect(value.state.completedDays, 1);
      expect(value.state.lots.single.costBasis, gross + 1.5);
      expect(value.state.lots.single.targetPrice, 40.08);
      expect(await db.query('dongpa_operating_checkpoints'), hasLength(2));
      expect(await db.query('dongpa_operating_plans'), isEmpty);
      expect(jsonEncode(await db.query('order_journal')), oldOrders);
      expect(await db.query('order_approvals'), isEmpty);
      expect(await store.readyForReviewedBuy(), isTrue);
      expect(await store.closeBasis(config), isNull);
    },
  );
  test(
    'Kiwoom reported components use the same actual close contract',
    () async {
      scope = OrderAccountScope(
        broker: BrokerId.kiwoom,
        accountId: 'b' * 64,
        environment: 'live',
      );
      await seed();
      expect((await close()).state.cash, 13000 - gross - 1.5);
    },
  );
  test('missing, duplicate or mismatched cost rows cannot close', () async {
    await seed();
    for (final rows in <List<BrokerCostRow>>[
      [],
      [cost(), cost()],
      [cost(amount: gross + 0.01)],
      [cost(shares: qty - 1)],
    ]) {
      batchId = await store.saveCostBatch(
        expectedScope: scope.key,
        date: '20261005',
        rows: rows,
        fetchedAt: now,
      );
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, parentId);
    }
  });
  test('partial and external fills keep opening ledger', () async {
    await seed();
    now = now.add(const Duration(seconds: 1));
    await observations.save(
      observation(
        cash: 13200 - gross - 1.5,
        shares: qty,
        fills: [
          fill(),
          fill(no: 'external'),
        ],
      ),
    );
    await expectLater(close(), throwsA(anything));
    expect((await store.latest())!.id, parentId);
  });
  test(
    'closing balance mismatch blocks guessed outside cash movement',
    () async {
      await seed();
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        observation(cash: 13200 - gross - 1.49, shares: qty, fills: [fill()]),
      );
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, parentId);
    },
  );
  test('new review hold cannot be acknowledged by automatic close', () async {
    await seed();
    await db.insert('execution_review_holds', {
      'scope': scope.key,
      'evidence_key': 'b' * 64,
      'first_seen_at': now.toIso8601String(),
      'detail': 'partial',
    });
    await expectLater(close(), throwsA(anything));
    expect(await db.query('execution_review_holds'), hasLength(1));
  });
  test(
    'renewal boundary remains reviewed when real history is incomplete',
    () async {
      await seed(renewal: 1, completedDays: 1);
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, parentId);
    },
  );
  test(
    'complete actual history permits original capital renewal without withdrawal',
    () async {
      await seed(renewal: 1);
      final result = await close();
      expect(result.payload['verifiedRenewalHistory'], true);
      expect(result.state.completedDays, 1);
      expect(result.state.capital, 13000);
      expect(result.state.cash, 13000 - gross - 1.5);
      OrderJournalBackup.validate(await OrderJournalBackup.export(db));
    },
  );
  test('stop, stale costs and missing activation cannot commit', () async {
    await seed();
    await expectLater(close(active: false), throwsA(anything));
    now = now.add(const Duration(minutes: 6));
    await expectLater(close(), throwsA(anything));
    now = now.subtract(const Duration(minutes: 6));
    await db.delete('dongpa_operating_active');
    await expectLater(close(), throwsA(anything));
  });
  test(
    'atomic checkpoint/activation/reservation rollback after write failure',
    () async {
      await seed();
      await db.insert('order_cash_reservations', {
        'scope': scope.key,
        'order_id': 'order',
        'amount_cents': 250000,
        'released': 0,
      });
      await db.execute(
        "CREATE TRIGGER fail_close BEFORE DELETE ON dongpa_operating_plans BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      await expectLater(close(), throwsA(anything));
      expect((await store.latest())!.id, parentId);
      expect((await db.query('order_cash_reservations')).single['released'], 0);
      expect(await db.query('broker_cost_batches'), hasLength(1));
    },
  );
  test(
    'revocation during database writes rolls back the entire close',
    () async {
      await seed();
      var checks = 0;
      await expectLater(
        store.settleFromBroker(
          expectedCheckpointId: parentId,
          batchId: batchId,
          config: config,
          active: () => ++checks < 3,
        ),
        throwsA(anything),
      );
      expect((await store.latest())!.id, parentId);
      expect(await db.query('dongpa_operating_plans'), hasLength(1));
      expect(await db.query('dongpa_operating_checkpoints'), hasLength(1));
    },
  );
  test(
    'explicit zero-fill expiration advances the ledger and terminal journal',
    () async {
      await seed();
      final old = (await tracked.load()).single;
      // Replace the synthetic fill fixture with an accepted zero-fill order.
      await db.delete('actual_execution_events');
      await db.delete(
        'broker_observations',
        where: 'digest != ?',
        whereArgs: [(await store.latest())!.payload['sourceDigest']],
      );
      final pending = TrackedOrder(
        id: old.id,
        phase: OrderPhase.submitted,
        method: old.method,
        side: old.side,
        qty: old.qty,
        price: old.price,
        createdAt: old.createdAt,
        orderNo: old.orderNo,
        symbol: old.symbol,
        exchange: old.exchange,
        strategyId: old.strategyId,
        tradingDate: old.tradingDate,
      );
      await db.update(
        'order_journal',
        {
          'phase': 'submitted',
          'payload': jsonEncode(trackedOrderToJson(pending)),
        },
        where: 'id = ?',
        whereArgs: [pending.id],
      );
      batchId = await store.saveCostBatch(
        expectedScope: scope.key,
        date: '20261005',
        rows: [],
        fetchedAt: now,
        outcomes: [
          BrokerOrderOutcome(
            api: 'TTTS3035R',
            date: '20261005',
            orderNo: 'B1',
            side: 'buy',
            qty: qty,
            price: old.price.toString(),
            status: 'expired',
            evidence: 'explicit fixture expiry',
          ),
        ],
      );
      now = now.add(const Duration(seconds: 1));
      await observations.save(observation(cash: 13200));
      final result = await close();
      expect(result.state.holdingQty, 0);
      expect(result.state.cash, 13000);
      expect(result.state.completedDays, 1);
      expect((await tracked.load()).single.phase, OrderPhase.expired);
      OrderJournalBackup.validate(
        Map<String, dynamic>.from(await OrderJournalBackup.export(db)),
      );
    },
  );
  test(
    'delayed fees can close a past day only with unchanged complete account evidence',
    () async {
      await seed();
      now = tz.TZDateTime(etZone, 2026, 10, 6, 16, 1);
      expect((await store.closeBasis(config))!.date, '20261005');
      batchId = await store.saveCostBatch(
        expectedScope: scope.key,
        date: '20261005',
        rows: [cost()],
        fetchedAt: now,
      );
      now = now.add(const Duration(seconds: 1));
      final snap = observation(
        cash: 13200 - gross - 1.5,
        shares: qty,
        fills: [fill()],
      );
      await observations.save(
        BrokerObservation(
          fromDate: snap.fromDate,
          toDate: '20261006',
          observedAt: now,
          balance: snap.balance,
          fills: snap.fills,
          pending: [],
        ),
      );
      expect((await close()).state.asOf, '20261005');
    },
  );
  test(
    'late corrected costs revoke active state without rewriting confirmed ledger',
    () async {
      await seed();
      final confirmed = await close();
      await store.verifyClosedCosts(expectedScope: scope.key, rows: [cost()]);
      expect(await db.query('dongpa_operating_active'), hasLength(1));
      await expectLater(
        store.verifyClosedCosts(expectedScope: scope.key, rows: []),
        throwsA(anything),
      );
      expect(await db.query('dongpa_operating_active'), isEmpty);
      expect((await store.latest())!.id, confirmed.id);
      expect(await store.readyForReviewedBuy(), isFalse);
    },
  );
  test(
    'backup recomputes auto close and restores without activation',
    () async {
      await seed();
      final finalState = await close();
      final snapshot = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(snapshot);
      final copy = await AppDatabase.open(
        path: '${dir.path}/copy',
        factory: databaseFactoryFfi,
      );
      try {
        await OrderJournalBackup.restore(copy, snapshot);
        expect(
          (await readOperatingCheckpoint(copy, scope.key))!.id,
          finalState.id,
        );
        expect(await copy.query('dongpa_operating_active'), isEmpty);
        expect(await copy.query('broker_cost_batches'), hasLength(1));
      } finally {
        await copy.close();
      }
      final bad = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;
      final rows = bad['operatingCheckpoints'] as List;
      final row = rows.last as Map;
      final payload =
          jsonDecode(row['payload'] as String) as Map<String, dynamic>;
      payload['state']['cash'] = 12;
      row['id'] = operatingDigest(payload);
      row['payload'] = jsonEncode(payload);
      expect(() => OrderJournalBackup.validate(bad), throwsA(anything));
    },
  );
  test(
    'two actual days buy then sell carry costs and renew positive realized profit',
    () async {
      await seed(renewal: 2, split: 1);
      final first = await close();
      now = tz.TZDateTime(etZone, 2026, 10, 6, 10);
      await observations.save(
        BrokerObservation(
          fromDate: '20261002',
          toDate: '20261006',
          observedAt: now,
          balance: observation(cash: 13200 - gross - 1.5, shares: qty).balance,
          fills: [fill()],
          pending: [],
        ),
      );
      final lines = await store.savePlan(
        config: config,
        tradingDate: '20261006',
        previousClose: 40,
        mode: DongpaMode.safe,
        marketDataDigest: 'second-market',
      );
      expect(lines.single.side, 'sell');
      final line = lines.single;
      final plan = (await db.query('dongpa_operating_plans')).single;
      await tracked.append(
        TrackedOrder(
          id: 'sell',
          phase: OrderPhase.filled,
          method: line.method,
          side: OrderSide.sell,
          qty: qty,
          price: line.price,
          createdAt: now,
          history: [],
          orderNo: 'S1',
          symbol: 'SOXL',
          exchange: 'AMEX',
          strategyId: 'dongpa_soxl',
          tradingDate: '20261006',
        ),
      );
      await db.insert('dongpa_operating_order_links', {
        'scope': scope.key,
        'order_id': 'sell',
        'checkpoint_id': first.id,
        'trading_date': '20261006',
        'line_id': line.id,
        'plan_payload': plan['payload'],
        'plan_created_at': plan['created_at'],
      });
      now = tz.TZDateTime(etZone, 2026, 10, 6, 16, 1);
      final proceeds = qty * 41.0;
      final batch = await store.saveCostBatch(
        expectedScope: scope.key,
        date: '20261006',
        rows: [
          BrokerCostRow(
            api: 'CTOS4001R',
            date: '20261006',
            symbol: 'SOXL',
            side: 'sell',
            qty: qty,
            grossUsd: '$proceeds',
            netUsd: '${proceeds - 1.5}',
            components: {'dmst_frcr_fee1': '1.4', 'frcr_fee1': '0.1'},
            reference: 'sale',
            currency: 'USD',
          ),
        ],
        fetchedAt: now,
      );
      now = now.add(const Duration(seconds: 1));
      await observations.save(
        BrokerObservation(
          fromDate: '20261002',
          toDate: '20261006',
          observedAt: now,
          balance: observation(
            cash: 13200 - gross - 1.5 + proceeds - 1.5,
          ).balance,
          fills: [
            fill(),
            FilledOrder(
              orderNo: 'S1',
              symbol: 'SOXL',
              exchange: 'AMEX',
              side: 'sell',
              ordQty: '$qty',
              filledQty: '$qty',
              filledPrice: 41,
              orderTime: '160000',
              tradingDate: '20261006',
            ),
          ],
          pending: [],
        ),
      );
      final result = await store.settleFromBroker(
        expectedCheckpointId: first.id,
        batchId: batch,
        config: config,
        active: () => true,
      );
      expect(result.state.holdingQty, 0);
      expect(result.state.cash, 13312);
      expect(result.state.capital, 13124.8);
      expect((result.payload['ledger'] as Map)['realizedHistory'], [
        '0',
        '312',
      ]);
      OrderJournalBackup.validate(await OrderJournalBackup.export(db));
    },
  );
  for (final sellFills in [true, false]) {
    for (final userSkip in [false, true]) {
      test(
        'User skip=$userSkip, sell fills=$sellFills after sell link preserves original hash and renewal',
        () async {
          await seed(renewal: 2, split: 5);
          final first = await close();
          now = tz.TZDateTime(etZone, 2026, 10, 6, 10);
          await observations.save(
            BrokerObservation(
              fromDate: '20261002',
              toDate: '20261006',
              observedAt: now,
              balance: observation(
                cash: 13200 - gross - 1.5,
                shares: qty,
              ).balance,
              fills: [fill()],
              pending: [],
            ),
          );
          final lines = await store.savePlan(
            config: config,
            tradingDate: '20261006',
            previousClose: 40,
            mode: DongpaMode.safe,
            marketDataDigest: 'second-market',
          );
          expect(lines.length, 2);
          final policies = OrderExecutionPolicyStore(() => Future.value(db));
          final id = await policies.approve(
            OrderExecutionPolicy(
              scope: scope.key,
              configHash: operatingDigest(config.toJson()),
              firstDate: '20261006',
              lastDate: '20261006',
              dailyBuyCents: 1000000,
              maxQty: 1000,
              dailyOrders: 10,
              approvedAt: now,
            ),
            'c' * 64,
          );
          final line = lines.singleWhere((l) => l.side == 'sell');
          final plan = (await db.query('dongpa_operating_plans')).single;
          await tracked.append(
            TrackedOrder(
              id: 'sell',
              phase: sellFills ? OrderPhase.filled : OrderPhase.expired,
              method: line.method,
              side: OrderSide.sell,
              qty: qty,
              price: line.price,
              createdAt: now,
              history: [],
              orderNo: 'S1',
              symbol: 'SOXL',
              exchange: 'AMEX',
              strategyId: 'dongpa_soxl',
              tradingDate: '20261006',
            ),
          );
          await db.insert('dongpa_operating_order_links', {
            'scope': scope.key,
            'order_id': 'sell',
            'checkpoint_id': first.id,
            'trading_date': '20261006',
            'line_id': line.id,
            'plan_payload': plan['payload'],
            'plan_created_at': plan['created_at'],
          });
          if (userSkip) {
            final archive = (await store.pendingArchivedPlan())!;
            await store.confirmBuyNotSubmitted(
              expectedCheckpointId: first.id,
              expectedPlanId: archive.id,
              brokerHistoryChecked: true,
            );
          } else {
            await store.recordKisPolicyBuySkip(
              policyId: id,
              sessionId: 'c' * 64,
              active: () => true,
            );
          }
          await store.savePlan(
            config: config,
            tradingDate: '20261006',
            previousClose: 40,
            mode: DongpaMode.safe,
            marketDataDigest: 'new-fetch-must-not-change-hash',
          );
          expect(
            (await db.query('dongpa_operating_plans')).single['payload'],
            plan['payload'],
          );
          now = tz.TZDateTime(etZone, 2026, 10, 6, 16, 1);
          final proceeds = qty * 41.0;
          final batch = await store.saveCostBatch(
            expectedScope: scope.key,
            date: '20261006',
            rows: [
              if (sellFills)
                BrokerCostRow(
                  api: 'CTOS4001R',
                  date: '20261006',
                  symbol: 'SOXL',
                  side: 'sell',
                  qty: qty,
                  grossUsd: '$proceeds',
                  netUsd: '${proceeds - 1.5}',
                  components: {'dmst_frcr_fee1': '1.4', 'frcr_fee1': '0.1'},
                  reference: 'sale',
                  currency: 'USD',
                ),
            ],
            fetchedAt: now,
            outcomes: [
              if (!sellFills)
                BrokerOrderOutcome(
                  api: 'TTTS3035R',
                  date: '20261006',
                  orderNo: 'S1',
                  side: 'sell',
                  qty: qty,
                  price: line.price.toString(),
                  status: 'expired',
                  evidence: 'explicit sale expiry',
                ),
            ],
          );
          now = now.add(const Duration(seconds: 1));
          await observations.save(
            BrokerObservation(
              fromDate: '20261002',
              toDate: '20261006',
              observedAt: now,
              balance: observation(
                cash: 13200 - gross - 1.5 + (sellFills ? proceeds - 1.5 : 0),
                shares: sellFills ? 0 : qty,
              ).balance,
              fills: [
                fill(),
                if (sellFills)
                  FilledOrder(
                    orderNo: 'S1',
                    symbol: 'SOXL',
                    exchange: 'AMEX',
                    side: 'sell',
                    ordQty: '$qty',
                    filledQty: '$qty',
                    filledPrice: 41,
                    orderTime: '160000',
                    tradingDate: '20261006',
                  ),
              ],
              pending: [],
            ),
          );
          final result = await store.settleFromBroker(
            expectedCheckpointId: first.id,
            batchId: batch,
            config: config,
            active: () => true,
          );
          expect(result.state.holdingQty, sellFills ? 0 : qty);
          expect(
            result.state.cash,
            sellFills ? 13000 + qty - 3 : first.state.cash,
          );
          expect(
            result.state.capital,
            sellFills ? 13000 + (qty - 3) * 0.4 : 13000,
          );
          if (!sellFills) {
            expect(
              result.state.lots.single.toJson(),
              first.state.lots.single.toJson(),
            );
          }
          expect((result.payload['ledger'] as Map)['realizedHistory'], [
            '0',
            sellFills ? '${qty - 3}' : '0',
          ]);
          expect(
            (await tracked.load()).where(
              (o) => o.tradingDate == '20261006' && o.side == OrderSide.buy,
            ),
            isEmpty,
          );
          final exported = await OrderJournalBackup.export(db);
          OrderJournalBackup.validate(exported);
          expect(
            () => OrderJournalBackup.validate({...exported, 'version': 7}),
            throwsA(anything),
          );
        },
      );
    }
  }
  test(
    'schema 7 migration preserves manual cost evidence and opening state',
    () async {
      await seed();
      final costs = ExecutionCostStore(
        database: () async => db,
        scope: () async => scope,
      );
      final basis = (await costs.load()).single;
      await costs.save(
        basis: basis,
        grossUsd: gross.toString(),
        commissionUsd: '1.4',
        secUsd: '0.1',
        otherUsd: '0',
        evidence: 'fixture',
        confirmed: true,
      );
      await db.execute('DROP TABLE order_execution_policy_active');
      await db.execute('DROP TABLE order_execution_policies');
      await db.execute('DROP TABLE broker_cost_batches');
      await db.execute('DROP TABLE operation_audit_events');
      await db.execute('DROP TABLE broker_verification_samples');
      await db.execute('DROP TABLE account_policy_documents');
      await db.setVersion(7);
      final path = db.path;
      await db.close();
      db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      expect(await db.getVersion(), 13);
      expect((await costs.load()).single.costs!.total.toString(), '1.5');
      expect((await store.latest())!.id, parentId);
      expect(await db.query('broker_cost_batches'), isEmpty);
    },
  );
  test(
    'old backup version cannot bypass automatic-close proof validation',
    () async {
      await seed();
      await close();
      final snapshot = Map<String, dynamic>.from(
        await OrderJournalBackup.export(db),
      );
      snapshot.remove('accountPolicies');
      snapshot['version'] = 6;
      expect(() => OrderJournalBackup.validate(snapshot), throwsA(anything));
    },
  );
  test(
    'close eligibility obeys ET market close, weekends and missed day',
    () async {
      await seed();
      now = tz.TZDateTime(etZone, 2026, 10, 5, 15, 59);
      expect(await store.closeBasis(config), isNull);
      now = tz.TZDateTime(etZone, 2026, 10, 5, 16);
      expect((await store.closeBasis(config))!.date, '20261005');
      now = tz.TZDateTime(etZone, 2026, 10, 6, 16);
      expect((await store.closeBasis(config))!.date, '20261005');
    },
  );
}
