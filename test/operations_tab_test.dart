// 운용 탭 테스트(운용 탭 재설계 실행 순서 G단계). 옛 OperationsTab은 6탭
// 카테고리·전략 캐러셀·인라인 라이브 주문 위젯을 직접 가졌지만, 지금은
// OperationsTab이 기본/커스텀 모드 토글 + PortfolioHeaderCard + StrategyListCard
// 만 남은 얇은 진입점이고, 실제 카드들은 StrategyDetailScreen(전략별 4세그먼트
// 공통 골격)로 옮겨갔다. 그래서:
// - 순수 단위 테스트(리플레이 bounded, KIS dry-run preview)는 그대로 둔다.
// - 전략 캐러셀/메뉴 관련 테스트는 OperationsTab 스모크 테스트로 교체했다.
// - 설정/데이터/주문준비/고급 운용 플로우는 StrategyDetailScreen(strategyId:
//   'dongpa_soxl')을 직접 마운트해 세그먼트를 전환하며 검증한다.
// - 라이브 주문 게이트→후보 선택→제출→취소/재시도 심층 플로우는
//   test/dongpa_live_order_section_test.dart로 옮겼다 — 여기서는 DongpaLiveOrderSection이
//   계획·주문 세그먼트에 렌더된다는 얕은 확인만 한다.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa/dongpa_price_store.dart';
import 'package:trade_bot/data/dongpa/dongpa_simulator.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/data/kis/mock_submit_history_store.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/presentation/operations/ops_strategy_settings_section.dart';
import 'package:trade_bot/data/repositories/dongpa_config_repository.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_capital_adjustment.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/operations/operations_tab.dart';
import 'package:trade_bot/presentation/operations/ops_order_section.dart';
import 'package:trade_bot/presentation/operations/portfolio_header_card.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart'
    show
        activeBrokerRepositoryProvider,
        orderClockProvider,
        haltTrippedProvider;
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';

// ── 공용 페이크 --------------------------------------------------------------

class _FakeDongpaConfigRepository extends DongpaConfigRepository {
  _FakeDongpaConfigRepository(this.config);

  DongpaConfig config;
  DongpaConfig? saved;

  @override
  Future<DongpaConfig?> load() async => config;

  @override
  Future<void> save(DongpaConfig config) async {
    saved = config;
    this.config = config;
  }
}

class _FakeDongpaPriceStore extends DongpaPriceStore {
  _FakeDongpaPriceStore(this.data);

  DongpaPriceData data;
  int saveCount = 0;

  @override
  Future<DongpaPriceData?> load() async => data;

  @override
  Future<void> save(DongpaPriceData data) async {
    saveCount++;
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
        'TQQQ': [('2026-05-18', 72)],
      },
      fetchedAt: '2026-05-18T00:00:00Z',
      simCutoff: existingSimCutoff,
    );
  }
}

class _FakeKisRepository extends KisRepository {
  _FakeKisRepository() : super();

  @override
  String get accountNo => '12345678';

  int submitCount = 0;
  int cancelCount = 0;
  String? lastSymbol;
  String? lastExchange;
  String? lastSide;
  String? lastQty;
  String? lastPrice;
  String? lastMethod;
  String? lastCancelOrderNo;
  String? lastCancelSymbol;
  String? lastCancelExchange;
  String? lastCancelQty;
  String? lastCancelPrice;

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
    return OrderSubmitResult(
      orderNo: 'ORD$submitCount',
      orderTime: submitCount == 1 ? '101500' : '101501',
    );
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    cancelCount++;
    lastCancelOrderNo = orderNo;
    lastCancelSymbol = symbol;
    lastCancelExchange = exchange;
    lastCancelQty = qty;
    lastCancelPrice = price;
    return CancelResult(
      cancelOrderNo: 'CXL$cancelCount',
      originalOrderNo: orderNo,
    );
  }
}

class _FakeKisMockSubmitHistoryStore extends KisMockSubmitHistoryStore {
  _FakeKisMockSubmitHistoryStore();

  final List<KisMockSubmitHistoryEntry> entries = [];
  int loadCount = 0;
  int appendCount = 0;

  @override
  Future<List<KisMockSubmitHistoryEntry>> load() async {
    loadCount++;
    return List.of(entries);
  }

  @override
  Future<List<KisMockSubmitHistoryEntry>> append(
    KisMockSubmitHistoryEntry entry, {
    int limit = 50,
  }) async {
    appendCount++;
    entries.insert(0, entry);
    if (entries.length > limit) {
      entries.removeRange(limit, entries.length);
    }
    return List.of(entries);
  }
}

class _FakeStrategySettingsStore extends StrategySettingsStore {
  _FakeStrategySettingsStore();

