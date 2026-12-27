import 'package:trade_bot/domain/orders/broker_reservation.dart';
import 'package:trade_bot/domain/orders/broker_order_outcome.dart';
import 'package:trade_bot/data/policy/account_policy_documents.dart';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_cost_reader.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_reconciliation_service.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_execution_policy.dart';
import 'package:trade_bot/domain/orders/broker_cost_statement.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_automation_provider.dart';
import 'package:trade_bot/providers/dongpa_close_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/protection_provider.dart';
import 'support/fake_path_provider.dart';

class _Ack extends ReconcileAckStore {
  @override
  Future<Set<String>> load() async => {};
}

class _Broker extends Fake
    implements BrokerAccountRepository, BrokerReservationReader {
  @override
  Future<List<BrokerReservation>> getReservations({
    required String fromDate,
    required String toDate,
  }) async => [];
  @override
  Future<List<BrokerOrderOutcome>> getReservationOutcomes(String date) async =>
      [];
  int sends = 0, qty = 0;
  double price = 0;
  bool filled = false;
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  @override
  String get accountNo => 'fixture';
  double get gross => qty * price;
  @override
  Future<AccountBalance> getBalance() async => AccountBalance(
    cashUsd: filled ? 2000 - gross - 1 : 2000,
    totalEvalUsd: filled ? gross : 0,
    unrealizedPnlUsd: 0,
    positions: [
      if (filled)
        Position(
          symbol: 'SOXL',
          exchange: 'AMEX',
          qty: '$qty',
          avgPrice: price,
          evalUsd: gross,
          pnlUsd: 0,
        ),
    ],
  );
  @override
  Future<List<PendingOrder>> getPendingOrders() async => [
    if (sends > 0 && !filled)
      PendingOrder(
        orderNo: 'R1',
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        qty: '$qty',
        remainingQty: '$qty',
        price: price,
        orderTime: '154000',
        tradingDate: '20261005',
      ),
  ];
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => [
    if (filled &&
        fromDate.compareTo('20261005') <= 0 &&
        toDate.compareTo('20261005') >= 0)
      FilledOrder(
        orderNo: 'R1',
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        ordQty: '$qty',
        filledQty: '$qty',
        filledPrice: price,
        orderTime: '160000',
        tradingDate: '20261005',
      ),
  ];
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async => const OrderableAmount(
    currency: 'USD',
    orderableAmountUsd: 2000,
    maxOrderableQty: 1000,
    exchangeRate: 1300,
  );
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
    this.qty = int.parse(qty);
    this.price = double.parse(price);
    return const OrderSubmitResult(orderNo: 'R1', orderTime: '154000');
  }
}

