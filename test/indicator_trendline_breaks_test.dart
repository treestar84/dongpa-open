import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('Trendlines with Breaks LuxAlgo-style parity', () {
    test('requires enough bars for confirmed 14 left and right pivots', () {
      final status = calculateIndicatorStatuses(
        bars: _breakoutBars().take(28).toList(),
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('29개 필요'));
    });

    test('rejects malformed OHLC bars before trendline calculation', () {
      for (final malformedBars in [
        () {
          final bars = _breakoutBars();
          bars[bars.length - 1] = MarketChartBar(
            time: bars.last.time,
            open: bars.last.open,
            high: bars.last.low - 1,
            low: bars.last.low,
            close: bars.last.close,
            volume: bars.last.volume,
          );
          return bars;
        }(),
        () {
          final bars = _breakoutBars();
          bars[bars.length - 1] = MarketChartBar(
            time: bars.last.time,
            open: bars.last.open,
            high: bars.last.high,
            low: bars.last.low,
            close: bars.last.high + 1,
            volume: bars.last.volume,
          );
          return bars;
        }(),
      ]) {
        final status = calculateIndicatorStatuses(
          bars: malformedBars,
          benchmarkBars: const [],
        ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

        expect(status.availability, IndicatorAvailability.unavailable);
        expect(status.reason, contains('비정상'));
      }
    });

    test('reports an ATR slope resistance break from confirmed pivots', () {
      final oracle = _pineTrendlineOracle(_breakoutBars());
      final status = calculateIndicatorStatuses(
        bars: _breakoutBars(),
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.buy);
      expect(status.metrics['trendlineLength'], 14);
      expect(status.metrics['trendlineSlopeMultiplier'], 1);
      expect(
        status.metrics['trendlineSlope'],
        closeTo(oracle.latestSlope, 1e-12),
      );
      expect(
        status.metrics['trendlineCurrentAtrSlope'],
        closeTo(oracle.currentSlope, 1e-12),
      );
      expect(
        status.metrics['trendlineUpperSlope'],
        closeTo(oracle.upperSlope, 1e-12),
      );
      expect(
        status.metrics['trendlineLowerSlope'],
        closeTo(oracle.lowerSlope, 1e-12),
      );
      expect(status.metrics['trendlineUpper'], closeTo(oracle.upper!, 1e-12));
      expect(status.metrics['trendlineLower'], closeTo(oracle.lower!, 1e-12));
      expect(
        status.metrics['trendlineUpperTrigger'],
        closeTo(oracle.upper!, 1e-12),
      );
      expect(
        status.metrics['trendlineLowerTrigger'],
        closeTo(oracle.lower!, 1e-12),
      );
      expect(
        status.metrics['trendlineUpperRawLine'],
        closeTo(oracle.upperRawLine!, 1e-12),
      );
      expect(
        status.metrics['trendlineLowerRawLine'],
        closeTo(oracle.lowerRawLine!, 1e-12),
      );
      expect(
        status.metrics['trendlineUpperAnchor'],
        closeTo(oracle.upperAnchor!, 1e-12),
      );
      expect(
        status.metrics['trendlineLowerAnchor'],
        closeTo(oracle.lowerAnchor!, 1e-12),
      );
      expect(
        status.metrics['trendlineUpperAnchorIndex'],
        oracle.upperAnchorIndex,
      );
      expect(
        status.metrics['trendlineLowerAnchorIndex'],
        oracle.lowerAnchorIndex,
      );
      expect(
        status.metrics['trendlineUpperBarsSincePivot'],
        oracle.upperBarsSincePivot,
      );
      expect(
        status.metrics['trendlineLowerBarsSincePivot'],
        oracle.lowerBarsSincePivot,
      );
      expect(status.metrics['trendlineSourceOffset'], 14);
      expect(
        status.metrics['trendlineUpperDistance'],
        closeTo(oracle.upperDistance!, 1e-12),
      );
      final currentAtr = status.metrics['trendlineCurrentAtr']!;
      expect(
        status.metrics['trendlineUpperBreakMarginAtr'],
        closeTo(oracle.upperDistance! / currentAtr, 1e-12),
      );
      expect(
        status.metrics['trendlineLowerBreakMarginAtr'],
        closeTo(-oracle.lowerDistance! / currentAtr, 1e-12),
      );
      expect(
        status.metrics['trendlineNearestDistanceAtr'],
        closeTo(
          _min(oracle.upperDistance!.abs(), oracle.lowerDistance!.abs()) /
              currentAtr,
          1e-12,
        ),
      );
      expect(
        status.metrics['trendlineUpperPivotMaturity'],
        closeTo(oracle.upperBarsSincePivot! / 14, 1e-12),
      );
      expect(
        status.metrics['trendlineLowerPivotMaturity'],
        closeTo(oracle.lowerBarsSincePivot! / 14, 1e-12),
      );
      expect(status.metrics['trendlineBreakoutQualityScore'], greaterThan(0));
      final breakoutQualityFromParts =
          status.metrics['trendlineBreakoutMarginScore']! +
          status.metrics['trendlinePivotMaturityScore']! +
          status.metrics['trendlineBreakoutConfirmationScore']! +
          15;
      expect(
        status.metrics['trendlineBreakoutQualityScore'],
        closeTo(breakoutQualityFromParts.clamp(0.0, 100.0), 1e-12),
      );
      expect(
        status.metrics['trendlineFalseBreakRiskScore'],
        closeTo(
          _trendlineFalseBreakRiskScore(oracle: oracle, currentAtr: currentAtr),
          1e-12,
        ),
      );
      final falseBreakRiskFromParts =
          status.metrics['trendlineFalseBreakMarginRisk']! +
          status.metrics['trendlineFalseBreakMaturityRisk']! +
          status.metrics['trendlineFalseBreakConfirmationRisk']! +
          status.metrics['trendlineFalseBreakProximityRisk']! +
          status.metrics['trendlineFalseBreakBaseRisk']!;
      expect(
        status.metrics['trendlineFalseBreakRiskScore'],
        closeTo(falseBreakRiskFromParts.clamp(0.0, 100.0), 1e-12),
      );
      expect(
        status.metrics['trendlineRetestDistanceAtr'],
        closeTo(1.5476492378078106, 1e-12),
      );
      expect(
        status.metrics['trendlineRetestReadinessScore'],
        closeTo(52.84794359214825, 1e-12),
      );
      final retestReadinessFromParts =
          status.metrics['trendlineRetestDistanceScore']! +
          status.metrics['trendlineRetestQualityScore']! +
          status.metrics['trendlineRetestRiskDefenseScore']! +
          status.metrics['trendlineRetestConfirmationScore']! +
          status.metrics['trendlineRetestSideScore']!;
      expect(
        status.metrics['trendlineRetestReadinessScore'],
        closeTo(retestReadinessFromParts.clamp(0.0, 100.0), 1e-12),
      );
      expect(status.metrics['trendlineUpperArmed'], 0);
      expect(status.metrics['trendlineBreakout'], 1);
      expect(
        status.metrics['trendlineConfirmedBreakout'],
        oracle.confirmedUpperBreakSignal ? 1 : 0,
      );
      expect(status.metrics['trendlineBackpaintOffset'], 14);
      expect(status.reason, contains('ATR 추세선'));
    });

    test('does not repeat the breakout label without a fresh crossover', () {
      final bars = [..._breakoutBars(), _barAt(60, 108)];
      final oracle = _pineTrendlineOracle(bars);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

      expect(oracle.upperBreakSignal, isFalse);
      expect(status.state, IndicatorSignalState.healthy);
      expect(status.metrics['trendlineBreakout'], 0);
      expect(status.metrics['trendlineBreakoutQualityScore'], 0);
      expect(status.metrics['trendlineFalseBreakRiskScore'], greaterThan(0));
      expect(status.metrics['trendlinePosition'], 1);
      expect(
        status.metrics['trendlineConfirmedBreakout'],
        oracle.confirmedUpperBreakSignal ? 1 : 0,
      );
    });

    test(
      'can fire a fresh realtime breakout after price re-enters the line',
      () {
        final base = _breakoutBars();
        final firstOracle = _pineTrendlineOracle(base);
        final reentry = _barAt(60, firstOracle.upper! - 0.5);
        final rebreak = _barAt(61, firstOracle.upper! + 1.8);
        final bars = [...base, reentry, rebreak];
        final oracle = _pineTrendlineOracle(bars);

        final status = calculateIndicatorStatuses(
          bars: bars,
          benchmarkBars: const [],
        ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

        expect(oracle.upperBreakSignal, isTrue);
        expect(status.state, IndicatorSignalState.buy);
        expect(status.metrics['trendlineBreakout'], 1);
        expect(status.metrics['trendlineUpper'], closeTo(oracle.upper!, 1e-12));
      },
    );

    test('uses the latest lower break side for retest readiness', () {
      final base = _breakoutBars();
      final firstOracle = _pineTrendlineOracle(base);
      final bars = [
        ...base,
        _barAt(60, firstOracle.upper! - 0.5),
        _barAt(61, firstOracle.lower! - 1.8),
      ];

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

      expect(status.state, IndicatorSignalState.danger);
      expect(status.metrics['trendlineBreakout'], -1);
      expect(status.metrics['trendlinePosition'], -1);
      expect(
        status.metrics['trendlineRetestDistanceAtr'],
        status.metrics['trendlineLowerBreakMarginAtr'],
      );
      expect(status.metrics['trendlineRetestDistanceAtr'], greaterThan(0));
      expect(status.metrics['trendlineRetestReadinessScore'], greaterThan(0));
    });

    test('waits neutrally when no confirmed pivot trendline exists', () {
      final status = calculateIndicatorStatuses(
        bars: _monotonicBars(count: 40),
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.neutral);
      expect(status.metrics['trendlineBreakout'], 0);
      expect(status.metrics['trendlineBreakoutQualityScore'], 0);
      expect(
        status.metrics['trendlineFalseBreakRiskScore'],
        inInclusiveRange(0, 100),
      );
      expect(status.metrics['trendlineRetestReadinessScore'], 0);
      expect(status.reason, contains('대기'));
    });

    test(
      'updates both trendlines when one outside bar confirms high and low',
      () {
        final bars = _dualPivotBars();
        final oracle = _pineTrendlineOracle(bars);

        final status = calculateIndicatorStatuses(
          bars: bars,
          benchmarkBars: const [],
        ).singleWhere((item) => item.family == IndicatorFamily.trendlineBreaks);

        expect(oracle.upperAnchorIndex, 14);
        expect(oracle.lowerAnchorIndex, 14);
        expect(status.metrics['trendlineUpperAnchorIndex'], 14);
        expect(status.metrics['trendlineLowerAnchorIndex'], 14);
        expect(status.metrics['trendlineUpperAnchor'], closeTo(120, 1e-12));
        expect(status.metrics['trendlineLowerAnchor'], closeTo(80, 1e-12));
        expect(status.metrics['trendlineUpper'], closeTo(oracle.upper!, 1e-12));
        expect(status.metrics['trendlineLower'], closeTo(oracle.lower!, 1e-12));
      },
    );
  });
}

_TrendlineOracle _pineTrendlineOracle(List<MarketChartBar> bars) {
  const length = 14;
  var upper = 0.0;
  var lower = 0.0;
  var upperSlope = 0.0;
  var lowerSlope = 0.0;
  var upperPosition = 0;
  var lowerPosition = 0;
  double? upperAnchor;
  double? lowerAnchor;
  int? upperAnchorIndex;
  int? lowerAnchorIndex;
  var latestSlope = 0.0;
  var currentSlope = 0.0;
  var hasUpper = false;
  var hasLower = false;
  var upperBreakSignal = false;
  var lowerBreakSignal = false;
  var confirmedUpperBreakSignal = false;
  var confirmedLowerBreakSignal = false;
  var confirmedUpperArmed = 0;
  var confirmedLowerArmed = 0;
  double? previousUpperTrigger;
  double? previousLowerTrigger;
  final atr = _wilderAtrSeries(bars, length);

  for (var index = 0; index < bars.length; index += 1) {
    final pivotIndex = index - length;
    final pivots = pivotIndex >= length
        ? _confirmedTrendlinePivots(bars, pivotIndex, length)
        : null;
    final highPivot = pivots?.high;
    final lowPivot = pivots?.low;
    currentSlope = (atr[index] ?? 0) / length;
    if (highPivot != null || lowPivot != null) latestSlope = currentSlope;
    if (highPivot != null) {
      latestSlope = currentSlope;
      upperSlope = currentSlope;
      upper = highPivot.price;
      upperAnchor = highPivot.price;
      upperAnchorIndex = highPivot.index;
      hasUpper = true;
      upperPosition = 0;
    } else if (hasUpper) {
      upper -= upperSlope;
    }
    if (lowPivot != null) {
      latestSlope = currentSlope;
      lowerSlope = currentSlope;
      lower = lowPivot.price;
      lowerAnchor = lowPivot.price;
      lowerAnchorIndex = lowPivot.index;
      hasLower = true;
      lowerPosition = 0;
    } else if (hasLower) {
      lower += lowerSlope;
    }
    final upperTrigger = hasUpper ? upper - upperSlope * length : null;
    final lowerTrigger = hasLower ? lower + lowerSlope * length : null;
    final offsetClose = pivotIndex >= 0 ? bars[pivotIndex].close : null;
    confirmedUpperBreakSignal =
        confirmedUpperArmed == 1 && offsetClose != null && offsetClose > upper;
    confirmedLowerBreakSignal =
        confirmedLowerArmed == 1 && offsetClose != null && offsetClose < lower;
    confirmedUpperArmed = offsetClose != null && offsetClose > upper
        ? 0
        : highPivot != null
        ? 1
        : confirmedUpperArmed;
    confirmedLowerArmed = offsetClose != null && offsetClose < lower
        ? 0
        : lowPivot != null
        ? 1
        : confirmedLowerArmed;
    upperBreakSignal =
        index > 0 &&
        previousUpperTrigger != null &&
        upperTrigger != null &&
        bars[index - 1].close <= previousUpperTrigger &&
        bars[index].close > upperTrigger;
    lowerBreakSignal =
        index > 0 &&
        previousLowerTrigger != null &&
        lowerTrigger != null &&
        bars[index - 1].close >= previousLowerTrigger &&
        bars[index].close < lowerTrigger;
    upperPosition = highPivot != null
        ? 0
        : upperTrigger != null && bars[index].close > upperTrigger
        ? 1
        : upperPosition;
    lowerPosition = lowPivot != null
        ? 0
        : lowerTrigger != null && bars[index].close < lowerTrigger
        ? 1
        : lowerPosition;
    previousUpperTrigger = upperTrigger;
    previousLowerTrigger = lowerTrigger;
  }

  final projectedUpper = hasUpper ? upper - upperSlope * length : null;
  final projectedLower = hasLower ? lower + lowerSlope * length : null;
  final latest = bars.last.close;
  return _TrendlineOracle(
    upper: projectedUpper,
    lower: projectedLower,
    upperRawLine: hasUpper ? upper : null,
    lowerRawLine: hasLower ? lower : null,
    upperAnchor: upperAnchor,
    lowerAnchor: lowerAnchor,
    upperAnchorIndex: upperAnchorIndex?.toDouble(),
    lowerAnchorIndex: lowerAnchorIndex?.toDouble(),
    upperBarsSincePivot: upperAnchorIndex == null
        ? null
        : (bars.length - 1 - upperAnchorIndex).toDouble(),
    lowerBarsSincePivot: lowerAnchorIndex == null
        ? null
        : (bars.length - 1 - lowerAnchorIndex).toDouble(),
    latestSlope: latestSlope,
    currentSlope: currentSlope,
    upperSlope: upperSlope,
    lowerSlope: lowerSlope,
    upperBreakSignal: upperBreakSignal,
    lowerBreakSignal: lowerBreakSignal,
    confirmedUpperBreakSignal: confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: confirmedLowerBreakSignal,
    position: upperPosition == 1
        ? 1
        : lowerPosition == 1
        ? -1
        : 0,
    upperDistance: projectedUpper == null ? null : latest - projectedUpper,
    lowerDistance: projectedLower == null ? null : latest - projectedLower,
  );
}

({_OraclePivot? high, _OraclePivot? low}) _confirmedTrendlinePivots(
  List<MarketChartBar> bars,
  int index,
  int length,
) {
  final bar = bars[index];
  final others = [
    ...bars.sublist(index - length, index),
    ...bars.sublist(index + 1, index + length + 1),
  ];
  final high = others.every((item) => bar.high > item.high)
      ? _OraclePivot(index, bar.high, true)
      : null;
  final low = others.every((item) => bar.low < item.low)
      ? _OraclePivot(index, bar.low, false)
      : null;
  return (high: high, low: low);
}

List<double?> _wilderAtrSeries(List<MarketChartBar> bars, int period) {
  final values = List<double?>.filled(bars.length, null);
  final ranges = [
    for (var index = 0; index < bars.length; index += 1)
      index == 0
          ? bars[index].high - bars[index].low
          : _max(
              bars[index].high - bars[index].low,
              _max(
                (bars[index].high - bars[index - 1].close).abs(),
                (bars[index].low - bars[index - 1].close).abs(),
              ),
            ),
  ];
  var atr = ranges.take(period).reduce((left, right) => left + right) / period;
  values[period - 1] = atr;
  for (var index = period; index < ranges.length; index += 1) {
    atr = ((atr * (period - 1)) + ranges[index]) / period;
    values[index] = atr;
  }
  return values;
}

List<MarketChartBar> _breakoutBars() {
  final closes = <double>[
    for (var index = 0; index < 15; index += 1) 82 + index * 0.9,
    105,
    for (var index = 0; index < 14; index += 1) 96 - index * 0.55,
    for (var index = 0; index < 8; index += 1) 88 + index * 0.35,
    101,
    for (var index = 0; index < 16; index += 1) 92 - index * 0.25,
    104,
  ];
  return [
    for (var index = 0; index < closes.length; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 1, 5).add(Duration(days: index)),
        open: closes[index] - 0.4,
        high: closes[index] + 0.8,
        low: closes[index] - 0.8,
        close: closes[index],
        volume: 2000000 + index,
      ),
  ];
}

