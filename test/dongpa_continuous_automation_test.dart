import 'package:trade_bot/domain/orders/broker_reservation.dart';
import 'package:trade_bot/domain/orders/broker_order_outcome.dart';
import 'package:trade_bot/data/policy/account_policy_documents.dart';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'support/fake_path_provider.dart';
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
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/protection_provider.dart';

class _Ack extends ReconcileAckStore {
  @override
  Future<Set<String>> load() async => {};
}

class _Order {
  _Order(this.id, this.date, this.side, this.qty, this.price);
  final String id, date, side;
  final int qty;
  final double price;
  bool filled = false;
  double get gross => double.parse((qty * price).toStringAsFixed(2));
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
  String date = '20261005';
  final orders = <_Order>[];
  int holding = 0;
  double cash = 2000, basis = 0;
  int get sends => orders.length;
  void fillToday() {
    for (final o in orders.where((o) => o.date == date && !o.filled)) {
      if (o.side == 'buy') {
        holding += o.qty;
        basis += o.gross;
        cash -= o.gross + 1;
      } else {
        basis -= basis / holding * o.qty;
        holding -= o.qty;
        cash += o.gross - 1;
      }
      cash = double.parse(cash.toStringAsFixed(2));
      o.filled = true;
    }
  }

  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  @override
  String get accountNo => 'fixture';
  @override
  Future<AccountBalance> getBalance() async => AccountBalance(
    cashUsd: cash,
    totalEvalUsd: basis,
    unrealizedPnlUsd: 0,
    positions: [
      if (holding > 0)
        Position(
          symbol: 'SOXL',
          exchange: 'AMEX',
          qty: '$holding',
          avgPrice: basis / holding,
          evalUsd: basis,
          pnlUsd: 0,
        ),
    ],
  );
  @override
  Future<List<PendingOrder>> getPendingOrders() async => [
    for (final o in orders.where((o) => !o.filled))
      PendingOrder(
        orderNo: o.id,
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: o.side,
        qty: '${o.qty}',
        remainingQty: '${o.qty}',
        price: o.price,
        orderTime: '154000',
        tradingDate: o.date,
      ),
  ];
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => [
    for (final o in orders.where(
      (o) =>
          o.filled &&
          o.date.compareTo(fromDate) >= 0 &&
          o.date.compareTo(toDate) <= 0,
    ))
      FilledOrder(
        orderNo: o.id,
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: o.side,
        ordQty: '${o.qty}',
        filledQty: '${o.qty}',
        filledPrice: o.price,
        orderTime: '160000',
        tradingDate: o.date,
      ),
  ];
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async => OrderableAmount(
    currency: 'USD',
    orderableAmountUsd: cash,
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
    final id = 'R${orders.length + 1}';
    orders.add(_Order(id, date, side, int.parse(qty), double.parse(price)));
    return OrderSubmitResult(orderNo: id, orderTime: '154000');
  }
}

