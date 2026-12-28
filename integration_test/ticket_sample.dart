/// Local UI scenario only. There is no broker repository, credential, wallet
/// or submission transport. The session clock moves from KST daytime to ET open.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/dongpa/dongpa_state_builder.dart';
import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/domain/strategy/strategy_allocation.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/providers/account_reconciliation_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/order_coordinator_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

import 'market_sample.dart';

final sampleTimeProvider = StateProvider<DateTime>(
  (_) => DateTime.utc(2026, 11, 13, 1),
);
final sampleAccountProvider = StateProvider<String>((_) => 'offline-example');
final sampleBudgetProvider = StateProvider<double>((_) => 10000);
final sampleMissingPlanProvider = StateProvider<bool>((_) => false);

final sampleConfig = DongpaConfig.defaultConfig.copyWith(
  startDate: DateTime(2026, 11, 13),
);
final _prices = DongpaPriceData(
  prices: [for (final b in sampleBars()) (dateDash(b.time), 40.0)],
  rsiPrices: [
    for (final b in sampleBars(benchmark: true)) (dateDash(b.time), b.close),
  ],
  symbolPrices: const {},
  fetchedAt: '2026-11-13T01:00:00Z',
);

final samplePlan = buildDongpaState(
  config: sampleConfig,
  priceData: _prices,
  holidays: NyseCalendarStore.holidays,
  realToday: DateTime(2026, 11, 13),
);

DongpaOperatingPlanView sampleOperatingPreview({
  int qty = 48,
  String checkpointId = 'synthetic',
}) => DongpaOperatingPlanView(
  DongpaOperatingCheckpoint(id: checkpointId, payload: const {}),
  '20261113',
  [
    DongpaOperatingLine(
      id: 'buy:20261113',
      side: 'buy',
      method: 'LOC',
      price: 41.20,
      qty: qty,
    ),
  ],
  40,
);

List<Override> sampleTicketOverrides({
  bool halted = false,
  List<TrackedOrder> orders = const [],
}) => [
  kisConfigProvider.overrideWith((_) async => null),
  kiwoomConfigProvider.overrideWith((_) async => null),
  confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
  activeBrokerRepositoryProvider.overrideWith((_) async => null),
  activeBrokerConfigStatusProvider.overrideWith(
    (_) async => const BrokerConfigStatus(
      brokerId: BrokerId.kis,
      isConfigured: true,
      environment: 'real',
      accountMask: '****0000',
    ),
  ),
  orderAccountScopeProvider.overrideWith(
    (ref) async => OrderAccountScope(
      broker: BrokerId.kis,
      accountId: ref.watch(sampleAccountProvider),
      environment: 'live',
    ),
  ),
  orderClockProvider.overrideWith((ref) {
    final now = ref.watch(sampleTimeProvider);
    return () => toEt(now);
  }),
  dongpaNowProvider.overrideWith(
    (ref) => tz.TZDateTime.from(
      ref.watch(sampleTimeProvider),
      tz.getLocation('Asia/Seoul'),
    ),
  ),
  accountSnapshotProvider.overrideWith(
    (ref) async => AccountSnapshot(
      environment: 'real',
      fetchedAt: ref.watch(sampleTimeProvider),
      pendingOrders: const [],
      filledOrders: const [],
      balance: const AccountBalance(
        cashUsd: 10000,
        totalEvalUsd: 0,
        totalDepositKrw: 14000000,
        totalDepositUsd: 10000,
        unrealizedPnlUsd: 0,
        positions: [],
      ),
    ),
  ),
  dongpaConfigProvider.overrideWith((_) async => sampleConfig),
  dongpaEffectiveConfigProvider.overrideWith((_) async => sampleConfig),
  dongpaStateProvider.overrideWith((_) async => samplePlan),
  dongpaPriceDataProvider.overrideWith((_) async => _prices),
  dongpaAccountReconciliationProvider.overrideWith(
    (_) async => const DongpaAccountReconciliation(
      localHoldingQty: 0,
      accountHoldingQty: 0,
      holdingQtyDiff: 0,
      localOrderCount: 0,
      accountPendingOrderCount: 0,
      matchedOrderCount: 0,
      pendingOrderDiff: 0,
      assetDiff: 0,
      assetsCompared: false,
      basisAsOf: '20261112',
    ),
  ),
  dongpaOperatingPreviewProvider.overrideWith(
    (_) async => sampleOperatingPreview(),
  ),
  bigloopCoordinationProvider.overrideWith(
    (ref) async => coordinateOrderLines(
      lines: ref.watch(sampleMissingPlanProvider)
          ? const []
          : dongpaLinesToCoordinator(samplePlan.orderLines),
      unavailableStrategies: ref.watch(sampleMissingPlanProvider)
          ? const {dongpaSoxlStrategyId}
          : const {},
      availableCashUsd: ref.watch(sampleBudgetProvider),
    ),
  ),
  sessionPerformanceAutoRecordProvider.overrideWith((_) async => null),
  trackedOrdersProvider.overrideWith((_) async => orders),
  unknownOrderResolutionProvider.overrideWith((_) async {}),
  strategyRunStatesProvider.overrideWith(
    (_) async => const [
      StrategyRunState(strategyId: 'dongpa_soxl', mode: 'operating', notes: []),
    ],
  ),
  haltTrippedProvider.overrideWith((_) async => halted),
  brokerObservationProvider.overrideWith((_) async => null),
  orderCashReservationsProvider.overrideWith((_) async => {}),
  recentCancellationsProvider.overrideWith((_) async => []),
  legacyOrderReviewProvider.overrideWith((_) async => null),
];
