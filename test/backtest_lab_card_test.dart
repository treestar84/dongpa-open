// BacktestLabCard 위젯 테스트. 실제 Isolate 리플레이·네트워크 없이
// backtestLabRunnerProvider를 fake로 override해 결과를 즉시 주입하고 렌더를
// 검증한다(sweep_card_test.dart의 fake runner 패턴). 실행 기록(저장·비교)은
// 인메모리 fake 스토어로 override한다 — 위젯 테스트는 FakeAsync 존이라 실제
// dart:io 파일 IO Future가 완료되지 않아(경로를 FakePathProviderPlatform으로
// 바꿔도 마찬가지) 실제 스토어를 쓰면 pumpAndSettle이 타임아웃한다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/data/backtest/backtest_price_cache.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';
import 'package:trade_bot/data/backtest/backtest_run_history_store.dart';
import 'package:trade_bot/domain/backtest/backtest_result_review.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/backtest/backtest_data_contract.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/backtest/backtest_validation.dart';
import 'package:trade_bot/domain/backtest/benchmark.dart';
import 'package:trade_bot/domain/backtest/execution_cost_calibration.dart';
import 'package:trade_bot/domain/backtest/monte_carlo.dart';
import 'package:trade_bot/domain/backtest/risk_xray.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/presentation/verification/backtest_lab_card.dart';
import 'package:trade_bot/presentation/widgets/korean_text.dart';
import 'package:trade_bot/providers/backtest_lab_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_v2_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/execution_cost_calibration_provider.dart';

import 'support/lab_history.dart';

final _dongpaConfig = DongpaConfig(
  startDate: DateTime(2022, 1, 3),
  initialCapital: 10000000,
  seedSplit: 5,
  safeBuyRate: 0.03,
  safeSellRate: 0.02,
  safeHoldDays: 20,
  aggressiveBuyRate: 0.05,
  aggressiveSellRate: 0.04,
  aggressiveHoldDays: 7,
  renewalPeriod: 10,
  profitCompoundRate: 0.8,
  lossCompoundRate: 0.3,
  commissionRate: 0.0007,
);

final _breakoutConfig = BreakoutConfig(
  startDate: DateTime(2022, 1, 3),
  initialCapital: 10000000,
);

final _priceData = DongpaPriceData(
  prices: const [('2022-01-03', 100), ('2022-01-04', 101)],
  rsiPrices: const [('2022-01-03', 90), ('2022-01-04', 88)],
  symbolPrices: const {
    'SOXL': [('2022-01-03', 100), ('2022-01-04', 101)],
  },
);

BacktestSeries _fakeSeries() {
  final equity = [
    EquityPoint(date: DateTime(2022, 1, 3), equity: 10000),
    EquityPoint(date: DateTime(2022, 1, 10), equity: 10800),
    EquityPoint(date: DateTime(2022, 1, 20), equity: 9504),
    EquityPoint(date: DateTime(2022, 2, 1), equity: 11200),
  ];
  final trades = [
    TradeRecord(
      entryDate: DateTime(2022, 1, 10),
      entryPrice: 100,
      qty: 10,
      exitDate: DateTime(2022, 1, 20),
      exitPrice: 95,
      pnl: -50,
      holdingDays: 10,
      tag: 'SF',
    ),
    TradeRecord(
      entryDate: DateTime(2022, 1, 20),
      entryPrice: 96,
      qty: 12,
      exitDate: DateTime(2022, 2, 1),
      exitPrice: 112,
      pnl: 192,
      holdingDays: 12,
      tag: 'AG',
    ),
    // 미청산 트레이드 — pnl null.
    TradeRecord(
      entryDate: DateTime(2022, 2, 1),
      entryPrice: 105,
      qty: 8,
      tag: 'SF',
    ),
  ];
  return BacktestSeries(equity: equity, trades: trades, barsInPosition: 3);
}

BacktestStats _fakeStats() => const BacktestStats(
  totalReturnRate: 0.12,
  cagr: 0.14,
  sharpe: 1.1,
  sortino: 1.3,
  calmar: 2.0,
  maxDrawdownRate: 0.12,
  maxDrawdownDays: 10,
  sqn: 1.8,
  meanProfitPValue: 0.04,
  profitFactor: 1.6,
  winRate: 0.5,
  maxConsecutiveWins: 2,
  maxConsecutiveLosses: 1,
  tradeCount: 2,
  cashBlockedBuys: 3,
  annualVolatility: 0.2,
  exposureTimeRate: 0.6,
  avgHoldingDays: 14,
  bestTradePnl: 192,
  worstTradePnl: -50,
  avgWinPnl: 192,
  avgLossPnl: -50,
  expectancy: 71,
  kellyFraction: 0.3,
);

const _benchmark = BenchmarkStats(
  totalReturnRate: 0.08,
  cagr: 0.09,
  maxDrawdownRate: 0.1,
);

const _monteCarlo = MonteCarloResult(
  pathCount: 500,
  tradeCount: 2,
  totalReturn: (p05: -0.05, p25: 0.02, p50: 0.10, p75: 0.18, p95: 0.30),
  maxDrawdown: (p05: 0.05, p25: 0.09, p50: 0.14, p75: 0.20, p95: 0.28),
  lossProbability: 0.15,
);

List<EquityPoint> _fakeBenchmarkEquity() => [
  EquityPoint(date: DateTime(2022, 1, 3), equity: 10000),
  EquityPoint(date: DateTime(2022, 1, 10), equity: 10200),
  EquityPoint(date: DateTime(2022, 1, 20), equity: 9180),
  EquityPoint(date: DateTime(2022, 2, 1), equity: 10800),
];

BacktestRunResult _fakeResult({
  bool withMonteCarlo = true,
  bool aligned = true,
  BacktestSeries? account,
  BacktestSeries? performance,
  DateTime? until,
  double deposits = 0,
}) => BacktestRunResult(
  scenario: BacktestScenario(
    strategy: BacktestStrategy.dongpa,
    startDate: DateTime(2022, 1, 3),
  ),
  series: account ?? _fakeSeries(),
  performanceSeries: performance,
  simulationEnd: until,
  cumulativeContributions: deposits,
  stats: _fakeStats(),
  benchmark: _benchmark,
  benchmarkEquity: aligned
      ? _fakeBenchmarkEquity()
      : (_fakeBenchmarkEquity()
          ..[1] = EquityPoint(date: DateTime(2022, 1, 11), equity: 10200)),
  monteCarlo: withMonteCarlo ? _monteCarlo : null,
  elapsed: const Duration(milliseconds: 42),
);

