import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_chart_view.dart';

List<MarketChartBar> _syntheticBars(int count) {
  final random = [
    101.2, 102.5, 100.8, 103.1, 104.6, 103.9, 105.2, 106.8, 104.4, 107.1,
    108.3, 106.9, 109.5, 111.2, 110.4, 112.8, 111.9, 113.5, 115.1, 114.2,
    116.8, 118.3, 117.0, 119.4, 121.1, 120.2, 122.6, 124.0, 122.9, 125.5,
  ];
  final bars = <MarketChartBar>[];
  for (var index = 0; index < count; index += 1) {
    final base = random[index % random.length] + index * 0.15;
    final close = base;
    final open = base - 0.4;
    final high = base + 0.9;
    final low = base - 0.9;
    bars.add(
      MarketChartBar(
        time: DateTime(2026, 1, 1).add(Duration(days: index)),
        open: open,
        high: high,
        low: low,
        close: close,
        volume: 1000 + index,
      ),
    );
  }
  return bars;
}

void main() {
  group('superTrendLineValuesForChart', () {
    test('마지막 값이 지표 격자(calculateIndicatorStatuses)의 superTrendLine과 일치한다', () {
      final bars = _syntheticBars(60);

      final chartSeries = superTrendLineValuesForChart(bars);
      final chartLast = chartSeries.last;

      final statuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: bars,
      );
      final superTrendStatus = statuses.firstWhere(
        (status) => status.family == IndicatorFamily.superTrend,
      );
      final gridLine = superTrendStatus.metrics['superTrendLine'];

      expect(gridLine, isNotNull);
      expect(chartLast, isNotNull);
      expect(chartLast, closeTo(gridLine!, 1e-9));
    });

    test('period 미만 구간은 값이 없다', () {
      final bars = _syntheticBars(60);
      final series = superTrendLineValuesForChart(bars);
      for (var index = 0; index < 9; index += 1) {
        expect(series[index], isNull);
      }
      expect(series[9], isNotNull);
    });
  });
}