  List<StrategyAllocation> allocations = defaultAllocations(10000);
  List<StrategyRunState> runStates = defaultRunStates();
  FormulaRoutePolicy policy = defaultFormulaRoutePolicy();
  List<StrategyAllocation>? savedAllocations;
  List<StrategyRunState>? savedRunStates;
  FormulaRoutePolicy? savedPolicy;

  @override
  Future<List<StrategyAllocation>> loadAllocations({
    required double totalCapital,
  }) async {
    return List.of(allocations);
  }

  @override
  Future<void> saveAllocations(List<StrategyAllocation> allocations) async {
    savedAllocations = List.of(allocations);
    this.allocations = List.of(allocations);
  }

  @override
  Future<List<StrategyRunState>> loadRunStates() async {
    return List.of(runStates);
  }

  @override
  Future<void> saveRunStates(List<StrategyRunState> states) async {
    savedRunStates = List.of(states);
    runStates = List.of(states);
  }

  @override
  Future<FormulaRoutePolicy> loadFormulaRoutePolicy() async => policy;

  @override
  Future<void> saveFormulaRoutePolicy(FormulaRoutePolicy policy) async {
    savedPolicy = policy;
    this.policy = policy;
  }
}

/// PortfolioHeaderCard가 필요로 하는 BigLoopStore 페이크(test/portfolio_header_card_test.dart와
/// 동일 패턴) — OperationsTab 스모크 테스트에서 재사용한다.
class _FakeBigLoopStore extends BigLoopStore {
  _FakeBigLoopStore();

  bool enabled = false;
  AggressivenessDial? dial;
  List<RiskBudget>? riskBudgets;
  AllocationPlan? currentPlan;
  List<AllocationPlan> planHistory = [];
  List<DongpaCapitalAdjustment> capitalAdjustments = [];
  DrawdownGateState? drawdownState;
  DateTime? lastAdvancedDate;
  Map<String, StrategyPerformanceStats> perfStats = {};

  @override
  Future<AggressivenessDial?> loadDial() async => dial;

  @override
  Future<void> saveDial(AggressivenessDial value) async {
    dial = value;
  }

  @override
  Future<bool> loadEnabled() async => enabled;

  @override
  Future<void> saveEnabled(bool value) async {
    enabled = value;
  }

  @override
  Future<List<RiskBudget>> loadRiskBudgets() async =>
      riskBudgets ?? defaultRiskBudgetList();

  @override
  Future<void> saveRiskBudgets(List<RiskBudget> budgets) async {
    riskBudgets = List.of(budgets);
  }

  @override
  Future<AllocationPlan?> loadCurrentPlan() async => currentPlan;

  @override
  Future<void> saveCurrentPlan(AllocationPlan? plan) async {
    currentPlan = plan;
  }

  @override
  Future<void> appendPlanHistory(AllocationPlan plan) async {
    planHistory = [...planHistory, plan];
  }

  @override
  Future<List<AllocationPlan>> loadPlanHistory() async => List.of(planHistory);

  @override
  Future<void> appendCapitalAdjustment(DongpaCapitalAdjustment adj) async {
    if (capitalAdjustments.any((a) => a.id == adj.id)) return;
    capitalAdjustments = [...capitalAdjustments, adj];
  }

  @override
  Future<List<DongpaCapitalAdjustment>> loadCapitalAdjustments() async =>
      List.of(capitalAdjustments);

  @override
  Future<DrawdownGateState?> loadDrawdownState() async => drawdownState;

  @override
  Future<void> saveDrawdownState(DrawdownGateState state) async {
    drawdownState = state;
  }

  @override
  Future<DrawdownGateRecord?> loadDrawdownRecord() async {
    final state = drawdownState;
    if (state == null) return null;
    return DrawdownGateRecord(state: state, lastAdvancedDate: lastAdvancedDate);
  }

  @override
  Future<void> saveDrawdownRecord(DrawdownGateRecord record) async {
    drawdownState = record.state;
    lastAdvancedDate = record.lastAdvancedDate;
  }

  @override
  Future<Map<String, StrategyPerformanceStats>> loadPerfStats() async =>
      Map.of(perfStats);

  @override
  Future<void> savePerfStats(
    Map<String, StrategyPerformanceStats> stats,
  ) async {
    perfStats = Map.of(stats);
  }
}

// ── 세그먼트 전환 헬퍼 ---------------------------------------------------------

