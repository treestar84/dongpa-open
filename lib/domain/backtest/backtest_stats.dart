// 백테스트 통계 레이어. `BacktestSeries`(전략 불문 공용 시계열)만 소비하는
// 순수 함수 — 시뮬레이터(lib/data/dongpa/dongpa_simulator.dart,
// lib/data/breakout/breakout_simulator.dart)는 호출만 하고 절대 수정하지
// 않는다. 지표 수식은 표준 금융 통계 정의(Sharpe/Sortino/Calmar/Van Tharp SQN/
// Kelly)로 구현했다.
import 'dart:math' as math;

import '../dongpa/dongpa_types.dart';
import 'backtest_series.dart';

/// 백테스트 리플레이 결과에서 계산한 요약 통계.
class BacktestStats {
  const BacktestStats({
    required this.totalReturnRate,
    required this.cagr,
    required this.sharpe,
    required this.sortino,
    required this.calmar,
    required this.maxDrawdownRate,
    required this.maxDrawdownDays,
    required this.sqn,
    required this.meanProfitPValue,
    required this.profitFactor,
    required this.winRate,
    required this.maxConsecutiveWins,
    required this.maxConsecutiveLosses,
    required this.tradeCount,
    this.annualVolatility = 0,
    this.exposureTimeRate = 0,
    this.avgHoldingDays = 0,
    this.bestTradePnl = 0,
    this.worstTradePnl = 0,
    this.avgWinPnl = 0,
    this.avgLossPnl = 0,
    this.expectancy = 0,
    this.kellyFraction = 0,
    this.spanDays = 0,
    this.isAnnualized = false,
    this.winCount = 0,
    this.lossCount = 0,
  });

  /// 구간 전체 수익률 = (종료자산 - 시작자산) / 시작자산.
  final double totalReturnRate;

  /// 연복리수익률. 시작/종료 자산이 모두 양수이고 구간이 1년 미상일 때만
  /// 복리 환산하며, 그 외에는 [totalReturnRate]로 폴백한다.
  final double cagr;

  /// 일별 단순수익률(simple return, log-return 아님) 기준 연율화 Sharpe.
  final double sharpe;

  /// 하방편차(목표수익 미달분을 전체 기간 N으로 평균낸 표준편차)를 분모로
  /// 쓰는 연율화 Sortino.
  final double sortino;

  /// CAGR / 최대낙폭률. 낙폭이 0이면 CAGR>0일 때 +Infinity, 아니면 0.
  final double calmar;

  /// 자산 곡선(peak-to-trough) 기준 최대낙폭률(0~1).
  final double maxDrawdownRate;

  /// 최장 수중기간(underwater) — 신고점 대비 미회복 상태가 지속된 거래일 수.
  final int maxDrawdownDays;

  /// Van Tharp SQN = mean(tradePnl) / std(tradePnl) * sqrt(N). 청산
  /// 트레이드(`SimRow.realizedPnl != null`) 기준. N<2 또는 표준편차 0이면 0.
  final double sqn;

  /// 트레이드 평균손익 > 0 에 대한 단측 검정 p-value. t-분포 대신 정규분포
  /// 근사(z = mean / (std/sqrt(N)))를 사용했다 — 표본이 작을수록 실제
  /// t-분포보다 낙관적(p가 작게) 나올 수 있음에 주의. 트레이드 2건 미만이면
  /// null.
  final double? meanProfitPValue;

  /// 총이익 / 총손실(절대값). 손실이 0이면 이익>0일 때 +Infinity, 아니면 0.
  final double profitFactor;

  /// 승리 트레이드 비율(0~1).
  final double winRate;

  final int maxConsecutiveWins;
  final int maxConsecutiveLosses;

  /// 청산이 완료된 트레이드 수(realizedPnl != null인 행 수).
  final int tradeCount;

  /// 일수익률 표본표준편차 × √tradingDaysPerYear.
  final double annualVolatility;

  /// 노출시간 비율(0~1) = barsInPosition / 전체 bar 수.
  final double exposureTimeRate;

  /// 청산 트레이드의 평균 보유일수(캘린더일).
  final double avgHoldingDays;

