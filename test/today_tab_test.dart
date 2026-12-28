import 'support/dated_mock_order.dart';
import 'dart:async';
import 'package:trade_bot/domain/broker/broker_types.dart';
import '../integration_test/ticket_sample.dart';
import '../integration_test/market_sample.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/account_reconciliation_provider.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:trade_bot/data/dongpa/dongpa_price_store.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/data/orders/session_checklist_store.dart';
import 'package:trade_bot/data/performance/daily_performance_store.dart';
import 'package:trade_bot/data/repositories/notification_settings_repository.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/core/us_market_hours.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/notification_settings.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/bondief/bond_ief_config.dart';
import 'package:trade_bot/domain/bondief/bond_ief_types.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_config.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/domain/gold_gld/gold_gld_config.dart';
import 'package:trade_bot/domain/gold_gld/gold_gld_types.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_data_health.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';
import 'package:trade_bot/presentation/today/today_tab.dart';
import 'package:trade_bot/presentation/widgets/korean_text.dart';
import 'package:trade_bot/providers/bondief_provider.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/gold_gld_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/notification_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/protection_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';
import 'package:trade_bot/providers/today_attention_provider.dart';

/// 세션 체크리스트 카드 테스트용 인메모리 저장소 — 실제 디스크(path_provider)
/// 없이 체크 상태를 보관/토글한다.
class _InMemorySessionChecklistStore extends SessionChecklistStore {
  _InMemorySessionChecklistStore() : super();

  final Map<String, Set<String>> _byDate = {};

  @override
  Future<Set<String>> loadDone(String tradingDate) async {
    return Set<String>.from(_byDate[tradingDate] ?? const {});
  }

  @override
  Future<void> setDone(String tradingDate, String itemId, bool done) async {
    final current = Set<String>.from(_byDate[tradingDate] ?? const {});
    if (done) {
      current.add(itemId);
    } else {
      current.remove(itemId);
    }
    _byDate[tradingDate] = current;
  }
}

/// 성과 스냅샷이 없는 상태를 고정하는 가짜 저장소 — 디스크 접근 없이
/// '성과 스냅샷' 항목의 자동완료 조건을 항상 미충족으로 둔다.
class _EmptyDailyPerformanceStore extends DailyPerformanceStore {
  const _EmptyDailyPerformanceStore();

  @override
  Future<List<DailyPerformance>> loadAll() async => const [];
}

class _FakeNotificationSettingsRepository
    extends NotificationSettingsRepository {
  NotificationSettings? settings;
  NotificationSettings? saved;

  @override
  Future<NotificationSettings?> load() async => settings;

  @override
  Future<void> save(NotificationSettings settings) async {
    saved = settings;
    this.settings = settings;
  }
}

class _FakeStrategySettingsStore extends StrategySettingsStore {
  _FakeStrategySettingsStore({List<StrategyRunState>? runStates})
    : runStates = runStates ?? defaultRunStates();

  List<StrategyRunState> runStates;
  List<StrategyRunState>? savedRunStates;

  @override
  Future<List<StrategyRunState>> loadRunStates() async => List.of(runStates);

  @override
  Future<void> saveRunStates(List<StrategyRunState> states) async {
    savedRunStates = List.of(states);
    runStates = List.of(states);
  }
}

class _FakeDongpaPriceStore extends DongpaPriceStore {
  _FakeDongpaPriceStore(this.data);

  DongpaPriceData? data;
  DongpaPriceData? saved;

  @override
  Future<DongpaPriceData?> load() async => data;

  @override
  Future<void> save(DongpaPriceData data) async {
    saved = data;
    this.data = data;
  }
}

class _FakeKisRepository extends KisRepository
    implements ManualOrderSubmission {
  // UI-only fake: broker execution/capital gates are exercised in production
  // provider + SQLite E2E tests, not through an unconfigured KisClient.
  @override
  bool get isMock => true;
  ManualOrderApproval? lastApproval;
  @override
  Future<OrderSubmitResult> submitApprovedOrder(ManualOrderApproval approval) {
    lastApproval = approval;
    return submitOrder(
      symbol: approval.symbol,
      exchange: approval.exchange,
      side: approval.side,
      qty: approval.qty,
      price: approval.price,
      method: approval.method,
    );
  }

  _FakeKisRepository() : super();

  @override
  String get accountNo => '12345678';

  int orderableCount = 0;
  int submitCount = 0;
  String? lastSymbol;
  String? lastExchange;
  String? lastSide;
  String? lastQty;
  String? lastPrice;
  String? lastMethod;

  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    orderableCount++;
    return const OrderableAmount(
      currency: 'USD',
      orderableAmountUsd: 9999,
      maxOrderableQty: 999,
      exchangeRate: 1350,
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
    submitCount++;
    lastSymbol = symbol;
    lastExchange = exchange;
    lastSide = side;
    lastQty = qty;
    lastPrice = price;
    lastMethod = method;
    return OrderSubmitResult(orderNo: 'TODAY$submitCount', orderTime: '083000');
  }

  int cancelCount = 0;
  String? lastCancelOrderNo;

  @override
  Future<List<PendingOrder>> getPendingOrders() async => [
    PendingOrder(
      orderNo: 'TODAY$submitCount',
      symbol: lastSymbol!,
      exchange: lastExchange!,
      side: lastSide!,
      qty: lastQty!,
      remainingQty: '2',
      price: double.parse(lastPrice!),
      orderTime: '083000',
      tradingDate: mockOrderDate,
    ),
  ];

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    expect(qty, '2', reason: 'cancel only the latest unfilled quantity');
    cancelCount++;
    lastCancelOrderNo = orderNo;
    return CancelResult(
      cancelOrderNo: 'CXL$cancelCount',
      originalOrderNo: orderNo,
    );
  }
}

DongpaState _stateWithOrders() {
  const orderLines = [
    DongpaOrderLine(
      orderType: 'BUY_LOC',
      price: 42.5,
      qty: 3,
      sourceDate: '2026-05-15',
      stopLossDate: '2026-06-15',
    ),
    DongpaOrderLine(
      orderType: 'SELL_LOC',
      price: 48.25,
      qty: 2,
      sourceDate: '2026-05-10',
      reservationDate: '2026-06-14',
      stopLossDate: '2026-06-15',
    ),
    DongpaOrderLine(
      orderType: 'SELL_MOC',
      price: 40,
      qty: 1,
      sourceDate: '2026-04-10',
      stopLossDate: '2026-05-15',
    ),
  ];

  const mobileSummary = DongpaMobileSummary(
    season: 2,
    buyCount: 4,
    stopLossCount: 1,
    seasonRealizedPnl: 12,
    seasonRealizedBuyPnlRate: 0.01,
    seasonRealizedCapitalPnlRate: 0.001,
    unrealizedPnl: 18,
    unrealizedBuyPnlRate: 0.02,
    unrealizedCapitalPnlRate: 0.002,
  );

  return DongpaState(
    records: const [],
    prices: const [],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 12,
    holdingQty: 3,
    cashBalance: 9000,
    totalAssets: 10030,
    boardSummary: const DongpaBoardSummary(
      latestPrice: 42.5,
      assetPnlRate: 0.3,
      openPositionCount: 2,
      pendingPositionCount: 1,
      todayStopLossCount: 1,
      totalHoldQty: 3,
      totalBuyAmount: 100,
      totalEvalAmount: 130,
      totalEvalPnl: 30,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '2026-05-15',
      previousTradingDate: '2026-05-14',
      season: 2,
      tradingDay: 8,
      holdingQty: 3,
      orderCards: [
        DongpaMobileOrderCard(
          orderType: 'BUY_LOC',
          price: 42.5,
          qty: 3,
          sourceDate: '2026-05-15',
          stopLossDate: '2026-06-15',
        ),
        DongpaMobileOrderCard(
          orderType: 'SELL_LOC',
          price: 48.25,
          qty: 2,
          sourceDate: '2026-05-10',
          reservationDate: '2026-06-14',
          stopLossDate: '2026-06-15',
        ),
        DongpaMobileOrderCard(
          orderType: 'SELL_MOC',
          price: 40,
          qty: 1,
          sourceDate: '2026-04-10',
          stopLossDate: '2026-05-15',
        ),
      ],
      pendingPositions: [
        DongpaPendingPosition(
          buyDate: '2026-05-10',
          buyPrice: 41,
          sellTargetPrice: 48.25,
          qty: 2,
          pnlRate: 5.12,
          stopLossDate: '2026-06-15',
        ),
      ],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 12,
        unrealizedPnl: 18,
        totalAssets: 10030,
        assetPnlRate: 0.3,
      ),
    ),
    orderLines: orderLines,
    mergedOrderLines: const [
      DongpaMergedOrderLine(
        orderType: 'BUY_LOC',
        price: 42.5,
        qty: 3,
        sourceDates: ['2026-05-15'],
      ),
      DongpaMergedOrderLine(
        orderType: 'SELL_LOC',
        price: 48.25,
        qty: 2,
        sourceDates: ['2026-05-10'],
      ),
      DongpaMergedOrderLine(
        orderType: 'SELL_MOC',
        price: 40,
        qty: 1,
        sourceDates: ['2026-04-10'],
      ),
    ],
    weekModes: const [],
    lastPriceDate: '2026-05-15',
  );
}

