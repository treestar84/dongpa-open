import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

import 'fixtures/market_fixtures.dart';

void main() {
  group('indicator providers', () {
    test(
      'selected indicator provider emits registry ordered statuses',
      () async {
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(
              _FakeMarketQuoteRepository(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final statuses = await container.read(
          selectedIndicatorStatusesProvider.future,
        );

        expect(statuses, hasLength(IndicatorFamily.values.length));
        expect(statuses.map((status) => status.family), IndicatorFamily.values);
        expect(
          statuses.map((status) => status.title),
          defaultIndicatorRegistry.map((entry) => entry.title),
        );
        expect(
          container
              .read(indicatorRegistryProvider)
              .singleWhere(
                (entry) => entry.family == IndicatorFamily.superTrend,
              )
              .requiredBars,
          10,
        );
      },
    );

    test(
      'benchmark failure retains absolute signals and refresh restores comparisons with observation dates',
      () async {
        final repository = _FailingBenchmarkRepository();
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);
        final failed = await container.read(
          selectedIndicatorStatusesProvider.future,
        );
        expect(
          failed
              .singleWhere((s) => s.family == IndicatorFamily.macd)
              .availability,
          IndicatorAvailability.available,
        );
        expect(
          failed
              .singleWhere((s) => s.family == IndicatorFamily.relativeStrength)
              .availability,
          IndicatorAvailability.unavailable,
        );
        expect(failed.first.dataContext!.benchmarkFailed, isTrue);
        expect(
          failed.first.dataContext!.priceAsOf,
          _indicatorProviderBars(40).last.time,
        );
        expect(failed.first.dataContext!.benchmarkAsOf, isNull);
        expect(failed.first.dataContext!.barCount, 260);
        repository.fail = false;
        container.invalidate(selectedMarketPairProvider);
        final recovered = await container.read(
          selectedIndicatorStatusesProvider.future,
        );
        expect(
          recovered
              .singleWhere((s) => s.family == IndicatorFamily.relativeStrength)
              .availability,
          IndicatorAvailability.available,
        );
        expect(recovered.first.dataContext!.benchmarkFailed, isFalse);
        expect(
          recovered.first.dataContext!.benchmarkAsOf,
          _indicatorProviderBars(600).last.time,
        );
      },
    );

    test(
      'missing benchmark marks benchmark-dependent indicators unavailable',
      () async {
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(
              _FakeMarketQuoteRepository(emptyBenchmark: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        final statuses = await container.read(
          selectedIndicatorStatusesProvider.future,
        );

        const benchmarkDependent = {
          IndicatorFamily.relativeStrength,
          IndicatorFamily.mansfieldRelativeStrength,
          IndicatorFamily.trendTemplate,
          IndicatorFamily.rollingBeta252,
        };
        expect(
          statuses
              .where((status) => benchmarkDependent.contains(status.family))
              .every(
                (status) =>
                    status.availability == IndicatorAvailability.unavailable,
              ),
          isTrue,
        );
        expect(
          statuses
              .where((status) => !benchmarkDependent.contains(status.family))
              .every(
                (status) =>
                    status.availability == IndicatorAvailability.available,
              ),
          isTrue,
        );
      },
    );

    test(
      'indicators request KIS daily bars independent of chart range',
      () async {
        final repository = _RecordingMarketQuoteRepository();
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);

        container.read(selectedMarketChartIntervalProvider.notifier).state =
            MarketChartInterval.oneMonth;

        final statuses = await container.read(
          selectedIndicatorStatusesProvider.future,
        );

        final shared = await container.read(selectedMarketPairProvider.future);
        expect(shared?.symbol, 'SOXL');
        expect(shared?.benchmark, 'QQQ');
        expect(repository.chartRequests, isEmpty);
        expect(
          repository.indicatorRequests.map((symbol) => symbol.normalizedSymbol),
          ['SOXL', 'QQQ'],
        );
        expect(
          statuses
              .singleWhere(
                (status) =>
                    status.family == IndicatorFamily.mansfieldRelativeStrength,
              )
              .availability,
          IndicatorAvailability.available,
        );
        expect(
          statuses
              .singleWhere(
                (status) => status.family == IndicatorFamily.trendTemplate,
              )
              .availability,
          IndicatorAvailability.available,
        );
      },
    );

    test(
      'long-window indicators use extended daily history instead of visible chart bars',
      () async {
        final repository = _RecordingMarketQuoteRepository(
          visibleBarCount: 120,
          indicatorBarCount: 320,
        );
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);

        final statuses = await container.read(
          selectedIndicatorStatusesProvider.future,
        );

        final shared = await container.read(selectedMarketPairProvider.future);
        expect(shared?.symbol, 'SOXL');
        expect(shared?.benchmark, 'QQQ');
        expect(repository.chartRequests, isEmpty);
        expect(
          repository.indicatorRequests.map((symbol) => symbol.normalizedSymbol),
          ['SOXL', 'QQQ'],
        );
        expect(
          statuses
              .singleWhere(
                (status) =>
                    status.family == IndicatorFamily.mansfieldRelativeStrength,
              )
              .availability,
          IndicatorAvailability.available,
        );
        expect(
          statuses
              .singleWhere(
                (status) => status.family == IndicatorFamily.trendTemplate,
              )
              .availability,
          IndicatorAvailability.available,
        );
      },
    );

    test(
      'unconfigured KIS marks indicators unavailable with KIS setup reason',
      () async {
        final container = ProviderContainer(
          overrides: [marketQuoteRepositoryProvider.overrideWithValue(null)],
        );
        addTearDown(container.dispose);

        final statuses = await container.read(
          selectedIndicatorStatusesProvider.future,
        );

        expect(statuses, hasLength(IndicatorFamily.values.length));
        expect(
          statuses.every(
            (status) =>
                status.availability == IndicatorAvailability.unavailable &&
                status.reason == 'KIS API 설정 필요',
          ),
          isTrue,
        );
      },
    );
  });
}

final class _FakeMarketQuoteRepository implements MarketQuoteRepository {
  const _FakeMarketQuoteRepository({this.emptyBenchmark = false});

  final bool emptyBenchmark;

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    if (emptyBenchmark && symbol.normalizedSymbol != 'SOXL') return const [];
    return _indicatorProviderBars(symbol.normalizedSymbol == 'QQQ' ? 600 : 40);
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) {
    return getChartBars(symbol, MarketChartInterval.oneDay);
  }

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    return marketFixtureWatchItems();
  }
}

