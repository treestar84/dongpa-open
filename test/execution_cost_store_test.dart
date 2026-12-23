import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/dongpa/dongpa_settlement.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/data/orders/execution_cost_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Database db;
  late ExecutionCostStore store;
  late OrderAccountScope? scope;
  final account = OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'a' * 64,
    environment: 'live',
  );
  final other = OrderAccountScope(
    broker: BrokerId.kiwoom,
    accountId: 'b' * 64,
    environment: 'mock',
  );
  var instant = DateTime.utc(2026, 10, 2, 21);
  Future<void> seed({
    int qty = 10,
    double price = 30,
    String side = 'buy',
    String strategy = 'dongpa_soxl',
    bool order = true,
  }) async {
    if (order) {
      await SqliteTrackedOrderStore(
        database: () => Future.value(db),
        scope: () => Future.value(scope),
      ).append(
        TrackedOrder(
          id: 'o1',
          phase: OrderPhase.filled,
          method: 'LOC',
          side: side == 'buy' ? OrderSide.buy : OrderSide.sell,
          qty: 10,
          price: side == 'buy' ? 31 : 29,
          createdAt: instant,
          history: const [],
          orderNo: 'B1',
          symbol: 'SOXL',
          exchange: 'AMEX',
          strategyId: strategy,
          tradingDate: '20261002',
        ),
      );
    }
    await BrokerObservationStore(
      database: () => Future.value(db),
      scope: () => Future.value(scope),
    ).save(
      BrokerObservation(
        fromDate: '20261002',
        toDate: '20261002',
        observedAt: instant,
        balance: const AccountBalance(
          cashUsd: 1000,
          totalEvalUsd: 300,
          unrealizedPnlUsd: 0,
          positions: [],
        ),
        pending: const [],
        fills: [
          FilledOrder(
            orderNo: 'B1',
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: side,
            ordQty: '10',
            filledQty: '$qty',
            filledPrice: price,
            orderTime: '160000',
            tradingDate: '20261002',
          ),
        ],
      ),
    );
  }

  Future<void> save(
    ExecutionCostCandidate basis, {
    String gross = '300',
    String fee = '0.21',
    String sec = '0',
    String other = '0',
    String evidence = '명세 B1',
    bool confirmed = true,
  }) => store.save(
    basis: basis,
    grossUsd: gross,
    commissionUsd: fee,
    secUsd: sec,
    otherUsd: other,
    evidence: evidence,
    confirmed: confirmed,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cost-proof-');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    scope = account;
    instant = DateTime.utc(2026, 10, 2, 21);
    store = ExecutionCostStore(
      database: () => Future.value(db),
      scope: () => Future.value(scope),
      clock: () => instant,
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  test('no account fails and empty account has no fabricated costs', () async {
    scope = null;
    await expectLater(
      store.load(),
      throwsA(
        anyOf(
          isA<BusinessError>(),
          isA<SettlementReviewRequired>(),
          isA<DatabaseException>(),
          isA<FormatException>(),
        ),
      ),
    );
    scope = account;
    expect(await store.load(), isEmpty);
  });
  test(
    'exact costs are idempotent and never modify operating permissions',
    () async {
      await seed();
      final basis = (await store.load()).single;
      final untouched = [
        'order_journal',
        'order_approvals',
        'order_cash_reservations',
        'execution_review_holds',
        'dongpa_operating_active',
        'dongpa_operating_checkpoints',
      ];
      final before = {
        for (final t in untouched) t: jsonEncode(await db.query(t)),
      };
      expect(basis.costs, isNull);
      await save(basis);
      await save(basis);
      final current = (await store.load()).single;
      expect(current.netUsd, '300.21');
      expect(current.historyCount, 1);
      for (final t in untouched) {
        expect(jsonEncode(await db.query(t)), before[t], reason: t);
      }
      await save(current, fee: '0.25');
      expect((await store.load()).single.historyCount, 2);
      await expectLater(
        save(current, fee: '0.26'),
        throwsA(
          anyOf(
            isA<BusinessError>(),
            isA<SettlementReviewRequired>(),
            isA<DatabaseException>(),
            isA<FormatException>(),
          ),
        ),
      );
    },
  );
  test('sell costs reduce proceeds with fractional USD preserved', () async {
    await seed(side: 'sell');
    await save(
      (await store.load()).single,
      fee: '0.21001',
      sec: '0.0009',
      other: '0.01',
    );
    expect((await store.load()).single.netUsd, '299.77909');
  });
  test(
    'all required costs and statement total must match explicitly',
    () async {
      await seed();
      final basis = (await store.load()).single;
      for (final fee in [
        '',
        'NaN',
        '-1',
        '1e-4',
        '90000000001',
        '0.0000000000001',
        '301',
      ]) {
        await expectLater(
          save(basis, fee: fee),
          throwsA(
            anyOf(
              isA<BusinessError>(),
              isA<SettlementReviewRequired>(),
              isA<DatabaseException>(),
              isA<FormatException>(),
            ),
          ),
        );
      }
      await expectLater(
        save(basis, gross: '300.01'),
        throwsA(
          anyOf(
            isA<BusinessError>(),
            isA<SettlementReviewRequired>(),
            isA<DatabaseException>(),
            isA<FormatException>(),
          ),
        ),
      );
      await expectLater(
        save(basis, evidence: ''),
        throwsA(
          anyOf(
            isA<BusinessError>(),
            isA<SettlementReviewRequired>(),
            isA<DatabaseException>(),
            isA<FormatException>(),
          ),
        ),
      );
      await expectLater(
        save(basis, confirmed: false),
        throwsA(
          anyOf(
            isA<BusinessError>(),
            isA<SettlementReviewRequired>(),
            isA<DatabaseException>(),
            isA<FormatException>(),
          ),
        ),
      );
      expect(await db.query('execution_cost_evidence'), isEmpty);
      await save(basis, fee: '0');
      expect((await store.load()).single.netUsd, '300');
    },
  );
  test(
    'partial and external fills never gain automatic cost allocation',
    () async {
      await seed(qty: 6);
      final basis = (await store.load()).single;
      expect(basis.complete, isFalse);
      await expectLater(
        save(basis, gross: '180'),
        throwsA(
          anyOf(
            isA<BusinessError>(),
            isA<SettlementReviewRequired>(),
            isA<DatabaseException>(),
            isA<FormatException>(),
          ),
        ),
      );
    },
  );
  test('another strategy is not inferred from same SOXL symbol', () async {
    await seed(strategy: 'breakout_soxl');
    expect(await store.load(), isEmpty);
  });
  test('account changes cannot reuse a reviewed basis', () async {
    await seed();
    final basis = (await store.load()).single;
    scope = other;
    expect(await store.load(), isEmpty);
    await expectLater(
      save(basis),
      throwsA(
        anyOf(
          isA<BusinessError>(),
          isA<SettlementReviewRequired>(),
          isA<DatabaseException>(),
          isA<FormatException>(),
        ),
      ),
    );
    scope = account;
    expect((await store.load()).single.costs, isNull);
  });
  test('price corrections invalidate existing costs and stale input', () async {
    await seed();
    final basis = (await store.load()).single;
    await save(basis);
    instant = instant.add(const Duration(minutes: 1));
    await seed(price: 30.01, order: false);
    final current = (await store.load()).single;
    expect(current.costs, isNull);
    expect(current.historyCount, 1);
    await expectLater(
      save(basis),
      throwsA(
        anyOf(
          isA<BusinessError>(),
          isA<SettlementReviewRequired>(),
          isA<DatabaseException>(),
          isA<FormatException>(),
        ),
      ),
    );
    await save(current, gross: '300.1');
    expect((await store.load()).single.netUsd, '300.31');
  });
  test('concurrent conflicting editors save only one revision', () async {
    await seed();
    final basis = (await store.load()).single;
    final outcomes = await Future.wait([
      save(basis, fee: '0.21').then((_) => true).catchError((_) => false),
      save(basis, fee: '0.22').then((_) => true).catchError((_) => false),
    ]);
    expect(outcomes.where((v) => v).length, 1);
    expect((await store.load()).single.historyCount, 1);
  });
  test(
    'failed active pointer commit rolls back the immutable evidence',
    () async {
      await seed();
      await db.execute(
        "CREATE TRIGGER fail_cost BEFORE INSERT ON execution_cost_active BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      await expectLater(
        save((await store.load()).single),
        throwsA(
          anyOf(
            isA<BusinessError>(),
            isA<SettlementReviewRequired>(),
            isA<DatabaseException>(),
            isA<FormatException>(),
          ),
        ),
      );
      expect(await db.query('execution_cost_evidence'), isEmpty);
    },
  );
  test(
    'backup retains cost history but revokes selected costs, repeat is idempotent',
    () async {
      await seed();
      await save((await store.load()).single);
      final backup = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(backup);
      await save((await store.load()).single, fee: '0.25');
      await OrderJournalBackup.restore(db, backup);
      await OrderJournalBackup.restore(db, backup);
      final current = (await store.load()).single;
      expect(current.costs, isNull);
      expect(current.historyCount, 2);
      await save(current, fee: '0.25');
      expect((await store.load()).single.costs!.commissionUsd, '0.25');
      final copy = await AppDatabase.open(
        path: '${dir.path}/copy',
        factory: databaseFactoryFfi,
      );
      try {
        await OrderJournalBackup.restore(copy, backup);
        expect(await copy.query('execution_cost_evidence'), hasLength(1));
        expect(await copy.query('execution_cost_active'), isEmpty);
      } finally {
        await copy.close();
      }
    },
  );
  test(
    'backup rejects cost tampering even with recomputed content digest',
    () async {
      await seed();
      await save((await store.load()).single);
      final backup = await OrderJournalBackup.export(db);
      for (final field in ['grossUsd', 'filledQty', 'source']) {
        final bad = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
        final row = (bad['executionCosts'] as List).single as Map;
        final p = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
        (p['costs'] as Map)[field] = field == 'filledQty'
            ? 9
            : field == 'source'
            ? 'paperAssumption'
            : '301';
        row['id'] = operatingDigest(p);
        row['payload'] = jsonEncode(p);
        expect(
          () => OrderJournalBackup.validate(bad),
          throwsA(
            anyOf(
              isA<BusinessError>(),
              isA<SettlementReviewRequired>(),
              isA<DatabaseException>(),
              isA<FormatException>(),
            ),
          ),
        );
      }
    },
  );
  test('legacy backup cannot inject unvalidated cost records', () async {
    await seed();
    final snapshot = Map<String, dynamic>.from(
      await OrderJournalBackup.export(db),
    );
    snapshot.remove('accountPolicies');
    snapshot['version'] = 5;
    snapshot['executionCosts'] = [
      {'payload': 'malformed'},
    ];
    await OrderJournalBackup.restore(db, snapshot);
    expect(await db.query('execution_cost_evidence'), isEmpty);
  });
  test('schema 6 migrates without changing existing records', () async {
    await seed();
    await db.execute('DROP TABLE order_execution_policy_active');
    await db.execute('DROP TABLE order_execution_policies');
    await db.execute('DROP TABLE broker_cost_batches');
    await db.execute('DROP TABLE execution_cost_active');
    await db.execute('DROP TABLE execution_cost_evidence');
    await db.execute('DROP TABLE operation_audit_events');
    await db.execute('DROP TABLE broker_verification_samples');
    await db.execute('DROP TABLE account_policy_documents');
    await db.setVersion(6);
    final path = db.path;
    await db.close();
    db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
    expect(await db.getVersion(), 13);
    expect(await db.query('order_journal'), hasLength(1));
    expect(await store.load(), hasLength(1));
  });
}