  /// 청산 트레이드 중 최대/최소 손익.
  final double bestTradePnl;
  final double worstTradePnl;

  /// 승리/패배 트레이드 평균 손익. avgLossPnl은 음수 그대로.
  final double avgWinPnl;
  final double avgLossPnl;

  /// 기대값 = winRate×avgWinPnl + (1−winRate)×avgLossPnl.
  final double expectancy;

  /// Kelly 비중 = winRate − (1−winRate)/(avgWinPnl/|avgLossPnl|). 경계값
  /// 처리는 [_kellyFraction] 참조(승리 없음→0, 손실 표본 없음→1 상한 캡).
  final double kellyFraction;

  /// 자산곡선의 첫 기준점부터 마지막 점까지의 캘린더 일수.
  final int spanDays;

  /// [cagr]가 실제 연율화 수익률인지 여부. false면 기간수익률이다.
  final bool isAnnualized;

  final int winCount;
  final int lossCount;
}

/// [rows]([SimRow] 시계열)에서 통계를 계산한다. [seriesFromSimRows]로
/// 공용 시리즈로 변환한 뒤 [computeStatsFromSeries]에 위임한다(수치 결과는
/// 완전히 동일 — 하위호환 유지용 진입점).
BacktestStats computeBacktestStats(
  List<SimRow> rows, {
  double riskFreeRate = 0.0,
  int tradingDaysPerYear = 252,
}) {
  return computeStatsFromSeries(
    seriesFromSimRows(rows),
    riskFreeRate: riskFreeRate,
    tradingDaysPerYear: tradingDaysPerYear,
  );
}

