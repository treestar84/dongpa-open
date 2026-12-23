import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculator_support.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

double _sumMetrics(Map<String, double> metrics, List<String> keys) {
  return keys.fold(0.0, (sum, key) => sum + metrics[key]!);
}

void main() {
  group('SuperTrend TradingView parity', () {
    test(
      'matches TradingView documented band carry-forward and direction logic',
      () {
        final bars = _superTrendBars();
        final expected = _TradingViewSuperTrendOracle(
          bars,
          period: 10,
          multiplier: 3,
        ).latest();

        final actual = superTrendSnapshot(bars, period: 10, multiplier: 3);
        final status = calculateIndicatorStatuses(
          bars: bars,
          benchmarkBars: _benchmarkBars(bars.length),
        ).singleWhere((item) => item.family == IndicatorFamily.superTrend);

        expect(actual.atr, closeTo(expected.atr, 1e-10));
        expect(actual.hl2, closeTo(expected.hl2, 1e-10));
        expect(actual.trueRange, closeTo(expected.trueRange, 1e-10));
        expect(actual.line, closeTo(expected.line, 1e-10));
        expect(actual.basicUpperBand, closeTo(expected.basicUpperBand, 1e-10));
        expect(actual.basicLowerBand, closeTo(expected.basicLowerBand, 1e-10));
        expect(actual.upperBand, closeTo(expected.upperBand, 1e-10));
        expect(actual.lowerBand, closeTo(expected.lowerBand, 1e-10));
        expect(actual.direction, expected.direction);
        expect(actual.flip, expected.flip);
        expect(status.metrics['atr'], closeTo(expected.atr, 1e-10));
        expect(status.metrics['superTrendPeriod'], 10);
        expect(status.metrics['superTrendMultiplier'], 3);
        expect(status.metrics['superTrendHl2'], closeTo(expected.hl2, 1e-10));
        expect(
          status.metrics['superTrendTrueRange'],
          closeTo(expected.trueRange, 1e-10),
        );
        expect(status.metrics['superTrendLine'], closeTo(expected.line, 1e-10));
        expect(
          status.metrics['superTrendDistance'],
          closeTo(bars.last.close - expected.line, 1e-10),
        );
        expect(
          status.metrics['superTrendDistanceAtr'],
          closeTo((bars.last.close - expected.line) / expected.atr, 1e-10),
        );
        expect(
          status.metrics['superTrendBasicUpperBand'],
          closeTo(expected.basicUpperBand, 1e-10),
        );
        expect(
          status.metrics['superTrendBasicLowerBand'],
          closeTo(expected.basicLowerBand, 1e-10),
        );
        expect(
          status.metrics['superTrendUpperBand'],
          closeTo(expected.upperBand, 1e-10),
        );
        expect(
          status.metrics['superTrendLowerBand'],
          closeTo(expected.lowerBand, 1e-10),
        );
        expect(status.metrics['superTrendDirection'], expected.direction);
        expect(status.metrics['superTrendFlip'], expected.flip);
        expect(
          status.metrics['superTrendFlipTrigger'],
          closeTo(
            expected.direction == 1 ? expected.lowerBand : expected.upperBand,
            1e-10,
          ),
        );
        final stopCushion = expected.direction == 1
            ? bars.last.close - expected.lowerBand
            : expected.upperBand - bars.last.close;
        expect(
          status.metrics['superTrendStopCushion'],
          closeTo(stopCushion, 1e-10),
        );
        expect(
          status.metrics['superTrendStopCushionPct'],
          closeTo((stopCushion / bars.last.close) * 100, 1e-10),
        );
        expect(
          status.metrics['superTrendBandWidth'],
          closeTo(expected.upperBand - expected.lowerBand, 1e-10),
        );
        expect(
          status.metrics['superTrendBandWidthAtr'],
          closeTo(
            (expected.upperBand - expected.lowerBand) / expected.atr,
            1e-10,
          ),
        );
        expect(
          status.metrics['superTrendTrueRangeAtr'],
          closeTo(expected.trueRange / expected.atr, 1e-10),
        );
        expect(
          status.metrics['superTrendAtrPct'],
          closeTo((expected.atr / bars.last.close) * 100, 1e-10),
        );
        expect(
          status.metrics['superTrendTrendAgeBars'],
          _trendAgeBars(bars, expected.direction),
        );
        final whipsawProfile = _whipsawProfile(bars);
        expect(
          status.metrics['superTrendRecentFlipCount20'],
          whipsawProfile.recentFlipCount,
        );
        expect(
          status.metrics['superTrendBarsSinceFlip'],
          whipsawProfile.barsSinceFlip,
        );
        expect(
          status.metrics['superTrendVolatilityRegime'],
          _volatilityRegime((expected.atr / bars.last.close) * 100),
        );
        expect(status.metrics['superTrendQualityScore'], isA<double>());
        expect(
          status.metrics['superTrendQualityScore'],
          inInclusiveRange(0.0, 100.0),
        );
        expect(
          status.metrics['superTrendQualityScore'],
          closeTo(
            _sumMetrics(status.metrics, const [
              'superTrendQualityDistanceScore',
              'superTrendQualityStopCushionScore',
              'superTrendQualityBandWidthScore',
              'superTrendQualityTrueRangeScore',
              'superTrendQualityAtrScore',
              'superTrendQualityAgeScore',
              'superTrendQualityRegimeScore',
            ]),
            1e-10,
          ),
        );
        expect(status.metrics['superTrendFlipRiskScore'], isA<double>());
        expect(
          status.metrics['superTrendFlipRiskScore'],
          inInclusiveRange(0.0, 100.0),
        );
        expect(
          status.metrics['superTrendFlipRiskScore'],
          closeTo(
            _sumMetrics(status.metrics, const [
              'superTrendFlipDistanceRisk',
              'superTrendFlipStopCushionRisk',
              'superTrendFlipTrueRangeRisk',
              'superTrendFlipAtrRisk',
              'superTrendFlipAgeRisk',
              'superTrendFlipRegimeRisk',
              'superTrendFlipCurrentFlipRisk',
            ]),
            1e-10,
          ),
        );
        expect(
          status.metrics['superTrendWhipsawRiskScore'],
          closeTo(
            _whipsawRiskScore(
              recentFlipCount: whipsawProfile.recentFlipCount.toInt(),
              barsSinceFlip: whipsawProfile.barsSinceFlip.toInt(),
              stopCushionPct:
                  status.metrics['superTrendStopCushionPct'] as double,
              trueRangeAtr: status.metrics['superTrendTrueRangeAtr'] as double,
              atrPct: status.metrics['superTrendAtrPct'] as double,
              volatilityRegime:
                  status.metrics['superTrendVolatilityRegime'] as double,
              flip: expected.flip.toDouble(),
            ),
            1e-10,
          ),
        );
        expect(
          status.metrics['superTrendWhipsawRiskScore'],
          closeTo(
            _sumMetrics(status.metrics, const [
              'superTrendWhipsawFlipClusterRisk',
              'superTrendWhipsawCooldownRisk',
              'superTrendWhipsawStopCushionRisk',
              'superTrendWhipsawTrueRangeRisk',
              'superTrendWhipsawAtrRisk',
              'superTrendWhipsawRegimeRisk',
              'superTrendWhipsawCurrentFlipRisk',
            ]),
            1e-10,
          ),
        );
      },
    );

    test(
      'stays unavailable until the ATR period can seed the first plotted bar',
      () {
        final tooShort = _superTrendBars().take(9).toList();
        final justAvailable = _superTrendBars().take(10).toList();

        final unavailable = calculateIndicatorStatuses(
          bars: tooShort,
          benchmarkBars: _benchmarkBars(tooShort.length),
        ).singleWhere((item) => item.family == IndicatorFamily.superTrend);
        final available = calculateIndicatorStatuses(
          bars: justAvailable,
          benchmarkBars: _benchmarkBars(justAvailable.length),
        ).singleWhere((item) => item.family == IndicatorFamily.superTrend);
        final expected = _TradingViewSuperTrendOracle(
          justAvailable,
          period: 10,
          multiplier: 3,
        ).latest();

        expect(unavailable.availability, IndicatorAvailability.unavailable);
        expect(available.availability, IndicatorAvailability.available);
        expect(available.metrics['superTrendDirection'], -1);
        expect(available.metrics['superTrendFlip'], 0);
        expect(
          available.metrics['superTrendLine'],
          closeTo(expected.upperBand, 1e-10),
        );
        expect(available.metrics['superTrendTrendAgeBars'], 1);
        expect(available.metrics['superTrendRecentFlipCount20'], 0);
        expect(available.metrics['superTrendBarsSinceFlip'], 0);
        expect(
          available.metrics['superTrendFlipTrigger'],
          closeTo(expected.upperBand, 1e-10),
        );
      },
    );

    test('flips down only through the official previous-supertrend branch', () {
      final bars = _officialBranchBars();
      final expected = _TradingViewSuperTrendOracle(
        bars,
        period: 10,
        multiplier: 3,
      ).latest();

      final actual = superTrendSnapshot(bars, period: 10, multiplier: 3);

      expect(expected.previousLine, closeTo(expected.previousLowerBand, 1e-10));
      expect(expected.direction, -1);
      expect(expected.flip, -1);
      expect(actual.direction, expected.direction);
      expect(actual.flip, expected.flip);
      expect(actual.line, closeTo(expected.upperBand, 1e-10));
      expect(actual.lowerBand, closeTo(expected.lowerBand, 1e-10));
    });

    test('rejects malformed OHLC bars before SuperTrend calculation', () {
      for (final malformedBars in [
        () {
          final bars = _superTrendBars();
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
          final bars = _superTrendBars();
          bars[bars.length - 1] = MarketChartBar(
            time: bars.last.time,
            open: bars.last.high + 1,
            high: bars.last.high,
            low: bars.last.low,
            close: bars.last.close,
            volume: bars.last.volume,
          );
          return bars;
        }(),
      ]) {
        final status = calculateIndicatorStatuses(
          bars: malformedBars,
          benchmarkBars: _benchmarkBars(malformedBars.length),
        ).singleWhere((item) => item.family == IndicatorFamily.superTrend);

        expect(status.availability, IndicatorAvailability.unavailable);
        expect(status.reason, contains('비정상'));
      }
    });
  });
}

