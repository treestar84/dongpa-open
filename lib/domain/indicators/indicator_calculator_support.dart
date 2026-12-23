import 'dart:math' as math;

import '../compact_card_decision.dart';
import '../market/market_models.dart';
import 'indicator_models.dart';

IndicatorSignalState mansfieldState(double value) {
  if (value > 10) return IndicatorSignalState.strongBuy;
  if (value > 3) return IndicatorSignalState.buy;
  if (value >= 0) return IndicatorSignalState.healthy;
  if (value > -3) return IndicatorSignalState.neutral;
  if (value > -10) return IndicatorSignalState.caution;
  if (value > -20) return IndicatorSignalState.danger;
  return IndicatorSignalState.avoid;
}

IndicatorStatus indicatorAvailable(
  IndicatorFamily family,
  IndicatorSignalState state, {
  required String reason,
  double? value,
  Map<String, double> metrics = const {},
}) {
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: value,
    metrics: metrics,
    reason: reason,
    detailLines: [reason],
    compactDecision: _indicatorCompactDecision(
      state: state,
      reason: reason,
      value: value,
      metrics: metrics,
    ),
  );
}

IndicatorStatus indicatorUnavailable(IndicatorFamily family, String reason) {
  final entry = indicatorEntry(family);
  return IndicatorStatus.unavailable(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    reason: reason,
  );
}

CompactCardDecision _indicatorCompactDecision({
  required IndicatorSignalState state,
  required String reason,
  required double? value,
  required Map<String, double> metrics,
}) {
  final compactQuality = _compactQualityScore(metrics);
  final compactRisk = _compactRiskScore(metrics);
  return CompactCardDecision.available(
    stateOrScore: state.label,
    primaryValue: _compactValue(value) ?? _firstMetricValue(metrics),
    confirmationValue: compactQuality ?? state.label,
    blockerRiskValue: compactRisk ?? (reason.isEmpty ? '특이사항 없음' : reason),
  );
}

String? _compactQualityScore(Map<String, double> metrics) {
  const keys = [
    'rsQualityScore',
    'mansfieldLeadershipScore',
    'trendTemplateStage2QualityScore',
    'squeezeSetupQualityScore',
    'macdMomentumQualityScore',
    'rsiMomentumQualityScore',
    'bollingerVolatilityQualityScore',
    'ichimokuTrendQualityScore',
    'smcConfidenceScore',
    'overlayQualityScore',
    'anchoredVwapBalanceQualityScore',
    'adxTrendQualityScore',
    'obvConfirmationQualityScore',
    'volumeProfileApproximationQuality',
    'superTrendQualityScore',
    'trendlineBreakoutQualityScore',
    'waveTrendMomentumQualityScore',
    'mfiMomentumQualityScore',
    'keltnerBreakoutQualityScore',
    'parabolicSarTrendQualityScore',
    'hullTrendQualityScore',
    'intrabarStrengthQualityScore',
    'barPositionReversalQualityScore',
    'barPositionDeltaQualityScore',
    'high52wRatioQualityScore',
    'carhartMomentumQualityScore',
    'returnSkewCalmQualityScore',
    'rollingBetaRiskAppetiteQualityScore',
  ];
  for (final key in keys) {
    final value = metrics[key];
    if (value != null && value.isFinite) {
      return '품질 ${value.clamp(0.0, 100.0).toStringAsFixed(0)}점';
    }
  }
  return null;
}

String? _compactRiskScore(Map<String, double> metrics) {
  const keys = [
    'rsRelativeWeaknessRiskScore',
    'mansfieldLeadershipRiskScore',
    'trendTemplateStage2FailureRiskScore',
    'squeezeFailureRiskScore',
    'macdFalseSignalRiskScore',
    'rsiReversalRiskScore',
    'bollingerMeanReversionRiskScore',
    'ichimokuCloudFailureRiskScore',
    'smcExecutionRiskScore',
    'overlayRangeReversalRiskScore',
    'anchoredVwapExtensionRiskScore',
    'adxTrendFailureRiskScore',
    'obvDivergenceRiskScore',
    'volumeProfileApproximationRiskScore',
    'superTrendFlipRiskScore',
    'trendlineFalseBreakRiskScore',
    'waveTrendReversalRiskScore',
    'mfiReversalRiskScore',
    'keltnerMeanReversionRiskScore',
    'parabolicSarFlipRiskScore',
    'hullReversalRiskScore',
    'intrabarStrengthReversalRiskScore',
    'barPositionReversalRiskScore',
    'barPositionDeltaRiskScore',
    'high52wRatioDrawdownRiskScore',
    'carhartMomentumRiskScore',
    'returnSkewStressRiskScore',
    'rollingBetaLeverageRiskScore',
  ];
  for (final key in keys) {
    final value = metrics[key];
    if (value != null && value.isFinite) {
      return '위험 ${value.clamp(0.0, 100.0).toStringAsFixed(0)}점';
    }
  }
  return null;
}

String _firstMetricValue(Map<String, double> metrics) {
  for (final entry in metrics.entries) {
    if (entry.value.isFinite) return _compactValue(entry.value) ?? '확인 불가';
  }
  return '확인 불가';
}

String? _compactValue(double? value) {
  if (value == null || !value.isFinite) return null;
  final absolute = value.abs();
  if (absolute >= 100) return value.toStringAsFixed(0);
  if (absolute >= 10) return value.toStringAsFixed(1);
  return value.toStringAsFixed(2);
}

IndicatorRegistryEntry indicatorEntry(IndicatorFamily family) {
  return defaultIndicatorRegistry.singleWhere(
    (entry) => entry.family == family,
  );
}

List<MarketChartBar> ascendingBars(List<MarketChartBar> bars) {
  return [...bars]..sort((left, right) => left.time.compareTo(right.time));
}