DongpaState _stateWithoutMarketData() {
  const mobileSummary = DongpaMobileSummary(
    season: 1,
    buyCount: 0,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 0,
    unrealizedBuyPnlRate: 0,
    unrealizedCapitalPnlRate: 0,
  );

  return const DongpaState(
    records: [],
    prices: [],
    currentMode: 'AG',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 0,
    cashBalance: 10000,
    totalAssets: 10000,
    boardSummary: DongpaBoardSummary(
      assetPnlRate: 0,
      openPositionCount: 0,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 0,
      totalBuyAmount: 0,
    ),
    mobileSummary: mobileSummary,
    mobileView: DongpaMobileView(
      asOfDate: '2026-05-15',
      previousTradingDate: '2026-05-14',
      season: 1,
      tradingDay: 1,
      holdingQty: 0,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 0,
        totalAssets: 10000,
        assetPnlRate: 0,
      ),
    ),
    orderLines: [],
    mergedOrderLines: [],
    weekModes: [],
  );
}

DongpaState _stateWithConflictingLocOrders() {
  final base = _stateWithOrders();
  const orderLines = [
    DongpaOrderLine(
      orderType: 'BUY_LOC',
      price: 237,
      qty: 8,
      sourceDate: '2026-05-15',
      stopLossDate: '2026-06-15',
    ),
    DongpaOrderLine(
      orderType: 'SELL_LOC',
      price: 190.8,
      qty: 8,
      sourceDate: '2026-05-10',
      reservationDate: '2026-06-14',
      stopLossDate: '2026-06-15',
    ),
  ];
  return DongpaState(
    records: base.records,
    prices: base.prices,
    currentMode: base.currentMode,
    currentCapital: base.currentCapital,
    totalRealizedPnl: base.totalRealizedPnl,
    holdingQty: base.holdingQty,
    cashBalance: base.cashBalance,
    totalAssets: base.totalAssets,
    boardSummary: base.boardSummary,
    mobileSummary: base.mobileSummary,
    mobileView: base.mobileView,
    orderLines: orderLines,
    mergedOrderLines: const [],
    weekModes: base.weekModes,
    buyOrderQty: base.buyOrderQty,
    pendingStopLossDate: base.pendingStopLossDate,
    fetchedAt: base.fetchedAt,
    lastPriceDate: base.lastPriceDate,
  );
}

final _matchedAccountSnapshot = AccountSnapshot(
  environment: 'mock',
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: const AccountBalance(
    cashUsd: 9000,
    totalEvalUsd: 1030,
    unrealizedPnlUsd: 30,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'AMEX',
        qty: '3',
        avgPrice: 42,
        evalUsd: 1030,
        pnlUsd: 30,
      ),
    ],
  ),
  pendingOrders: const [
    PendingOrder(
      orderNo: 'B1',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'buy',
      qty: '3',
      remainingQty: '3',
      price: 42.5,
      orderTime: '090000',
    ),
    PendingOrder(
      orderNo: 'S1',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '2',
      remainingQty: '2',
      price: 48.25,
      orderTime: '090100',
    ),
    PendingOrder(
      orderNo: 'S2',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '1',
      remainingQty: '1',
      price: 40,
      orderTime: '090200',
    ),
  ],
  filledOrders: const [],
);

final _mismatchedAccountSnapshot = AccountSnapshot(
  environment: 'mock',
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: _matchedAccountSnapshot.balance,
  pendingOrders: const [
    PendingOrder(
      orderNo: 'S1',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '2',
      remainingQty: '2',
      price: 48.5,
      orderTime: '090100',
    ),
  ],
  filledOrders: const [],
);

final _mockWithoutPendingOrders = AccountSnapshot(
  environment: 'mock',
  fetchedAt: _matchedAccountSnapshot.fetchedAt,
  balance: _matchedAccountSnapshot.balance,
  pendingOrders: const [],
  filledOrders: const [],
);

final _matchedAccountSnapshotWithoutPendingOrders = AccountSnapshot(
  environment: 'real',
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: _matchedAccountSnapshot.balance,
  pendingOrders: const [],
  filledOrders: const [],
);

final _realMatchedAccountSnapshot = AccountSnapshot(
  environment: 'real',
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: _matchedAccountSnapshot.balance,
  pendingOrders: _matchedAccountSnapshot.pendingOrders,
  filledOrders: const [],
);

final _realMismatchedAccountSnapshot = AccountSnapshot(
  environment: 'real',
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: _matchedAccountSnapshot.balance,
  pendingOrders: _mismatchedAccountSnapshot.pendingOrders,
  filledOrders: const [],
);

// These fakes only collect requests in memory. No broker client is constructed.
class _LiveTicketGateway extends _FakeKisRepository {
  @override
  bool get isMock => false;
  @override
  String get accountNo => '00000000';

  Future<OrderableAmount> Function()? buyingPower;
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    if (buyingPower == null) {
      return super.getOrderableAmount(
        symbol: symbol,
        exchange: exchange,
        price: price,
      );
    }
    orderableCount++;
    return buyingPower!();
  }
}

Future<ProviderContainer> _showLiveTicket(
  WidgetTester tester,
  _LiveTicketGateway gateway, {
  List<Override> overrides = const [],
  double scale = 1,
  bool halted = false,
  List<TrackedOrder> orders = const [],
}) async {
  await tester.binding.setSurfaceSize(Size(scale > 1 ? 320 : 420, 850));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...sampleTicketOverrides(halted: halted, orders: orders),
        orderSubmissionRepositoryProvider('dongpa_soxl').overrideWith((
          ref,
        ) async {
          ref.keepAlive();
          return gateway;
        }),
        ...overrides,
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const Scaffold(body: TodayTab()),
      ),
    ),
  );
  final container = ProviderScope.containerOf(
    tester.element(find.byType(TodayTab)),
    listen: false,
  );
  container.read(sampleTimeProvider.notifier).state = sampleNow;
  await tester.pumpAndSettle();
  return container;
}

Future<void> _openLiveTicket(WidgetTester tester) async {
  await Scrollable.ensureVisible(
    tester.element(find.text('주문 검토')),
    alignment: .7,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('주문 검토'));
  await tester.pumpAndSettle();
  expect(find.text('실전 LOC 매수 제출'), findsOneWidget);
  expect(
    find.text(preventKoreanOrphanWrap('LOC 매수 최종\u00a0확인')),
    findsOneWidget,
  );
  expect(find.byKey(const ValueKey('today-confirm-validity')), findsOneWidget);
}

// The trading-day checklist can push later tiles beyond ListView's cache.
Future<void> _revealToday(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      280,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: .4);
  await tester.pumpAndSettle();
}

// Widget tests do not have the platform keychain for opaque account IDs.
final _testAccountScope = orderAccountScopeProvider.overrideWith((ref) async {
  final config = await ref.watch(kisConfigProvider.future);
  if (config == null || !config.isConfigured) return null;
  return OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'fixture-account',
    environment: config.isMock ? 'mock' : 'live',
  );
});

