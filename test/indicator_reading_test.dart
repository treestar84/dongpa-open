import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/indicator_usage.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  test(
    'every stock and macro indicator has a question, cross-check and limitation',
    () {
      final guides = [
        for (final f in IndicatorFamily.values) indicatorUsage(f),
        for (final id in MacroIndicatorId.values) macroUsage(id),
      ];
      expect(guides, hasLength(47));
      for (final guide in guides) {
        expect(
          [
            guide.name,
            guide.group,
            guide.question,
            guide.nextCheck,
            guide.pitfall,
          ].every((v) => v.trim().isNotEmpty),
          isTrue,
        );
      }
      expect(starterIndicators, hasLength(6));
      expect(starterMacroIndicators, hasLength(6));
    },
  );

  test(
    'Wilder RSI warmup is absent and flat prices produce 50 instead of 100',
    () {
      expect(wilderRsiValuesForChart([]), isEmpty);
      final values = wilderRsiValuesForChart(_bars(List.filled(32, 100.0)));
      expect(values.take(14), everyElement(isNull));
      expect(values.skip(14), everyElement(50.0));
    },
  );

  test(
    'Wilder recurrence and status agree after a reversal rather than rolling gain averaging',
    () {
      final prices = [for (var i = 0; i < 15; i++) 100.0 + i, 112.0, 113.0];
      final values = wilderRsiValuesForChart(_bars(prices));
      expect(values[14], 100);
      expect(values[15], closeTo(86.6666666667, 1e-9));
      // Gain = (13/14 * 13 + 1)/14; loss = (2/14 * 13)/14.
      expect(values[16], closeTo(100 - 100 / (1 + 183 / 26), 1e-9));
      final full = _bars([
        for (var i = 0; i < 70; i++) 100.0 + i % 11 - (i % 3) * 2,
      ]);
      final status = calculateIndicatorStatuses(
        bars: full,
        benchmarkBars: full,
      ).singleWhere((s) => s.family == IndicatorFamily.rsiStochRsi);
      expect(
        wilderRsiValuesForChart(full).last,
        closeTo(status.metrics['rsi']!, 1e-10),
      );
    },
  );
}

List<MarketChartBar> _bars(List<double> prices) => [
  for (var i = 0; i < prices.length; i++)
    MarketChartBar(
      time: DateTime.utc(2026, 1, i + 1),
      open: prices[i],
      high: prices[i] + 1,
      low: prices[i] - 1,
      close: prices[i],
      volume: 1000,
    ),
];
