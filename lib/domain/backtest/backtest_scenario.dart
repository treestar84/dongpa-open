// 백테스트 랩(모듈 D) 시나리오 정의 + 실행 결과 묶음. 전략(동파/돌파) 불문
// 하나의 결과 객체(BacktestRunResult)로 UI(모듈 E)에 노출한다. 실행 로직
// 자체는 `lib/providers/backtest_lab_provider.dart`(BacktestLabRunner)에
// 있다 — 이 파일은 순수 데이터 모델만 담는다. 자동 파라미터 적용 없음 —
// 모든 결과는 report-only.
import '../breakout/breakout_config.dart';
import '../dongpa/dongpa_config.dart';
import '../dongpa/dongpa_types.dart' show WeekMode;
import '../dongpa_v2/dongpa_v2_config.dart';
import 'backtest_result_review.dart';
import 'backtest_series.dart';
import 'backtest_trade_book.dart';
import 'backtest_stats.dart';
import 'benchmark.dart';
import 'backtest_data_contract.dart';
import 'backtest_validation.dart';
import 'monte_carlo.dart';
import 'risk_xray.dart';

/// 백테스트 랩이 지원하는 전략.
enum BacktestStrategy { dongpa, dongpaV2, breakout }

/// Only aggregate calibration metadata travels with a saved scenario.
typedef CostCalibration = ({
  int buys,
  int sells,
  double buyP75,
  double sellP75,
  DateTime atUtc,
});

/// 백테스트 랩 실행 요청.
class BacktestScenario {
  const BacktestScenario({
    required this.strategy,
    this.symbol = 'SOXL',
    required this.startDate,
    this.endDate,
    double extraCostPerSideBps = 0,
    @Deprecated('Use extraCostPerSideBps') double? slippageBps,
    this.dongpaOverride,
    this.dongpaV2Override,
    this.breakoutOverride,
    this.calibration,
  }) : extraCostPerSideBps = slippageBps ?? extraCostPerSideBps;

  final BacktestStrategy strategy;

  /// 리플레이 대상 심볼. 'SOXL'이면 기존 동파 파이프라인 가격을 그대로
  /// 재사용하고, 그 외 심볼은 `BacktestPriceService`/`BacktestPriceCache`로
  /// 조회한다(모듈 C).
  final String symbol;

  /// 리플레이 시작일(엔진 config.startDate로 반영).
  final DateTime startDate;

  /// null이면 가용 가격의 마지막 날짜까지 리플레이한다.
  final DateTime? endDate;

  /// 매수·매도 각각의 commissionRate에 가산하는 편도 체결비용 근사(bps).
  /// 체결가·목표가를 직접 바꾸지는 않는다. 다만 전략 엔진이
  /// 수수료를 포함해 현금 가능 수량을 제한하는 경우(V2·돌파) 주문수량이
  /// 줄어들 수 있다. V1은 기존 수량 계산을 그대로 유지한다.
  final double extraCostPerSideBps;
  final CostCalibration? calibration;

  /// 기존 UI/기록 호환용 alias. 새 코드에서는 사용하지 않는다.
  @Deprecated('Use extraCostPerSideBps')
  double get slippageBps => extraCostPerSideBps;

  /// null이면 현행 effective config(레짐 승인분 반영, dongpaEffectiveConfigProvider)를
  /// 사용한다.
  final DongpaConfig? dongpaOverride;

  /// null이면 저장된 V2 설정을 사용한다. V2 엔진은 report-only로만 호출한다.
  final DongpaV2Settings? dongpaV2Override;

  /// null이면 현행 breakout config provider 값을 사용한다.
  final BreakoutConfig? breakoutOverride;
}

/// prepare 단계가 고정한 입력. execute 단계는 이 객체를 재조회 없이 소비한다.
class PreparedBacktestRun {
  const PreparedBacktestRun({
    required this.scenario,
    required this.prices,
    required this.weekModes,
    this.dongpaV2WeeklyRsi = const [],
    required this.observedClosedWeekdays,
    required this.simulationEnd,
    required this.initialCapital,
    required this.coverage,
    required this.provenance,
    required this.costModel,
    this.dongpaConfig,
    this.dongpaV2Settings,
    this.v2CostBasis,
    this.breakoutConfig,
  });

