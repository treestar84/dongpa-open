import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/indicators/indicator_calculators.dart';
import '../domain/indicators/indicator_models.dart';
import '../domain/market/market_models.dart';
import 'market_provider.dart';

final indicatorRegistryProvider = Provider<List<IndicatorRegistryEntry>>((ref) {
  return defaultIndicatorRegistry;
});

final appliedChartIndicatorsProvider = StateProvider<Set<IndicatorFamily>>((
  ref,
) {
  return <IndicatorFamily>{};
});

/// The indicator grid and the interactive comparison consume one read. Keeping
/// the label with these bars also prevents relabeling a previous ticker's data.
final class MarketDailyPair {
  const MarketDailyPair({
    required this.symbol,
    required this.benchmark,
    required this.bars,
    required this.benchmarkBars,
    this.benchmarkFailed = false,
  });
  final String symbol;
  final String benchmark;
  final List<MarketChartBar> bars;
  final List<MarketChartBar> benchmarkBars;
  final bool benchmarkFailed;
}

final selectedMarketPairProvider = FutureProvider<MarketDailyPair?>((
  ref,
) async {
  final selected = ref.watch(selectedMarketSymbolProvider);
  final repository = await ref.watch(resolvedMarketSourceProvider.future);
  if (repository == null) return null;
  final benchmark = selected.normalizedSymbol == 'QQQ'
      ? const MarketSymbol(
          symbol: 'SPY',
          name: 'SPDR S&P 500 ETF',
          exchange: 'AMEX',
        )
      : const MarketSymbol(
          symbol: 'QQQ',
          name: 'Invesco QQQ Trust',
          exchange: 'NASD',
        );
  final bars = repository.verifyBars(
    await repository.getIndicatorChartBars(selected),
    selected,
    MarketChartInterval.oneDay,
  );
  List<MarketChartBar> benchmarkBars;
  var failed = false;
  try {
    benchmarkBars = repository.verifyBars(
      await repository.getIndicatorChartBars(benchmark),
      benchmark,
      MarketChartInterval.oneDay,
    );
  } catch (_) {
    // Failure of the benchmark must not hide absolute-price indicators.
    failed = true;
    benchmarkBars = const [];
  }
  return MarketDailyPair(
    symbol: selected.normalizedSymbol,
    benchmark: benchmark.normalizedSymbol,
    bars: bars,
    benchmarkBars: benchmarkBars,
    benchmarkFailed: failed,
  );
});

final selectedIndicatorStatusesProvider = FutureProvider<List<IndicatorStatus>>(
  (ref) async {
    final pair = await ref.watch(selectedMarketPairProvider.future);
    if (pair == null) return _unconfiguredKisStatuses();
    final bars = pair.bars;
    final benchmarkBars = pair.benchmarkBars;
    DateTime? latest(List<MarketChartBar> values) => values.isEmpty
        ? null
        : values.map((b) => b.time).reduce((a, b) => a.isAfter(b) ? a : b);
    final context = IndicatorDataContext(
      priceAsOf: latest(bars),
      barCount: bars.length,
      benchmarkSymbol: pair.benchmark,
      benchmarkAsOf: latest(benchmarkBars),
      benchmarkFailed: pair.benchmarkFailed,
    );
    return [
      for (final status in calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmarkBars,
      ))
        status.withDataContext(context),
    ];
  },
);

List<IndicatorStatus> _unconfiguredKisStatuses() {
  return [
    for (final entry in defaultIndicatorRegistry)
      IndicatorStatus.unavailable(
        family: entry.family,
        title: entry.title,
        subtitle: entry.subtitle,
        reason: 'KIS API 설정 필요',
      ),
  ];
}
