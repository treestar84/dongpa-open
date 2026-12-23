import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:candlesticks/candlesticks.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/theme/colors.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

import 'fixtures/market_fixtures.dart';

void main() {
  group('MarketTab', () {
    testWidgets('tapping watchlist row updates current quote detail', (
      tester,
    ) async {
      await tester.pumpWidget(_marketApp());
      await tester.pumpAndSettle();

      expect(find.text('관심'), findsOneWidget);
      expect(find.text('현재가'), findsWidgets);
      expect(find.text('체결'), findsOneWidget);
      expect(find.text('차트'), findsOneWidget);
      expect(find.text('SOXL'), findsWidgets);
      expect(find.text('QQQ'), findsOneWidget);

      final upText = tester.widget<Text>(find.text('+4.99%').first);
      final downText = tester.widget<Text>(find.text('-1.03%').first);
      expect(upText.style?.color, AppColors.marketUp);
      expect(downText.style?.color, AppColors.marketDown);

      await tester.tap(find.text('QQQ'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('market-section-current')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('market-current-symbol-QQQ')),
        findsOneWidget,
      );
      expect(find.text('Invesco QQQ Trust'), findsOneWidget);
      expect(find.text('호가'), findsOneWidget);
    });

    testWidgets(
      'expanded candle chart preserves observations and closes cleanly',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(_marketApp());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('market-section-chart')));
        await tester.pumpAndSettle();
        final before = tester
            .widget<Candlesticks>(find.byType(Candlesticks))
            .candles;
        final zoom = find.byKey(const ValueKey('market-chart-zoom-in'));
        expect(tester.getSize(zoom).shortestSide, greaterThanOrEqualTo(48));
        await tester.tap(find.byTooltip('캔들 차트 크게 보기'));
        await tester.pumpAndSettle();
        expect(find.text('SOXL · 1D'), findsOneWidget);
        expect(find.text('수신한 시세 · 자동 갱신되지 않는 확대 보기'), findsOneWidget);
        final expanded = tester.widget<Candlesticks>(
          find.byType(Candlesticks).last,
        );
        expect(
          expanded.candles.map((c) => c.close),
          before.map((c) => c.close),
        );
        await tester.tap(find.byTooltip('차트 닫기'));
        await tester.pumpAndSettle();
        expect(find.byType(Candlesticks), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('symbol search filters rows and opens selected detail', (
      tester,
    ) async {
      await tester.pumpWidget(_marketApp());
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('market-symbol-search-field')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('market-symbol-search-field')),
        'qqq',
      );
      await tester.pumpAndSettle();

      expect(find.text('QQQ'), findsOneWidget);
      expect(find.text('TQQQ'), findsOneWidget);
      expect(find.text('SOXL'), findsNothing);

      await tester.tap(find.text('QQQ'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('market-current-symbol-QQQ')),
        findsOneWidget,
      );
      expect(find.text('Invesco QQQ Trust'), findsOneWidget);
      expect(find.text('호가'), findsOneWidget);
    });

    testWidgets('chart interval segmented control switches from 1D to 1M', (
      tester,
    ) async {
      await tester.pumpWidget(_marketApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('market-section-chart')));
      await tester.pumpAndSettle();
      expect(find.text('1D'), findsOneWidget);
      expect(find.text('1W'), findsOneWidget);
      expect(find.text('1M'), findsOneWidget);
      expect(find.text('1Y'), findsOneWidget);

      await tester.tap(find.text('1M'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('market-chart-visible')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('market-interval-oneMonth-selected')),
        findsOneWidget,
      );
    });

    testWidgets('chart tab renders candlesticks package OHLCV widget', (
      tester,
    ) async {
      await tester.pumpWidget(_marketApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('market-section-chart')));
      await tester.pumpAndSettle();

      final chartSurface = find.byKey(const ValueKey('market-chart-visible'));
      final chart = tester.widget<Candlesticks>(
        find.descendant(of: chartSurface, matching: find.byType(Candlesticks)),
      );
      final candles = chart.candles;

      expect(candles, hasLength(greaterThanOrEqualTo(60)));
      expect(candles.first.date, marketFixtureChartBars.last.time);
      expect(candles.first.open, marketFixtureChartBars.last.open);
      expect(candles.first.high, marketFixtureChartBars.last.high);
      expect(candles.first.low, marketFixtureChartBars.last.low);
      expect(candles.first.close, marketFixtureChartBars.last.close);
      expect(candles.first.volume, marketFixtureChartBars.last.volume);
      expect(candles.last.date, marketFixtureChartBars.first.time);
    });

    testWidgets(
      'chart tab exposes broker-style indicators and viewport controls',
      (tester) async {
        await tester.pumpWidget(_marketApp());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('market-section-chart')));
        await tester.pumpAndSettle();

        expect(find.text('기간등락'), findsOneWidget);
        expect(find.text('고가'), findsOneWidget);
        expect(find.text('저가'), findsOneWidget);
        expect(find.text('MA5'), findsOneWidget);
        expect(find.text('MA20'), findsOneWidget);
        expect(find.text('평균거래량'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('market-chart-zoom-in')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-zoom-out')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-reset-latest')),
          findsOneWidget,
        );
      },
    );

    testWidgets('chart tab draws applied price overlay indicators', (
      tester,
    ) async {
      await tester.pumpWidget(
        _marketApp(appliedIndicators: const {IndicatorFamily.bollingerBands}),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('market-section-chart')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('market-chart-visible')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('market-chart-indicator-layer')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('market-chart-applied-bollingerBands')),
        findsOneWidget,
      );
      expect(find.text('BB'), findsOneWidget);
    });

    testWidgets(
      'chart tab renders applied oscillator indicators in lower panes',
      (tester) async {
        await tester.pumpWidget(
          _marketApp(
            appliedIndicators: const {
              IndicatorFamily.macd,
              IndicatorFamily.rsiStochRsi,
            },
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('market-section-chart')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('market-chart-visible')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-indicator-panels')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-panel-macd')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-panel-rsiStochRsi')),
          findsOneWidget,
        );
        expect(find.text('MACD'), findsWidgets);
        expect(find.text('RSI'), findsWidgets);
        expect(
          find.byKey(const ValueKey('market-chart-panel-label-macd')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-panel-label-rsiStochRsi')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'unsupported substitutes are not painted and legend matches two visible panes',
      (tester) async {
        await tester.pumpWidget(
          _marketApp(
            appliedIndicators: {
              IndicatorFamily.macd,
              IndicatorFamily.rsiStochRsi,
              IndicatorFamily.onBalanceVolume,
              IndicatorFamily.adxDmi,
              IndicatorFamily.relativeStrength,
              IndicatorFamily.smartMoneyConcept,
              IndicatorFamily.ichimokuCloud,
            },
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('market-section-chart')));
        await tester.pumpAndSettle();
        for (final family in [
          IndicatorFamily.onBalanceVolume,
          IndicatorFamily.adxDmi,
          IndicatorFamily.relativeStrength,
          IndicatorFamily.smartMoneyConcept,
          IndicatorFamily.ichimokuCloud,
        ]) {
          expect(
            find.byKey(ValueKey('market-chart-applied-${family.name}')),
            findsNothing,
          );
          expect(
            find.byKey(ValueKey('market-chart-panel-${family.name}')),
            findsNothing,
          );
        }
        expect(
          find.byKey(const ValueKey('market-chart-indicator-layer')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('market-chart-panel-macd')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-panel-rsiStochRsi')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'short chart viewport scrolls without clipping price and two panels',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 570));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          _marketApp(
            appliedIndicators: {
              IndicatorFamily.macd,
              IndicatorFamily.rsiStochRsi,
            },
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('market-section-chart')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('market-chart-panel-rsiStochRsi')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('market bars convert to newest-first candlesticks candles', (
      tester,
    ) async {
      final candles = marketCandlesFromBars(marketFixtureChartBars);

      expect(candles, hasLength(marketFixtureChartBars.length));
      expect(candles.first.date, marketFixtureChartBars.last.time);
      expect(candles.first.volume, marketFixtureChartBars.last.volume);
      expect(candles.last.date, marketFixtureChartBars.first.time);
    });

    testWidgets('applied indicator x positions follow candlestick viewport', (
      tester,
    ) async {
      final chartWidth = marketChartDrawingWidth(
        controllerWidth: 0,
        fallbackWidth: 300,
      );
      const candleWidth = 6.0;

      expect(chartWidth, 240);
      final latestWithRightPadding = marketChartXForCandle(
        newestFirstIndex: 0,
        scrollIndex: -10,
        candleWidth: candleWidth,
        chartWidth: chartWidth,
      );
      final latestAfterPanLeft = marketChartXForCandle(
        newestFirstIndex: 0,
        scrollIndex: 5,
        candleWidth: candleWidth,
        chartWidth: chartWidth,
      );
      final sixthCandleAfterPanLeft = marketChartXForCandle(
        newestFirstIndex: 5,
        scrollIndex: 5,
        candleWidth: candleWidth,
        chartWidth: chartWidth,
      );

      expect(latestWithRightPadding, chartWidth - 10.5 * candleWidth);
      expect(latestAfterPanLeft, latestWithRightPadding + 15 * candleWidth);
      expect(sixthCandleAfterPanLeft, chartWidth - 0.5 * candleWidth);
    });

    testWidgets('candlesticks dependency exposes OHLCV candles', (
      tester,
    ) async {
      final candle = Candle(
        date: marketFixtureFetchedAt,
        open: 41.0,
        high: 42.4,
        low: 40.7,
        close: 41.8,
        volume: 900000,
      );

      expect(candle.open, 41.0);
      expect(candle.high, 42.4);
      expect(candle.low, 40.7);
      expect(candle.close, 41.8);
      expect(candle.volume, 900000);
    });

    testWidgets(
      'current price view shows quote panel and order book, not a chart',
      (tester) async {
        await tester.pumpWidget(_marketApp());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('market-section-current')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('market-current-symbol-SOXL')),
          findsOneWidget,
        );
        expect(find.text('호가'), findsOneWidget);
        expect(find.byType(Candlesticks), findsNothing);
      },
    );

    testWidgets('chart tab shows missing real data instead of demo candles', (
      tester,
    ) async {
      await tester.pumpWidget(_marketApp(chartBars: const []));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('market-section-chart')));
      await tester.pumpAndSettle();

      expect(find.text('차트 데이터 없음'), findsOneWidget);
      expect(find.byType(Candlesticks), findsNothing);

      await tester.tap(find.byKey(const ValueKey('market-section-current')));
      await tester.pumpAndSettle();

      expect(find.text('호가'), findsOneWidget);
      expect(find.byType(Candlesticks), findsNothing);
    });

    testWidgets('realtime trades view renders accumulated fixture tape', (
      tester,
    ) async {
      await tester.pumpWidget(_marketApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('market-section-trades')));
      await tester.pumpAndSettle();

      expect(find.text('44.20'), findsOneWidget);
      expect(find.text('44.10'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
      expect(find.text('80'), findsOneWidget);
    });

    testWidgets('pull to refresh on watchlist re-fetches market data', (
      tester,
    ) async {
      final repository = _FakeMarketQuoteRepository(marketFixtureWatchItems());
      await tester.pumpWidget(_marketApp(repository: repository));
      await tester.pumpAndSettle();

      expect(find.byType(RefreshIndicator), findsOneWidget);
      final watchCallsBefore = repository.watchQuoteCalls;

      await tester.fling(
        find.byKey(const ValueKey('watchlist-scroll')),
        const Offset(0, 300),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(repository.watchQuoteCalls, greaterThan(watchCallsBefore));
    });
  });
}

Widget _marketApp({
  List<MarketChartBar>? chartBars,
  Set<IndicatorFamily> appliedIndicators = const {},
  _FakeMarketQuoteRepository? repository,
}) {
  final effectiveRepository =
      repository ??
      _FakeMarketQuoteRepository(
        marketFixtureWatchItems(),
        chartBars: chartBars,
      );
  final realtimeClient = FixtureMarketRealtimeClient(
    ticksBySymbol: {
      'SOXL': marketFixtureTicks,
      'QQQ': [marketFixtureTicks.first.copyForSymbol(marketFixtureSymbols[1])],
    },
    depthBySymbol: {'SOXL': marketFixtureDepth, 'QQQ': marketFixtureDepth},
  );
  return ProviderScope(
    overrides: [
      marketQuoteRepositoryProvider.overrideWithValue(effectiveRepository),
      marketRealtimeClientProvider.overrideWithValue(realtimeClient),
      appliedChartIndicatorsProvider.overrideWith((_) => appliedIndicators),
    ],
    child: const MaterialApp(home: Scaffold(body: MarketTab())),
  );
}

final class _FakeMarketQuoteRepository implements MarketQuoteRepository {
  _FakeMarketQuoteRepository(this._rows, {this.chartBars});

  final List<MarketWatchItem> _rows;
  final List<MarketChartBar>? chartBars;
  int watchQuoteCalls = 0;

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    watchQuoteCalls++;
    return _rows;
  }

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    return chartBars ?? marketFixtureChartBars;
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) {
    return getChartBars(symbol, MarketChartInterval.oneDay);
  }
}