/// StrategyDetailScreen의 4세그먼트 탭([_detailSegments])을 [label]로 전환한다.
Future<void> _switchSegment(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

// 고급 운용 카드 내부 패널(Diagnostics/Replay/Dry-run/Reconciliation)은 여전히
// 기본 접힘 DsExpandable(ExpansionTile)이므로, 내부 콘텐츠를 찾기 전에
// 펼쳐야 한다. '설정'/'Protections' 제목은 일부러 건드리지 않는다 — 이 카드
// 내부에도 StrategySettingsPanel이 중첩돼 있어서, 펼치면 설정 세그먼트의
// 독립 StrategySettingsPanel과 같은 key가 두 번 나타나 테스트가 깨진다.
Future<void> _expandAdvancedPanel(WidgetTester tester, String title) async {
  final finder = find.widgetWithText(ExpansionTile, title);
  // 설정 세그먼트는 DongpaConfigCard의 많은 필드 때문에 매우 길다 —
  // ensureVisible만으로는 대상이 아직 빌드되지 않았거나(ListView 가상화),
  // 스크롤 애니메이션이 끝나기 전에 탭해 히트테스트를 놓칠 수 있어
  // scrollUntilVisible + pumpAndSettle로 안정화한다.
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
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

DongpaState _emptyState({List<String> mergedDates = const ['2026-05-15']}) {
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
    records: const [
      DongpaBoardRow(
        date: '2026-05-15',
        season: 1,
        week: 1,
        tradingDay: 1,
        mode: 'AG',
        seedAmount: 1000,
        buyOrderPrice: 42,
        closePrice: 43,
        buyFillPrice: 42,
        buyQty: 10,
        buyAmount: 420,
        buyCommission: 0.3,
        sellTargetPrice: 45,
        stopLossDate: '2026-06-15',
        holdingQty: 10,
        evaluationAmount: 430,
        cashBalance: 9580,
        totalAssets: 10010,
        capital: 10000,
        isRenewed: false,
      ),
    ],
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
      orderCards: [
        DongpaMobileOrderCard(
          orderType: 'SELL_LOC',
          price: 45,
          qty: 10,
          sourceDate: '2026-05-15',
          reservationDate: '2026-06-14',
          stopLossDate: '2026-06-15',
        ),
      ],
      pendingPositions: [
        DongpaPendingPosition(
          buyDate: '2026-05-15',
          sellTargetPrice: 45,
          qty: 10,
          stopLossDate: '2026-06-15',
        ),
      ],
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
    mergedOrderLines: [
      DongpaMergedOrderLine(
        orderType: 'SELL_LOC',
        price: 45,
        qty: 10,
        sourceDates: mergedDates,
      ),
    ],
    weekModes: [
      WeekMode(
        start: DateTime(2026, 5, 11),
        end: DateTime(2026, 5, 15),
        mode: DongpaMode.aggressive,
        rsi: 34,
        previousRsi: 55,
      ),
    ],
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
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'NASD',
        qty: '10',
        avgPrice: 42,
        evalUsd: 430,
        pnlUsd: 10,
      ),
    ],
  ),
  pendingOrders: const [
    PendingOrder(
      orderNo: 'P1',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '10',
      remainingQty: '10',
      price: 45,
      orderTime: '090000',
    ),
  ],
  filledOrders: const [],
);

const _mockKisConfig = KisConfig(
  environment: 'mock',
  appkey: 'appkey',
  appsecret: 'secret',
  accountNo: '12345678',
  accountProductCode: '01',
);