final class _TradingViewSuperTrendOracle {
  const _TradingViewSuperTrendOracle(
    this.bars, {
    required this.period,
    required this.multiplier,
  });

  final List<MarketChartBar> bars;
  final int period;
  final double multiplier;

  _ExpectedSuperTrend latest() {
    final ranges = <double>[
      for (var index = 0; index < bars.length; index += 1)
        index == 0
            ? bars[index].high - bars[index].low
            : _trueRange(bars[index], bars[index - 1]),
    ];
    var atr =
        ranges.take(period).reduce((left, right) => left + right) / period;
    var current = _point(
      bar: bars[period - 1],
      atr: atr,
      trueRange: ranges[period - 1],
      previous: null,
      previousClose: null,
    );
    for (var index = period; index < bars.length; index += 1) {
      final trueRange = ranges[index];
      atr = ((atr * (period - 1)) + trueRange) / period;
      current = _point(
        bar: bars[index],
        atr: atr,
        trueRange: trueRange,
        previous: current,
        previousClose: bars[index - 1].close,
      );
    }
    return current;
  }

  _ExpectedSuperTrend _point({
    required MarketChartBar bar,
    required double atr,
    required double trueRange,
    required _ExpectedSuperTrend? previous,
    required double? previousClose,
  }) {
    final hl2 = (bar.high + bar.low) / 2;
    final upper = hl2 + multiplier * atr;
    final lower = hl2 - multiplier * atr;
    if (previous == null || previousClose == null) {
      return _ExpectedSuperTrend(
        atr: atr,
        hl2: hl2,
        trueRange: trueRange,
        basicUpperBand: upper,
        basicLowerBand: lower,
        upperBand: upper,
        lowerBand: lower,
        line: upper,
        direction: -1,
        flip: 0,
        previousLine: upper,
        previousLowerBand: lower,
      );
    }

    final carriedUpper =
        upper < previous.upperBand || previousClose > previous.upperBand
        ? upper
        : previous.upperBand;
    final carriedLower =
        lower > previous.lowerBand || previousClose < previous.lowerBand
        ? lower
        : previous.lowerBand;
    final previousWasUpper = previous.line == previous.upperBand;
    final direction = previousWasUpper
        ? (bar.close > carriedUpper ? 1 : -1)
        : (bar.close < carriedLower ? -1 : 1);
    return _ExpectedSuperTrend(
      atr: atr,
      hl2: hl2,
      trueRange: trueRange,
      basicUpperBand: upper,
      basicLowerBand: lower,
      upperBand: carriedUpper,
      lowerBand: carriedLower,
      line: direction == 1 ? carriedLower : carriedUpper,
      direction: direction,
      flip: direction == previous.direction ? 0 : direction,
      previousLine: previous.line,
      previousLowerBand: previous.lowerBand,
    );
  }