/// 검증 3종 + 리스크 X-ray가 모두 채워진 결과 — 검증 패널 렌더 검증용.
BacktestRunResult _fakeResultWithValidation() => BacktestRunResult(
  scenario: BacktestScenario(
    strategy: BacktestStrategy.dongpa,
    startDate: DateTime(2022, 1, 3),
  ),
  series: _fakeSeries(),
  stats: _fakeStats(),
  benchmark: _benchmark,
  benchmarkEquity: _fakeBenchmarkEquity(),
  monteCarlo: _monteCarlo,
  elapsed: const Duration(milliseconds: 42),
  permutation: const PermutationTestResult(
    observedSharpe: 1.1,
    observedCumulativeReturn: 0.12,
    pValue: 0.031,
    permutations: 1000,
  ),
  bootstrapSharpe: const BootstrapSharpeResult(
    observedSharpe: 1.1,
    ci95Low: 0.2,
    ci95High: 1.9,
    probPositive: 0.94,
    resamples: 1000,
  ),
  walkForward: const WalkForwardResult(
    segmentSharpes: [1.2, -0.3, 0.8, 1.5],
    consistencyRate: 0.75,
    segments: 4,
  ),
  riskXray: const RiskXrayResult(
    var95: 0.03,
    var99: 0.05,
    es95: 0.04,
    es99: 0.06,
    downsideDeviation: 0.18,
    annualVolatility: 0.22,
    tradesPerYear: 12.5,
  ),
);

/// 실행 기록 목록/비교 위젯 테스트용 fake 기록 — 스토어에 직접 주입한다
/// (BacktestRunHistoryStore.append).
BacktestRunHistoryEntry _historyEntry({
  required String id,
  int seedSplit = 5,
  double totalReturnRate = 0.12,
  double sharpe = 1.0,
  String? configHash,
  DateTime? executedAt,
  PreparedBacktestRun? source,
}) => BacktestRunHistoryEntry(
  schemaVersion: source == null ? 1 : 3,
  coverage: source?.coverage,
  provenance: source?.provenance,
  costModel: source?.costModel,
  id: id,
  executedAt: executedAt ?? DateTime(2026, 7, 15, 10, 30),
  strategy: BacktestStrategy.dongpa,
  symbol: 'SOXL',
  startDate: DateTime(2022, 1, 3),
  slippageBps: 0,
  configHash: configHash,
  configSnapshot: dongpaConfigSnapshot(
    seedSplit: seedSplit,
    initialCapital: 10000000,
    safeBuyRate: 0.03,
    safeSellRate: 0.02,
    safeHoldDays: 20,
    aggressiveBuyRate: 0.05,
    aggressiveSellRate: 0.04,
    aggressiveHoldDays: 7,
    renewalPeriod: 10,
    profitCompoundRate: 0.8,
    lossCompoundRate: 0.3,
    commissionRate: 0.0007,
  ),
  stats: BacktestStats(
    totalReturnRate: totalReturnRate,
    cagr: 0.1,
    sharpe: sharpe,
    sortino: 1.0,
    calmar: 1.0,
    maxDrawdownRate: 0.1,
    maxDrawdownDays: 5,
    sqn: 1.0,
    meanProfitPValue: 0.1,
    profitFactor: 1.5,
    winRate: 0.5,
    maxConsecutiveWins: 2,
    maxConsecutiveLosses: 1,
    tradeCount: 2,
  ),
  benchmark: _benchmark,
);

class _FailsOnce extends _FakeBacktestLabRunner {
  _FailsOnce(this.error, {required this.atPreparation}) : super(_fakeResult());
  final bool atPreparation;
  Object? error;

  void _failOnce() {
    final e = error;
    error = null;
    if (e != null) throw e;
  }

  @override
  Future<PreparedBacktestRun> prepare({
    required BacktestScenario scenario,
    required DongpaConfig dongpaBaseConfig,
    required BreakoutConfig breakoutBaseConfig,
    required DongpaPriceData dongpaPriceData,
    DongpaV2Settings? dongpaV2BaseSettings,
    DateTime Function()? clock,
  }) async {
    if (atPreparation) _failOnce();
    return _preparedFor(scenario);
  }

  @override
  Future<BacktestRunResult> execute(PreparedBacktestRun prepared) async {
    if (!atPreparation) _failOnce();
    return super.execute(prepared);
  }
}

class _FakeBacktestLabRunner extends BacktestLabRunner {
  _FakeBacktestLabRunner(this.result, {this.stale = false})
    : super(
        priceService: BacktestPriceService(),
        priceCache: BacktestPriceCache(),
      );

  final BacktestRunResult result;
  final bool stale;

  /// 마지막 prepare() 호출에 전달된 시나리오(테스트 검증용).
  BacktestScenario? capturedScenario;
  int callCount = 0;

  @override
  Future<PreparedBacktestRun> prepare({
    required BacktestScenario scenario,
    required DongpaConfig dongpaBaseConfig,
    required BreakoutConfig breakoutBaseConfig,
    required DongpaPriceData dongpaPriceData,
    DongpaV2Settings? dongpaV2BaseSettings,
    DateTime Function()? clock,
  }) async {
    capturedScenario = scenario;
    return _preparedFor(scenario, stale: stale && scenario.endDate == null);
  }

  @override
  Future<BacktestRunResult> execute(PreparedBacktestRun prepared) async {
    callCount++;
    return result;
  }
}

PreparedBacktestRun _preparedFor(
  BacktestScenario scenario, {
  bool stale = false,
  int day = 4,
  String digest = 'test',
}) {
  final start = stale ? scenario.startDate : DateTime(2022, 1, 3);
  final end = stale
      ? start.add(const Duration(days: 10))
      : scenario.endDate ?? DateTime(2022, 1, day);
  final coverage = BacktestDataCoverage(
    requestedStart: start,
    requestedEnd: null,
    availableStart: start,
    availableEnd: end,
    effectiveStart: start,
    effectiveEnd: end,
    baselineDate: DateTime(2021, 12, 31),
    engineInputBarCount: 3,
    warmupBarCount: 1,
    resultBarCount: 2,
    largestGapCalendarDays: 2,
    issues: [
      if (stale)
        const BacktestDataIssue(
          code: 'LATEST_SESSION_NOT_COVERED',
          severity: BacktestIssueSeverity.blocking,
          message: '최신 거래일 없음',
        ),
    ],
  );
  return PreparedBacktestRun(
    scenario: scenario,
    prices: [(DateTime(2021, 12, 31), 99), (start, 100), (end, 101)],
    weekModes: const [],
    observedClosedWeekdays: const {},
    simulationEnd: end,
    initialCapital: 10000000,
    coverage: coverage,
    provenance: BacktestDataProvenance(
      source: 'test',
      sourceVersion: 'test-v1',
      fetchedAtUtc: null,
      marketDataSha256: digest,
      engineVersion: 'test-v1',
    ),
    costModel: const BacktestCostModelSnapshot(
      model: 'test',
      baseCommissionRate: 0,
      extraCostPerSideBps: 0,
      effectiveCommissionRate: 0,
      secFeeRate: 0,
      valueSource: 'test',
    ),
    dongpaConfig: scenario.strategy == BacktestStrategy.dongpa
        ? _dongpaConfig
        : null,
    dongpaV2Settings: scenario.strategy == BacktestStrategy.dongpaV2
        ? DongpaV2Settings.standardDefault
        : null,
    breakoutConfig: scenario.strategy == BacktestStrategy.breakout
        ? _breakoutConfig
        : null,
  );
}