void main() {
  setUpAll(tz.initializeTimeZones);
  // The widget test binding has no initial lifecycle event.
  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );

  testWidgets('Today shows selected strategy banner on top', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final strategyStore = _FakeStrategySettingsStore();
    final notificationRepo = _FakeNotificationSettingsRepository();
    final priceStore = _FakeDongpaPriceStore(
      const DongpaPriceData(
        prices: [('2026-05-15', 42.5)],
        rsiPrices: [('2026-05-15', 38)],
        symbolPrices: {
          'SOXL': [('2026-05-15', 42.5)],
        },
        fetchedAt: '2026-05-15T00:00:00Z',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          strategySettingsStoreProvider.overrideWithValue(strategyStore),
          dongpaPriceStoreProvider.overrideWithValue(priceStore),
          notificationSettingsRepositoryProvider.overrideWithValue(
            notificationRepo,
          ),
          strategyRunStatesProvider.overrideWith(
            (ref) async => strategyStore.loadRunStates(),
          ),
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('선택 전략 · 동파법 SOXL'), findsOneWidget);
    final verification = find.byKey(const ValueKey('today-verify-strategy'));
    await _revealToday(tester, verification);
    expect(verification, findsOneWidget);
    expect(find.byKey(const ValueKey('today-soxl-price')), findsNothing);
    final reference = find.textContaining('자산 상세 · 시즌 요약 · 수량 계산 근거');
    await _revealToday(tester, reference);
    await tester.tap(reference);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-soxl-price')), findsOneWidget);
    expect(find.text('운용 종목 · SOXL'), findsOneWidget);

    // 운용 재시작/중단 컨트롤은 더 이상 오늘 탭에 없다(전략 탭으로 이동).
    expect(find.byKey(const ValueKey('dongpa-operation-start')), findsNothing);
    expect(find.byKey(const ValueKey('dongpa-operation-stop')), findsNothing);
    expect(find.text('운용 재시작'), findsNothing);
    expect(find.text('운용 중단'), findsNothing);
  });

  testWidgets('Today 자산 현황 reflects the real KIS account balance', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('today-account-total-assets')),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    // 총자산·평가손익 1줄 요약은 '참고' 그룹 밖에서 항상 보인다
    // (예수금 9000 + 평가금 1030 = 총자산 10030).
    expect(find.text('한투 계좌 총자산'), findsOneWidget);
    expect(find.text(r'$10,030.00'), findsOneWidget);

    // 예수금·평가금액 분해와 보유수량은 '참고' 그룹 안(기본 접힘)으로 이동했다.
    expect(find.text(r'$9,000.00'), findsNothing);
    expect(find.text('보유수량'), findsNothing);

    final referenceTile = find.textContaining('자산 상세 · 시즌 요약 · 수량 계산 근거');
    await _revealToday(tester, referenceTile);
    await tester.tap(referenceTile);
    await tester.pumpAndSettle();

    expect(find.text(r'$9,000.00'), findsOneWidget);
    expect(find.text(r'$1,030.00'), findsWidgets);
    expect(find.text('보유수량'), findsOneWidget);

    // 더 이상 동파 시뮬레이션 목업 라벨을 쓰지 않는다.
    expect(find.text('동파 총자산'), findsNothing);
  });

  testWidgets('계좌 키를 다시 확인할 때 이전 잔고와 건수, 계좌 표시와 주문 검토를 숨긴다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 5600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gateway = _FakeKisRepository();
    const initial = OrderAccountScope(
      broker: BrokerId.kis,
      accountId: 'sample-a',
      environment: 'mock',
    );
    Future<OrderAccountScope?> scope = Future.value(initial);
    var snapshot = _matchedAccountSnapshot;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          orderAccountScopeProvider.overrideWith((_) => scope),
          kisConfigProvider.overrideWith(
            (_) async => const KisConfig(
              environment: 'mock',
              appkey: 'sample',
              appsecret: 'sample',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((_) async => gateway),
          dongpaStateProvider.overrideWith((_) async => _stateWithOrders()),
          haltTrippedProvider.overrideWith((_) async => false),
          trackedOrdersProvider.overrideWith(
            (_) async => [
              TrackedOrder(
                id: 'waiting',
                phase: OrderPhase.submitted,
                method: 'LOC',
                side: OrderSide.buy,
                qty: 3,
                price: 41,
                createdAt: sampleNow,
              ),
            ],
          ),
          accountSnapshotProvider.overrideWith((_) async => snapshot),
          unknownOrderResolutionProvider.overrideWith((_) async {}),
          sessionPerformanceAutoRecordProvider.overrideWith((_) async => null),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();
    final c = ProviderScope.containerOf(
      tester.element(find.byType(TodayTab)),
      listen: false,
    );
    final balance = find.text(r'$10,030.00');
    final masked = find.textContaining('****5678');
    final count = find.text('접수 미확인 · 1건');
    final orders = find.text('주문 검토');
    for (final target in [balance, masked, count, orders]) {
      expect(target, findsWidgets);
    }

    snapshot = _realMatchedAccountSnapshot;
    c.invalidate(accountSnapshotProvider);
    await tester.pumpAndSettle();
    expect(balance, findsNothing, reason: '이전 실전 잔고가 모의 계좌에 표시되지 않아야 함');
    expect(count, findsOneWidget, reason: '해당 계좌에 저장된 주문 수는 별도 근거');
    snapshot = _matchedAccountSnapshot;
    c.invalidate(accountSnapshotProvider);
    await tester.pumpAndSettle();
    expect(balance, findsOneWidget);

    final gate = Completer<OrderAccountScope?>();
    scope = gate.future;
    c.invalidate(orderAccountScopeProvider);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    for (final loading in [true, false]) {
      if (!loading) {
        gate.completeError(StateError('sensitive details'));
        await tester.pumpAndSettle();
      }
      for (final target in [balance, masked, count, orders]) {
        expect(target, findsNothing);
      }
      expect(find.text(loading ? '계좌 확인 중' : '계좌 구분 확인 필요'), findsOneWidget);
      expect(find.textContaining('sensitive details'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-open-unconfirmed')),
          matching: find.text('미확인'),
        ),
        findsOneWidget,
      );
    }
    expect(gateway.submitCount, 0);
    expect(gateway.orderableCount, 0);
    expect(gateway.cancelCount, 0);
  });

  testWidgets('Today exposes broker parity order surfaces and copy rows', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 5200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          return {'text': clipboardText};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('오늘 승인 항목'), findsOneWidget);
    expect(find.text('검토 가능 2개 · 보류 1개'), findsOneWidget);
    expect(find.textContaining('KIS 모의 주문에서는 MOC'), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '보류'))
          .onPressed,
      isNull,
    );
    expect(find.text('매수 LOC'), findsWidgets);
    expect(find.text('매도 LOC'), findsWidgets);
    expect(find.text('매도 MOC'), findsWidgets);
    expect(find.text(r'SOXL · 3주 · $42.50'), findsOneWidget);
    expect(find.text(r'SOXL · 2주 · $48.25'), findsOneWidget);
    expect(find.text('주문 검토'), findsWidgets);
    expect(find.text('거절'), findsWidgets);

    final referenceTile = find.textContaining('자산 상세 · 시즌 요약 · 수량 계산 근거');
    await _revealToday(tester, referenceTile);
    await tester.tap(referenceTile);
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('전체 보기 · 주문/경고/포지션/체결'));
    await tester.pumpAndSettle();

    expect(find.text('오늘의 주문'), findsOneWidget);
    await _revealToday(tester, find.text('운영 절차 확인'));
    await tester.tap(find.text('운영 절차 확인'));
    await tester.pumpAndSettle();
    expect(find.text('운영 단계'), findsOneWidget);
    expect(find.text('가격 데이터 확인'), findsOneWidget);
    expect(find.text('모드/운영일 확인'), findsOneWidget);
    expect(find.text('계산된 주문 후보 3개 검토'), findsOneWidget);
    expect(find.text('브로커 준비 행 3개 실행'), findsNothing);
    expect(find.textContaining('실제 접수 여부는 실행 감사에서 확인'), findsOneWidget);
    expect(find.text('합산 주문 내역'), findsOneWidget);
    expect(find.text('브로커 준비 행'), findsOneWidget);
    expect(find.text('브로커 체크리스트'), findsOneWidget);
    expect(find.text('한투 계좌 총자산'), findsOneWidget);
    expect(find.text('주식 평가금액'), findsOneWidget);
    expect(find.text('손익률: 5.12%'), findsOneWidget);
    expect(find.text('총 보유'), findsOneWidget);
    expect(find.text('평가금액'), findsOneWidget);
    expect(find.text('평가손익'), findsOneWidget);
    expect(find.text('손익금'), findsOneWidget);
    expect(find.text('매수 손익률'), findsOneWidget);
    expect(find.text('원금 손익률'), findsOneWidget);
    expect(find.text('보유주식'), findsOneWidget);
    expect(find.text('손절/MOC 확인'), findsOneWidget);
    expect(find.text('예약 주문 확인'), findsOneWidget);
    expect(find.text('KIS 미체결 주문 대사 일치'), findsNothing);
    expect(find.textContaining('미전송 주문 후보'), findsWidgets);
    expect(find.textContaining('목표가 매도 예약 확인일'), findsWidgets);
    expect(find.textContaining('SOXL  \$48.25  ×  2주'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('copy-broker-ready-orders')));
    await tester.pump(const Duration(milliseconds: 100));

    expect(clipboardText, contains('account\tsymbol\tside\tmethod'));
    expect(clipboardText, isNot(contains('12345678')));
    expect(clipboardText, contains('****5678\tSOXL\t매도\tLOC\t48.25\t2'));
    expect(clipboardText, contains('SOXL\t매도\tMOC\t0\t'));
    expect(clipboardText, contains('손절일 도래, MOC 확인 필요'));
  });

  testWidgets('Today approval card submits approved BUY LOC order to KIS', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();
    final hapticCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          hapticCalls.add(call.arguments as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          ...datedMockOrder(),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _mockWithoutPendingOrders,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          // fail-closed 주문 제출: 안전 게이트 입력을 로드 완료까지 await하므로
          // 테스트에서도 기본값을 제공해야 제출 경로가 진행된다(과거 fail-open
          // 시절엔 미로드=off로 간주돼 오버라이드가 불필요했다).
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    const approveKey = ValueKey(
      'today-approval-approve-0-BUY_LOC-2026-05-15-42.5-3',
    );
    await tester.ensureVisible(find.byKey(approveKey));
    await tester.tap(find.byKey(approveKey));
    await tester.pumpAndSettle();

    expect(
      find.text(preventKoreanOrphanWrap('지정가 매수 최종\u00a0확인')),
      findsOneWidget,
    );
    expect(find.text('SOXL'), findsWidgets);
    expect(find.text('LOC 매수'), findsWidgets);
    expect(find.text(r'$42.50'), findsWidgets);
    expect(find.text('3주'), findsWidgets);
    expect(find.text('12345678'), findsNothing);
    expect(find.text('****5678'), findsWidgets);
    expect(
      find.text('모의'),
      findsOneWidget,
      reason: 'the injected submission gateway is a mock account',
    );
    expect(find.text('AMEX'), findsWidgets);
    expect(find.textContaining('모의투자는 KIS 공식 제약상 LOC'), findsOneWidget);

    await tester.tap(find.text('모의 지정가 매수 제출'));
    await tester.pumpAndSettle();

    expect(kisRepository.orderableCount, 1);
    expect(kisRepository.submitCount, 1);
    expect(kisRepository.lastApproval, isNotNull);
    expect(kisRepository.lastSymbol, 'SOXL');
    expect(kisRepository.lastExchange, 'AMEX');
    expect(kisRepository.lastSide, 'buy');
    expect(kisRepository.lastQty, '3');
    expect(kisRepository.lastPrice, '42.50');
    expect(kisRepository.lastMethod, 'LOC');
    expect(
      find.text('KIS 지정가 매수 접수 (AMEX, TODAY1) · 체결 여부는 별도 확인'),
      findsOneWidget,
    );
    // 승인 확정 시 햅틱 피드백 1회.
    expect(hapticCalls, ['HapticFeedbackType.mediumImpact']);

    // 승인(주문 전송) 후에는 주문 취소 버튼이 노출되고, 취소 시 KIS 취소가 전송된다.
    const cancelKey = ValueKey(
      'today-approval-cancel-0-BUY_LOC-2026-05-15-42.5-3',
    );
    await tester.ensureVisible(find.byKey(cancelKey));
    await tester.tap(find.byKey(cancelKey));
    await tester.pumpAndSettle();

    expect(find.text('주문 취소'), findsWidgets);
    expect(find.text('TODAY1'), findsWidgets);
    await tester.tap(find.text('주문 취소 실행'));
    await tester.pumpAndSettle();

    expect(kisRepository.cancelCount, 1);
    expect(kisRepository.lastCancelOrderNo, 'TODAY1');
    expect(find.textContaining('주문 취소 접수'), findsOneWidget);
    // 취소 확정 시에도 햅틱 피드백이 추가로 1회 더 발생한다.
    expect(hapticCalls, [
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.mediumImpact',
    ]);
  });

  testWidgets('Today blocks overlapping LOC buy after LOC sell approval', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithConflictingLocOrders(),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async => _mockWithoutPendingOrders,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          // fail-closed 주문 제출: 안전 게이트 입력을 로드 완료까지 await하므로
          // 테스트에서도 기본값을 제공해야 제출 경로가 진행된다(과거 fail-open
          // 시절엔 미로드=off로 간주돼 오버라이드가 불필요했다).
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    const sellApproveKey = ValueKey(
      'today-approval-approve-1-SELL_LOC-2026-05-10-190.8-8',
    );
    await tester.ensureVisible(find.byKey(sellApproveKey));
    await tester.tap(find.byKey(sellApproveKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('모의 지정가 매도 제출'));
    await tester.pumpAndSettle();

    expect(kisRepository.submitCount, 1);
    expect(kisRepository.lastApproval, isNotNull);
    expect(kisRepository.lastSide, 'sell');
    expect(kisRepository.lastPrice, '190.80');

    const buyApproveKey = ValueKey(
      'today-approval-approve-0-BUY_LOC-2026-05-15-237.0-8',
    );
    await tester.ensureVisible(find.byKey(buyApproveKey));
    await tester.tap(find.byKey(buyApproveKey));
    await tester.pumpAndSettle();

    expect(find.textContaining('자전거래 방지'), findsOneWidget);
    expect(find.textContaining(r'LOC 매수 $237.00'), findsOneWidget);
    expect(find.textContaining(r'LOC 매도 $190.80'), findsOneWidget);
    expect(
      find.text(preventKoreanOrphanWrap('LOC 매수 최종\u00a0확인')),
      findsNothing,
    );
    expect(kisRepository.orderableCount, 0);
    expect(kisRepository.submitCount, 1);
    expect(kisRepository.lastApproval, isNotNull);
  });

  testWidgets('Today approval card rejects locally without KIS submit', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          // fail-closed 주문 제출: 안전 게이트 입력을 로드 완료까지 await하므로
          // 테스트에서도 기본값을 제공해야 제출 경로가 진행된다(과거 fail-open
          // 시절엔 미로드=off로 간주돼 오버라이드가 불필요했다).
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    const rejectKey = ValueKey(
      'today-approval-reject-1-SELL_LOC-2026-05-10-48.25-2',
    );
    await tester.ensureVisible(find.byKey(rejectKey));
    await tester.tap(find.byKey(rejectKey));
    await tester.pumpAndSettle();

    expect(find.text('거절됨 · 주문을 전송하지 않았습니다.'), findsOneWidget);
    expect(kisRepository.orderableCount, 0);
    expect(kisRepository.submitCount, 0);
  });

  testWidgets('Today blocks approval while price data is stale', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          dongpaDataHealthProvider.overrideWith(
            (ref) async => DongpaDataHealth(
              lastPriceDate: DateTime(2026, 6, 4),
              expectedLastTradingDay: DateTime(2026, 6, 8),
              isPriceStale: true,
              staleDays: 2,
              missingDates: const [],
              calendarExpiring: false,
              calendarCoverageEnd: DateTime(2027, 1, 1),
            ),
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    const approveKey = ValueKey(
      'today-approval-approve-1-SELL_LOC-2026-05-10-48.25-2',
    );
    await tester.ensureVisible(find.byKey(approveKey));
    await tester.tap(find.byKey(approveKey));
    await tester.pumpAndSettle();

    expect(find.textContaining('승인 차단 — 가격 데이터가 2일 뒤처져 있어'), findsOneWidget);
    expect(kisRepository.orderableCount, 0);
    expect(kisRepository.submitCount, 0);
  });

  testWidgets('Today warns on opposite-side pending market/MOC order', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();
    final snapshotWithMarketPending = AccountSnapshot(
      environment: 'mock',
      fetchedAt: DateTime(2026, 5, 17, 9),
      balance: _matchedAccountSnapshot.balance,
      pendingOrders: const [
        PendingOrder(
          orderNo: 'M1',
          symbol: 'SOXL',
          exchange: 'NASD',
          side: 'buy',
          qty: '3',
          remainingQty: '3',
          price: 0,
          orderTime: '090000',
        ),
      ],
      filledOrders: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => snapshotWithMarketPending,
          ),
          dongpaDataHealthProvider.overrideWith(
            (ref) async => DongpaDataHealth(
              lastPriceDate: DateTime(2026, 6, 8),
              expectedLastTradingDay: DateTime(2026, 6, 8),
              isPriceStale: false,
              staleDays: 0,
              missingDates: const [],
              calendarExpiring: false,
              calendarCoverageEnd: DateTime(2027, 1, 1),
            ),
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    // 반대 방향(매도 후보 vs 매수 미체결)이며 미체결 price가 0(시장가/MOC
    // 추정)이면 가격 비교 없이 자전거래 경고로 승인을 막아야 한다. 수정
    // 전에는 0 >= 48.25가 거짓이라 경고가 누락됐다.
    const approveKey = ValueKey(
      'today-approval-approve-1-SELL_LOC-2026-05-10-48.25-2',
    );
    await tester.ensureVisible(find.byKey(approveKey));
    await tester.tap(find.byKey(approveKey));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('자전거래 방지 — 이미 접수된 KIS 매수 시장가/MOC 추정 주문'),
      findsOneWidget,
    );
    expect(kisRepository.orderableCount, 0);
    expect(kisRepository.submitCount, 0);
  });

  testWidgets('Today real approval blocks when KIS SOXL exchange is unknown', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith((ref) async => null),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'real',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          // fail-closed 주문 제출: 안전 게이트 입력을 로드 완료까지 await하므로
          // 테스트에서도 기본값을 제공해야 제출 경로가 진행된다(과거 fail-open
          // 시절엔 미로드=off로 간주돼 오버라이드가 불필요했다).
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('KIS 잔고 확인 필요'), findsWidgets);
    const approveKey = ValueKey(
      'today-approval-approve-1-SELL_LOC-2026-05-10-48.25-2',
    );
    await tester.ensureVisible(find.byKey(approveKey));
    await tester.tap(find.byKey(approveKey));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('실전 보류 · 잔고에서 SOXL 거래소(AMEX)를 확인하세요.'),
      findsWidgets,
    );
    expect(kisRepository.orderableCount, 0);
    expect(kisRepository.submitCount, 0);
  });

  testWidgets('Today hides real approval actions outside regular US hours', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshotWithoutPendingOrders,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'real',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          // fail-closed 주문 제출: 안전 게이트 입력을 로드 완료까지 await하므로
          // 테스트에서도 기본값을 제공해야 제출 경로가 진행된다(과거 fail-open
          // 시절엔 미로드=off로 간주돼 오버라이드가 불필요했다).
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 7)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('오늘 승인 항목'), findsNothing);
    expect(find.textContaining('장외 시간 · LOC·MOC'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-approval-closed-notice')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey('today-approval-approve-0-BUY_LOC-2026-05-15-42.5-3'),
      ),
      findsNothing,
    );
    expect(kisRepository.orderableCount, 0);
    expect(kisRepository.submitCount, 0);
  });

  testWidgets('Today withholds real LOC approval during US premarket', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshotWithoutPendingOrders,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'real',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          // fail-closed 주문 제출: 안전 게이트 입력을 로드 완료까지 await하므로
          // 테스트에서도 기본값을 제공해야 제출 경로가 진행된다(과거 fail-open
          // 시절엔 미로드=off로 간주돼 오버라이드가 불필요했다).
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 10)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    const approveKey = ValueKey(
      'today-approval-approve-0-BUY_LOC-2026-05-15-42.5-3',
    );
    expect(find.text('오늘 승인 항목'), findsNothing);
    expect(
      find.byKey(const ValueKey('today-approval-closed-notice')),
      findsOneWidget,
    );
    expect(find.byKey(approveKey), findsNothing);
    expect(kisRepository.submitCount, 0);
  });

  testWidgets(
    'Today shows holiday reason first around 20:00 KST on NYSE holiday',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final kisRepository = _FakeKisRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            accountSnapshotProvider.overrideWith(
              (ref) async => _matchedAccountSnapshotWithoutPendingOrders,
            ),
            kisConfigProvider.overrideWith(
              (ref) async => const KisConfig(
                environment: 'real',
                appkey: 'appkey',
                appsecret: 'secret',
                accountNo: '12345678',
                accountProductCode: '01',
              ),
            ),
            kisRepositoryProvider.overrideWith((ref) async => kisRepository),
            dongpaNowProvider.overrideWith(
              (_) => DateTime.utc(2026, 6, 19, 11),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('오늘 승인 항목'), findsNothing);
      expect(
        find.byKey(const ValueKey('today-approval-closed-notice')),
        findsOneWidget,
      );
      expect(find.textContaining('해외 휴장일'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('today-approval-approve-0-BUY_LOC-2026-05-15-42.5-3'),
        ),
        findsNothing,
      );
      expect(kisRepository.orderableCount, 0);
      expect(kisRepository.submitCount, 0);
    },
  );

  testWidgets('Today withholds real LOC approval during US after-hours', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _FakeKisRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshotWithoutPendingOrders,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'real',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          // fail-closed 주문 제출: 안전 게이트 입력을 로드 완료까지 await하므로
          // 테스트에서도 기본값을 제공해야 제출 경로가 진행된다(과거 fail-open
          // 시절엔 미로드=off로 간주돼 오버라이드가 불필요했다).
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 18, 23)),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    const approveKey = ValueKey(
      'today-approval-approve-0-BUY_LOC-2026-05-15-42.5-3',
    );
    expect(find.text('오늘 승인 항목'), findsNothing);
    expect(
      find.byKey(const ValueKey('today-approval-closed-notice')),
      findsOneWidget,
    );
    expect(find.byKey(approveKey), findsNothing);
    expect(kisRepository.submitCount, 0);
  });

  for (final priority in [false, true]) {
    testWidgets('오늘에서 검증 화면을 열고 돌아와도 매수 조회나 제출이 없다 · 우선 점검 $priority', (
      tester,
    ) async {
      final gateway = _LiveTicketGateway();
      await _showLiveTicket(
        tester,
        gateway,
        overrides: [
          if (priority)
            todayAttentionProvider.overrideWithValue(const [
              (reason: TodayCheck.price, count: null),
            ]),
        ],
      );
      final entry = find.byKey(
        ValueKey(
          priority ? 'today-attention-open-price' : 'today-verify-strategy',
        ),
      );
      await tester.scrollUntilVisible(
        entry,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text('검증·시뮬레이션'), findsOneWidget);
      expect(find.text('백테스트 랩'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(entry, findsOneWidget);
      expect(gateway.orderableCount, 0);
      expect(gateway.submitCount, 0);
      expect(gateway.cancelCount, 0);
    });
  }

  testWidgets('다른 전략만 계산됐을 때 누락된 전략을 알리고 실전 매수는 보류한다', (tester) async {
    final gateway = _LiveTicketGateway();
    final container = await _showLiveTicket(tester, gateway);
    container.read(sampleMissingPlanProvider.notifier).state = true;
    await tester.pumpAndSettle();
    expect(find.text('주문 검토'), findsNothing);
    expect(find.textContaining('조정 전 주문이 다르거나 없습니다'), findsOneWidget);
    final note = find.byKey(const ValueKey('coordination-incomplete'));
    await tester.scrollUntilVisible(
      note,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('계산에서 제외 · 동파법 SOXL'), findsOneWidget);
    expect(gateway.orderableCount, 0);
    expect(gateway.submitCount, 0);
  });

  testWidgets('Today rechecks real approval hours before KIS submit', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final kisRepository = _LiveTicketGateway();
    var orderSession = UsEquityOrderSession.regular;
    var isMarketClosedDate = false;
    await _showLiveTicket(
      tester,
      kisRepository,
      overrides: [
        usEquityOrderSessionProvider.overrideWith((_) => orderSession),
        usEquityMarketClosedDateProvider.overrideWith(
          (_) => isMarketClosedDate,
        ),
      ],
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('주문 검토')),
      alignment: .7,
    );
    await tester.pumpAndSettle();
    orderSession = UsEquityOrderSession.closed;
    isMarketClosedDate = true;
    await tester.tap(find.text('주문 검토'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('today-approval-closed-notice')),
      findsOneWidget,
    );
    expect(find.textContaining('해외 휴장일'), findsOneWidget);
    expect(
      find.text(preventKoreanOrphanWrap('LOC 매수 최종\u00a0확인')),
      findsNothing,
    );
    expect(kisRepository.orderableCount, 0);
    expect(kisRepository.submitCount, 0);
  });

  testWidgets('Today real BUY approval falls back to SOXL canonical exchange', (
    tester,
  ) async {
    final kisRepository = _LiveTicketGateway();
    await _showLiveTicket(tester, kisRepository);
    await _openLiveTicket(tester);
    expect(find.text('AMEX'), findsWidgets);
    expect(find.text('****0000'), findsWidgets);
    await tester.tap(find.text('실전 LOC 매수 제출'));
    await tester.pumpAndSettle();

    expect(kisRepository.orderableCount, 1);
    expect(kisRepository.submitCount, 1);
    expect(kisRepository.lastApproval, isNotNull);
    expect(kisRepository.lastExchange, 'AMEX');
    expect(kisRepository.lastApproval?.operatingLineId, 'buy:20261113');
    expect(kisRepository.lastApproval?.operatingCheckpointId, 'synthetic');
    expect(find.textContaining('리얼 주문 차단'), findsNothing);
  });

  testWidgets('실제 주문표와 수량이 다르면 검토 전에 원장 확인을 안내한다', (tester) async {
    final gateway = _LiveTicketGateway();
    await _showLiveTicket(
      tester,
      gateway,
      overrides: [
        dongpaOperatingPreviewProvider.overrideWith(
          (_) async => sampleOperatingPreview(qty: 47),
        ),
      ],
    );
    expect(find.textContaining('후보 1건이 실제 원장과 다릅니다'), findsOneWidget);
    expect(find.text('실제 원장 확인'), findsOneWidget);
    expect(find.text('주문 검토'), findsNothing);
    expect(gateway.orderableCount, 0);
    expect(gateway.submitCount, 0);
  });

  testWidgets('주문 가능 금액 조회 오류는 내부 응답을 노출하지 않는다', (tester) async {
    final gateway = _LiveTicketGateway();
    gateway.buyingPower = () async => throw StateError('private-broker-detail');
    await _showLiveTicket(tester, gateway);
    await _openLiveTicket(tester);
    await tester.tap(find.text('실전 LOC 매수 제출'));
    await tester.pumpAndSettle();
    expect(find.textContaining('조회에 실패해 전송하지 않았습니다'), findsOneWidget);
    expect(find.textContaining('private-broker-detail'), findsNothing);
    expect(gateway.submitCount, 0);
  });

  for (final change in [
    '금액 조정',
    '후보 누락',
    '다른 계좌',
    '실제 주문표',
    '백그라운드',
    '2분 만료',
  ]) {
    testWidgets('확인창이 열린 동안 $change 발생 시 다시 확인하고 전송하지 않는다', (tester) async {
      final gateway = _LiveTicketGateway();
      final container = await _showLiveTicket(tester, gateway);
      await _openLiveTicket(tester);
      switch (change) {
        case '금액 조정':
          container.read(sampleBudgetProvider.notifier).state = 500;
        case '후보 누락':
          container.read(sampleMissingPlanProvider.notifier).state = true;
        case '다른 계좌':
          container.read(sampleAccountProvider.notifier).state = 'other-sample';
        case '실제 주문표':
          container.invalidate(dongpaOperatingPreviewProvider);
        case '백그라운드':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        case '2분 만료':
          await tester.pump(const Duration(minutes: 2));
      }
      await tester.pumpAndSettle();
      expect(find.text('실전 LOC 매수 제출'), findsNothing);
      expect(find.textContaining('전송하지 않았습니다'), findsOneWidget);
      expect(find.text('취소'), findsOneWidget);
      expect(gateway.orderableCount, 0);
      expect(gateway.submitCount, 0);
    });
  }

  testWidgets('수량이 같아도 실제 원장일이 직전 거래일과 다르면 보류한다', (tester) async {
    final gateway = _LiveTicketGateway();
    await _showLiveTicket(
      tester,
      gateway,
      overrides: [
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
            basisAsOf: '20261110',
          ),
        ),
      ],
    );
    expect(find.textContaining('원장의 기준일'), findsOneWidget);
    expect(find.text('실제 원장 확인'), findsOneWidget);
    expect(find.text('주문 검토'), findsNothing);
    expect(gateway.orderableCount, 0);
    expect(gateway.submitCount, 0);
  });

  for (final halted in [true, false]) {
    testWidgets('${halted ? 'HALT' : '접수 미확인'} 사유와 기록 확인 경로를 승인 전 표시한다', (
      tester,
    ) async {
      final gateway = _LiveTicketGateway();
      final unknown = TrackedOrder(
        id: 'no-receipt',
        phase: OrderPhase.submitted,
        method: 'LOC',
        side: OrderSide.buy,
        qty: 2,
        price: 41,
        createdAt: sampleNow,
        tradingDate: '20261113',
        symbol: 'SOXL',
        exchange: 'AMEX',
        strategyId: 'dongpa_soxl',
      );
      await _showLiveTicket(tester, gateway, halted: halted, orders: [unknown]);
      expect(
        find.textContaining(halted ? 'HALT 발동' : '접수 미확인 1건'),
        findsOneWidget,
      );
      expect(find.text('주문 기록 확인'), findsOneWidget);
      expect(find.text('주문 검토'), findsNothing);
      expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '보류'))
            .onPressed,
        isNull,
      );
      expect(gateway.submitCount, 0);
    });
  }

  testWidgets('USD 조회 도중 계획 수량이 바뀌면 확인한 수량도 변경한 수량도 보내지 않는다', (tester) async {
    final gateway = _LiveTicketGateway();
    final result = Completer<OrderableAmount>();
    gateway.buyingPower = () => result.future;
    final container = await _showLiveTicket(tester, gateway);
    await _openLiveTicket(tester);
    await tester.tap(find.text('실전 LOC 매수 제출'));
    await tester.pump();
    expect(gateway.orderableCount, 1);
    container.read(sampleBudgetProvider.notifier).state = 500;
    await tester.pump();
    result.complete(
      const OrderableAmount(
        currency: 'USD',
        orderableAmountUsd: 9000,
        maxOrderableQty: 200,
        exchangeRate: 1300,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('조정 수량'), findsWidgets);
    expect(gateway.submitCount, 0);
  });

  testWidgets('제출 전 주문가능금액 조회 중 백그라운드로 전환하면 복귀 후에도 전송하지 않는다', (tester) async {
    final gateway = _LiveTicketGateway();
    final result = Completer<OrderableAmount>();
    gateway.buyingPower = () => result.future;
    await _showLiveTicket(tester, gateway);
    await _openLiveTicket(tester);
    await tester.tap(find.text('실전 LOC 매수 제출'));
    await tester.pump();
    expect(gateway.orderableCount, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    result.complete(
      const OrderableAmount(
        currency: 'USD',
        orderableAmountUsd: 9000,
        maxOrderableQty: 200,
        exchangeRate: 1300,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('앱 사용이 중단'), findsOneWidget);
    expect(gateway.submitCount, 0);
  });

  for (final offer in [
    ('KRW', 10000.0),
    ('USD', 1977.59),
    ('USD', double.nan),
  ]) {
    testWidgets('주문 가능 수량만 충분한 경우 거부 $offer', (tester) async {
      final gateway = _LiveTicketGateway();
      gateway.buyingPower = () async => OrderableAmount(
        currency: offer.$1,
        orderableAmountUsd: offer.$2,
        maxOrderableQty: 200,
        exchangeRate: 1300,
      );
      await _showLiveTicket(tester, gateway);
      await _openLiveTicket(tester);
      await tester.tap(find.text('실전 LOC 매수 제출'));
      await tester.pumpAndSettle();
      expect(find.textContaining('USD'), findsWidgets);
      expect(gateway.orderableCount, 1);
      expect(gateway.submitCount, 0);
    });
  }

  testWidgets('작은 화면과 큰 글자에서도 실전 주문 환경과 취소를 확인할 수 있다', (tester) async {
    final gateway = _LiveTicketGateway();
    await _showLiveTicket(tester, gateway, scale: 1.75);
    await _openLiveTicket(tester);
    expect(find.text('실전 LOC 매수 제출'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(gateway.orderableCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Today does not compare unsent simulated plans to mock pending', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          accountSnapshotProvider.overrideWith(
            (ref) async => _mismatchedAccountSnapshot,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    final detailTile = find.textContaining('전체 보기 · 주문/경고/포지션/체결');
    await tester.ensureVisible(detailTile);
    await tester.tap(detailTile);
    await tester.pumpAndSettle();

    expect(find.text('브로커 체크리스트'), findsOneWidget);
    expect(find.text('KIS 미체결 주문 대사 불일치'), findsNothing);
    expect(find.textContaining('미전송 주문 후보'), findsWidgets);
  });

  testWidgets(
    'Today shows real-account reconciliation mismatch banner when holding/pending diverge',
    (tester) async {
      final observed = DateTime.utc(2026, 5, 18, 1, 30); // Sunday evening ET
      var now = observed;
      final current = AccountSnapshot(
        environment: 'real',
        fetchedAt: observed,
        balance: _realMismatchedAccountSnapshot.balance,
        pendingOrders: _realMismatchedAccountSnapshot.pendingOrders,
        filledOrders: const [],
      );
      final journal = [
        TrackedOrder(
          id: 'test',
          phase: OrderPhase.submitted,
          method: 'LOC',
          side: OrderSide.buy,
          qty: 3,
          price: 34,
          createdAt: observed,
          orderNo: 'sample-1',
          tradingDate: '20260517',
          strategyId: 'dongpa_soxl',
        ),
      ];
      Future<List<TrackedOrder>> Function() read = () async => journal;
      await tester.binding.setSurfaceSize(const Size(800, 4200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            orderClockProvider.overrideWithValue(() => now),
            trackedOrdersProvider.overrideWith((_) => read()),
            haltTrippedProvider.overrideWith((_) async => false),
            unknownOrderResolutionProvider.overrideWith((_) async {}),
            lastReconcileReportProvider.overrideWith(
              (_) => ReconcileReport(
                asOf: observed,
                findings: const [],
                changeSummary: (
                  previousAt: null,
                  newOrIncreasedFills: 0,
                  pending: 1,
                ),
              ),
            ),
            dongpaAccountReconciliationProvider.overrideWith(
              (ref) async => const DongpaAccountReconciliation(
                localHoldingQty: 38,
                accountHoldingQty: 0,
                holdingQtyDiff: -38,
                localOrderCount: 1,
                accountPendingOrderCount: 0,
                matchedOrderCount: 0,
                pendingOrderDiff: -1,
                assetDiff: 0,
                assetsCompared: false,
              ),
            ),
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            accountSnapshotProvider.overrideWith((ref) async => current),
            kisConfigProvider.overrideWith(
              (ref) async => const KisConfig(
                environment: 'real',
                appkey: 'appkey',
                appsecret: 'secret',
                accountNo: '12345678',
                accountProductCode: '01',
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey('today-dongpa-reconciliation-mismatch-banner'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('실계좌 불일치'), findsOneWidget);
      expect(find.textContaining('미체결'), findsWidgets);
      expect(find.text('미국 2026-05-17 동파 주문'), findsOneWidget);
      expect(find.text('주문 원장에 1건 기록'), findsOneWidget);
      expect(find.textContaining('최근 계좌 대사 ·'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TodayTab)),
        listen: false,
      );
      final changed = Completer<List<TrackedOrder>>();
      read = () => changed.future;
      container.invalidate(trackedOrdersProvider);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      void noComparison() {
        expect(find.textContaining('실계좌 불일치'), findsNothing);
        expect(find.textContaining('최근 계좌 대사 ·'), findsNothing);
        expect(find.text('계좌 대사 차이 확인'), findsNothing);
      }

      noComparison();
      expect(find.text('주문 원장에 1건 기록'), findsNothing);
      changed.completeError(StateError('ledger unavailable'));
      await tester.pumpAndSettle();
      noComparison();
      expect(find.text('주문 원장 조회 실패'), findsOneWidget);
      read = () async => journal;
      container.invalidate(trackedOrdersProvider);
      await tester.pumpAndSettle();
      expect(find.textContaining('실계좌 불일치'), findsOneWidget);
      expect(find.textContaining('최근 계좌 대사 ·'), findsOneWidget);
      now = observed.add(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      noComparison();
      expect(find.text('계좌 대사 근거 확인 필요'), findsOneWidget);
      expect(find.text('주문 원장에 1건 기록'), findsOneWidget);
    },
  );

  testWidgets(
    'Today does not show fake real-account holding/pending deltas without actual basis',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            dongpaAccountReconciliationProvider.overrideWith(
              (ref) async => null,
            ),
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            accountSnapshotProvider.overrideWith(
              (ref) async => _realMismatchedAccountSnapshot,
            ),
            kisConfigProvider.overrideWith(
              (ref) async => const KisConfig(
                environment: 'real',
                appkey: 'appkey',
                appsecret: 'secret',
                accountNo: '12345678',
                accountProductCode: '01',
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey('today-dongpa-reconciliation-mismatch-banner'),
        ),
        findsNothing,
      );
      expect(find.textContaining('실계좌 불일치'), findsNothing);
    },
  );

  testWidgets(
    'Today hides reconciliation mismatch banner when real account matches',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            accountSnapshotProvider.overrideWith(
              (ref) async => _realMatchedAccountSnapshot,
            ),
            kisConfigProvider.overrideWith(
              (ref) async => const KisConfig(
                environment: 'real',
                appkey: 'appkey',
                appsecret: 'secret',
                accountNo: '12345678',
                accountProductCode: '01',
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey('today-dongpa-reconciliation-mismatch-banner'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Today hides reconciliation mismatch banner in mock environment',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            accountSnapshotProvider.overrideWith(
              (ref) async => _mismatchedAccountSnapshot,
            ),
            kisConfigProvider.overrideWith(
              (ref) async => const KisConfig(
                environment: 'mock',
                appkey: 'appkey',
                appsecret: 'secret',
                accountNo: '12345678',
                accountProductCode: '01',
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey('today-dongpa-reconciliation-mismatch-banner'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets('Today runbook warns when price data is missing', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithoutMarketData(),
          ),
          accountSnapshotProvider.overrideWith((ref) async => null),
          kisConfigProvider.overrideWith((ref) async => null),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayTab())),
      ),
    );
    await tester.pumpAndSettle();

    await _revealToday(tester, find.text('운영 절차 확인'));
    await tester.tap(find.text('운영 절차 확인'));
    await tester.pumpAndSettle();
    expect(find.text('운영 단계'), findsOneWidget);
    expect(find.text('가격 데이터 확인 필요'), findsOneWidget);
    expect(find.text('운용 원장 대사 미확인'), findsOneWidget);
    expect(find.text('계산된 주문 후보 없음'), findsOneWidget);
    expect(find.text('확인 필요 2개 · 검토 0개'), findsOneWidget);

    final detail = find.textContaining('자산 상세 · 시즌 요약 · 수량 계산 근거');
    await _revealToday(tester, detail);
    await tester.tap(detail);
    await tester.pumpAndSettle();
    // 가격 상세는 참고에서 열고, 데이터 확인으로 이동할 수 있다.
    expect(
      find.byKey(const ValueKey('today-soxl-price-missing-jump')),
      findsOneWidget,
    );
    // 계좌 스냅샷이 없을 때 자산 현황 안내도 계좌 탭으로 점프할 수 있다.
    expect(
      find.byKey(const ValueKey('today-asset-summary-no-account')),
      findsOneWidget,
    );
  });

  testWidgets(
    'Today shows session checklist card with active slot on a trading day',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 3400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final checklistStore = _InMemorySessionChecklistStore();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            orderClockProvider.overrideWithValue(
              () => DateTime.utc(2026, 6, 9, 13),
            ),
            // 2026-06-09(화, 거래일) 09:00 ET(프리마켓 슬롯) — UTC 13:00.
            dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 13)),
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            accountSnapshotProvider.overrideWith(
              (ref) async => _matchedAccountSnapshot,
            ),
            kisConfigProvider.overrideWith((ref) async => null),
            sessionChecklistStoreProvider.overrideWithValue(checklistStore),
            dailyPerformanceStoreProvider.overrideWithValue(
              const _EmptyDailyPerformanceStore(),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('today-session-checklist-card'));
      await tester.scrollUntilVisible(
        card,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(card, findsOneWidget);
      expect(find.text('0 / 7 완료'), findsOneWidget);
      expect(find.text('잔고/포지션 리프레시'), findsOneWidget);
      expect(find.text('LOC/MOC 제출 데드라인'), findsOneWidget);
      // 프리마켓 슬롯 항목만 '지금' 배지가 붙는다.
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey(
              'today-session-checklist-item-refresh_balance_position',
            ),
          ),
          matching: find.text('지금'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey(
              'today-session-checklist-item-loc_moc_submit_deadline',
            ),
          ),
          matching: find.text('지금'),
        ),
        findsNothing,
      );

      await tester.tap(
        find.descendant(
          of: find.byKey(
            const ValueKey(
              'today-session-checklist-item-refresh_balance_position',
            ),
          ),
          matching: find.byType(Checkbox),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 / 7 완료'), findsOneWidget);
      expect(await checklistStore.loadDone('2026-06-09'), {
        'refresh_balance_position',
      });
    },
  );

  testWidgets(
    'Today hides session checklist card on a market holiday/weekend',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            orderClockProvider.overrideWithValue(
              () => DateTime.utc(2026, 6, 13, 14),
            ),
            // 2026-06-13(토) — 주말이라 체크리스트 자체가 없다.
            dongpaNowProvider.overrideWith(
              (_) => DateTime.utc(2026, 6, 13, 14),
            ),
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            accountSnapshotProvider.overrideWith(
              (ref) async => _matchedAccountSnapshot,
            ),
            kisConfigProvider.overrideWith((ref) async => null),
            sessionChecklistStoreProvider.overrideWithValue(
              _InMemorySessionChecklistStore(),
            ),
            dailyPerformanceStoreProvider.overrideWithValue(
              const _EmptyDailyPerformanceStore(),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('today-session-checklist-card')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Today blocks approval when bigloop coordinator suppresses the line',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final kisRepository = _FakeKisRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            _testAccountScope,
            dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
            // 돌파 루프가 같은 종목(SOXL)에 반대방향(매도) 주문을 내면
            // OrderCoordinator가 동파 매수를 당일 억제 대상으로 판정한다
            // (DEC-7/DEC-9 — 자전거래 방지, §10.1).
            breakoutStateProvider.overrideWith(
              (ref) async => const BreakoutState(
                rows: [],
                orderLines: [
                  BreakoutOrderLine(
                    orderType: 'MOC 매도',
                    price: 45,
                    qty: 2,
                    reason: '테스트 채널 이탈',
                    sourceDate: '2026-06-08',
                  ),
                ],
                holdingQty: 0,
                unitCount: 0,
                avgEntryPrice: 0,
                stopPrice: 0,
                cashBalance: 10000,
                evaluationAmount: 0,
                totalAssets: 10000,
                totalRealizedPnl: 0,
                tradeCount: 0,
                stopLossCount: 0,
              ),
            ),
            bondSgovConfigProvider.overrideWith(
              (ref) async => const BondSgovConfig(),
            ),
            bondSgovStateProvider.overrideWith(
              (ref) async => const BondSgovState(
                holdingQty: 0,
                avgCost: 0,
                evaluationAmount: 0,
                totalDividends: 0,
                orderLines: [],
              ),
            ),
            // 큰루프 coordinator가 이제 bond_ief/gold_gld도 함께 조회한다
            // 실제 스토어(파일 I/O)를
            // 그대로 두면 위젯 테스트의 pumpAndSettle이 완결을 놓쳐
            // fail-open으로 새어나간다. bond_sgov와 동일하게 빈 상태로
            // 오버라이드한다.
            bondIefConfigProvider.overrideWith(
              (ref) async => const BondIefConfig(),
            ),
            bondIefStateProvider.overrideWith(
              (ref) async => const BondIefState(
                holdingQty: 0,
                avgCost: 0,
                evaluationAmount: 0,
                totalDividends: 0,
                orderLines: [],
              ),
            ),
            goldGldConfigProvider.overrideWith(
              (ref) async => const GoldGldConfig(),
            ),
            goldGldStateProvider.overrideWith(
              (ref) async => const GoldGldState(
                holdingQty: 0,
                avgCost: 0,
                evaluationAmount: 0,
                orderLines: [],
              ),
            ),
            // 큰루프 coordinator가 이제 dongpa_tqqq(M4 위험 슬리브 다변화)도
            // 함께 조회한다 — 동일 이유로 빈 상태 오버라이드.
            dongpaTqqqConfigProvider.overrideWith(
              (ref) async => DongpaConfig.defaultConfig,
            ),
            dongpaTqqqStateProvider.overrideWith(
              (ref) async => DongpaState(
                records: const [],
                prices: const [],
                currentMode: 'SF',
                currentCapital: 10000,
                totalRealizedPnl: 0,
                holdingQty: 0,
                cashBalance: 10000,
                totalAssets: 10000,
                boardSummary: const DongpaBoardSummary(
                  assetPnlRate: 0,
                  openPositionCount: 0,
                  pendingPositionCount: 0,
                  todayStopLossCount: 0,
                  totalHoldQty: 0,
                  totalBuyAmount: 0,
                ),
                mobileSummary: const DongpaMobileSummary(
                  season: 1,
                  buyCount: 0,
                  stopLossCount: 0,
                  seasonRealizedPnl: 0,
                  seasonRealizedBuyPnlRate: 0,
                  seasonRealizedCapitalPnlRate: 0,
                  unrealizedPnl: 0,
                  unrealizedBuyPnlRate: 0,
                  unrealizedCapitalPnlRate: 0,
                ),
                mobileView: const DongpaMobileView(
                  asOfDate: '',
                  previousTradingDate: '',
                  season: 1,
                  tradingDay: 0,
                  holdingQty: 0,
                  orderCards: [],
                  pendingPositions: [],
                  yesterdayFills: [],
                  seasonSummary: DongpaMobileSummary(
                    season: 1,
                    buyCount: 0,
                    stopLossCount: 0,
                    seasonRealizedPnl: 0,
                    seasonRealizedBuyPnlRate: 0,
                    seasonRealizedCapitalPnlRate: 0,
                    unrealizedPnl: 0,
                    unrealizedBuyPnlRate: 0,
                    unrealizedCapitalPnlRate: 0,
                  ),
                  cumulativeSummary: DongpaCumulativeSummary(
                    totalRealizedPnl: 0,
                    unrealizedPnl: 0,
                    totalAssets: 10000,
                    assetPnlRate: 0,
                  ),
                ),
                orderLines: const [],
                mergedOrderLines: const [],
                weekModes: const [],
              ),
            ),
            accountSnapshotProvider.overrideWith(
              (ref) async => _matchedAccountSnapshotWithoutPendingOrders,
            ),
            kisConfigProvider.overrideWith(
              (ref) async => const KisConfig(
                environment: 'real',
                appkey: 'appkey',
                appsecret: 'secret',
                accountNo: '12345678',
                accountProductCode: '01',
              ),
            ),
            kisRepositoryProvider.overrideWith((ref) async => kisRepository),
            strategyRunStatesProvider.overrideWith((ref) async => const []),
            protectionSettingsProvider.overrideWith(
              (ref) async => ProtectionSettings.defaults,
            ),
            dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
          ],
          child: const MaterialApp(home: Scaffold(body: TodayTab())),
        ),
      );
      await tester.pumpAndSettle();

      const approveKey = ValueKey(
        'today-approval-approve-0-BUY_LOC-2026-05-15-42.5-3',
      );
      await tester.ensureVisible(find.byKey(approveKey));
      await tester.tap(find.byKey(approveKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('자전거래 방지'), findsWidgets);
      expect(kisRepository.submitCount, 0);
    },
  );

  testWidgets('Today의 큰루프 조정 미리보기 카드를 탭하면 운용 탭(branch 4)으로 이동한다', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    GoRouter buildRouter() => GoRouter(
      initialLocation: '/today',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => shell,
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/today',
                  builder: (context, state) => const Scaffold(body: TodayTab()),
                ),
              ],
            ),
            for (final path in ['/b1', '/b2', '/b3'])
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: path,
                    builder: (context, state) => const SizedBox.shrink(),
                  ),
                ],
              ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/operations',
                  builder: (context, state) => const Center(
                    child: Text(
                      'operations-branch-placeholder',
                      key: ValueKey('operations-branch-placeholder'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          _testAccountScope,
          dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
          // 돌파 루프가 같은 종목(SOXL)에 반대방향(매도) 주문을 내면
          // OrderCoordinator가 동파 매수를 당일 억제 대상으로 판정해
          // bigloopCoordinationProvider의 suppressedLines가 채워진다 —
          // 큰루프 조정 미리보기 카드가 보이려면 이 조건이 필요하다.
          breakoutStateProvider.overrideWith(
            (ref) async => const BreakoutState(
              rows: [],
              orderLines: [
                BreakoutOrderLine(
                  orderType: 'MOC 매도',
                  price: 45,
                  qty: 2,
                  reason: '테스트 채널 이탈',
                  sourceDate: '2026-06-08',
                ),
              ],
              holdingQty: 0,
              unitCount: 0,
              avgEntryPrice: 0,
              stopPrice: 0,
              cashBalance: 10000,
              evaluationAmount: 0,
              totalAssets: 10000,
              totalRealizedPnl: 0,
              tradeCount: 0,
              stopLossCount: 0,
            ),
          ),
          bondSgovConfigProvider.overrideWith(
            (ref) async => const BondSgovConfig(),
          ),
          bondSgovStateProvider.overrideWith(
            (ref) async => const BondSgovState(
              holdingQty: 0,
              avgCost: 0,
              evaluationAmount: 0,
              totalDividends: 0,
              orderLines: [],
            ),
          ),
          // 큰루프 coordinator가 이제 bond_ief/gold_gld도 함께 조회한다
          // 실제 스토어(파일 I/O)를
          // 그대로 두면 위젯 테스트의 pumpAndSettle이 완결을 놓쳐
          // fail-open으로 새어나간다. bond_sgov와 동일하게 빈 상태로
          // 오버라이드한다.
          bondIefConfigProvider.overrideWith(
            (ref) async => const BondIefConfig(),
          ),
          bondIefStateProvider.overrideWith(
            (ref) async => const BondIefState(
              holdingQty: 0,
              avgCost: 0,
              evaluationAmount: 0,
              totalDividends: 0,
              orderLines: [],
            ),
          ),
          goldGldConfigProvider.overrideWith(
            (ref) async => const GoldGldConfig(),
          ),
          goldGldStateProvider.overrideWith(
            (ref) async => const GoldGldState(
              holdingQty: 0,
              avgCost: 0,
              evaluationAmount: 0,
              orderLines: [],
            ),
          ),
          // 큰루프 coordinator가 이제 dongpa_tqqq(M4 위험 슬리브 다변화)도
          // 함께 조회한다 — 동일 이유로 빈 상태 오버라이드.
          dongpaTqqqConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          dongpaTqqqStateProvider.overrideWith(
            (ref) async => DongpaState(
              records: const [],
              prices: const [],
              currentMode: 'SF',
              currentCapital: 10000,
              totalRealizedPnl: 0,
              holdingQty: 0,
              cashBalance: 10000,
              totalAssets: 10000,
              boardSummary: const DongpaBoardSummary(
                assetPnlRate: 0,
                openPositionCount: 0,
                pendingPositionCount: 0,
                todayStopLossCount: 0,
                totalHoldQty: 0,
                totalBuyAmount: 0,
              ),
              mobileSummary: const DongpaMobileSummary(
                season: 1,
                buyCount: 0,
                stopLossCount: 0,
                seasonRealizedPnl: 0,
                seasonRealizedBuyPnlRate: 0,
                seasonRealizedCapitalPnlRate: 0,
                unrealizedPnl: 0,
                unrealizedBuyPnlRate: 0,
                unrealizedCapitalPnlRate: 0,
              ),
              mobileView: const DongpaMobileView(
                asOfDate: '',
                previousTradingDate: '',
                season: 1,
                tradingDay: 0,
                holdingQty: 0,
                orderCards: [],
                pendingPositions: [],
                yesterdayFills: [],
                seasonSummary: DongpaMobileSummary(
                  season: 1,
                  buyCount: 0,
                  stopLossCount: 0,
                  seasonRealizedPnl: 0,
                  seasonRealizedBuyPnlRate: 0,
                  seasonRealizedCapitalPnlRate: 0,
                  unrealizedPnl: 0,
                  unrealizedBuyPnlRate: 0,
                  unrealizedCapitalPnlRate: 0,
                ),
                cumulativeSummary: DongpaCumulativeSummary(
                  totalRealizedPnl: 0,
                  unrealizedPnl: 0,
                  totalAssets: 10000,
                  assetPnlRate: 0,
                ),
              ),
              orderLines: const [],
              mergedOrderLines: const [],
              weekModes: const [],
            ),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshotWithoutPendingOrders,
          ),
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'real',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          strategyRunStatesProvider.overrideWith((ref) async => const []),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
          dongpaNowProvider.overrideWith((_) => DateTime.utc(2026, 6, 9, 14)),
        ],
        child: MaterialApp.router(routerConfig: buildRouter()),
      ),
    );
    await tester.pumpAndSettle();

    final cardTap = find.byKey(const ValueKey('bigloop-coordination-card-tap'));
    expect(cardTap, findsOneWidget);
    expect(
      find.byKey(const ValueKey('operations-branch-placeholder')),
      findsNothing,
    );

    await tester.ensureVisible(cardTap);
    await tester.tap(cardTap);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('operations-branch-placeholder')),
      findsOneWidget,
    );
  });
}