MarketChartBar _barAt(int index, double close) {
  return MarketChartBar(
    time: DateTime.utc(2026, 1, 5).add(Duration(days: index)),
    open: close - 0.4,
    high: close + 0.8,
    low: close - 0.8,
    close: close,
    volume: 2000000 + index,
  );
}

List<MarketChartBar> _monotonicBars({required int count}) {
  return [
    for (var index = 0; index < count; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 4, 1).add(Duration(days: index)),
        open: 100 + index.toDouble(),
        high: 101 + index.toDouble(),
        low: 99 + index.toDouble(),
        close: 100.5 + index.toDouble(),
        volume: 1500000 + index,
      ),
  ];
}

List<MarketChartBar> _dualPivotBars() {
  return [
    for (var index = 0; index < 29; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 5, 1).add(Duration(days: index)),
        open: 100,
        high: index == 14 ? 120 : 101,
        low: index == 14 ? 80 : 99,
        close: 100,
        volume: 1800000 + index,
      ),
  ];
}

final class _TrendlineOracle {
  const _TrendlineOracle({
    required this.upper,
    required this.lower,
    required this.upperRawLine,
    required this.lowerRawLine,
    required this.upperAnchor,
    required this.lowerAnchor,
    required this.upperAnchorIndex,
    required this.lowerAnchorIndex,
    required this.upperBarsSincePivot,
    required this.lowerBarsSincePivot,
    required this.latestSlope,
    required this.currentSlope,
    required this.upperSlope,
    required this.lowerSlope,
    required this.upperBreakSignal,
    required this.lowerBreakSignal,
    required this.confirmedUpperBreakSignal,
    required this.confirmedLowerBreakSignal,
    required this.position,
    required this.upperDistance,
    required this.lowerDistance,
  });

