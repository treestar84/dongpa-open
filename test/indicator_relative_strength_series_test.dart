import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/relative_strength_calculators.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('relative strength series', () {
    test('RS line aligns bars by date and normalizes first ratio to 100', () {
      final target = [_bar(1, 10), _bar(2, 99), _bar(3, 12), _bar(4, 15)];
      final benchmark = [_bar(1, 20), _bar(3, 20), _bar(4, 25)];

      final series = relativeStrengthSeries(
        bars: target,
        benchmarkBars: benchmark,
      );

      expect(series.points.map((point) => point.date.day), [1, 3, 4]);
      expect(series.points.map((point) => point.line), [
        closeTo(100, 1e-12),
        closeTo(120, 1e-12),
        closeTo(120, 1e-12),
      ]);
      expect(series.latest.line, closeTo(120, 1e-12));
    });

    test('Mansfield RS uses the latest RS line versus its 52 point SMA', () {
      final rs = RelativeStrengthSeries([
        for (var index = 0; index < 60; index += 1)
          RelativeStrengthPoint(
            date: DateTime.utc(2026, 1, 1 + index),
            ratio: 1 + index / 100,
            line: (100 + index).toDouble(),
          ),
      ]);

      final series = mansfieldRelativeStrengthSeries(rs, period: 52);

      final latestWindow = [
        for (var value = 108; value <= 159; value += 1) value.toDouble(),
      ];
      final average =
          latestWindow.reduce((left, right) => left + right) /
          latestWindow.length;
      final expected = ((159 / average) - 1) * 100;

      expect(
        series.points.take(51).every((point) => point.value == null),
        true,
      );
      expect(series.latest.value, closeTo(expected, 1e-12));
    });

    test('indicator metrics expose current and previous RS line slope', () {
      final target = [
        for (var day = 1; day <= 24; day += 1)
          _bar(day, 100 + day * 1.6 + (day == 24 ? 4 : 0)),
      ];
      final benchmark = [
        for (var day = 1; day <= 24; day += 1) _bar(day, 200 + day * 0.4),
      ];

      final status = calculateIndicatorStatuses(
        bars: target,
        benchmarkBars: benchmark,
      ).singleWhere((item) => item.family == IndicatorFamily.relativeStrength);
      final series = relativeStrengthSeries(
        bars: target,
        benchmarkBars: benchmark,
      );
      final latest = series.latest;
      final previous = series.points[series.points.length - 2];

      expect(status.metrics['rsLine'], closeTo(latest.line, 1e-12));
      expect(status.metrics['previousRsLine'], closeTo(previous.line, 1e-12));
      expect(
        status.metrics['rsSlope'],
        closeTo(latest.line - previous.line, 1e-12),
      );
    });

    test("indicator metrics expose O'Neil-style multi-window RS composite", () {
      final target = [
        for (var index = 0; index < 260; index += 1)
          _datedBar(index, 80 + index * 0.72 + (index >= 197 ? 18 : 0)),
      ];
      final benchmark = [
        for (var index = 0; index < 260; index += 1)
          _datedBar(index, 210 + index * 0.18),
      ];

      final status = calculateIndicatorStatuses(
        bars: target,
        benchmarkBars: benchmark,
      ).singleWhere((item) => item.family == IndicatorFamily.relativeStrength);
      final series = relativeStrengthSeries(
        bars: target,
        benchmarkBars: benchmark,
      );
      final rs21 = _windowRelativePerformance(series, 21);
      final rs63 = _windowRelativePerformance(series, 63);
      final rs126 = _windowRelativePerformance(series, 126);
      final rs252 = _windowRelativePerformance(series, 252);
      final composite = 0.2 * rs21 + 0.4 * rs63 + 0.2 * rs126 + 0.2 * rs252;

      expect(status.state, IndicatorSignalState.strongBuy);
      expect(status.metrics['rs21'], closeTo(rs21, 1e-12));
      expect(status.metrics['rs63'], closeTo(rs63, 1e-12));
      expect(status.metrics['rs126'], closeTo(rs126, 1e-12));
      expect(status.metrics['rs252'], closeTo(rs252, 1e-12));
      expect(status.metrics['rsComposite'], closeTo(composite, 1e-12));
      expect(status.metrics['rsCompositeWindows'], 4);
      final qualityFromParts =
          status.metrics['rsCompositeScore']! * 0.35 +
          status.metrics['rsConsistencyQualityScore']! * 0.20 +
          status.metrics['rsAverageDistanceScore']! * 0.15 +
          status.metrics['rsSlopeScore']! * 0.15 +
          status.metrics['rsPositionScore']! * 0.15;
      expect(
        status.metrics['rsQualityScore'],
        closeTo(qualityFromParts, 1e-12),
      );
      final weaknessRiskFromParts =
          status.metrics['rsCompositeRisk']! +
          status.metrics['rsConsistencyRisk']! +
          status.metrics['rsAverageRisk']! +
          status.metrics['rsSlopeRisk']! +
          status.metrics['rsPositionRisk']! +
          status.metrics['rsDrawdownRisk']! +
          status.metrics['rsNewHighRisk']!;
      expect(
        status.metrics['rsRelativeWeaknessRiskScore'],
        closeTo(weaknessRiskFromParts.clamp(0.0, 100.0), 1e-12),
      );
      expect(status.reason, contains("O'Neil RS v1"));
    });
  });
}

MarketChartBar _bar(int day, double close) {
  return MarketChartBar(
    time: DateTime.utc(2026, 1, day),
    open: close,
    high: close + 1,
    low: close - 1,
    close: close,
    volume: 1000,
  );
}

MarketChartBar _datedBar(int index, double close) {
  return MarketChartBar(
    time: DateTime.utc(2025, 1, 2).add(Duration(days: index)),
    open: close,
    high: close + 1,
    low: close - 1,
    close: close,
    volume: 1000 + index,
  );
}

double _windowRelativePerformance(RelativeStrengthSeries series, int window) {
  final points = series.points.sublist(series.points.length - window - 1);
  return points.first.line == 0 ? 0 : points.last.line / points.first.line;
}