class _Costs implements BrokerCostReader {
  _Costs(this.broker);
  final _Broker broker;
  @override
  Future<List<BrokerOrderOutcome>> fetchOutcomes(String date) async => [];
  @override
  Future<List<BrokerCostRow>> fetch(String date) async => [
    for (final o in broker.orders.where((o) => o.filled && o.date == date))
      BrokerCostRow(
        api: 'CTOS4001R',
        date: date,
        symbol: 'SOXL',
        side: o.side,
        qty: o.qty,
        grossUsd: '${o.gross}',
        netUsd: (o.gross + (o.side == 'buy' ? 1 : -1)).toStringAsFixed(2),
        components: {'dmst_frcr_fee1': '1', 'frcr_fee1': '0'},
        reference: o.id,
        currency: 'USD',
      ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  for (final skipFirstBuy in [false, true]) {
    test(
      'User first skip=$skipFirstBuy, 15 trading days: production automation, KIS sell priority, repeated ticks, fees and checkpoint chain',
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
        DongpaPriceData marketData() {
          final dates = [
            for (
              var d = DateTime(2026, 1, 1);
              d.isBefore(DateTime(now.year, now.month, now.day));
              d = shiftCivilDate(d, 1)
            )
              if (d.weekday <= 5) dateDash(d),
          ];
          return DongpaPriceData(
            symbolPrices: const {},
            prices: [for (final d in dates) (d, 40)],
            rsiPrices: [
              for (var i = 0; i < dates.length; i++)
                (dates[i], 100 + i.toDouble()),
            ],
            sourceVersion: dongpaMarketDataSourceVersion,
            fetchedAt: now.toUtc().toIso8601String(),
          );
        }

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
            brokerCostReaderProvider.overrideWith(
              (ref) async => _Costs(broker),
            ),
            dongpaEffectiveConfigProvider.overrideWith((ref) async => config),
            dongpaConfigProvider.overrideWith((ref) async => config),
            dongpaPriceDataProvider.overrideWith((ref) async => marketData()),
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
          if (skipFirstBuy) {
            broker.cash += 0.35;
            await observations.save(
              BrokerObservation(
                fromDate: '20261002',
                toDate: '20261005',
                observedAt: now,
                balance: await broker.getBalance(),
                fills: [],
                pending: [],
              ),
            );
            await operating.recordUsdMovements(
              expectedCheckpointId: (await operating.latest())!.id,
              expectedObservationDigest: (await operating.reviewBasis()).digest,
              completePeriodChecked: true,
              statementReference: 'fixture RP round trip',
              movements: [
                UsdCashMovement(
                  id: 'RP-B',
                  postedAt: tz.TZDateTime(etZone, 2026, 10, 5, 9),
                  kind: UsdMovementKind.rpPurchase,
                  owner: UsdMovementOwner.dongpa,
                  principalUsd: '250',
                  cycleId: 'cycle',
                ),
                UsdCashMovement(
                  id: 'RP-S',
                  postedAt: tz.TZDateTime(etZone, 2026, 10, 5, 15),
                  kind: UsdMovementKind.rpRedemption,
                  owner: UsdMovementOwner.dongpa,
                  principalUsd: '250',
                  cycleId: 'cycle',
                  interestUsd: '0.5',
                  taxUsd: '0.15',
                ),
              ],
            );
            await container.read(dongpaOperatingPlanProvider.future);
            final plan = (await operating.pendingArchivedPlan())!;
            await operating.confirmBuyNotSubmitted(
              expectedCheckpointId: plan.checkpointId,
              expectedPlanId: plan.id,
              brokerHistoryChecked: true,
            );
          }
          await controller.approveAndStart(
            OrderExecutionPolicy(
              scope: scope.key,
              configHash: operatingDigest(config.toJson()),
              firstDate: '20261005',
              lastDate: '20261030',
              dailyBuyCents: 50000,
              maxQty: 20,
              dailyOrders: 5,
              approvedAt: now,
            ),
          );
          for (
            var i = 0, day = DateTime(2026, 10, 5);
            i < 15;
            day = day.add(const Duration(days: 1))
          ) {
            if (day.weekday > 5) continue;
            broker.date = dateCompact(day);
            now = tz.TZDateTime(etZone, day.year, day.month, day.day, 15, 40);
            await controller.tick();
            expect(
              controller.state.running,
              isTrue,
              reason: '${broker.date}: ${controller.state.message}',
            );
            expect(
              broker.sends,
              i + (skipFirstBuy ? 0 : 1),
              reason: '${broker.date}: ${controller.state.message}',
            );
            // Reentrant/concurrent triggers must not create another intent.
            await Future.wait(List.generate(5, (_) => controller.tick()));
            expect(broker.sends, i + (skipFirstBuy ? 0 : 1));
            if (i > 0 || !skipFirstBuy) {
              expect(
                broker.orders.last.side,
                (i - (skipFirstBuy ? 1 : 0)).isEven ? 'buy' : 'sell',
              );
            }
            broker.fillToday();
            now = tz.TZDateTime(etZone, day.year, day.month, day.day, 16, 5);
            await controller.tick();
            final closed = (await operating.latest())!;
            expect(
              closed.state.asOf,
              broker.date,
              reason: '${broker.date}: ${controller.state.message}',
            );
            expect(closed.state.completedDays, i + 1);
            expect(
              closed.state.cash,
              closeTo(broker.cash - (skipFirstBuy ? 1000.35 : 1000), 0.000001),
            );
            expect(closed.state.holdingQty, broker.holding);
            await controller.tick();
            expect((await operating.latest())!.id, closed.id);
            i++;
          }
          expect(await db.query('dongpa_operating_checkpoints'), hasLength(16));
          expect(
            await db.query('order_journal'),
            hasLength(skipFirstBuy ? 14 : 15),
          );
          expect(
            await db.query('order_approvals'),
            hasLength(skipFirstBuy ? 14 : 15),
          );
          expect(await operating.recentClosedDays(), hasLength(7));
          OrderJournalBackup.validate(await OrderJournalBackup.export(db));
          await halt.trip('fixture stop');
          await controller.tick();
          expect(controller.state.running, isFalse);
          expect(broker.sends, skipFirstBuy ? 14 : 15);
        } finally {
          subscription.close();
          await container.pump();
          container.dispose();
          await Future<void>.delayed(Duration.zero);
          await db.close();
          await dir.delete(recursive: true);
        }
      },
      // Real SQLite FULL-sync writes now include each API/run audit pair. This
      // compressed 15-day scenario shares CPU/disk with the full test suite.
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