  final double? upper;
  final double? lower;
  final double? upperRawLine;
  final double? lowerRawLine;
  final double? upperAnchor;
  final double? lowerAnchor;
  final double? upperAnchorIndex;
  final double? lowerAnchorIndex;
  final double? upperBarsSincePivot;
  final double? lowerBarsSincePivot;
  final double latestSlope;
  final double currentSlope;
  final double upperSlope;
  final double lowerSlope;
  final bool upperBreakSignal;
  final bool lowerBreakSignal;
  final bool confirmedUpperBreakSignal;
  final bool confirmedLowerBreakSignal;
  final int position;
  final double? upperDistance;
  final double? lowerDistance;
}

final class _OraclePivot {
  const _OraclePivot(this.index, this.price, this.isHigh);

  final int index;
  final double price;
  final bool isHigh;
}

double _max(double left, double right) => left > right ? left : right;

double _min(double left, double right) => left < right ? left : right;

double _trendlineFalseBreakRiskScore({
  required _TrendlineOracle oracle,
  required double currentAtr,
}) {
  final upperBreakMarginAtr = oracle.upperDistance == null
      ? null
      : oracle.upperDistance! / currentAtr;
  final lowerBreakMarginAtr = oracle.lowerDistance == null
      ? null
      : -oracle.lowerDistance! / currentAtr;
  final nearestDistanceAtr =
      oracle.upperDistance == null || oracle.lowerDistance == null
      ? null
      : _min(oracle.upperDistance!.abs(), oracle.lowerDistance!.abs()) /
            currentAtr;
  final upperPivotMaturity = oracle.upperBarsSincePivot == null
      ? null
      : oracle.upperBarsSincePivot! / 14;
  final lowerPivotMaturity = oracle.lowerBarsSincePivot == null
      ? null
      : oracle.lowerBarsSincePivot! / 14;
  return _falseBreakRisk(
    upperBreakSignal: oracle.upperBreakSignal,
    lowerBreakSignal: oracle.lowerBreakSignal,
    confirmedUpperBreakSignal: oracle.confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: oracle.confirmedLowerBreakSignal,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
    upperPivotMaturity: upperPivotMaturity,
    lowerPivotMaturity: lowerPivotMaturity,
    nearestDistanceAtr: nearestDistanceAtr,
  );
}