/// dongpa_soxl StrategyDetailScreen을 커스텀 모드(설정 카드가 접히지 않음)로
/// 마운트한다. 옛 `_pumpOperationsForUi`를 대체한다.
Future<_FakeStrategySettingsStore> _pumpDongpaDetail(
  WidgetTester tester, {
  Size surfaceSize = const Size(800, 1800),
  OperationsMode mode = OperationsMode.custom,
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final priceStore = _FakeDongpaPriceStore(_priceData);
  final strategySettingsStore = _FakeStrategySettingsStore()
    ..runStates = const [
      StrategyRunState(strategyId: 'dongpa_soxl', mode: 'operating', notes: []),
    ];

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongpaConfigRepositoryProvider.overrideWithValue(
          _FakeDongpaConfigRepository(DongpaConfig.defaultConfig),
        ),
        dongpaPriceStoreProvider.overrideWithValue(priceStore),
        dongpaMarketDataFetcherProvider.overrideWithValue(
          _FakeDongpaMarketDataFetcher(),
        ),
        strategySettingsStoreProvider.overrideWithValue(strategySettingsStore),
        dongpaPriceDataProvider.overrideWith(
          (ref) async => (await priceStore.load())!,
        ),
        dongpaStateProvider.overrideWith((ref) async => _emptyState()),
        kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
        kisRepositoryProvider.overrideWith((ref) async => _FakeKisRepository()),
        kisMockSubmitHistoryStoreProvider.overrideWithValue(
          _FakeKisMockSubmitHistoryStore(),
        ),
        accountSnapshotProvider.overrideWith((ref) async => _accountSnapshot),
        operationsModeProvider.overrideWith((ref) => mode),
      ],
      child: const MaterialApp(
        home: StrategyDetailScreen(strategyId: 'dongpa_soxl'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return strategySettingsStore;
}

DongpaBoardRow _replayRow(int day) {
  final date = day.toString().padLeft(2, '0');
  return DongpaBoardRow(
    date: '2026-01-$date',
    season: 1,
    week: 1,
    tradingDay: day,
    mode: 'SF',
    seedAmount: 1000,
    buyOrderPrice: 40,
    closePrice: 41,
    buyFillPrice: 40,
    buyQty: 1,
    buyAmount: 40,
    sellTargetPrice: 45,
    stopLossDate: '2026-02-$date',
    holdingQty: 1,
    realizedPnl: day.isEven ? 1 : null,
    evaluationAmount: 41,
    cashBalance: 9960,
    totalAssets: 10000 + day.toDouble(),
    capital: 10000,
    isRenewed: false,
  );
}

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'USD limits retain decimals and reject invalid entries at ${scale}x',
      (t) async {
        final store = _FakeStrategySettingsStore();
        await t.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              strategySettingsStoreProvider.overrideWithValue(store),
              strategyAllocationsProvider.overrideWith(
                (_) async => store.allocations,
              ),
              strategyRunStatesProvider.overrideWith(
                (_) async => store.runStates,
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: const SingleChildScrollView(
                      child: StrategySettingsPanel(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final field = find.byKey(
          const ValueKey('strategy-allocation-max-notional-dongpa_soxl'),
        );
        final save = find.byKey(const ValueKey('strategy-allocation-save'));
        final selector = find.byKey(
          const ValueKey('strategy-run-state-mode-dongpa_soxl'),
        );
        expect(
          find.byKey(const ValueKey('strategy-run-state-mode-dongpa_v2_soxl')),
          findsNothing,
        );
        expect(find.textContaining('관찰 전용 · 주문 전송 잠김'), findsOneWidget);
        expect(t.getSize(field).width, greaterThan(185));
        await t.ensureVisible(field);
        for (final invalid in [
          '',
          'oops',
          '-1',
          'Infinity',
          'NaN',
          '1e5',
          '4,00',
        ]) {
          await t.enterText(field, invalid);
          await t.pumpAndSettle();
          expect(t.widget<OutlinedButton>(save).onPressed, isNull);
          expect(find.text('0 이상 숫자로 입력하세요.'), findsOneWidget);
        }
        expect(store.savedAllocations, isNull);
        await t.enterText(field, '9123.45');
        await t.pumpAndSettle();
        await t.ensureVisible(save);
        await t.tap(save);
        await t.pumpAndSettle();
        expect(store.savedAllocations!.first.maxNotional, 9123.45);
        await t.ensureVisible(selector);
        await t.tap(selector);
        await t.pumpAndSettle();
        expect(find.text('가상 지갑 연습'), findsWidgets);
        expect(t.takeException(), isNull);
      },
    );
  }

  test('bounded replay caps unbounded ledger input to latest 250 rows', () {
    final rows = [for (var day = 1; day <= 300; day++) _replayRow(day)];
    final result = buildDongpaReplayResult(
      records: rows,
      snapshot: const DongpaReplayConfigSnapshot(
        name: 'current config',
        initialCapital: 10000,
        seedSplit: 10,
        safeBuyRate: 0.97,
        safeSellRate: 1.04,
        aggressiveBuyRate: 0.95,
        aggressiveSellRate: 1.08,
      ),
    );

    expect(result.rowCount, 250);
    expect(result.startDate, '2026-01-51');
    expect(result.endDate, '2026-01-300');
    expect(result.isBounded, isFalse);
    expect(result.generatedOrderCount, 250);
    expect(result.stopLossCount, 250);
  });

  test('KIS dry-run preview validates config, environment, and candidate', () {
    final missingConfigPreview = buildKisOrderRequestPreview(
      config: null,
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '10',
      price: '45.00',
    );
    expect(missingConfigPreview.isValid, isFalse);
    expect(missingConfigPreview.validationErrors, contains('KIS 설정이 필요합니다'));

    final realEnvironmentPreview = buildKisOrderRequestPreview(
      config: const KisConfig(
        environment: 'real',
        appkey: 'appkey',
        appsecret: 'secret',
        accountNo: '12345678',
        accountProductCode: '01',
      ),
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '10',
      price: '45.00',
    );
    expect(realEnvironmentPreview.isValid, isFalse);
    expect(
      realEnvironmentPreview.validationErrors,
      contains('모의 Dry-run은 mock 환경에서만 허용됩니다'),
    );

    final invalidCandidatePreview = buildKisOrderRequestPreview(
      config: const KisConfig(
        environment: 'mock',
        appkey: 'appkey',
        appsecret: 'secret',
        accountNo: '12345678',
        accountProductCode: '01',
      ),
      symbol: '',
      exchange: 'NASD',
      side: 'sell',
      qty: '0',
      price: '-1',
    );
    expect(invalidCandidatePreview.isValid, isFalse);
    expect(invalidCandidatePreview.validationErrors, contains('종목 코드가 필요합니다'));
    expect(
      invalidCandidatePreview.validationErrors,
      contains('수량은 양수 정수여야 합니다'),
    );
    expect(invalidCandidatePreview.validationErrors, contains('가격은 양수여야 합니다'));
  });

  group('OperationsTab (얇은 진입점)', () {
    final fixedNow = DateTime(2026, 7, 25, 9);

    Future<void> pumpOperationsTab(
      WidgetTester tester, {
      ValueChanged<String>? onStrategyTap,
    }) async {
      await tester.binding.setSurfaceSize(const Size(800, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaNowProvider.overrideWithValue(fixedNow),
            orderClockProvider.overrideWithValue(() => fixedNow),
            accountSnapshotProvider.overrideWith(
              (ref) async => AccountSnapshot(
                environment: 'mock',
                fetchedAt: fixedNow,
                balance: const AccountBalance(
                  cashUsd: 13000,
                  totalEvalUsd: 0,
                  unrealizedPnlUsd: 0,
                  positions: [],
                ),
                pendingOrders: const [],
                filledOrders: const [],
              ),
            ),
            dongpaConfigProvider.overrideWith(
              (ref) async => DongpaConfig.defaultConfig,
            ),
            haltTrippedProvider.overrideWith((ref) async => false),
            bigLoopStoreProvider.overrideWithValue(_FakeBigLoopStore()),
            strategySettingsStoreProvider.overrideWithValue(
              _FakeStrategySettingsStore(),
            ),
            dongpaStateProvider.overrideWith((ref) async => _emptyState()),
            breakoutStateProvider.overrideWith(
              (ref) async => const BreakoutState(
                rows: [],
                orderLines: [],
                holdingQty: 0,
                unitCount: 0,
                avgEntryPrice: 0,
                stopPrice: 0,
                cashBalance: 13000,
                evaluationAmount: 0,
                totalAssets: 13000,
                totalRealizedPnl: 0,
                tradeCount: 0,
                stopLossCount: 0,
              ),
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
          ],
          child: MaterialApp(
            home: Scaffold(body: OperationsTab()),
            onGenerateRoute: (settings) => MaterialPageRoute(
              builder: (_) => Scaffold(body: OperationsTab()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('모드 토글·포트폴리오 헤더·전략 목록이 렌더된다', (tester) async {
      await pumpOperationsTab(tester);

      expect(find.text('작은루프 · 운용'), findsOneWidget);
      expect(find.text('큰루프 · 배분'), findsOneWidget);
      expect(find.byType(PortfolioHeaderCard), findsNothing);
      expect(find.byKey(const ValueKey('strategy-list-card')), findsOneWidget);
      await tester.tap(find.text('큰루프 · 배분'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byType(PortfolioHeaderCard), 250);
      expect(find.byType(PortfolioHeaderCard), findsOneWidget);
      expect(find.byKey(const ValueKey('strategy-list-card')), findsNothing);

      // 옛 캐러셀/카테고리 탭은 완전히 사라졌다.
      expect(
        find.byKey(const ValueKey('strategy-card-carousel')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('operations-category-tabs')),
        findsNothing,
      );
    });

    testWidgets('전략 타일을 탭하면 StrategyDetailScreen으로 이동한다', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaNowProvider.overrideWithValue(fixedNow),
            orderClockProvider.overrideWithValue(() => fixedNow),
            accountSnapshotProvider.overrideWith(
              (ref) async => AccountSnapshot(
                environment: 'mock',
                fetchedAt: fixedNow,
                balance: const AccountBalance(
                  cashUsd: 13000,
                  totalEvalUsd: 0,
                  unrealizedPnlUsd: 0,
                  positions: [],
                ),
                pendingOrders: const [],
                filledOrders: const [],
              ),
            ),
            dongpaConfigProvider.overrideWith(
              (ref) async => DongpaConfig.defaultConfig,
            ),
            haltTrippedProvider.overrideWith((ref) async => false),
            bigLoopStoreProvider.overrideWithValue(_FakeBigLoopStore()),
            strategySettingsStoreProvider.overrideWithValue(
              _FakeStrategySettingsStore(),
            ),
            dongpaStateProvider.overrideWith((ref) async => _emptyState()),
            breakoutStateProvider.overrideWith(
              (ref) async => const BreakoutState(
                rows: [],
                orderLines: [],
                holdingQty: 0,
                unitCount: 0,
                avgEntryPrice: 0,
                stopPrice: 0,
                cashBalance: 13000,
                evaluationAmount: 0,
                totalAssets: 13000,
                totalRealizedPnl: 0,
                tradeCount: 0,
                stopLossCount: 0,
              ),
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
            kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
          ],
          child: const MaterialApp(home: Scaffold(body: OperationsTab())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('strategy-list-tile-dongpa_soxl')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StrategyDetailScreen), findsOneWidget);
      expect(find.text('개요'), findsOneWidget);
      expect(find.text('계획·주문'), findsOneWidget);
    });

    testWidgets('전략 타일을 빠르게 두 번 탭해도 StrategyDetailScreen이 한 번만 push된다', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaNowProvider.overrideWithValue(fixedNow),
            orderClockProvider.overrideWithValue(() => fixedNow),
            accountSnapshotProvider.overrideWith(
              (ref) async => AccountSnapshot(
                environment: 'mock',
                fetchedAt: fixedNow,
                balance: const AccountBalance(
                  cashUsd: 13000,
                  totalEvalUsd: 0,
                  unrealizedPnlUsd: 0,
                  positions: [],
                ),
                pendingOrders: const [],
                filledOrders: const [],
              ),
            ),
            dongpaConfigProvider.overrideWith(
              (ref) async => DongpaConfig.defaultConfig,
            ),
            haltTrippedProvider.overrideWith((ref) async => false),
            bigLoopStoreProvider.overrideWithValue(_FakeBigLoopStore()),
            strategySettingsStoreProvider.overrideWithValue(
              _FakeStrategySettingsStore(),
            ),
            dongpaStateProvider.overrideWith((ref) async => _emptyState()),
            breakoutStateProvider.overrideWith(
              (ref) async => const BreakoutState(
                rows: [],
                orderLines: [],
                holdingQty: 0,
                unitCount: 0,
                avgEntryPrice: 0,
                stopPrice: 0,
                cashBalance: 13000,
                evaluationAmount: 0,
                totalAssets: 13000,
                totalRealizedPnl: 0,
                tradeCount: 0,
                stopLossCount: 0,
              ),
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
            kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
          ],
          child: const MaterialApp(home: Scaffold(body: OperationsTab())),
        ),
      );
      await tester.pumpAndSettle();

      final tile = find.byKey(const ValueKey('strategy-list-tile-dongpa_soxl'));
      // pump 없이 연달아 두 번 탭해 rapid 더블탭을 재현한다.
      final onTap = tester.widget<InkWell>(tile).onTap!;
      onTap();
      onTap();
      await tester.pumpAndSettle();

      expect(find.byType(StrategyDetailScreen), findsOneWidget);
    });
  });

  testWidgets('Dongpa 상세: 설정 필드가 라벨/입력 한 줄에 렌더되고 저장하면 재계산된다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 9000));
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

    var priceLoadCount = 0;
    var stateBuildCount = 0;
    final repository = _FakeDongpaConfigRepository(
      DongpaConfig.defaultConfig.copyWith(
        startDate: DateTime(2026, 1, 1),
        initialCapital: 10000,
        seedSplit: 10,
      ),
    );
    final priceStore = _FakeDongpaPriceStore(_priceData);
    final fetcher = _FakeDongpaMarketDataFetcher();
    final kisRepository = _FakeKisRepository();
    final mockSubmitHistoryStore = _FakeKisMockSubmitHistoryStore();
    final strategySettingsStore = _FakeStrategySettingsStore()
      ..runStates = const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaConfigRepositoryProvider.overrideWithValue(repository),
          dongpaPriceStoreProvider.overrideWithValue(priceStore),
          dongpaMarketDataFetcherProvider.overrideWithValue(fetcher),
          strategySettingsStoreProvider.overrideWithValue(
            strategySettingsStore,
          ),
          dongpaPriceDataProvider.overrideWith((ref) async {
            priceLoadCount++;
            return (await priceStore.load())!;
          }),
          dongpaStateProvider.overrideWith((ref) async {
            stateBuildCount++;
            return _emptyState();
          }),
          kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
          kisRepositoryProvider.overrideWith((ref) async => kisRepository),
          kisMockSubmitHistoryStoreProvider.overrideWithValue(
            mockSubmitHistoryStore,
          ),
          accountSnapshotProvider.overrideWith((ref) async => _accountSnapshot),
          operationsModeProvider.overrideWith((ref) => OperationsMode.custom),
        ],
        child: const MaterialApp(
          home: StrategyDetailScreen(strategyId: 'dongpa_soxl'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _switchSegment(tester, '설정');

    final startDateLabel = find.byKey(
      const ValueKey('dongpa-config-label-시작일'),
    );
    final startDateInput = find.byKey(
      const ValueKey('dongpa-config-start-date'),
    );
    final capitalLabel = find.byKey(
      const ValueKey('dongpa-config-label-시작 금액 (USD)'),
    );
    final capitalField = find.byKey(
      const ValueKey('dongpa-config-initial-capital'),
    );

    expect(startDateLabel, findsOneWidget);
    expect(startDateInput, findsOneWidget);
    expect(capitalLabel, findsOneWidget);
    expect(capitalField, findsOneWidget);
    expect(
      tester.getCenter(startDateLabel).dy - tester.getCenter(startDateInput).dy,
      closeTo(0, 18),
    );

    final initialPriceLoadCount = priceLoadCount;
    final initialStateBuildCount = stateBuildCount;
    await tester.enterText(capitalField, '25000');
    await tester.pump();

    final saveButton = find.byKey(const ValueKey('dongpa-config-save'));
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(repository.saved, isNotNull);
    expect(repository.saved!.initialCapital, 25000);
    expect(find.textContaining('동파 상태가 새 설정으로 재계산'), findsOneWidget);
    expect(priceLoadCount, greaterThan(initialPriceLoadCount));
    expect(stateBuildCount, greaterThan(initialStateBuildCount));
  });

  testWidgets('Dongpa 상세: 모니터링 세그먼트가 데이터/시뮬레이션 컷오프를 보여준다', (tester) async {
    final strategySettingsStore = await _pumpDongpaDetail(tester);
    // 반환값은 store 재사용 확인용(assign 없이도 lint 통과하도록 사용).
    expect(strategySettingsStore.runStates, isNotEmpty);

    await _switchSegment(tester, '모니터링');

    // DongpaDataCard와 HistoryAuditTab의 감사 요약이 둘 다 같은 라벨을 쓴다.
    expect(find.text('마지막 가격일'), findsNWidgets(2));
    expect(find.text('2026-05-15'), findsWidgets);
    expect(find.textContaining('QQQ RSI'), findsWidgets);
    expect(find.text('주간 모드 근거'), findsOneWidget);
    expect(find.textContaining('RSI 34.0'), findsOneWidget);

    final cutoffField = find.byKey(const ValueKey('dongpa-sim-cutoff-field'));
    expect(cutoffField, findsOneWidget);

    await tester.enterText(cutoffField, '2026-05-14');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('dongpa-sim-cutoff-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('2026-05-14로 고정'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dongpa-sim-cutoff-clear')));
    await tester.pumpAndSettle();

    expect(find.textContaining('시뮬레이션 컷오프를 해제'), findsOneWidget);
  });

  testWidgets(
    'merged order dates wrap below the price on a narrow screen with large text',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(344, 780);
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      const dates = [
        '2026-05-11',
        '2026-05-12',
        '2026-05-13',
        '2026-05-14',
        '2026-05-15',
      ];
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaStateProvider.overrideWith(
              (_) async => _emptyState(mergedDates: dates),
            ),
            activeBrokerRepositoryProvider.overrideWith((_) async => null),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: OrderPrepCard())),
          ),
        ),
      );
      await t.pumpAndSettle();
      final sources = find.text('기준일 ${dates.join(', ')}');
      await t.ensureVisible(sources);
      expect(sources, findsOneWidget);
      expect(find.text('SOXL  \$45.00  ×  10주'), findsWidgets);
    },
  );

  testWidgets('Dongpa 상세: 계획·주문 세그먼트가 Order Prep 행/병합/복사와 라이브 주문 섹션을 보여준다', (
    tester,
  ) async {
    await _pumpDongpaDetail(tester);
    await _switchSegment(tester, '계획·주문');

    expect(find.text('Order Prep'), findsWidgets);
    expect(find.text('브로커 준비 행'), findsOneWidget);
    expect(find.text('합산 주문 내역'), findsOneWidget);
    expect(find.text('예약 주문 확인'), findsOneWidget);
    expect(find.textContaining('목표가 매도 예약 확인일'), findsWidgets);
    expect(find.textContaining('SOXL  \$45.00  ×  10주'), findsWidgets);

    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
          return null;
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

    await tester.tap(
      find.byKey(const ValueKey('operations-copy-broker-ready-orders')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(clipboardText, contains('account\tsymbol\tside\tmethod'));

    // 같은 세그먼트 안에 DongpaLiveOrderSection도 함께 렌더된다 — 심층
    // 플로우(게이트 열기·후보 선택·제출·취소/재시도)는
    // test/dongpa_live_order_section_test.dart에서 전담한다. 여기서는
    // 얕은 렌더 확인만 한다.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('live-dongpa-operation-status')),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const PageStorageKey('strategy-detail-orders')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('live-dongpa-operation-status')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('live-gate-switch')), findsOneWidget);
  });

  testWidgets('Dongpa 상세: 설정 세그먼트의 고급 운용 카드가 진단/리플레이/드라이런/대사를 보여준다', (
    tester,
  ) async {
    await _pumpDongpaDetail(tester, surfaceSize: const Size(920, 2400));
    await _switchSegment(tester, '설정');

    expect(find.text('고급 운용'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('advanced-operations-section')),
      findsOneWidget,
    );

    await _expandAdvancedPanel(tester, '진단');
    await _expandAdvancedPanel(tester, '리플레이');
    await _expandAdvancedPanel(tester, '드라이런');
    await _expandAdvancedPanel(tester, '대사');

    expect(find.text('전략 준비도'), findsOneWidget);
    expect(find.text('진단 · 수식 정책'), findsOneWidget);
    expect(find.text('운영 상태 요약'), findsOneWidget);
    expect(find.text('수식 라우트 정책'), findsOneWidget);
    expect(find.text('리플레이 · 시뮬레이션'), findsOneWidget);
    expect(find.text('페이퍼 · KIS 드라이런'), findsOneWidget);
    expect(find.text('계좌 대사'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('replay-candidate-seed-split')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('replay-run-button')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('backtest-compare-button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('paper-kis-request-preview')),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('formula-route-policy-enabled')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('formula-route-policy-enabled')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('formula-route-policy-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('수식 라우트 정책 저장됨'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('replay-run-button')));
    await tester.pumpAndSettle();

    expect(find.text('Replay result'), findsOneWidget);
    expect(find.textContaining('Final assets'), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const ValueKey('paper-kis-mock-submit')),
    );
    await tester.tap(find.byKey(const ValueKey('paper-kis-mock-submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('paper-kis-session-log')), findsOneWidget);
    expect(find.textContaining('PAPER-001'), findsOneWidget);
  });

  testWidgets('Dongpa 상세: 설정 세그먼트의 (독립) 전략 배분/실행 상태 편집·저장', (tester) async {
    final strategySettingsStore = await _pumpDongpaDetail(tester);
    await _switchSegment(tester, '설정');

    // 고급 운용 카드는 접지 않고 그대로 둔다 — 독립 StrategySettingsPanel만
    // 대상으로 한다(고급 운용 내부 '설정' 패널은 일부러 펼치지 않는다).
    // 설정 세그먼트는 DongpaConfigCard의 많은 필드 때문에 매우 길어
    // ListView.builder가 StrategySettingsPanel을 아직 빌드하지 않았을 수
    // 있다 — ensureVisible(대상이 이미 트리에 있어야 함) 대신
    // scrollUntilVisible로 점진적으로 스크롤하며 빌드를 유도한다.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('strategy-settings-editor')),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    final allocationLabel = find.byKey(
      const ValueKey('strategy-allocation-label-dongpa_soxl'),
    );
    expect(allocationLabel, findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(
        const ValueKey('strategy-allocation-max-notional-dongpa_soxl'),
      ),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('strategy-allocation-max-notional-dongpa_soxl'),
      ),
      '12000',
    );
    await tester.tap(find.byKey(const ValueKey('strategy-allocation-save')));
    await tester.pumpAndSettle();

    expect(strategySettingsStore.savedAllocations, isNotNull);
    expect(
      strategySettingsStore.savedAllocations,
      contains(
        isA<StrategyAllocation>()
            .having((item) => item.strategyId, 'strategyId', 'dongpa_soxl')
            .having((item) => item.maxNotional, 'maxNotional', 12000),
      ),
    );
    expect(find.textContaining('전략 배분 저장됨'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('strategy-run-state-mode-dongpa_soxl')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('계획 미리보기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('strategy-run-state-save')));
    await tester.pumpAndSettle();

    expect(strategySettingsStore.savedRunStates, isNotNull);
    expect(
      strategySettingsStore.savedRunStates,
      contains(
        isA<StrategyRunState>()
            .having((item) => item.strategyId, 'strategyId', 'dongpa_soxl')
            .having((item) => item.mode, 'mode', 'preview_only'),
      ),
    );
    expect(find.textContaining('전략 실행 상태 저장됨'), findsOneWidget);
  });
}
