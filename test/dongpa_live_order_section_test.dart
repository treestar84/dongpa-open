import 'support/dated_mock_order.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
// DongpaLiveOrderSection 단독 위젯 테스트(운용 탭 재설계 실행 순서 G단계). 옛
// operations_tab_test.dart에 있던 라이브 게이트→후보 선택→제출→로그, 취소,
// 실패/재시도, 동파 운용 시작/재시작/중단 플로우를 이 위젯 단독 마운트로
// 옮겼다 — StrategyDetailScreen 전체를 끌고 오지 않아 더 빠르고 이 서브시스템에
// 집중된 커버리지를 제공한다.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa/dongpa_price_store.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/data/kis/mock_submit_history_store.dart';
import 'package:trade_bot/data/repositories/dongpa_config_repository.dart';
import 'package:trade_bot/data/repositories/notification_settings_repository.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/config/notification_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';
import 'package:trade_bot/presentation/operations/dongpa_live_order_section.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/notification_provider.dart';
import 'package:trade_bot/providers/protection_provider.dart';

class _FakeDongpaConfigRepository extends DongpaConfigRepository {
  _FakeDongpaConfigRepository(this.config);

  DongpaConfig config;

  @override
  Future<DongpaConfig?> load() async => config;

  @override
  Future<void> save(DongpaConfig config) async {
    this.config = config;
  }
}

class _FakeDongpaPriceStore extends DongpaPriceStore {
  _FakeDongpaPriceStore(this.data);

  DongpaPriceData data;

  @override
  Future<DongpaPriceData?> load() async => data;

  @override
  Future<void> save(DongpaPriceData data) async {
    this.data = data;
  }
}

class _FakeDongpaMarketDataFetcher extends DongpaMarketDataFetcher {
  String? lastExistingSimCutoff;

  @override
  Future<DongpaPriceData> fetchPriceData({
    required DateTime startDate,
    String? existingSimCutoff,
  }) async {
    lastExistingSimCutoff = existingSimCutoff;
    return DongpaPriceData(
      prices: const [('2026-05-18', 44)],
      rsiPrices: const [('2026-05-15', 34), ('2026-05-22', 37)],
      symbolPrices: const {
        'SOXL': [('2026-05-18', 44)],
      },
      fetchedAt: '2026-05-18T00:00:00Z',
      simCutoff: existingSimCutoff,
    );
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

  _FakeKisRepository({this.failFirstSubmit = false}) : super();

  @override
  String get accountNo => '12345678';

  final bool failFirstSubmit;
  int submitCount = 0;
  int cancelCount = 0;
  String? pendingDay;
  String? lastSymbol;
  String? lastExchange;
  String? lastSide;
  String? lastQty;
  String? lastPrice;
  String? lastMethod;
  String? lastCancelOrderNo;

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
    if (failFirstSubmit && submitCount == 1) {
      throw Exception('mock submit failed');
    }
    return OrderSubmitResult(
      orderNo: 'ORD$submitCount',
      orderTime: submitCount == 1 ? '101500' : '101501',
    );
  }

  @override
  Future<List<PendingOrder>> getPendingOrders() async => [
    PendingOrder(
      orderNo: 'ORD$submitCount',
      symbol: lastSymbol!,
      exchange: lastExchange!,
      side: lastSide!,
      qty: lastQty!,
      remainingQty: '4',
      price: double.parse(lastPrice!),
      orderTime: '101501',
      tradingDate: pendingDay,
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
    expect(qty, '4', reason: 'cancel only the latest unfilled quantity');
    cancelCount++;
    lastCancelOrderNo = orderNo;
    return CancelResult(
      cancelOrderNo: 'CXL$cancelCount',
      originalOrderNo: orderNo,
    );
  }
}

class _FakeKisMockSubmitHistoryStore extends KisMockSubmitHistoryStore {
  final List<KisMockSubmitHistoryEntry> entries = [];

  @override
  Future<List<KisMockSubmitHistoryEntry>> load() async => List.of(entries);

  @override
  Future<List<KisMockSubmitHistoryEntry>> append(
    KisMockSubmitHistoryEntry entry, {
    int limit = 50,
  }) async {
    entries.insert(0, entry);
    return List.of(entries);
  }
}

class _FakeStrategySettingsStore extends StrategySettingsStore {
  List<StrategyRunState> runStates = defaultRunStates();
  List<StrategyRunState>? savedRunStates;

  @override
  Future<List<StrategyAllocation>> loadAllocations({
    required double totalCapital,
  }) async => defaultAllocations(totalCapital);