class _Costs implements BrokerCostReader {
  _Costs(this.broker);
  final _Broker broker;
  @override
  Future<List<BrokerOrderOutcome>> fetchOutcomes(String date) async => [];
  @override
  Future<List<BrokerCostRow>> fetch(String date) async => [
    if (broker.filled)
      BrokerCostRow(
        api: 'CTOS4001R',
        date: date,
        symbol: 'SOXL',
        side: 'buy',
        qty: broker.qty,
        grossUsd: '${broker.gross}',
        netUsd: '${broker.gross + 1}',
        components: {'dmst_frcr_fee1': '1', 'frcr_fee1': '0'},
        reference: 'fixture',
        currency: 'USD',
      ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  test(
    'production providers route approved automatic order through real journal then close from fake broker facts',
    () async {
      final dir = await Directory.systemTemp.createTemp('automation-flow');
      PathProviderPlatform.instance = FakePathProviderPlatform(dir);

      final db = await AppDatabase.open(
        path: '${dir.path}/db',
        factory: databaseFactoryFfi,
      );
      var now = tz.TZDateTime(etZone, 2026, 10, 2, 16, 5);
      final scope = OrderAccountScope(
        broker: BrokerId.kis,
        accountId: 'a' * 64,
        environment: 'live',
      );
      await StrategySettingsStore(
        documents: AccountPolicyDocuments(
          scope: () async => scope,
          database: () async => db,
        ),
      ).saveAllocations(const [
        StrategyAllocation(
          strategyId: 'dongpa_soxl',
          enabled: true,
          maxNotional: 1000,
          maxSingleOrderNotional: 500,
          notes: [],
        ),
      ]);
      await StrategySettingsStore(
        documents: AccountPolicyDocuments(
          scope: () async => scope,
          database: () async => db,
        ),
      ).saveRunStates(const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ]);
      final config = DongpaConfig.defaultConfig.copyWith(seedSplit: 5);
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
        enforceLiveCapitalSafety: true,
        scope: () async => scope,
        database: () async => db,
        legacyPath: () async => '${dir.path}/legacy',
      );
      final halt = HaltSwitch(pathResolver: () async => '${dir.path}/HALT');
      final broker = _Broker();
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
      now = tz.TZDateTime(etZone, 2026, 10, 5, 15, 40);
      final dates = [
        for (
          var d = DateTime(2026, 1, 1);
          !d.isAfter(DateTime(2026, 10, 2));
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
        fetchedAt: '2026-10-02T20:10:00Z',
      );
      final container = ProviderContainer(
        overrides: [
          orderAccountScopeProvider.overrideWith((ref) async => scope),
          orderClockProvider.overrideWithValue(() => now),
          orderDatabaseOpenerProvider.overrideWithValue(() async => db),
          dongpaOperatingStoreProvider.overrideWithValue(operating),
          trackedOrderStoreProvider.overrideWithValue(tracked),
          brokerObservationStoreProvider.overrideWithValue(observations),
          haltSwitchProvider.overrideWithValue(halt),
          orderReconciliationServiceProvider.overrideWithValue(
            OrderReconciliationService(
              trackedStore: tracked,
              ackStore: _Ack(),
              halt: halt,
              observations: observations,
              reviewedDongpaReady: operating.readyForReviewedBuy,
              clock: () => now,
            ),
          ),
          activeBrokerRepositoryProvider.overrideWith((ref) async => broker),
          brokerCostReaderProvider.overrideWith((ref) async => _Costs(broker)),
          dongpaConfigProvider.overrideWith((ref) async => config),
          dongpaEffectiveConfigProvider.overrideWith((ref) async => config),
          dongpaPriceDataProvider.overrideWith(
            (ref) async => DongpaPriceData.fromJson(data.toJson()),
          ),
          strategyRunStatesProvider.overrideWith(
            (ref) async => [
              const StrategyRunState(
                strategyId: 'dongpa_soxl',
                mode: 'operating',
                notes: [],
              ),
            ],
          ),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
        ],
      );
      final subscription = container.listen(
        dongpaAutomationProvider,
        (previous, next) {},
      );
      try {
        await container.read(orderAccountScopeProvider.future);
        await container.read(dongpaEffectiveConfigProvider.future);
        await container.read(strategyRunStatesProvider.future);
        await container.read(strategyAllocationsProvider.future);
        final controller = container.read(dongpaAutomationProvider.notifier);
        await controller.approveAndStart(
          OrderExecutionPolicy(
            scope: scope.key,
            configHash: operatingDigest(config.toJson()),
            firstDate: '20261005',
            lastDate: '20261009',
            dailyBuyCents: 50000,
            maxQty: 20,
            dailyOrders: 5,
            approvedAt: now,
          ),
        );
        expect(broker.sends, 1, reason: controller.state.message);
        await controller.tick();
        expect(broker.sends, 1, reason: controller.state.message);
        broker.filled = true;
        now = tz.TZDateTime(etZone, 2026, 10, 5, 16, 5);
        await controller.tick();
        expect(
          (await operating.latest())!.state.asOf,
          '20261005',
          reason: controller.state.message,
        );
        expect((await operating.latest())!.state.cash, 1000 - broker.gross - 1);
        expect((await operating.latest())!.state.holdingQty, broker.qty);
        expect(broker.sends, 1);
        await halt.trip('fixture stop');
        await controller.tick();
        expect(controller.state.running, isFalse);
        expect(broker.sends, 1);
      } finally {
        subscription.close();
        await container.pump();
        container.dispose();
        await Future<void>.delayed(Duration.zero);
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