List<double> alignedRatios(
  List<MarketChartBar> bars,
  List<MarketChartBar> benchmarkBars,
  int window,
) {
  final selected = bars.sublist(bars.length - window);
  final benchmark = benchmarkBars.sublist(benchmarkBars.length - window);
  return [
    for (var index = 0; index < window; index += 1)
      benchmark[index].close == 0
          ? 0
          : selected[index].close / benchmark[index].close,
  ];
}

double average(List<double> values) {
  return values.reduce((left, right) => left + right) / values.length;
}

double movingAverage(List<double> values, int period) {
  final window = values.sublist(values.length - period);
  return average(window);
}

double standardDeviation(List<double> values, double averageValue) {
  final variance =
      values
          .map((value) {
            final delta = value - averageValue;
            return delta * delta;
          })
          .reduce((left, right) => left + right) /
      values.length;
  return variance <= 0 ? 0 : math.sqrt(variance);
}

double averageTrueRange(List<MarketChartBar> bars) {
  final ranges = <double>[];
  for (var index = 1; index < bars.length; index += 1) {
    final bar = bars[index];
    final previousClose = bars[index - 1].close;
    ranges.add(
      maxDouble(
        bar.high - bar.low,
        maxDouble(
          (bar.high - previousClose).abs(),
          (bar.low - previousClose).abs(),
        ),
      ),
    );
  }
  return ranges.isEmpty ? 0 : average(ranges);
}

SuperTrendSnapshot superTrendSnapshot(
  List<MarketChartBar> bars, {
  required int period,
  required double multiplier,
}) {
  final trueRanges = trueRangeSeries(bars);
  var atr = average(trueRanges.take(period).toList());
  var bar = bars[period - 1];
  var middle = (bar.high + bar.low) / 2;
  var trueRange = trueRanges[period - 1];
  var basicUpperBand = middle + multiplier * atr;
  var basicLowerBand = middle - multiplier * atr;
  var upperBand = middle + multiplier * atr;
  var lowerBand = middle - multiplier * atr;
  var line = upperBand;
  var uptrend = false;
  var flip = 0;

  for (var index = period; index < bars.length; index += 1) {
    final previousDirection = uptrend ? 1 : -1;
    trueRange = trueRanges[index];
    atr = ((atr * (period - 1)) + trueRange) / period;
    bar = bars[index];
    middle = (bar.high + bar.low) / 2;
    basicUpperBand = middle + multiplier * atr;
    basicLowerBand = middle - multiplier * atr;
    final previous = bars[index - 1];
    final previousUpperBand = upperBand;
    final previousLowerBand = lowerBand;
    final previousLine = line;
    upperBand =
        basicUpperBand < previousUpperBand || previous.close > previousUpperBand
        ? basicUpperBand
        : previousUpperBand;
    lowerBand =
        basicLowerBand > previousLowerBand || previous.close < previousLowerBand
        ? basicLowerBand
        : previousLowerBand;

    if (previousLine == previousUpperBand) {
      uptrend = bar.close > upperBand;
    } else {
      uptrend = !(bar.close < lowerBand);
    }
    final direction = uptrend ? 1 : -1;
    flip = direction == previousDirection ? 0 : direction;
    line = uptrend ? lowerBand : upperBand;
  }

  return SuperTrendSnapshot(
    atr: atr,
    hl2: middle,
    trueRange: trueRange,
    basicUpperBand: basicUpperBand,
    basicLowerBand: basicLowerBand,
    line: line,
    upperBand: upperBand,
    lowerBand: lowerBand,
    uptrend: uptrend,
    flip: flip,
  );
}

List<double> trueRangeSeries(List<MarketChartBar> bars) {
  return [
    for (var index = 0; index < bars.length; index += 1)
      index == 0
          ? bars[index].high - bars[index].low
          : maxDouble(
              bars[index].high - bars[index].low,
              maxDouble(
                (bars[index].high - bars[index - 1].close).abs(),
                (bars[index].low - bars[index - 1].close).abs(),
              ),
            ),
  ];
}

List<IndicatorPivot> pivots(List<MarketChartBar> bars) {
  const span = 3;
  final result = <IndicatorPivot>[];
  for (var index = span; index < bars.length - span; index += 1) {
    final bar = bars[index];
    final window = bars.sublist(index - span, index + span + 1);
    if (window.every((item) => bar.high >= item.high)) {
      result.add(IndicatorPivot(index, bar.high, true));
    }
    if (window.every((item) => bar.low <= item.low)) {
      result.add(IndicatorPivot(index, bar.low, false));
    }
  }
  return result;
}

double projectLine(
  IndicatorPivot first,
  IndicatorPivot second,
  int targetIndex,
) {
  final run = second.index - first.index;
  if (run == 0) return second.price;
  final slope = (second.price - first.price) / run;
  return second.price + slope * (targetIndex - second.index);
}

double maxDouble(double left, double right) => left > right ? left : right;

double minDouble(double left, double right) => left < right ? left : right;

final class IndicatorPivot {
  const IndicatorPivot(this.index, this.price, this.isHigh);

  final int index;
  final double price;
  final bool isHigh;
}

final class SuperTrendSnapshot {
  const SuperTrendSnapshot({
    required this.atr,
    required this.hl2,
    required this.trueRange,
    required this.basicUpperBand,
    required this.basicLowerBand,
    required this.line,
    required this.upperBand,
    required this.lowerBand,
    required this.uptrend,
    required this.flip,
  });

  final double atr;
  final double hl2;
  final double trueRange;
  final double basicUpperBand;
  final double basicLowerBand;
  final double line;
  final double upperBand;
  final double lowerBand;
  final bool uptrend;
  final int flip;
  int get direction => uptrend ? 1 : -1;
}