double _falseBreakRisk({
  required bool upperBreakSignal,
  required bool lowerBreakSignal,
  required bool confirmedUpperBreakSignal,
  required bool confirmedLowerBreakSignal,
  required double? upperBreakMarginAtr,
  required double? lowerBreakMarginAtr,
  required double? upperPivotMaturity,
  required double? lowerPivotMaturity,
  required double? nearestDistanceAtr,
}) {
  final hasBreak = upperBreakSignal || lowerBreakSignal;
  if (!hasBreak &&
      nearestDistanceAtr == null &&
      upperPivotMaturity == null &&
      lowerPivotMaturity == null) {
    return 0;
  }
  final marginAtr = upperBreakSignal
      ? upperBreakMarginAtr
      : lowerBreakSignal
      ? lowerBreakMarginAtr
      : nearestDistanceAtr;
  final maturity = upperBreakSignal
      ? upperPivotMaturity
      : lowerBreakSignal
      ? lowerPivotMaturity
      : _maxNullable(upperPivotMaturity, lowerPivotMaturity);
  final confirmed =
      (upperBreakSignal && confirmedUpperBreakSignal) ||
      (lowerBreakSignal && confirmedLowerBreakSignal);
  final marginRisk = marginAtr == null
      ? 18.0
      : hasBreak
      ? (1 - (marginAtr.clamp(0.0, 1.5) / 1.5)) * 35
      : marginAtr <= 0.25
      ? 25.0
      : marginAtr <= 0.75
      ? 15.0
      : marginAtr <= 1.25
      ? 8.0
      : 0.0;
  final maturityRisk = maturity == null
      ? 12.0
      : (1 - (maturity.clamp(0.0, 2.5) / 2.5)) * 20;
  final confirmationRisk = hasBreak
      ? confirmed
            ? 0.0
            : 15.0
      : 5.0;
  final proximityRisk = nearestDistanceAtr == null
      ? 8.0
      : (1 - (nearestDistanceAtr.clamp(0.0, 2.0) / 2.0)) * 20;
  final breakoutBaseRisk = hasBreak ? 10.0 : 0.0;
  return (marginRisk +
          maturityRisk +
          confirmationRisk +
          proximityRisk +
          breakoutBaseRisk)
      .clamp(0.0, 100.0);
}

double? _maxNullable(double? left, double? right) {
  if (left == null) return right;
  if (right == null) return left;
  return left > right ? left : right;
}