  @override
  Future<void> saveAllocations(List<StrategyAllocation> allocations) async {}

  @override
  Future<List<StrategyRunState>> loadRunStates() async => List.of(runStates);

  @override
  Future<void> saveRunStates(List<StrategyRunState> states) async {
    savedRunStates = List.of(states);
    runStates = List.of(states);
  }

  @override
  Future<FormulaRoutePolicy> loadFormulaRoutePolicy() async =>
      defaultFormulaRoutePolicy();

  @override
  Future<void> saveFormulaRoutePolicy(FormulaRoutePolicy policy) async {}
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

const _priceData = DongpaPriceData(
  prices: [('2026-05-14', 40), ('2026-05-15', 42)],
  rsiPrices: [('2026-05-08', 55), ('2026-05-15', 34)],
  symbolPrices: {
    'TQQQ': [('2026-05-15', 70)],
  },
  fetchedAt: '2026-05-16T00:00:00Z',
  simCutoff: '2026-05-15',
);

DongpaState _stateWithOrders() {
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
  return DongpaState(
    records: const [],
    prices: [PriceBar(date: DateTime(2026, 5, 15), close: 43)],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 10,
    cashBalance: 9580,
    totalAssets: 10010,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0,
      openPositionCount: 0,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 420,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '',
      previousTradingDate: '',
      season: 1,
      tradingDay: 0,
      holdingQty: 10,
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
    orderLines: const [
      DongpaOrderLine(
        orderType: 'SELL_LOC',
        price: 45,
        qty: 10,
        sourceDate: '2026-05-15',
        reservationDate: '2026-06-14',
        stopLossDate: '2026-06-15',
      ),
    ],
    mergedOrderLines: const [],
    weekModes: const [],
    fetchedAt: '2026-05-16T00:00:00Z',
    lastPriceDate: '2026-05-15',
  );
}

final _accountSnapshot = AccountSnapshot(
  environment: 'mock',
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: const AccountBalance(
    cashUsd: 9580,
    totalEvalUsd: 430,
    unrealizedPnlUsd: 10,
    positions: [],
  ),
  pendingOrders: const [],
  filledOrders: const [],
);

class _Fixtures {
  _Fixtures({bool failFirstSubmit = false, List<StrategyRunState>? runStates})
    : repository = _FakeDongpaConfigRepository(DongpaConfig.defaultConfig),
      priceStore = _FakeDongpaPriceStore(_priceData),
      fetcher = _FakeDongpaMarketDataFetcher(),
      kisRepository = _FakeKisRepository(failFirstSubmit: failFirstSubmit),
      mockSubmitHistoryStore = _FakeKisMockSubmitHistoryStore(),
      notificationRepo = _FakeNotificationSettingsRepository(),
      strategySettingsStore = _FakeStrategySettingsStore()
        ..runStates =
            runStates ??
            const [
              StrategyRunState(
                strategyId: 'dongpa_soxl',
                mode: 'operating',
                notes: [],
              ),
            ];

  final _FakeDongpaConfigRepository repository;
  final _FakeDongpaPriceStore priceStore;
  final _FakeDongpaMarketDataFetcher fetcher;
  final _FakeKisRepository kisRepository;
  final _FakeKisMockSubmitHistoryStore mockSubmitHistoryStore;
  final _FakeNotificationSettingsRepository notificationRepo;
  final _FakeStrategySettingsStore strategySettingsStore;

  List<Override> overrides() => [
    ...datedMockOrder(),
    confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
    dongpaConfigRepositoryProvider.overrideWithValue(repository),
    dongpaPriceStoreProvider.overrideWithValue(priceStore),
    dongpaMarketDataFetcherProvider.overrideWithValue(fetcher),
    strategySettingsStoreProvider.overrideWithValue(strategySettingsStore),
    notificationSettingsRepositoryProvider.overrideWithValue(notificationRepo),
    dongpaPriceDataProvider.overrideWith(
      (ref) async => (await priceStore.load())!,
    ),
    dongpaStateProvider.overrideWith((ref) async => _stateWithOrders()),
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
    kisMockSubmitHistoryStoreProvider.overrideWithValue(mockSubmitHistoryStore),
    accountSnapshotProvider.overrideWith((ref) async => _accountSnapshot),
    protectionSettingsProvider.overrideWith(
      (ref) async => ProtectionSettings.defaults,
    ),
  ];
}

Future<void> _pumpSection(
  WidgetTester tester,
  _Fixtures fixtures, {
  Size surfaceSize = const Size(800, 2200),
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: fixtures.overrides(),
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: DongpaLiveOrderSection()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(tz.initializeTimeZones);
  // The widget test binding has no initial lifecycle event.
  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );
  setUp(() {
    // 인증(로컬 인증) 채널을 항상 성공으로 mock — 게이트 오픈에 필요.
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/local_auth'),
          (call) async {
            if (call.method == 'isDeviceSupported') return true;
            if (call.method == 'authenticate') return true;
            return null;
          },
        );
  });

