import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';

import 'fixtures/market_fixtures.dart';

void main() {
  group('market providers', () {
    test(
      'selected symbol drives detail chart and realtime providers',
      () async {
        final repository = _FakeMarketQuoteRepository(
          marketFixtureWatchItems(),
        );
        final realtimeClient = FixtureMarketRealtimeClient(
          ticksBySymbol: {
            'SOXL': marketFixtureTicks,
            'QQQ': [
              marketFixtureTicks.first.copyForSymbol(marketFixtureSymbols[1]),
            ],
          },
          depthBySymbol: {
            'SOXL': marketFixtureDepth,
            'QQQ': marketFixtureDepth,
          },
        );
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
            marketRealtimeClientProvider.overrideWithValue(realtimeClient),
          ],
        );
        addTearDown(container.dispose);

        await container.read(marketWatchSnapshotProvider.future);
        container.read(selectedMarketSymbolProvider.notifier).state =
            marketFixtureSymbols[1];

        final detail = container.read(selectedMarketQuoteProvider).value;
        final bars = await container.read(
          selectedMarketChartBarsProvider.future,
        );
        final event = await container.read(
          selectedMarketRealtimeEventsProvider.future,
        );

        expect(detail?.symbol.symbol, 'QQQ');
        expect(bars, marketFixtureChartBars);
        expect(event.symbol.symbol, 'QQQ');
      },
    );

    test(
      'realtime tape accumulates depth and trade ticks in stream order',
      () async {
        final realtimeClient = FixtureMarketRealtimeClient(
          ticksBySymbol: {'SOXL': marketFixtureTicks},
          depthBySymbol: {'SOXL': marketFixtureDepth},
        );
        final container = ProviderContainer(
          overrides: [
            marketRealtimeClientProvider.overrideWithValue(realtimeClient),
          ],
        );
        addTearDown(container.dispose);

        final tapeCompleter = Completer<List<MarketRealtimeEvent>>();
        final subscription = container.listen(
          selectedMarketRealtimeTapeProvider,
          (_, next) {
            final tape = next.valueOrNull;
            if (tape != null &&
                tape.length == 3 &&
                !tapeCompleter.isCompleted) {
              tapeCompleter.complete(tape);
            }
          },
          fireImmediately: true,
        );
        addTearDown(subscription.close);

        final tape = await tapeCompleter.future;

        expect(tape, hasLength(3));
        expect(tape[0], isA<MarketDepthSnapshotEvent>());
        expect(
          tape.whereType<MarketTradeTickEvent>().map(
            (event) => event.tick.price,
          ),
          [44.2, 44.1],
        );
      },
    );

    test('default rows preserve configured watchlist order', () async {
      final repository = _FakeMarketQuoteRepository(marketFixtureWatchItems());
      final container = ProviderContainer(
        overrides: [
          marketQuoteRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      await container.read(marketWatchSnapshotProvider.future);
      final rows = container.read(sortedMarketWatchRowsProvider).value!;

      expect(rows.map((row) => row.symbol.symbol), [
        'SOXL',
        'QQQ',
        'TQQQ',
        'SPY',
        'AAPL',
      ]);
      expect(repository.watchCalls, 1);
    });

    test(
      'sort mode reorders cached quotes without extra KIS requests',
      () async {
        final repository = _FakeMarketQuoteRepository(
          marketFixtureWatchItems(),
        );
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);

        await container.read(marketWatchSnapshotProvider.future);
        expect(repository.watchCalls, 1);

        container.read(marketSortModeProvider.notifier).state =
            MarketSortMode.price;
        final byPrice = container.read(sortedMarketWatchRowsProvider).value!;
        container.read(marketSortModeProvider.notifier).state =
            MarketSortMode.changeRate;
        final byChangeRate = container
            .read(sortedMarketWatchRowsProvider)
            .value!;

        expect(repository.watchCalls, 1);
        // The stale SPY quote and the sample AAPL quote must not
        // outrank verified live prices, regardless of their numeric fields.
        expect(byPrice.map((e) => e.symbol.symbol), [
          'QQQ',
          'TQQQ',
          'SOXL',
          'SPY',
          'AAPL',
        ]);
        expect(
          byPrice.skip(3).map((e) => e.quote.direction),
          everyElement(MarketPriceDirection.unavailable),
        );
        expect(byChangeRate.first.symbol.symbol, 'SOXL');
      },
    );

    test(
      'unconfigured KIS state exposes demo mode instead of crashing',
      () async {
        final container = ProviderContainer(
          overrides: [
            kisClientProvider.overrideWith((_) async => null),
            kiwoomRepositoryProvider.overrideWith((_) async => null),
          ],
        );
        addTearDown(container.dispose);
        await container.read(kisClientProvider.future);
        await container.read(kiwoomRepositoryProvider.future);

        final mode = container.read(marketDataModeProvider);
        final rows = await container.read(marketWatchSnapshotProvider.future);

        expect(mode.isDemo, isTrue);
        expect(mode.label, contains('데모'));
        expect(
          rows.map((row) => row.symbol.symbol),
          defaultMarketSymbols.map((s) => s.symbol),
        );
        final added = rows.where(
          (row) => !{
            'SOXL',
            'QQQ',
            'TQQQ',
            'SPY',
            'AAPL',
          }.contains(row.symbol.symbol),
        );
        expect(added, hasLength(19));
        expect(defaultMarketSymbols.take(15).map((s) => s.symbol), [
          'SOXL',
          'QQQ',
          'TQQQ',
          'SPY',
          'AAPL',
          'RSP',
          'IWM',
          'SOXX',
          'AIQ',
          'GRID',
          'CIBR',
          'URA',
          'SGOV',
          'IEF',
          'GLD',
        ]);
        expect(
          added.every(
            (row) => row.quote.status == MarketDataStatus.unavailable,
          ),
          isTrue,
        );
        expect(
          added.every((row) => row.quote.message!.contains('KIS')),
          isTrue,
        );
        expect(rows.first.quote.price, 44.2);
        expect(
          defaultMarketSymbols.map((s) => s.symbol).toSet(),
          hasLength(24),
        );
        expect(
          defaultMarketSymbols
              .singleWhere((s) => s.symbol == 'SGOV')
              .quoteExchangeCode,
          'NYS',
        );
      },
    );

    test(
      'unconfigured KIS chart state exposes no chart bars instead of demo bars',
      () async {
        final container = ProviderContainer(
          overrides: [
            kisClientProvider.overrideWith((_) async => null),
            kiwoomRepositoryProvider.overrideWith((_) async => null),
          ],
        );
        addTearDown(container.dispose);
        await container.read(kisClientProvider.future);
        await container.read(kiwoomRepositoryProvider.future);

        final bars = await container.read(
          selectedMarketChartBarsProvider.future,
        );

        expect(bars, isEmpty);
      },
    );

    test(
      'chart provider does not substitute demo bars when live KIS bars are empty',
      () async {
        final repository = _FakeMarketQuoteRepository(
          marketFixtureWatchItems(),
          chartBars: const [],
        );
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);

        final bars = await container.read(
          selectedMarketChartBarsProvider.future,
        );

        expect(bars, isEmpty);
      },
    );

    test(
      'one month chart uses recent daily bars instead of monthly-spaced candles',
      () async {
        final repository = _FakeMarketQuoteRepository(
          marketFixtureWatchItems(),
        );
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);

        container.read(selectedMarketChartIntervalProvider.notifier).state =
            MarketChartInterval.oneMonth;

        final bars = await container.read(
          selectedMarketChartBarsProvider.future,
        );
        final latest = marketFixtureChartBars.last.time;

        expect(bars.length, greaterThanOrEqualTo(20));
        expect(
          bars.first.time.isBefore(latest.subtract(const Duration(days: 31))),
          isFalse,
        );
        expect(bars.last.time, latest);
      },
    );

    test(
      'selected detail snapshot supports symbols outside the watchlist',
      () async {
        final repository = _FakeMarketQuoteRepository(
          marketFixtureWatchItems(),
        );
        final searchSymbol = const MarketSearchResult(
          symbol: 'MSFT',
          name: 'Microsoft Corp.',
          exchange: 'NASD',
          productTypeCode: '512',
          dataStatus: MarketDataStatus.fresh,
        ).toMarketSymbol();
        final container = ProviderContainer(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);

        container.read(selectedMarketSymbolProvider.notifier).state =
            searchSymbol;

        final snapshot = await container.read(
          selectedMarketDetailSnapshotProvider.future,
        );

        expect(snapshot.symbol.normalizedSymbol, 'MSFT');
        expect(snapshot.symbol.name, 'Microsoft Corp.');
        expect(snapshot.quote, isNull);
        expect(snapshot.chartBars, marketFixtureChartBars);
        expect(snapshot.status, MarketDataStatus.unavailable);
        expect(snapshot.message, contains('watchlist'));
      },
    );
  });
}

final class _FakeMarketQuoteRepository implements MarketQuoteRepository {
  _FakeMarketQuoteRepository(this._rows, {List<MarketChartBar>? chartBars})
    : _chartBars = chartBars ?? marketFixtureChartBars;

  final List<MarketWatchItem> _rows;
  final List<MarketChartBar> _chartBars;
  int watchCalls = 0;

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    watchCalls += 1;
    return _rows
        .where(
          (row) => symbols.any((symbol) => symbol.symbol == row.symbol.symbol),
        )
        .toList();
  }

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    return _chartBars;
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) {
    return getChartBars(symbol, MarketChartInterval.oneDay);
  }
}
