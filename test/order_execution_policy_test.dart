import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/backup/backup_service.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/orders/lifecycle_tracked_broker_repository.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_execution_policy.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

class _Broker extends Fake implements BrokerAccountRepository {
  @override
  BrokerId get brokerId => BrokerId.kis;
  int sends = 0;
  Future<void> Function()? duringFunding;
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    await duringFunding?.call();
    return const OrderableAmount(
      currency: 'USD',
      orderableAmountUsd: 2000,
      maxOrderableQty: 100,
      exchangeRate: 1300,
    );
  }

  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    sends++;
    return OrderSubmitResult(orderNo: 'R$sends', orderTime: '154000');
  }
}

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Database db;
  late Directory dir;
  late DongpaOperatingStore operating;
  late SqliteTrackedOrderStore tracked;
  late OrderExecutionPolicyStore policies;
  late DongpaConfig config;
  late DateTime now;
  late String checkpoint;
  late DongpaOperatingLine line;
  final scope = OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'a' * 64,
    environment: 'live',
  );
  final session = 'b' * 64;
  late String id;
  late _Broker broker;
  late LifecycleTrackedBrokerRepository gateway;
  bool active = true;
  OrderExecutionPolicy policy({
    int cents = 100000,
    int maxQty = 100,
    int dailyOrders = 10,
  }) => OrderExecutionPolicy(
    scope: scope.key,
    configHash: operatingDigest(config.toJson()),
    firstDate: '20261005',
    lastDate: '20261009',
    dailyBuyCents: cents,
    maxQty: maxQty,
    dailyOrders: dailyOrders,
    approvedAt: now,
  );
  PolicyOrderApproval approval() => PolicyOrderApproval(
    policyId: id,
    sessionId: session,
    active: () => active,
    checkPolicy: () => policies.checkActive(scope.key, id, session),
    symbol: 'SOXL',
    exchange: 'AMEX',
    side: line.side,
    qty: '${line.qty}',
    price: '${line.price}',
    method: line.method,
    approvedAt: now,
    operatingCheckpointId: checkpoint,
    operatingLineId: line.id,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('policy-test');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    now = tz.TZDateTime(etZone, 2026, 10, 2, 16, 5);
    config = DongpaConfig.defaultConfig.copyWith(seedSplit: 5);
    operating = DongpaOperatingStore(
      scope: () async => scope,
      database: () async => db,
      clock: () => now,
    );
    tracked = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => scope,
      database: () async => db,
      legacyPath: () async => '${dir.path}/legacy',
    );
    final observations = BrokerObservationStore(
      scope: () async => scope,
      database: () async => db,
    );
    Future<void> observe() async => observations.save(
      BrokerObservation(
        fromDate: '20261002',
        toDate: '20261005',
        observedAt: now,
        balance: const AccountBalance(
          cashUsd: 2000,
          totalEvalUsd: 0,
          unrealizedPnlUsd: 0,
          positions: [],
        ),
        fills: [],
        pending: [],
      ),
    );
    await observe();
    await operating.confirm(
      basis: await operating.reviewBasis(),
      state: DongpaOperatingState(
        asOf: '20261002',
        capital: 1000,
        cash: 1000,
        completedDays: 0,
        season: 1,
        outsideQty: 0,
        lots: [],
        note: 'fixture',
      ),
      config: config,
      costsAndAllocationConfirmed: true,
      terminalOrdersConfirmed: true,
    );
    checkpoint = (await operating.latest())!.id;
    now = tz.TZDateTime(etZone, 2026, 10, 5, 15, 40);
    await observe();
    line = (await operating.savePlan(
      config: config,
      tradingDate: '20261005',
      previousClose: 40,
      mode: DongpaMode.safe,
      marketDataDigest: 'fixture',
    )).single;
    policies = OrderExecutionPolicyStore(() async => db);
    id = await policies.approve(policy(), session);
    active = true;
    broker = _Broker();
    gateway = LifecycleTrackedBrokerRepository(
      inner: broker,
      store: tracked,
      strategyId: 'dongpa_soxl',
      clock: () => now,
      requireManualApproval: true,
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'JSON-only restore revokes active policy but preserves approval history',
    () async {
      await policies.checkActive(scope.key, id, session);
      final history = await db.query('order_execution_policies');
      await BackupService(
        directory: dir,
        orderDatabase: () async => db,
      ).restoreBundle(
        jsonEncode({
          'format': 'dongpa-backup',
          'version': 1,
          'files': <String, String>{},
        }),
      );
      await expectLater(
        policies.checkActive(scope.key, id, session),
        throwsA(anything),
      );
      expect(await db.query('order_execution_policy_active'), isEmpty);
      expect(await db.query('order_execution_policies'), history);
      await expectLater(
        gateway.submitApprovedOrder(approval()),
        throwsA(anything),
      );
      expect(broker.sends, 0);
    },
  );
  test(
    'policy uses normal reservation/lifecycle and records distinct authority; no duplicate',
    () async {
      await gateway.submitApprovedOrder(approval());
      expect(broker.sends, 1);
      final evidence = jsonDecode(
        (await db.query('order_approvals')).single['payload'] as String,
      );
      expect(evidence['source'], 'standingPolicy');
      expect(evidence['policyId'], id);
      expect(await db.query('order_cash_reservations'), hasLength(1));
      await expectLater(
        gateway.submitApprovedOrder(approval()),
        throwsA(anything),
      );
      expect(broker.sends, 1);
      final backup = Map<String, dynamic>.from(
        await OrderJournalBackup.export(db),
      );
      OrderJournalBackup.validate(backup);
      await OrderJournalBackup.restore(db, backup);
      expect(await db.query('order_execution_policy_active'), isEmpty);
      await expectLater(
        policies.checkActive(scope.key, id, session),
        throwsA(anything),
      );
      final bad = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(backup)) as Map,
      )..['version'] = 7;
      expect(() => OrderJournalBackup.validate(bad), throwsA(anything));
    },
  );
  test(
    'money, quantity and day limits block before remote request and rollback all writes',
    () async {
      for (final p in [policy(cents: 1), policy(maxQty: 1)]) {
        id = await policies.approve(p, session);
        await expectLater(
          gateway.submitApprovedOrder(approval()),
          throwsA(anything),
        );
        expect(broker.sends, 0);
        expect(await tracked.load(), isEmpty);
        expect(await db.query('order_approvals'), isEmpty);
      }
      id = await policies.approve(policy(dailyOrders: 1), session);
      await tracked.append(
        TrackedOrder(
          id: 'other',
          phase: OrderPhase.rejected,
          method: 'LOC',
          side: OrderSide.buy,
          qty: 1,
          price: 40,
          createdAt: now,
          symbol: 'OTHER',
          exchange: 'AMEX',
          strategyId: 'other',
          tradingDate: '20261005',
        ),
      );
      expect(await readDailyOrderUsage(db, scope.key, '20261005'), (
        count: 1,
        buyCents: 4000,
      ));
      expect(await readDailyOrderUsage(db, scope.key, '20261006'), (
        count: 0,
        buyCents: 0,
      ));
      expect(await readDailyOrderUsage(db, 'other', '20261005'), (
        count: 0,
        buyCents: 0,
      ));
      await expectLater(
        gateway.submitApprovedOrder(approval()),
        throwsA(anything),
      );
      expect(broker.sends, 0);
    },
  );
  test('stop or durable revocation during funding cannot submit', () async {
    broker.duringFunding = () async {
      active = false;
    };
    await expectLater(
      gateway.submitApprovedOrder(approval()),
      throwsA(anything),
    );
    expect(broker.sends, 0);
    active = true;
    broker.duringFunding = () async {
      await policies.revoke(scope.key, sessionId: session);
    };
    await expectLater(
      gateway.submitApprovedOrder(approval()),
      throwsA(anything),
    );
    expect(broker.sends, 0);
  });
  test('revoking an old session cannot revoke a new approval', () async {
    await policies.approve(policy(), 'c' * 64);
    await policies.revoke(scope.key, sessionId: session);
    await policies.checkActive(scope.key, id, 'c' * 64);
  });
  test('policy period and strategy cannot be widened', () {
    expect(
      () => OrderExecutionPolicy(
        scope: scope.key,
        configHash: 'a' * 64,
        firstDate: '20261005',
        lastDate: '20261205',
        dailyBuyCents: 1,
        maxQty: 1,
        dailyOrders: 1,
        approvedAt: now,
      ),
      throwsA(anything),
    );
    expect(
      () => policy().validateOrder(
        TrackedOrder(
          id: 'v2',
          phase: OrderPhase.submitted,
          method: 'LOC',
          side: OrderSide.buy,
          qty: 1,
          price: 40,
          createdAt: now,
          symbol: 'SOXL',
          exchange: 'AMEX',
          strategyId: 'dongpa_v2_soxl',
          tradingDate: '20261005',
        ),
        now,
      ),
      throwsA(anything),
    );
  });
}