  tearDown(() {
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/local_auth'),
          null,
        );
  });

  testWidgets(
    'pasted quantities and grouped prices retain their full value through approval',
    (t) async {
      await _pumpSection(t, _Fixtures());
      await t.tap(find.byKey(const ValueKey('live-gate-switch')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('live-order-candidate-select')));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('SOXL 매도 LOC').last);
      await t.pumpAndSettle();
      Finder field(String hint) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == hint,
      );
      final approval = find.byKey(const ValueKey('live-order-submit'));
      Future<void> enter(String hint, String value) async {
        final f = field(hint);
        await t.ensureVisible(f);
        await t.enterText(f, value);
        await t.pump();
        expect(t.widget<TextField>(f).controller!.text, value);
      }

      for (final invalid in ['1.5', '-1', '1,23', '1e2', '1,000,001']) {
        await enter('예: 3', invalid);
        expect(t.widget<ElevatedButton>(approval).onPressed, isNull);
      }
      await enter('예: 3', '1,000');
      for (final invalid in ['1,23.50', '-42.5', '1.2.3']) {
        await enter('예: 42.50', invalid);
        expect(t.widget<ElevatedButton>(approval).onPressed, isNull);
      }
      await enter('예: 42.50', '1,234.50');
      await t.ensureVisible(approval);
      await t.tap(approval);
      await t.pumpAndSettle();
      expect(find.text('매도 주문 확인'), findsOneWidget);
      expect(find.text('1000주'), findsOneWidget);
      expect(find.text(r'$1234.50'), findsOneWidget);
    },
  );

  testWidgets('live 게이트 열기 → 후보 선택 → 제출 → 세션 로그, 취소, 실패/재시도', (tester) async {
    final fixtures = _Fixtures(failFirstSubmit: true);
    await _pumpSection(tester, fixtures);

    expect(
      find.byKey(const ValueKey('live-dongpa-operation-status')),
      findsOneWidget,
    );
    expect(find.text('동파법으로 운용중'), findsWidgets);

    await tester.ensureVisible(find.byKey(const ValueKey('live-gate-switch')));
    await tester.tap(find.byKey(const ValueKey('live-gate-switch')));
    await tester.pumpAndSettle();

    expect(find.text('주문 입력'), findsOneWidget);
    expect(find.text('Order Prep 후보'), findsOneWidget);
    expect(find.text('수동 입력 · 직접 확인 필요'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-order-candidate-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('SOXL 매도 LOC').last);
    await tester.pumpAndSettle();

    expect(find.text('후보 기반 · LOC'), findsOneWidget);
    expect(find.text('LOC 매도 승인'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('live-order-submit')));
    await tester.tap(find.byKey(const ValueKey('live-order-submit')));
    await tester.pumpAndSettle();

    expect(find.text('매도 주문 확인'), findsOneWidget);

    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-order-manual-fallback')));
    await tester.pumpAndSettle();

    expect(find.text('수동 입력'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-order-candidate-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('SOXL 매도 LOC').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('live-order-submit')));
    await tester.tap(find.byKey(const ValueKey('live-order-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('모의 지정가 매도 제출').last);
    await tester.pumpAndSettle();

    expect(fixtures.kisRepository.submitCount, 1);
    expect(fixtures.kisRepository.lastApproval, isNotNull);
    expect(
      find.byKey(const ValueKey('live-order-failure-card')),
      findsOneWidget,
    );
    expect(find.textContaining('복구 가능한 주문 실패'), findsOneWidget);
    expect(find.textContaining('주문 처리 상태를 확인하세요'), findsWidgets);
    expect(find.textContaining('mock submit failed'), findsNothing);
    expect(find.byKey(const ValueKey('live-order-retry')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-order-retry')));
    await tester.pumpAndSettle();
    expect(find.text('매도 주문 확인'), findsOneWidget);
    await tester.tap(find.text('모의 지정가 매도 제출').last);
    await tester.pumpAndSettle();

    expect(fixtures.kisRepository.submitCount, 2);
    expect(fixtures.kisRepository.lastSymbol, 'SOXL');
    expect(fixtures.kisRepository.lastSide, 'sell');
    expect(fixtures.kisRepository.lastQty, '10');
    expect(fixtures.kisRepository.lastPrice, '45.00');
    expect(fixtures.kisRepository.lastMethod, 'LOC');
    expect(
      find.byKey(const ValueKey('live-order-session-log')),
      findsOneWidget,
    );
    expect(find.textContaining('ORD2'), findsWidgets);

    await tester.ensureVisible(
      find.byKey(const ValueKey('live-order-cancel-ORD2')),
    );
    await tester.tap(find.byKey(const ValueKey('live-order-cancel-ORD2')));
    await tester.pumpAndSettle();

    expect(find.text('주문 취소 확인'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('live-order-cancel-confirm')));
    await tester.pumpAndSettle();

    // A dated approval may not be downgraded to a date-less mock row.
    expect(fixtures.kisRepository.cancelCount, 0);
    fixtures.kisRepository.pendingDay = mockOrderDate;
    await tester.ensureVisible(
      find.byKey(const ValueKey('live-order-cancel-ORD2')),
    );
    await tester.tap(find.byKey(const ValueKey('live-order-cancel-ORD2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-order-cancel-confirm')));
    await tester.pumpAndSettle();
    expect(fixtures.kisRepository.cancelCount, 1);
    expect(fixtures.kisRepository.lastCancelOrderNo, 'ORD2');
    expect(find.textContaining('주문 취소 접수'), findsWidgets);
    expect(find.textContaining('CXL1'), findsWidgets);
  });

  testWidgets('좁은 화면에서 후보 근거 문구가 길어도 확인 다이얼로그가 오버플로우 없이 렌더된다', (tester) async {
    final fixtures = _Fixtures();
    await _pumpSection(tester, fixtures, surfaceSize: const Size(390, 844));

    await tester.ensureVisible(find.byKey(const ValueKey('live-gate-switch')));
    await tester.tap(find.byKey(const ValueKey('live-gate-switch')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('live-order-candidate-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('SOXL 매도 LOC').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('live-order-submit')));
    await tester.tap(find.byKey(const ValueKey('live-order-submit')));
    await tester.pumpAndSettle();

    expect(find.text('매도 주문 확인'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('동파법 운용 시작/중단', (tester) async {
    final fixtures = _Fixtures(
      runStates: const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'preview_only',
          notes: [],
        ),
      ],
    );
    await _pumpSection(tester, fixtures);

    expect(find.text('동파법 운용 대기'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('dongpa-operation-start')),
    );
    await tester.tap(find.byKey(const ValueKey('dongpa-operation-start')));
    await tester.pumpAndSettle();

    expect(
      fixtures.strategySettingsStore.savedRunStates,
      contains(
        isA<StrategyRunState>()
            .having((s) => s.strategyId, 'strategyId', 'dongpa_soxl')
            .having((s) => s.mode, 'mode', 'operating'),
      ),
    );
    expect(fixtures.notificationRepo.saved?.enabled, isTrue);
    expect(find.text('동파법으로 운용중'), findsWidgets);
    expect(
      find.byKey(const ValueKey('dongpa-operation-resync')),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('dongpa-operation-stop')),
    );
    await tester.tap(find.byKey(const ValueKey('dongpa-operation-stop')));
    await tester.pumpAndSettle();

    expect(
      fixtures.strategySettingsStore.savedRunStates,
      contains(
        isA<StrategyRunState>()
            .having((s) => s.strategyId, 'strategyId', 'dongpa_soxl')
            .having((s) => s.mode, 'mode', 'preview_only'),
      ),
    );
    expect(fixtures.notificationRepo.saved?.enabled, isFalse);
    expect(find.text('동파법 운용 대기'), findsOneWidget);
  });

  testWidgets('운용 재시작은 가격 강제 새로고침 + 시뮬레이션 컷오프 해제', (tester) async {
    final fixtures = _Fixtures();
    await _pumpSection(tester, fixtures);

    await tester.ensureVisible(
      find.byKey(const ValueKey('dongpa-operation-resync')),
    );
    await tester.tap(find.byKey(const ValueKey('dongpa-operation-resync')));
    await tester.pumpAndSettle();

    expect(fixtures.fetcher.lastExistingSimCutoff, isNull);
    expect(fixtures.priceStore.data.simCutoff, isNull);
  });
}
