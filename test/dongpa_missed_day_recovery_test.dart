import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_cost_reader.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/order_reconciliation_service.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/broker_cost_statement.dart';
import 'package:trade_bot/domain/orders/broker_order_outcome.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_close_provider.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _Ack extends ReconcileAckStore {
  @override
  Future<Set<String>> load() async => {};
}

class _Broker extends Fake implements BrokerAccountRepository {
  double cash = 1000;
  bool external = false;
  @override
  bool get isMock => false;
  @override
  Future<AccountBalance> getBalance() async => AccountBalance(
    cashUsd: cash,
    totalEvalUsd: 280,
    unrealizedPnlUsd: 0,
    positions: const [
      Position(
        symbol: 'SOXL',
        exchange: 'AMEX',
        qty: '7',
        avgPrice: 40,
        evalUsd: 280,
        pnlUsd: 0,
      ),
    ],
  );
  @override
  Future<List<PendingOrder>> getPendingOrders() async => [];
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => [
    if (external &&
        fromDate.compareTo('20261005') <= 0 &&
        toDate.compareTo('20261005') >= 0)
      const FilledOrder(
        orderNo: 'external',
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        ordQty: '1',
        filledQty: '1',
        filledPrice: 40,
        orderTime: '160000',
        tradingDate: '20261005',
      ),
  ];
  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) => throw StateError('Recovery must not submit');
  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) => throw StateError('Recovery must not cancel');
}

class _Costs implements BrokerCostReader {
  String? failDate;
  void Function(String)? onFetch;
  @override
  Future<List<BrokerCostRow>> fetch(String date) async {
    onFetch?.call(date);
    if (date == failDate) throw const NetworkError('fixture offline');
    return [];
  }