/// 실행 기록 인메모리 fake — 파일 IO 없이 load/append/delete를 흉내낸다.
class _InMemoryHistoryStore extends BacktestRunHistoryStore {
  _InMemoryHistoryStore({this.failWrite = false});
  final bool failWrite;

  final List<BacktestRunHistoryEntry> entries = [];

  @override
  Future<BacktestHistoryRead> load() async {
    final copy = [...entries]
      ..sort((a, b) => b.executedAt.compareTo(a.executedAt));
    return BacktestHistoryRead(copy);
  }

  @override
  Future<List<BacktestRunHistoryEntry>> append(
    BacktestRunHistoryEntry entry, {
    int limit = BacktestRunHistoryStore.maxEntries,
  }) async {
    if (failWrite) throw StateError('sensitive-path');
    entries.insert(0, entry);
    if (entries.length > limit) {
      entries.removeRange(limit, entries.length);
    }
    return load();
  }

  @override
  Future<List<BacktestRunHistoryEntry>> delete(
    String id, {
    BacktestRunHistoryEntry? expected,
  }) async {
    entries.removeWhere((e) => e.id == id);
    return load();
  }
}

class _GuardedHistory extends _InMemoryHistoryStore {
  bool badRoot = false;
  int badRows = 0;
  int appendCalls = 0;
  String? checkedDelete;

  @override
  Future<BacktestHistoryRead> load() async => BacktestHistoryRead(
    badRoot ? [] : await super.load(),
    unreadable: badRoot,
    rejected: badRows,
  );

  @override
  Future<List<BacktestRunHistoryEntry>> append(
    BacktestRunHistoryEntry entry, {
    int limit = 30,
  }) {
    appendCalls++;
    return super.append(entry, limit: limit);
  }

  @override
  Future<List<BacktestRunHistoryEntry>> delete(
    String id, {
    BacktestRunHistoryEntry? expected,
  }) {
    checkedDelete = expected?.id;
    return super.delete(id, expected: expected);
  }
}

List<Override> _providerOverrides({
  BacktestLabRunner? runner,
  BacktestRunHistoryStore? historyStore,
}) => [
  dongpaEffectiveConfigProvider.overrideWith((ref) async => _dongpaConfig),
  breakoutConfigProvider.overrideWith((ref) async => _breakoutConfig),
  dongpaPriceDataProvider.overrideWith((ref) async => _priceData),
  dongpaV2SettingsProvider.overrideWith(
    (ref) async => DongpaV2Settings.standardDefault,
  ),
  backtestRunHistoryStoreProvider.overrideWithValue(
    historyStore ?? _InMemoryHistoryStore(),
  ),
  if (runner != null) backtestLabRunnerProvider.overrideWithValue(runner),
];

Future<void> _pumpCard(
  WidgetTester tester, {
  List<Override> overrides = const [],
  bool largeText = false,
}) async {
  await tester.binding.setSurfaceSize(
    largeText ? const Size(320, 690) : const Size(700, 2600),
  );
  if (largeText) {
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [..._providerOverrides(), ...overrides],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: BacktestLabCard())),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // DsExpandable(ExpansionTile) 펼치기.
  await tester.tap(find.text('백테스트 랩'));
  await tester.pumpAndSettle();
}