final class _RecordingMarketQuoteRepository implements MarketQuoteRepository {
  _RecordingMarketQuoteRepository({
    this.visibleBarCount = 260,
    this.indicatorBarCount = 260,
  });

  final int visibleBarCount;
  final int indicatorBarCount;
  final List<_ChartRequest> chartRequests = [];
  final List<MarketSymbol> indicatorRequests = [];

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    chartRequests.add(_ChartRequest(symbol: symbol, interval: interval));
    return _indicatorProviderBars(
      symbol.normalizedSymbol == 'QQQ' ? 600 : 40,
      count: visibleBarCount,
    );
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(
    MarketSymbol symbol,
  ) async {
    indicatorRequests.add(symbol);
    return _indicatorProviderBars(
      symbol.normalizedSymbol == 'QQQ' ? 600 : 40,
      count: indicatorBarCount,
    );
  }

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    return marketFixtureWatchItems();
  }
}

final class _ChartRequest {
  const _ChartRequest({required this.symbol, required this.interval});

  final MarketSymbol symbol;
  final MarketChartInterval interval;
}

List<MarketChartBar> _indicatorProviderBars(double base, {int count = 260}) {
  return [
    for (var index = 0; index < count; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: base + index * 0.9,
        high: base + index * 0.95 + 1.2,
        low: base + index * 0.9 - 1.1,
        close: base + index * 0.95,
        volume: 1000000 + index * 1000,
      ),
  ];
}

DateTime _tradingDate(int index) {
  final firstMonday = DateTime.utc(2025, 1, 6);
  return firstMonday.add(Duration(days: (index ~/ 5) * 7 + index % 5));
}

final class _FailingBenchmarkRepository implements MarketQuoteRepository {
  bool fail = true;
  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(
    MarketSymbol symbol,
  ) async {
    if (symbol.normalizedSymbol == 'QQQ' && fail) {
      throw StateError('benchmark unavailable');
    }
    return _indicatorProviderBars(symbol.normalizedSymbol == 'QQQ' ? 600 : 40);
  }

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) => getIndicatorChartBars(symbol);
  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async => marketFixtureWatchItems();
}
