/// Fixed, invented observations. No network, broker login or order provider.
library;

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trade_bot/domain/bigloop/advisory_adapter.dart';
import 'package:trade_bot/domain/bigloop/advisory_scorecard.dart';
import 'package:trade_bot/domain/macro/macro_calculators.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

final sampleNow = DateTime.utc(2026, 11, 13, 15);
final _dates =
    [for (var i = 500; i >= 1; i--) sampleNow.subtract(Duration(days: i))]
        .where(
          (day) =>
              day.weekday < 6 &&
              !NyseCalendarStore.holidays.contains(
                DateTime(day.year, day.month, day.day),
              ),
        )
        .map((d) => DateTime.utc(d.year, d.month, d.day))
        .toList();

List<MarketChartBar> sampleBars({bool benchmark = false}) {
  final bars = <MarketChartBar>[];
  for (var i = 0; i < _dates.length; i++) {
    final close = benchmark
        ? 100 + .12 * i + math.cos(.41 * i) * 1.3 + math.sin(.16 * i) * 2
        : 42 +
              .06 * i +
              math.sin(.26 * i) * 2.7 +
              math.sin(.83 * i) * 1.2 +
              math.cos(.11 * i);
    final open = bars.lastOrNull?.close ?? close;
    bars.add(
      MarketChartBar(
        time: _dates[i],
        open: open,
        high: math.max(open, close) + .3,
        low: math.min(open, close) - .6,
        close: close,
        volume: 50000 + i % 11 * 8000,
      ),
    );
  }
  return bars;
}

MacroDashboardSnapshot sampleMacro() {
  const values = {
    'NFCI': -.33,
    'BAMLH0A0HYM2': 5.25,
    'T10Y3M': .65,
    'VIXCLS': 24.6,
    'DFII10': 1.5,
  };
  final series = {
    for (final e in values.entries)
      e.key: MacroSeries(
        id: e.key,
        title: e.key,
        points: [
          for (final d in _dates)
            MacroDataPoint(
              date: d,
              value: e.value + math.sin(d.day * .5) * .09,
            ),
        ],
      ),
    for (final id in ['IPG3344S', 'NEWORDER'])
      id: MacroSeries(
        id: id,
        title: id,
        points: [
          for (var i = 0; i < 24; i++)
            MacroDataPoint(
              date: DateTime.utc(2024, 11 + i, 1),
              value: id == 'IPG3344S' ? 100 + i * .83 : 80 - i * .16,
            ),
        ],
      ),
  };
  return MacroDashboardSnapshot(
    fetchedAt: sampleNow,
    sourceLabel: '합성 예시',
    statuses: calculateMacroStatuses(
      fredSeries: series,
      etfBars: const {},
      now: sampleNow,
      putCallRatio: MacroPutCallRatioSnapshot(
        ratio: .83,
        date: _dates.last,
        source: '합성 예시',
      ),
    ),
  );
}

final class SampleMarket implements MarketQuoteRepository {
  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async => const [];
  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) => getIndicatorChartBars(symbol);
  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(
    MarketSymbol symbol,
  ) async => sampleBars(benchmark: symbol.normalizedSymbol != 'SOXL');
}

List<Override> sampleMarketOverrides() => [
  marketQuoteRepositoryProvider.overrideWithValue(SampleMarket()),
  marketDataModeProvider.overrideWithValue(
    const MarketDataMode(isDemo: false, label: '합성 일봉'),
  ),
  dongpaNowProvider.overrideWithValue(sampleNow),
  macroDashboardProvider.overrideWith((_) async => sampleMacro()),
  bigloopAdvisoryProvider.overrideWith((ref) async {
    final macro = ref.watch(macroDashboardProvider.future);
    final indicators = ref.watch(selectedIndicatorStatusesProvider.future);
    return computeAdvisoryOpinion(
      inputs: marketReadingInputs(
        indicators: await indicators,
        macro: await macro,
        asOf: sampleNow,
      ),
      regimeLevel: 'neutral',
      asOf: sampleNow,
    );
  }),
];