/// 전략 불문 공용 진입점. [series]는 [seriesFromSimRows]/
/// [seriesFromBreakoutRows] 등 어댑터로 만든 [BacktestSeries]다.
/// [totalBars]는 노출시간 비율의 분모(생략 시 series.equity.length).
BacktestStats computeStatsFromSeries(
  BacktestSeries series, {
  double riskFreeRate = 0.0,
  int tradingDaysPerYear = 252,
  int? totalBars,
}) {
  final equityPoints = series.equity;
  if (equityPoints.isEmpty) {
    return const BacktestStats(
      totalReturnRate: 0,
      cagr: 0,
      sharpe: 0,
      sortino: 0,
      calmar: 0,
      maxDrawdownRate: 0,
      maxDrawdownDays: 0,
      sqn: 0,
      meanProfitPValue: null,
      profitFactor: 0,
      winRate: 0,
      maxConsecutiveWins: 0,
      maxConsecutiveLosses: 0,
      tradeCount: 0,
    );
  }

  final equity = equityPoints.map((e) => e.equity).toList(growable: false);
  final startEquity = equity.first;
  final endEquity = equity.last;
  final totalReturnRate = startEquity == 0
      ? 0.0
      : (endEquity - startEquity) / startEquity;

  final spanDays = equityPoints.last.date
      .difference(equityPoints.first.date)
      .inDays;
  final years = spanDays / 365.0;
  final isAnnualized = spanDays >= 365 && startEquity > 0 && endEquity > 0;
  final cagr = isAnnualized
      ? math.pow(endEquity / startEquity, 1 / years).toDouble() - 1.0
      : totalReturnRate;

  final dailyReturns = <double>[];
  for (var i = 1; i < equity.length; i++) {
    final prev = equity[i - 1];
    dailyReturns.add(prev == 0 ? 0.0 : (equity[i] - prev) / prev);
  }

  final meanDaily = _mean(dailyReturns);
  final stdDaily = _stdSample(dailyReturns, meanDaily);
  final rfDaily = riskFreeRate / tradingDaysPerYear;
  final sharpe = stdDaily == 0
      ? 0.0
      : ((meanDaily - rfDaily) / stdDaily) * math.sqrt(tradingDaysPerYear);
  final annualVolatility = stdDaily * math.sqrt(tradingDaysPerYear);

  // 표준 하방편차: 목표수익(rfDaily) 미달분만 제곱해 **전체 기간 N**으로 평균낸
  // 뒤 제곱근. 목표 이상인 날은 0으로 기여하되 분모 N에는 포함된다(하방편차
  // 정의 — 음수 수익만 뽑아 그 개수로 나누는 표본표준편차가 아니다).
  final downsideDeviation = _downsideDeviation(dailyReturns, rfDaily);
  final sortino = downsideDeviation == 0
      ? 0.0
      : ((meanDaily - rfDaily) / downsideDeviation) *
            math.sqrt(tradingDaysPerYear);

  var peak = equity.first;
  var maxDrawdownRate = 0.0;
  var underwaterDays = 0;
  var maxDrawdownDays = 0;
  for (final e in equity) {
    if (e >= peak) {
      peak = e;
      underwaterDays = 0;
    } else {
      underwaterDays++;
      final dd = peak == 0 ? 0.0 : (peak - e) / peak;
      if (dd > maxDrawdownRate) maxDrawdownRate = dd;
      if (underwaterDays > maxDrawdownDays) maxDrawdownDays = underwaterDays;
    }
  }

  final calmar = maxDrawdownRate == 0
      ? (cagr > 0 ? double.infinity : 0.0)
      : cagr / maxDrawdownRate;

  final closedTrades = series.trades
      .where((t) => t.pnl != null)
      .toList(growable: false);
  final trades = closedTrades.map((t) => t.pnl!).toList(growable: false);
  final tradeCount = trades.length;

  final meanTrade = _mean(trades);
  final stdTrade = _stdSample(trades, meanTrade);
  final sqn = (tradeCount < 2 || stdTrade == 0)
      ? 0.0
      : (meanTrade / stdTrade) * math.sqrt(tradeCount);

  double? meanProfitPValue;
  if (tradeCount >= 2) {
    if (stdTrade == 0) {
      meanProfitPValue = meanTrade > 0 ? 0.0 : (meanTrade == 0 ? 0.5 : 1.0);
    } else {
      final z = meanTrade / (stdTrade / math.sqrt(tradeCount));
      meanProfitPValue = 1.0 - _normalCdf(z);
    }
  }

  final wins = trades.where((p) => p > 0).toList(growable: false);
  final losses = trades.where((p) => p < 0).toList(growable: false);
  final grossProfit = wins.fold(0.0, (a, b) => a + b);
  final grossLoss = losses.fold(0.0, (a, b) => a + b).abs();
  final profitFactor = grossLoss == 0
      ? (grossProfit > 0 ? double.infinity : 0.0)
      : grossProfit / grossLoss;
  final winRate = tradeCount == 0 ? 0.0 : wins.length / tradeCount;

  var maxConsecutiveWins = 0;
  var maxConsecutiveLosses = 0;
  var curWins = 0;
  var curLosses = 0;
  for (final pnl in trades) {
    if (pnl > 0) {
      curWins++;
      curLosses = 0;
    } else if (pnl < 0) {
      curLosses++;
      curWins = 0;
    } else {
      curWins = 0;
      curLosses = 0;
    }
    if (curWins > maxConsecutiveWins) maxConsecutiveWins = curWins;
    if (curLosses > maxConsecutiveLosses) maxConsecutiveLosses = curLosses;
  }

  final denomBars = totalBars ?? equityPoints.length;
  final exposureTimeRate = denomBars == 0
      ? 0.0
      : series.barsInPosition / denomBars;

  final holdingDaysList = closedTrades
      .where((t) => t.holdingDays != null)
      .map((t) => t.holdingDays!.toDouble())
      .toList(growable: false);
  final avgHoldingDays = _mean(holdingDaysList);

  final bestTradePnl = trades.isEmpty
      ? 0.0
      : trades.reduce((a, b) => a > b ? a : b);
  final worstTradePnl = trades.isEmpty
      ? 0.0
      : trades.reduce((a, b) => a < b ? a : b);

  final avgWinPnl = _mean(wins);
  final avgLossPnl = _mean(losses);

  final expectancy = winRate * avgWinPnl + (1 - winRate) * avgLossPnl;
  final kellyFraction = _kellyFraction(
    winRate: winRate,
    avgWinPnl: avgWinPnl,
    avgLossPnl: avgLossPnl,
  );

  return BacktestStats(
    totalReturnRate: totalReturnRate,
    cagr: cagr,
    sharpe: sharpe,
    sortino: sortino,
    calmar: calmar,
    maxDrawdownRate: maxDrawdownRate,
    maxDrawdownDays: maxDrawdownDays,
    sqn: sqn,
    meanProfitPValue: meanProfitPValue,
    profitFactor: profitFactor,
    winRate: winRate,
    maxConsecutiveWins: maxConsecutiveWins,
    maxConsecutiveLosses: maxConsecutiveLosses,
    tradeCount: tradeCount,
    annualVolatility: annualVolatility,
    exposureTimeRate: exposureTimeRate,
    avgHoldingDays: avgHoldingDays,
    bestTradePnl: bestTradePnl,
    worstTradePnl: worstTradePnl,
    avgWinPnl: avgWinPnl,
    avgLossPnl: avgLossPnl,
    expectancy: expectancy,
    kellyFraction: kellyFraction,
    spanDays: spanDays,
    isAnnualized: isAnnualized,
    winCount: wins.length,
    lossCount: losses.length,
  );
}