  double _trueRange(MarketChartBar bar, MarketChartBar previous) {
    return [
      bar.high - bar.low,
      (bar.high - previous.close).abs(),
      (bar.low - previous.close).abs(),
    ].reduce((left, right) => left > right ? left : right);
  }
}

final class _ExpectedSuperTrend {
  const _ExpectedSuperTrend({
    required this.atr,
    required this.hl2,
    required this.trueRange,
    required this.basicUpperBand,
    required this.basicLowerBand,
    required this.upperBand,
    required this.lowerBand,
    required this.line,
    required this.direction,
    required this.flip,
    required this.previousLine,
    required this.previousLowerBand,
  });

  final double atr;
  final double hl2;
  final double trueRange;
  final double basicUpperBand;
  final double basicLowerBand;
  final double upperBand;
  final double lowerBand;
  final double line;
  final int direction;
  final int flip;
  final double previousLine;
  final double previousLowerBand;
}

double _trendAgeBars(List<MarketChartBar> bars, int direction) {
  var age = 0;
  for (var end = bars.length; end >= 10; end -= 1) {
    final snapshot = _TradingViewSuperTrendOracle(
      bars.sublist(0, end),
      period: 10,
      multiplier: 3,
    ).latest();
    if (snapshot.direction != direction) break;
    age += 1;
  }
  return age.toDouble();
}