  final BacktestScenario scenario;
  final List<(DateTime, double)> prices;
  final List<WeekMode> weekModes;
  final List<(DateTime, DateTime, double)> dongpaV2WeeklyRsi;
  final Set<DateTime> observedClosedWeekdays;
  final DateTime simulationEnd;
  final double initialCapital;
  final BacktestDataCoverage coverage;
  final BacktestDataProvenance provenance;
  final BacktestCostModelSnapshot costModel;
  final DongpaConfig? dongpaConfig;
  final DongpaV2Settings? dongpaV2Settings;

  /// Immutable schedule before the scenario's surcharge. Never reconstructed
  /// by subtracting floating-point rates from the prepared configuration.
  final DongpaV2Settings? v2CostBasis;
  final BreakoutConfig? breakoutConfig;

  bool get canExecute => coverage.canExecute;
}

/// 시나리오 실행 결과. UI(모듈 E)는 이 객체 하나만 보고 렌더한다.
class BacktestRunResult {
  const BacktestRunResult({
    required this.scenario,
    required this.series,
    BacktestSeries? performanceSeries,
    required this.stats,
    required this.benchmark,
    required this.benchmarkEquity,
    required this.monteCarlo,
    required this.elapsed,
    this.coverage,
    this.provenance,
    this.costModel,
    this.totalWealthStats,
    this.cumulativeContributions = 0,
    this.cumulativeWithdrawals = 0,
    this.simulationEnd,
    this.permutation,
    this.bootstrapSharpe,
    this.walkForward,
    this.riskXray,
  }) : performanceSeries = performanceSeries ?? series;

  final BacktestScenario scenario;

  /// 통계 검증 3종 + 리스크 X-ray(모두 report-only). 일별 수익률 표본이
  /// 부족하면 각각 null — 근거 없는 수치를 0으로 채우지 않는다.
  final PermutationTestResult? permutation;
  final BootstrapSharpeResult? bootstrapSharpe;
  final WalkForwardResult? walkForward;
  final RiskXrayResult? riskXray;

  /// Raw simulated account, including cash movements.
  final BacktestSeries series;

  /// Performance and risk use this same initial-capital-scaled TWR path.
  final BacktestSeries performanceSeries;

  final BacktestStats stats;

  /// 동일 구간(시나리오 startDate~today) 단순 매수후보유 기준선(요약 통계).
  final BenchmarkStats benchmark;

  /// [benchmark]의 실측 일별 자산곡선. equity_t = initialCapital × close_t /
  /// close_0(첫 종가 기준 스케일). [series.equity]와 날짜가 1:1 대응해 UI가
  /// 두 곡선을 겹쳐 그릴 수 있다. 구간 가격이 2개 미만이거나 첫 종가가
  /// 0 이하이면 빈 리스트.
  final List<EquityPoint> benchmarkEquity;

  BacktestReview get review => BacktestReview.inspect(
    account: series,
    performance: performanceSeries,
    stats: stats,
    benchmark: benchmark,
    hold: benchmarkEquity,
    coverage: coverage,
    simulationEnd: simulationEnd,
    deposits: cumulativeContributions,
    withdrawals: cumulativeWithdrawals,
  );

  bool get hasAlignedBenchmark => review.comparable;

  /// 청산 트레이드가 2건 미만이면 통계적으로 무의미하므로 null.
  final MonteCarloResult? monteCarlo;

  final Duration elapsed;

  final BacktestDataCoverage? coverage;
  final BacktestDataProvenance? provenance;
  final BacktestCostModelSnapshot? costModel;

  /// 외부 입금은 제외하고 출금은 다시 더한 투자자 관점 성과.
  final BacktestStats? totalWealthStats;
  final double cumulativeContributions;
  final double cumulativeWithdrawals;

  /// The end actually passed to the simulation, not the requested date or
  /// device clock. Legacy in-memory results may only have the coverage or path.
  final DateTime? simulationEnd;

  BacktestTradeBook get tradeBook {
    final observed = series.equity.lastOrNull?.date;
    final actual = coverage?.effectiveEnd;
    final end = simulationEnd ?? actual ?? observed;
    final agrees =
        end != null &&
        (coverage?.canExecute ?? true) &&
        [actual, observed].whereType<DateTime>().every(
          (date) => tradingDayKey(date) == tradingDayKey(end),
        );
    return BacktestTradeBook(
      series.trades,
      start:
          coverage?.effectiveStart ??
          (series.equity.length > 1 ? series.equity[1].date : null),
      end: agrees ? end : null,
    );
  }

  int get pendingForcedExitCount => tradeBook.dueCount;
}