/// Kelly 비중 = winRate − (1−winRate)/(avgWinPnl/|avgLossPnl|). 경계 처리:
/// - 승리 트레이드 없음(avgWinPnl<=0) → 0.0.
/// - 손실 트레이드 없음(avgLossPnl==0, 승리는 있음) → 1.0. 손실 표본이 아직
///   없다는 뜻이지 실제 승률 100%가 보장된다는 뜻은 아니므로, 무한대가 아닌
///   상한(전액 배팅)으로 캡한다.
/// - 그 외 표준 공식. 결과가 유한하지 않으면(NaN/Infinity) 0.0으로 방어.
double _kellyFraction({
  required double winRate,
  required double avgWinPnl,
  required double avgLossPnl,
}) {
  if (avgWinPnl <= 0) return 0.0;
  if (avgLossPnl == 0) return 1.0;
  final kelly = winRate - (1 - winRate) / (avgWinPnl / avgLossPnl.abs());
  return kelly.isFinite ? kelly : 0.0;
}

double _mean(List<double> xs) =>
    xs.isEmpty ? 0.0 : xs.reduce((a, b) => a + b) / xs.length;

/// 하방편차(downside deviation) = sqrt( Σ min(0, rᵢ − target)² / N ). 목표를
/// 웃도는 관측치는 0으로 기여하되 분모 N(전체 관측 수)에 포함된다. 표본이
/// 비었으면 0.
double _downsideDeviation(List<double> xs, double target) {
  if (xs.isEmpty) return 0.0;
  var sumSq = 0.0;
  for (final x in xs) {
    final shortfall = x - target;
    if (shortfall < 0) sumSq += shortfall * shortfall;
  }
  return math.sqrt(sumSq / xs.length);
}

/// 표본표준편차(ddof=1). 원소가 2개 미만이면 0.
double _stdSample(List<double> xs, double mean) {
  if (xs.length < 2) return 0.0;
  final sumSq = xs
      .map((x) => (x - mean) * (x - mean))
      .fold(0.0, (a, b) => a + b);
  return math.sqrt(sumSq / (xs.length - 1));
}

/// Abramowitz & Stegun 7.1.26 근사(최대오차 1.5e-7).
double _erf(double x) {
  final sign = x < 0 ? -1.0 : 1.0;
  final absX = x.abs();
  const a1 = 0.254829592;
  const a2 = -0.284496736;
  const a3 = 1.421413741;
  const a4 = -1.453152027;
  const a5 = 1.061405429;
  const p = 0.3275911;
  final t = 1.0 / (1.0 + p * absX);
  final y =
      1.0 -
      (((((a5 * t + a4) * t) + a3) * t + a2) * t + a1) *
          t *
          math.exp(-absX * absX);
  return sign * y;
}

double _normalCdf(double z) => 0.5 * (1 + _erf(z / math.sqrt2));