  @override
  Future<List<BrokerOrderOutcome>> fetchOutcomes(String date) async => [];
}

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late ProviderContainer container;
  late DongpaOperatingStore store;
  late _Broker broker;
  late _Costs costs;
  late String original;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('missed-day');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    final scope = OrderAccountScope(
      broker: BrokerId.kis,
      accountId: 'a' * 64,
      environment: 'live',
    );
    var now = tz.TZDateTime(etZone, 2026, 10, 2, 16, 5);
    final config = DongpaConfig.defaultConfig.copyWith(seedSplit: 5);
    broker = _Broker();
    costs = _Costs();
    store = DongpaOperatingStore(
      scope: () async => scope,
      database: () async => db,
      clock: () => now,
    );
    final observations = BrokerObservationStore(
      scope: () async => scope,
      database: () async => db,
    );
    final tracked = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => scope,
      database: () async => db,
      legacyPath: () async => '${dir.path}/missing',
    );
    final halt = HaltSwitch(pathResolver: () async => '${dir.path}/HALT');
    await observations.save(
      BrokerObservation(
        fromDate: '20261002',
        toDate: '20261002',
        observedAt: now,
        balance: await broker.getBalance(),
        fills: [],
        pending: [],
      ),
    );
    await store.confirm(
      basis: await store.reviewBasis(),
      state: DongpaOperatingState(
        asOf: '20261002',
        capital: 1000,
        cash: 700,
        completedDays: 2,
        season: 1,
        outsideQty: 0,
        note: 'verified',
        lots: [
          DongpaOperatingLot(
            id: 'lot',
            buyDate: '20261001',
            qty: 7,
            costBasis: 280,
            targetPrice: 42,
            stopDate: '20261005',
            evidence: 'fixture',
          ),
        ],
      ),
      config: config,
      costsAndAllocationConfirmed: true,
      terminalOrdersConfirmed: true,
    );
    original = (await store.latest())!.id;
    now = tz.TZDateTime(etZone, 2026, 10, 7, 16, 5);
    final dates = [
      for (
        var d = DateTime(2026, 1, 1);
        !d.isAfter(DateTime(2026, 10, 7));
        d = shiftCivilDate(d, 1)
      )
        if (d.weekday <= 5) dateDash(d),
    ];
    final data = DongpaPriceData(
      symbolPrices: const {},
      prices: [for (final d in dates) (d, 40)],
      rsiPrices: [
        for (var i = 0; i < dates.length; i++) (dates[i], 100 + i.toDouble()),
      ],
      sourceVersion: dongpaMarketDataSourceVersion,
      fetchedAt: now.toUtc().toIso8601String(),
    );
    container = ProviderContainer(
      overrides: [
        orderAccountScopeProvider.overrideWith((ref) async => scope),
        orderClockProvider.overrideWithValue(() => now),
        orderDatabaseOpenerProvider.overrideWithValue(() async => db),
        dongpaOperatingStoreProvider.overrideWithValue(store),
        trackedOrderStoreProvider.overrideWithValue(tracked),
        brokerObservationStoreProvider.overrideWithValue(observations),
        haltSwitchProvider.overrideWithValue(halt),
        orderReconciliationServiceProvider.overrideWithValue(
          OrderReconciliationService(
            trackedStore: tracked,
            ackStore: _Ack(),
            halt: halt,
            observations: observations,
            clock: () => now,
          ),
        ),
        activeBrokerRepositoryProvider.overrideWith((ref) async => broker),
        brokerCostReaderProvider.overrideWith((ref) async => costs),
        dongpaEffectiveConfigProvider.overrideWith((ref) async => config),
        dongpaPriceDataProvider.overrideWith((ref) async => data),
      ],
    );
    await container.read(orderAccountScopeProvider.future);
    await container.read(dongpaEffectiveConfigProvider.future);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<int> recover({bool review = true, bool active = true}) =>
      container.read(dongpaMissedDayRecoveryProvider)(
        checkpointId: original,
        throughDate: '20261007',
        periodReviewed: review,
        active: () => active,
      );
  test(
    'three planless days preserve lots, cash and profit; overdue MOC survives backup replay',
    () async {
      expect(await recover(), 3);
      final point = (await store.latest())!;
      expect(point.state.asOf, '20261007');
      expect(point.state.cash, 700);
      expect(point.state.holdingQty, 7);
      expect(point.state.completedDays, 5);
      expect(point.state.lots.single.stopDate, '20261005');
      expect(await db.query('order_journal'), isEmpty);
      expect(await db.query('dongpa_line_dispositions'), hasLength(6));
      final plan = await container.read(dongpaOperatingPlanProvider.future);
      expect(plan!.tradingDate, '20261008');
      expect(plan.lines.singleWhere((l) => l.side == 'sell').method, 'MOC');
      final backup = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(backup);
      expect(backup['version'], 13);
      expect(
        () => OrderJournalBackup.validate({...backup, 'version': 9}),
        throwsA(isA<StorageError>()),
      );
    },
  );
  test(
    'no confirmation or revoked session cannot create dispositions or advance',
    () async {
      await expectLater(recover(review: false), throwsA(isA<BusinessError>()));
      await expectLater(recover(active: false), throwsA(isA<BusinessError>()));
      expect((await store.latest())!.id, original);
      expect(await db.query('dongpa_line_dispositions'), isEmpty);
    },
  );
  test(
    'network failure preserves committed days and retry resumes without duplicate facts',
    () async {
      costs.failDate = '20261006';
      await expectLater(recover(), throwsA(isA<NetworkError>()));
      final point = (await store.latest())!;
      expect(point.state.asOf, '20261005');
      costs.failDate = null;
      final count = await container.read(dongpaMissedDayRecoveryProvider)(
        checkpointId: point.id,
        throughDate: '20261007',
        periodReviewed: true,
        active: () => true,
      );
      expect(count, 2);
      expect((await store.latest())!.state.asOf, '20261007');
      expect(await db.query('dongpa_line_dispositions'), hasLength(6));
      OrderJournalBackup.validate(await OrderJournalBackup.export(db));
    },
  );
  test(
    'background/stop epoch during inquiry prevents commit and cannot auto resume',
    () async {
      costs.onFetch = (date) {
        if (date == '20261006') {
          container.read(dongpaRecoveryStopEpochProvider.notifier).state++;
        }
      };
      await expectLater(recover(), throwsA(isA<BusinessError>()));
      final point = (await store.latest())!;
      expect(point.state.asOf, '20261005');
      costs.onFetch = null;
      final count = await container.read(dongpaMissedDayRecoveryProvider)(
        checkpointId: point.id,
        throughDate: '20261007',
        periodReviewed: true,
        active: () => true,
      );
      expect(count, 2);
      expect((await store.latest())!.state.asOf, '20261007');
    },
  );
  test(
    'RP/cash changes and external fills cannot be silently recovered',
    () async {
      broker.cash = 999;
      await expectLater(recover(), throwsA(isA<BusinessError>()));
      expect((await store.latest())!.id, original);
      broker.cash = 1000;
      broker.external = true;
      await expectLater(recover(), throwsA(isA<BusinessError>()));
      expect((await store.latest())!.id, original);
      expect(await db.query('dongpa_line_dispositions'), isEmpty);
    },
  );
}