void main() {
  group('직접 전달한 입력 검증', () {
    Future<void> run(WidgetTester t) async {
      final button = find.byKey(const ValueKey('backtest-lab-run-button'));
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
    }

    testWidgets('시세 날짜 원문을 숨기고 해당 행을 안내한다', (t) async {
      tz.initializeTimeZones();
      final store = _InMemoryHistoryStore();
      final input = _priceData.copyWith(
        prices: const [('2022-01-03', 100), ('SYNTHETIC-PRIVATE', 101)],
      );
      await _pumpCard(
        t,
        overrides: [
          dongpaPriceDataProvider.overrideWith((_) async => input),
          backtestRunHistoryStoreProvider.overrideWithValue(store),
          backtestPriceServiceProvider.overrideWithValue(
            BacktestPriceService(
              client: MockClient(
                (_) async => throw StateError('Unexpected network request'),
              ),
            ),
          ),
        ],
      );
      await run(t);
      expect(find.textContaining('SYNTHETIC-PRIVATE'), findsNothing);
      expect(find.textContaining('일봉 2번째 행'), findsOneWidget);
      expect(find.textContaining('시세를 다시 불러오고'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('backtest-lab-preflight')),
        findsNothing,
      );
      expect(store.entries, isEmpty);
      final cost = find.byKey(const ValueKey('backtest-lab-slippage-field'));
      await t.enterText(cost, '5');
      await t.pumpAndSettle();
      expect(find.textContaining('일봉 2번째 행'), findsNothing);
    });
    for (final atPreparation in [true, false]) {
      for (final error in [
        const FormatException('SYNTHETIC-PRIVATE'),
        StateError('SYNTHETIC-PRIVATE'),
      ]) {
        testWidgets(
          '임의 예외를 가리고 재시도한다 · 준비 $atPreparation · ${error.runtimeType}',
          (t) async {
            final runner = _FailsOnce(error, atPreparation: atPreparation);
            final store = _InMemoryHistoryStore();
            await _pumpCard(
              t,
              overrides: _providerOverrides(
                runner: runner,
                historyStore: store,
              ),
            );
            if (!atPreparation) await run(t);
            await run(t);
            expect(find.textContaining('SYNTHETIC-PRIVATE'), findsNothing);
            expect(find.textContaining('다시 시도하세요'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('backtest-lab-result-basis')),
              findsNothing,
            );
            expect(store.entries, isEmpty);
            if (atPreparation) await run(t);
            await run(t);
            expect(find.textContaining('다시 시도하세요'), findsNothing);
            expect(
              find.byKey(const ValueKey('backtest-lab-result-basis')),
              findsOneWidget,
            );
            expect(store.entries, hasLength(1));
          },
        );
      }
    }
  });

  testWidgets('카드 렌더 → 시나리오 행 표시', (tester) async {
    await _pumpCard(tester);

    expect(
      find.byKey(const ValueKey('backtest-lab-symbol-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-slippage-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-start-date-button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-end-date-button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-run-button')),
      findsOneWidget,
    );
    expect(find.text('SOXL'), findsOneWidget);
    expect(find.text('최신'), findsOneWidget);
  });

  testWidgets('미국 종목 기호의 하이픈을 보존하고 잘못된 문자를 조용히 바꾸지 않는다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    await _pumpCard(
      tester,
      overrides: [backtestLabRunnerProvider.overrideWithValue(runner)],
    );
    final field = find.byKey(const ValueKey('backtest-lab-symbol-field'));
    final button = find.byKey(const ValueKey('backtest-lab-run-button'));
    await tester.enterText(field, 'aapl-1!');
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.textContaining('종목 기호를 확인'), findsOneWidget);
    expect(runner.capturedScenario, isNull);
    await tester.enterText(field, 'brk-b');
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(runner.capturedScenario?.symbol, 'BRK-B');
  });

  testWidgets('음수·범위 초과·잘못된 소수는 수정 없이 차단한다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    await _pumpCard(
      tester,
      overrides: [backtestLabRunnerProvider.overrideWithValue(runner)],
    );
    final field = find.byKey(const ValueKey('backtest-lab-slippage-field'));
    for (final bad in ['-12.5', '1..5', '1000.1', '', '1a5', 'NaN']) {
      await tester.enterText(field, bad);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('0~1,000bp'), findsOneWidget);
      expect(runner.capturedScenario, isNull);
    }
  });

  testWidgets('최신 종가가 없으면 임의 실행하지 않고 사용자가 종료일을 바꾼 뒤 재점검한다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult(), stale: true);
    await _pumpCard(
      tester,
      overrides: [backtestLabRunnerProvider.overrideWithValue(runner)],
    );
    final run = find.byKey(const ValueKey('backtest-lab-run-button'));
    await tester.tap(run);
    await tester.pumpAndSettle();
    final start = runner.capturedScenario!.startDate;
    expect(find.text('시세 다시 점검'), findsOneWidget);
    expect(runner.callCount, 0);
    await tester.tap(
      find.byKey(const ValueKey('backtest-lab-use-available-end')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('backtest-lab-preflight')), findsNothing);
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(
      runner.capturedScenario!.endDate,
      start.add(const Duration(days: 10)),
    );
    expect(find.text('백테스트 실행'), findsOneWidget);
    expect(runner.callCount, 0);
  });

  for (final (issue, detail) in [
    (BacktestPathIssue.missing, '일별 자료 수'),
    (BacktestPathIssue.sessions, '거래일이 중복'),
    (BacktestPathIssue.range, '계산에 사용한 기간'),
    (BacktestPathIssue.initialCapital, '시작 자본'),
    (BacktestPathIssue.value, '계산에 사용할 수 없는 금액'),
    (BacktestPathIssue.cashFlows, '입출금의 날짜와 합계'),
    (BacktestPathIssue.performance, '입출금으로 확인한 성과'),
    (BacktestPathIssue.summary, '수익률·낙폭 요약'),
  ]) {
    testWidgets('손상된 전략 경로 · $detail 안내 후 차트·파생 지표·저장을 보류한다', (tester) async {
      final account = _fakeSeries();
      final path = account.equity;
      void setEquity(int at, double value) {
        path[at] = EquityPoint(date: path[at].date, equity: value);
      }

      switch (issue) {
        case BacktestPathIssue.missing:
          path.removeRange(1, path.length);
        case BacktestPathIssue.sessions:
          path[1] = path.first;
        case BacktestPathIssue.initialCapital:
          setEquity(0, 0);
        case BacktestPathIssue.value:
          setEquity(1, double.infinity);
        case BacktestPathIssue.performance:
          setEquity(1, 10799);
        case BacktestPathIssue.summary:
          setEquity(path.length - 1, 11201);
        case BacktestPathIssue.range:
        case BacktestPathIssue.cashFlows:
          break;
      }
      final broken = _fakeResult(
        account: account,
        performance: issue == BacktestPathIssue.performance
            ? _fakeSeries()
            : null,
        until: issue == BacktestPathIssue.range ? DateTime(2022, 2, 2) : null,
        deposits: issue == BacktestPathIssue.cashFlows ? 100 : 0,
      );
      final history = _InMemoryHistoryStore();
      await _pumpCard(
        tester,
        overrides: _providerOverrides(
          runner: _FakeBacktestLabRunner(broken),
          historyStore: history,
        ),
      );
      final run = find.byKey(const ValueKey('backtest-lab-run-button'));
      await tester.tap(run);
      await tester.pumpAndSettle();
      await tester.tap(run);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('backtest-lab-invalid-path')),
        findsOneWidget,
      );
      expect(find.textContaining(detail), findsOneWidget);
      for (final key in [
        'equity-chart',
        'result-basis',
        'stats-grid',
        'cash-statement',
        'stress-button',
      ]) {
        expect(find.byKey(ValueKey('backtest-lab-$key')), findsNothing);
      }
      expect(history.entries, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('중간 거래일이 어긋나면 단순 보유 차이와 범례를 함께 제외한다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult(aligned: false));
    await _pumpCard(
      tester,
      overrides: [backtestLabRunnerProvider.overrideWithValue(runner)],
    );
    final run = find.byKey(const ValueKey('backtest-lab-run-button'));
    await tester.tap(run);
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('backtest-lab-benchmark-unavailable')),
      findsOneWidget,
    );
    expect(find.text('┄ 단순 보유'), findsNothing);
    expect(find.textContaining('보유 대비 +'), findsNothing);
    expect(find.text('12.00%'), findsWidgets);
  });

  testWidgets('실체결 비용을 직접 수정하면 관측 표본 출처를 제거한다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    await _pumpCard(
      tester,
      overrides: [
        backtestLabRunnerProvider.overrideWithValue(runner),
        executionCostRecommendationProvider('SOXL').overrideWith(
          (_) async => ExecutionCostRecommendation(
            brokerScope: 'test-only',
            symbol: 'SOXL',
            buySamples: 11,
            sellSamples: 14,
            buyP75Bps: 3,
            sellP75Bps: 4.25,
            recommendedPerSideBps: 4.3,
            calculatedAtUtc: DateTime.utc(2026, 1, 3),
          ),
        ),
      ],
    );
    final run = find.byKey(const ValueKey('backtest-lab-run-button'));
    await tester.tap(
      find.byKey(const ValueKey('backtest-lab-calibrate-cost-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(runner.capturedScenario!.extraCostPerSideBps, 4.3);
    expect(runner.capturedScenario!.calibration?.sellP75, 4.25);
    expect(find.textContaining('매수 11건 · 매도 14건'), findsOneWidget);
    expect(find.textContaining('test-only'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('backtest-lab-slippage-field')),
      '5.5',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('매수 11건 · 매도 14건'), findsNothing);
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(runner.capturedScenario!.extraCostPerSideBps, 5.5);
    expect(runner.capturedScenario!.calibration, isNull);
  });

  testWidgets('실행 기록 저장 실패 시 결과는 남기고 오류에 기기 경로를 노출하지 않는다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    await _pumpCard(
      tester,
      overrides: _providerOverrides(
        runner: runner,
        historyStore: _InMemoryHistoryStore(failWrite: true),
      ),
    );
    final run = find.byKey(const ValueKey('backtest-lab-run-button'));
    await tester.tap(run);
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(find.textContaining('실행 기록을 저장하지 못했습니다'), findsOneWidget);
    expect(
      tester
          .widget<KoreanText>(
            find.byKey(const ValueKey('backtest-lab-cash-blocked')),
          )
          .text,
      contains('한도 부족으로 매수 3건 제외'),
    );
    expect(find.textContaining('sensitive-path'), findsNothing);
    expect(
      find.byKey(const ValueKey('backtest-lab-result-basis')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('backtest-lab-slippage-field')),
      '3',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('실행 기록을 저장하지 못했습니다'), findsNothing);
    expect(
      find.byKey(const ValueKey('backtest-lab-result-basis')),
      findsNothing,
    );
  });

  for (final reason in ['일치', '기간', '시세']) {
    testWidgets('320dp·1.8배 글꼴에서 실행 기록 비교 조건 확인 · $reason', (tester) async {
      final scenario = _fakeResult().scenario;
      final store = _InMemoryHistoryStore();
      await store.append(
        _historyEntry(
          id: 'first',
          configHash: 'abc',
          source: _preparedFor(scenario),
          executedAt: DateTime(2026, 1, 1),
        ),
      );
      await store.append(
        _historyEntry(
          id: 'second',
          seedSplit: 7,
          totalReturnRate: .30,
          source: _preparedFor(
            scenario,
            day: reason == '기간' ? 5 : 4,
            digest: reason == '시세' ? 'other' : 'test',
          ),
        ),
      );
      await _pumpCard(
        tester,
        overrides: _providerOverrides(historyStore: store),
        largeText: true,
      );
      Future<void> select(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await select(find.text('실행 기록'));
      await select(find.byType(Checkbox).first);
      await select(find.byType(Checkbox).last);
      await select(
        find.byKey(const ValueKey('backtest-lab-history-compare-button')),
      );
      expect(
        find.byKey(const ValueKey('backtest-lab-compare-dialog')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('backtest-lab-comparison-warning')),
        reason == '일치' ? findsNothing : findsOneWidget,
      );
      expect(find.text('연복리 수익률'), findsNothing);
      expect(find.text('산출 제외'), findsWidgets);
      final compared = find.descendant(
        of: find.byKey(const ValueKey('backtest-lab-compare-stats-table')),
        matching: find.text('30.00%'),
      );
      final baseline = find.descendant(
        of: find.byKey(const ValueKey('backtest-lab-compare-stats-table')),
        matching: find.text('12.00%'),
      );
      expect(
        tester.widget<Text>(compared).style!.color ==
            tester.widget<Text>(baseline).style!.color,
        reason != '일치',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('실행 버튼 → fake runner 호출 → 결과 렌더', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    final historyStore = _InMemoryHistoryStore();
    await _pumpCard(
      tester,
      overrides: _providerOverrides(runner: runner, historyStore: historyStore),
    );

    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('backtest-lab-preflight')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();

    expect(runner.callCount, 1);
    expect(runner.capturedScenario?.symbol, 'SOXL');
    expect(runner.capturedScenario?.strategy, BacktestStrategy.dongpa);

    // 통계 타일 렌더.
    expect(
      find.byKey(const ValueKey('backtest-lab-stats-grid')),
      findsOneWidget,
    );
    expect(find.text('12.00%'), findsWidgets); // 총수익률 0.12

    // 차트 렌더.
    expect(
      find.byKey(const ValueKey('backtest-lab-equity-chart')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-drawdown-chart')),
      findsOneWidget,
    );

    // 몬테카를로 섹션 렌더.
    expect(
      find.byKey(const ValueKey('backtest-lab-monte-carlo-section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-calculation-basis')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-result-basis')),
      findsOneWidget,
    );
    expect(find.textContaining('동파 V1 · SOXL'), findsOneWidget);
    expect(find.text('보유 대비 +4.00%p'), findsOneWidget);
    expect(find.text('보유 대비 2.00%p 큼'), findsOneWidget);
    expect(find.text('고점 2022-01-10'), findsOneWidget);
    expect(find.text('저점 2022-01-20'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('backtest-lab-monte-carlo-limit')),
      findsOneWidget,
    );

    // 실행 성공 시 실행 기록에 자동 저장된다 — 저장소에서 직접 확인.
    final history = await historyStore.load();
    expect(history, hasLength(1));
    expect(history.single.symbol, 'SOXL');
    expect(history.single.strategy, BacktestStrategy.dongpa);
    expect(history.single.stats.totalReturnRate, 0.12);

    // 실행 기록 섹션에도 즉시 반영된다.
    await tester.tap(find.text('실행 기록'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('backtest-lab-history-list')),
      findsOneWidget,
    );
  });

  testWidgets('동파 V2 탭은 V2 시나리오와 독립 설정으로 준비한다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    await _pumpCard(tester, overrides: _providerOverrides(runner: runner));

    await tester.tap(find.text('동파 V2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();

    expect(runner.capturedScenario?.strategy, BacktestStrategy.dongpaV2);
    expect(
      find.byKey(const ValueKey('backtest-lab-preflight')),
      findsOneWidget,
    );
  });

  testWidgets('실행 후 입력을 바꾸면 이전 준비·결과를 즉시 무효화한다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    await _pumpCard(tester, overrides: _providerOverrides(runner: runner));

    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('backtest-lab-stats-grid')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('backtest-lab-slippage-field')),
      '12.5',
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('backtest-lab-stats-grid')), findsNothing);
    expect(find.byKey(const ValueKey('backtest-lab-preflight')), findsNothing);
  });

  testWidgets('실행 중에는 심볼·비용 입력을 수정할 수 없다', (tester) async {
    final runner = _PendingBacktestLabRunner(_fakeResult());
    await _pumpCard(tester, overrides: _providerOverrides(runner: runner));

    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pump();

    final symbol = tester.widget<TextField>(
      find.byKey(const ValueKey('backtest-lab-symbol-field')),
    );
    final cost = tester.widget<TextField>(
      find.byKey(const ValueKey('backtest-lab-slippage-field')),
    );
    expect(symbol.enabled, isFalse);
    expect(cost.enabled, isFalse);

    runner.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('UTC로 기록된 자정 전후 두 실행은 기기 달력의 실행 날짜로 검색한다', (t) async {
    final midnight = DateTime(2026, 11, 1);
    final before = midnight.subtract(const Duration(seconds: 1));
    final store = _InMemoryHistoryStore();
    store.entries.addAll([
      saved('earlier', at: before.toUtc()),
      saved('later', at: midnight.toUtc()),
    ]);
    await _pumpCard(t, overrides: _providerOverrides(historyStore: store));
    await t.tap(find.text('실행 기록'));
    await t.pumpAndSettle();
    final query = find.byKey(const ValueKey('lab-history-query'));
    await t.ensureVisible(query);
    for (final (day, expected, hidden) in [
      (dateDash(before), 'earlier', 'later'),
      (dateCompact(midnight), 'later', 'earlier'),
    ]) {
      await t.enterText(query, day);
      await t.pumpAndSettle();
      expect(
        find.byKey(ValueKey('backtest-lab-history-row-$expected')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('backtest-lab-history-row-$hidden')),
        findsNothing,
      );
    }
  });

  testWidgets('V2 이력의 입출금과 자금 부족·미청산 건수는 구버전의 빈 수치와 구분한다', (t) async {
    final store = _InMemoryHistoryStore();
    final raw = saved(
      'current',
      at: DateTime.utc(2026, 11, 2),
      strategy: BacktestStrategy.dongpaV2,
    ).toJson();
    final stats = raw['stats'] as Map<String, dynamic>;
    stats['isAnnualized'] = true;
    stats['cashBlockedBuys'] = 17;
    stats['cagr'] = .055;
    raw['totalWealthStats'] = {...stats, 'totalReturnRate': .0325};
    raw['cumulativeContributions'] = 1234.5;
    raw['cumulativeWithdrawals'] = 43.21;
    raw['pendingForcedExitCount'] = 3;
    store.entries.addAll([
      BacktestRunHistoryEntry.fromJson(raw),
      saved('legacy', schema: 1, strategy: BacktestStrategy.dongpaV2),
    ]);
    await _pumpCard(
      t,
      overrides: _providerOverrides(historyStore: store),
      largeText: true,
    );
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    await tap(find.text('실행 기록'));
    await tap(find.byType(Checkbox).first);
    await tap(find.byType(Checkbox).last);
    await tap(
      find.byKey(const ValueKey('backtest-lab-history-compare-button')),
    );
    expect(
      find.byKey(const ValueKey('lab-history-dialog-reason-legacy')),
      findsOneWidget,
    );
    final table = find.byKey(
      const ValueKey('backtest-lab-compare-stats-table'),
    );
    Finder cell(String value) =>
        find.descendant(of: table, matching: find.text(value));
    for (final value in [
      '연복리 수익률',
      '자금 부족 매수 제외',
      '17건',
      '순손익 / 초기자본',
      '누적 입금',
      r'$1,234.50',
      '누적 출금',
      r'$43.21',
      '예정일 도래 미청산',
      '3건',
    ]) {
      expect(cell(value), findsOneWidget, reason: value);
    }
    expect(cell('산출 제외'), findsAtLeastNWidgets(5));
    expect(cell(r'$0.00'), findsNothing);
    expect(
      find.descendant(of: table, matching: find.textContaining('5.50%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.textContaining('3.25%')),
      findsOneWidget,
    );
    await tap(find.text('닫기'));
  });

  testWidgets('320dp·두 배 글꼴 · 세 기록을 검색해 선택하고 다른 조건만 해제한 뒤 비교한다', (t) async {
    final store = _InMemoryHistoryStore();
    store.entries.addAll([
      saved(
        'runA',
        at: DateTime(2026, 7, 10),
        brokerScope: 'do-not-show-scope',
      ),
      saved(
        'runB',
        at: DateTime(2026, 7, 11),
        parts: 7,
        fee: 7,
        rate: .09,
        full: {'seed_split': 7, 'note': 'private-test-note'},
      ),
      saved(
        'runC',
        at: DateTime(2026, 7, 12),
        last: 12,
        digest: '${"a" * 63}b',
        engine: 'backtest-engine-v2',
        rate: -.06,
      ),
      saved(
        'runD',
        at: DateTime(2026, 7, 13),
        strategy: BacktestStrategy.breakout,
        symbol: 'QQQ',
      ),
    ]);
    await _pumpCard(
      t,
      overrides: _providerOverrides(historyStore: store),
      largeText: true,
    );
    t.platformDispatcher.textScaleFactorTestValue = 2;
    await t.pumpAndSettle();
    Finder key(String name) => find.byKey(ValueKey(name));
    Finder box(String id) => find.descendant(
      of: key('backtest-lab-history-row-$id'),
      matching: find.byType(Checkbox),
    );
    Future<void> tap(Finder target) async {
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    await tap(find.text('실행 기록'));
    final query = key('lab-history-query');
    Future<void> search(String value) async {
      await t.ensureVisible(query);
      await t.enterText(query, value);
      await t.pumpAndSettle();
    }

    await search('dongpa soxl 20260710');
    expect(find.text('전체 4건 중 1건 표시'), findsOneWidget);
    await tap(box('runA'));
    await search('동파 V1 2026-07-11');
    await tap(box('runB'));
    expect(find.textContaining('저장된 엔진 설정에 차이'), findsOneWidget);
    expect(find.textContaining('편도 추가 비용이 다릅니다.'), findsOneWidget);
    await search('runC');
    await tap(box('runC'));
    for (final reason in ['period', 'market', 'engine']) {
      expect(key('lab-history-reason-$reason'), findsOneWidget);
    }
    expect(find.text('기록 3 · 사용한 시세가 다릅니다.'), findsOneWidget);
    await search('qqq 돌파');
    expect(t.widget<Checkbox>(box('runD')).onChanged, isNull);
    await search('nonexistent');
    expect(find.textContaining('검색 결과가 없습니다.'), findsOneWidget);
    expect(find.text('비교 (3/3)'), findsOneWidget);
    final compare = key('backtest-lab-history-compare-button');
    await tap(compare);
    expect(key('backtest-lab-comparison-warning'), findsOneWidget);
    expect(key('lab-history-dialog-reason-period'), findsOneWidget);
    expect(key('lab-history-dialog-reason-engine'), findsOneWidget);
    expect(key('lab-history-dialog-reason-market'), findsOneWidget);
    expect(find.textContaining('do-not-show'), findsNothing);
    expect(find.textContaining('private-test'), findsNothing);
    await tap(find.text('닫기'));
    await tap(key('lab-history-remove-runC'));
    expect(find.text('비교 (2/3)'), findsOneWidget);
    expect(key('lab-history-reason-market'), findsNothing);
    await tap(compare);
    expect(key('backtest-lab-comparison-warning'), findsNothing);
    expect(find.text('편도 추가(bp)'), findsOneWidget);
    await tap(find.text('닫기'));
    await tap(find.byTooltip('기록 검색 지우기'));
    expect(t.widget<Checkbox>(box('runD')).onChanged, isNotNull);
    await tap(key('backtest-lab-history-delete-runA'));
    expect(find.text('비교 (1/3)'), findsOneWidget);
    expect(t.widget<OutlinedButton>(compare).onPressed, isNull);
    expect(store.entries.map((e) => e.id), isNot(contains('runA')));
  });

  for (final damagedRoot in [true, false]) {
    testWidgets('읽기 전용 이력에서 계산을 보존하고 복구한 파일만 편집한다. 전체 손상 $damagedRoot', (
      t,
    ) async {
      final store = _GuardedHistory()
        ..badRoot = damagedRoot
        ..badRows = damagedRoot ? 0 : 2;
      store.entries.addAll([saved('g1'), saved('g2')]);
      await _pumpCard(
        t,
        overrides: _providerOverrides(
          runner: _FakeBacktestLabRunner(_fakeResult()),
          historyStore: store,
        ),
      );
      Finder key(String name) => find.byKey(ValueKey(name));
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap(find.text('실행 기록'));
      expect(key('lab-history-readonly'), findsOneWidget);
      final remove = key('backtest-lab-history-delete-g1');
      if (damagedRoot) {
        expect(remove, findsNothing);
        expect(find.text('실행 기록 없음'), findsNothing);
      } else {
        expect(t.widget<IconButton>(remove).onPressed, isNull);
        expect(find.textContaining('기록 2건을 확인할 수 없습니다.'), findsOneWidget);
        await tap(find.byType(Checkbox).first);
        await tap(find.byType(Checkbox).last);
        await tap(key('backtest-lab-history-compare-button'));
        expect(key('backtest-lab-compare-dialog'), findsOneWidget);
        await tap(find.text('닫기'));
      }
      final run = key('backtest-lab-run-button');
      await tap(run);
      await tap(run);
      expect(key('backtest-lab-result-basis'), findsOneWidget);
      expect(find.textContaining('실행 기록을 저장하지 못했습니다'), findsOneWidget);
      expect(store.appendCalls, 0);
      expect(store.entries, hasLength(2));
      await tap(key('lab-history-reload'));
      expect(key('lab-history-readonly'), findsOneWidget);
      store.badRoot = false;
      store.badRows = 0;
      await tap(key('lab-history-reload'));
      expect(key('lab-history-readonly'), findsNothing);
      expect(t.widget<IconButton>(remove).onPressed, isNotNull);
      expect(store.appendCalls, 0);
      await tap(remove);
      expect(store.checkedDelete, 'g1');
      expect(store.entries.single.id, 'g2');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('실행 기록 삭제 버튼으로 개별 기록을 지운다', (tester) async {
    final store = _InMemoryHistoryStore();
    await store.append(_historyEntry(id: 'h1'));

    await _pumpCard(tester, overrides: _providerOverrides(historyStore: store));
    await tester.tap(find.text('실행 기록'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('backtest-lab-history-row-h1')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('backtest-lab-history-delete-h1')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('backtest-lab-history-row-h1')),
      findsNothing,
    );
    expect(await store.load(), isEmpty);
  });

  testWidgets('2건 선택 후 비교 → 서로 다른 파라미터·통계가 모달에 렌더된다', (tester) async {
    final store = _InMemoryHistoryStore();
    await store.append(
      _historyEntry(id: 'h1', seedSplit: 5, totalReturnRate: 0.12),
    );
    await store.append(
      _historyEntry(id: 'h2', seedSplit: 7, totalReturnRate: 0.30),
    );

    await _pumpCard(tester, overrides: _providerOverrides(historyStore: store));
    await tester.tap(find.text('실행 기록'));
    await tester.pumpAndSettle();

    // 비교 버튼은 2건 미만 선택 시 비활성.
    final compareButton = find.byKey(
      const ValueKey('backtest-lab-history-compare-button'),
    );
    expect(tester.widget<OutlinedButton>(compareButton).onPressed, isNull);

    await tester.tap(find.byType(Checkbox).at(0));
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();

    expect(tester.widget<OutlinedButton>(compareButton).onPressed, isNotNull);

    await tester.tap(compareButton);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('backtest-lab-compare-dialog')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-compare-params-table')),
      findsOneWidget,
    );
    // seedSplit 값이 서로 다르므로 diff 행에 두 값이 모두 표시된다.
    expect(find.text('5'), findsWidgets);
    expect(find.text('7'), findsWidgets);
    // 총수익률이 서로 다르므로 두 값 모두 통계 표에 렌더된다.
    expect(find.text('12.00%'), findsWidgets);
    expect(find.text('30.00%'), findsWidgets);
    expect(
      find.byKey(const ValueKey('backtest-lab-comparison-warning')),
      findsOneWidget,
    );
  });

  for (final invalid in [false, true]) {
    testWidgets('예정일 당일의 경고·거래 필터·저장 요약은 같은 거래만 집계한다. 손상 여부 $invalid', (
      t,
    ) async {
      final series = _fakeSeries();
      series.trades.addAll([
        TradeRecord(
          entryDate: DateTime(2022, 1, 20),
          entryPrice: 96,
          qty: 2,
          scheduledExitDate: DateTime(2022, 2, 1, 22),
          tag: 'AG',
        ),
        TradeRecord(
          entryDate: DateTime(2022, 1, 20),
          entryPrice: 96,
          qty: 2,
          scheduledExitDate: DateTime(2022, 2, 2),
          tag: 'AG',
        ),
        if (invalid)
          TradeRecord(
            entryDate: DateTime(2022, 1, 20),
            entryPrice: 96,
            qty: 0,
            scheduledExitDate: DateTime(2022, 1, 31),
            tag: 'SF',
          ),
      ]);
      final result = BacktestRunResult(
        scenario: _fakeResult().scenario,
        series: series,
        stats: _fakeStats(),
        benchmark: _benchmark,
        benchmarkEquity: _fakeBenchmarkEquity(),
        monteCarlo: _monteCarlo,
        elapsed: Duration.zero,
        simulationEnd: DateTime(2022, 2, 1),
      );
      final store = _InMemoryHistoryStore();
      await _pumpCard(
        t,
        overrides: _providerOverrides(
          runner: _FakeBacktestLabRunner(result),
          historyStore: store,
        ),
      );
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      final button = find.byKey(const ValueKey('backtest-lab-run-button'));
      await tap(button);
      await tap(button);
      expect(find.textContaining('미청산인 포지션 1건'), findsOneWidget);
      if (invalid) {
        expect(store.entries, isEmpty);
        expect(
          find.byKey(const ValueKey('lab-trades-unverified')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('backtest-lab-monte-carlo-section')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('backtest-lab-stats-grid')),
          findsNothing,
        );
      } else {
        expect(store.entries.single.pendingForcedExitCount, 1);
        expect(
          find.byKey(const ValueKey('backtest-lab-stats-grid')),
          findsOneWidget,
        );
      }
      await tap(find.text('트레이드 목록'));
      await tap(find.byKey(const ValueKey('lab-trade-filter-due')));
      expect(find.textContaining('검색 결과 1건'), findsOneWidget);
      expect(find.text('예정일 도래 · 미청산'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('backtest-lab-trade-row-3')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('backtest-lab-trade-row-4')),
        findsNothing,
      );
    });
  }

  testWidgets('트레이드 표: 미청산 트레이드는 보유중으로 표시', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult());
    await _pumpCard(tester, overrides: _providerOverrides(runner: runner));

    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();

    // 트레이드 목록 DsExpandable 펼치기.
    await tester.tap(find.text('트레이드 목록'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('backtest-lab-trades-table')),
      findsOneWidget,
    );
    expect(find.text('보유중'), findsOneWidget);
  });

  testWidgets('monteCarlo가 null이면 섹션이 생략된다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResult(withMonteCarlo: false));
    await _pumpCard(tester, overrides: _providerOverrides(runner: runner));

    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('backtest-lab-stats-grid')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('backtest-lab-monte-carlo-section')),
      findsNothing,
    );
  });

  testWidgets('검증 결과가 있으면 통계 검증 패널이 렌더된다', (tester) async {
    final runner = _FakeBacktestLabRunner(_fakeResultWithValidation());
    await _pumpCard(tester, overrides: _providerOverrides(runner: runner));

    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('backtest-lab-validation-panel')),
      findsOneWidget,
    );
    expect(find.text('통계 검증'), findsOneWidget);
    expect(find.text('리스크 X-ray'), findsOneWidget);
    // p-value 표기(0.031).
    expect(find.textContaining('0.031'), findsOneWidget);
    // 표본 부족 문구는 나오지 않는다(모든 검증 결과가 채워짐).
    expect(find.text('표본 부족'), findsNothing);
  });

  testWidgets('같은 configHash 2건이면 감쇠 상태 칩이 표시된다', (tester) async {
    final store = _InMemoryHistoryStore();
    // 같은 입력(hash)으로 3회 실행하되 샤프가 계속 악화 → monitoring 이상.
    await store.append(
      _historyEntry(
        id: 'd1',
        configHash: 'abcd1234abcd1234',
        sharpe: 1.5,
        executedAt: DateTime(2026, 7, 10),
      ),
    );
    await store.append(
      _historyEntry(
        id: 'd2',
        configHash: 'abcd1234abcd1234',
        sharpe: 0.5,
        executedAt: DateTime(2026, 7, 11),
      ),
    );
    await store.append(
      _historyEntry(
        id: 'd3',
        configHash: 'abcd1234abcd1234',
        sharpe: 0.5,
        executedAt: DateTime(2026, 7, 12),
      ),
    );

    await _pumpCard(tester, overrides: _providerOverrides(historyStore: store));
    await tester.tap(find.text('실행 기록'));
    await tester.pumpAndSettle();

    // 짧은 configHash가 노출된다.
    expect(find.textContaining('#abcd1234'), findsWidgets);
    // 감쇠 상태 칩이 하나 이상 렌더된다(관찰/감쇠 등).
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey &&
            (w.key as ValueKey).value.toString().startsWith(
              'backtest-lab-decay-chip-',
            ),
      ),
      findsWidgets,
    );
  });

  for (final later in ['none', 'prepare', 'edit', 'other result']) {
    testWidgets('실행 도중 위젯이 dispose돼도 최신 작업만 전역 provider에 기록된다 · $later', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(700, 2600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final runner = _PendingBacktestLabRunner(_fakeResult());
      final container = ProviderContainer(
        overrides: _providerOverrides(runner: runner),
      );
      addTearDown(container.dispose);

      Future<void> showLab() async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: BacktestLabCard()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('백테스트 랩'));
        await tester.pumpAndSettle();
      }

      await showLab();
      await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('backtest-lab-run-button')));
      await tester.pump();
      expect(runner.callCount, 1);

      // 실행이 pending인 상태에서 카드를 트리에서 제거한다.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        ),
      );
      await tester.pumpAndSettle();

      BacktestRunResult? expected;
      switch (later) {
        case 'none':
          expected = runner.result;
        case 'prepare':
          await showLab();
          await tester.tap(
            find.byKey(const ValueKey('backtest-lab-run-button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('백테스트 실행'), findsOneWidget);
        case 'edit':
          await showLab();
          await tester.enterText(
            find.byKey(const ValueKey('backtest-lab-symbol-field')),
            'TQQQ',
          );
          await tester.pumpAndSettle();
        case 'other result':
          expected = _fakeResult(withMonteCarlo: false);
          container.read(backtestLabResultProvider.notifier).state = expected;
      }
      runner.complete();
      await tester.pumpAndSettle();
      expect(container.read(backtestLabResultProvider), same(expected));
      expect(tester.takeException(), isNull);
    });
  }
}

/// run()이 completer로 제어될 때까지 대기하는 fake — dispose-safety 회귀
/// 테스트용(위젯이 사라진 뒤 completer를 완료해도 예외가 나지 않아야 한다).
class _PendingBacktestLabRunner extends BacktestLabRunner {
  _PendingBacktestLabRunner(this.result)
    : super(
        priceService: BacktestPriceService(),
        priceCache: BacktestPriceCache(),
      );

  final BacktestRunResult result;
  final _completer = Completer<void>();
  int callCount = 0;

  void complete() {
    if (!_completer.isCompleted) _completer.complete();
  }

  @override
  Future<PreparedBacktestRun> prepare({
    required BacktestScenario scenario,
    required DongpaConfig dongpaBaseConfig,
    required BreakoutConfig breakoutBaseConfig,
    required DongpaPriceData dongpaPriceData,
    DongpaV2Settings? dongpaV2BaseSettings,
    DateTime Function()? clock,
  }) async => _preparedFor(scenario);

  @override
  Future<BacktestRunResult> execute(PreparedBacktestRun prepared) async {
    callCount++;
    await _completer.future;
    return result;
  }
}