({double recentFlipCount, double barsSinceFlip}) _whipsawProfile(
  List<MarketChartBar> bars,
) {
  final flipIndexes = <int>[];
  for (var end = 11; end <= bars.length; end += 1) {
    final snapshot = _TradingViewSuperTrendOracle(
      bars.sublist(0, end),
      period: 10,
      multiplier: 3,
    ).latest();
    if (snapshot.flip != 0) {
      flipIndexes.add(end - 1);
    }
  }
  final latestIndex = bars.length - 1;
  final cutoff = latestIndex - 20 + 1;
  final recentFlipCount = flipIndexes
      .where((index) => index >= cutoff && index <= latestIndex)
      .length;
  final barsSinceFlip = flipIndexes.isEmpty
      ? bars.length - 10
      : latestIndex - flipIndexes.last;
  return (
    recentFlipCount: recentFlipCount.toDouble(),
    barsSinceFlip: barsSinceFlip.toDouble(),
  );
}

double _whipsawRiskScore({
  required int recentFlipCount,
  required int barsSinceFlip,
  required double stopCushionPct,
  required double trueRangeAtr,
  required double atrPct,
  required double volatilityRegime,
  required double flip,
}) {
  final flipClusterRisk = (recentFlipCount / 4.0).clamp(0.0, 1.0) * 28.0;
  final cooldownRisk = (1.0 - (barsSinceFlip / 8.0).clamp(0.0, 1.0)) * 18.0;
  final cushionRisk =
      (1.0 - (stopCushionPct.abs() / 4.0).clamp(0.0, 1.0)) * 18.0;
  final trueRangeRisk = ((trueRangeAtr - 1.0) / 1.5).clamp(0.0, 1.0) * 16.0;
  final atrRisk = ((atrPct - 2.0) / 4.0).clamp(0.0, 1.0) * 10.0;
  final regimeRisk = switch (volatilityRegime.toInt()) {
    2 => 6.0,
    1 => 3.0,
    0 => 1.0,
    _ => 4.0,
  };
  final currentFlipRisk = flip.abs() > 0 ? 4.0 : 0.0;
  return (flipClusterRisk +
          cooldownRisk +
          cushionRisk +
          trueRangeRisk +
          atrRisk +
          regimeRisk +
          currentFlipRisk)
      .clamp(0.0, 100.0);
}

double _volatilityRegime(double atrPct) {
  if (atrPct >= 6) return 3;
  if (atrPct >= 3) return 2;
  if (atrPct >= 1.5) return 1;
  return 0;
}

List<MarketChartBar> _superTrendBars() {
  final closes = <double>[
    100,
    101,
    102,
    103,
    104,
    105,
    106,
    107,
    108,
    109,
    110,
    116,
    121,
    124,
    118,
    112,
    109,
  ];
  return [
    for (var index = 0; index < closes.length; index += 1)
      _bar(index: index, close: closes[index], range: 2),
  ];
}

List<MarketChartBar> _officialBranchBars() {
  return [
    ...[
      for (var index = 0; index < 12; index += 1)
        _bar(index: index, close: 100 + index * 1.5, range: 2),
    ],
    _bar(index: 12, close: 130, range: 2),
    _bar(index: 13, close: 131, range: 2),
    _bar(index: 14, close: 105, range: 2),
  ];
}

List<MarketChartBar> _benchmarkBars(int count) {
  return [
    for (var index = 0; index < count; index += 1)
      _bar(index: index, close: 200 + index.toDouble(), range: 3),
  ];
}

MarketChartBar _bar({
  required int index,
  required double close,
  required double range,
}) {
  return MarketChartBar(
    time: DateTime.utc(2026, 1, 1).add(Duration(days: index)),
    open: close - 0.25,
    high: close + range / 2,
    low: close - range / 2,
    close: close,
    volume: 1000000 + index * 1000,
  );
}
