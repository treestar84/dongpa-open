import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/market/market_models.dart';

import 'fixtures/market_fixtures.dart';

void main() {
  group('market domain models', () {
    test('Market fixtures expose positive negative flat and stale rows', () {
      final rows = marketFixtureWatchItems();

      expect(rows.map((row) => row.symbol.symbol), [
        'SOXL',
        'QQQ',
        'TQQQ',
        'SPY',
        'AAPL',
      ]);
      expect(rows[0].quote.direction, MarketPriceDirection.up);
      expect(rows[1].quote.direction, MarketPriceDirection.down);
      expect(rows[2].quote.direction, MarketPriceDirection.flat);
      expect(rows[3].quote.status, MarketDataStatus.stale);
      expect(rows[4].quote.status, MarketDataStatus.demo);
    });

    test(
      'Market quote maps malformed numeric fields to unavailable status',
      () {
        final symbol = marketFixtureSymbols.first;
        final quote = MarketQuote.fromKisPriceStrings(
          symbol: symbol,
          price: 'not-a-price',
          previousClose: '42.10',
          changeRate: 'bad-rate',
          volume: '1,200',
          fetchedAt: marketFixtureFetchedAt,
        );

        expect(quote.status, MarketDataStatus.unavailable);
        expect(quote.direction, MarketPriceDirection.unavailable);
        expect(quote.price, 0);
        expect(quote.previousClose, 42.1);
        expect(quote.volume, 1200);
        expect(quote.message, contains('invalid KIS numeric field'));
      },
    );

    test('Market chart intervals expose compact labels', () {
      expect(MarketChartInterval.oneDay.label, '1D');
      expect(MarketChartInterval.oneWeek.label, '1W');
      expect(MarketChartInterval.oneMonth.label, '1M');
      expect(MarketChartInterval.oneYear.label, '1Y');
    });

    test('chart intervals expose range policy and KIS dailyprice mode', () {
      expect(MarketChartInterval.oneDay.rangePolicy.label, '1D');
      expect(MarketChartInterval.oneDay.rangePolicy.dailyPriceMode, '0');
      expect(MarketChartInterval.oneDay.rangePolicy.minimumBars, 60);
      expect(MarketChartInterval.oneWeek.rangePolicy.dailyPriceMode, '1');
      expect(MarketChartInterval.oneMonth.rangePolicy.dailyPriceMode, '0');
      expect(
        MarketChartInterval.oneMonth.rangePolicy.lookback,
        const Duration(days: 31),
      );
      expect(MarketChartInterval.oneMonth.rangePolicy.minimumBars, 20);
      expect(MarketChartInterval.oneYear.rangePolicy.dailyPriceMode, '2');
      expect(MarketChartInterval.oneYear.rangePolicy.minimumBars, 120);
      expect(
        MarketChartInterval.oneYear.rangePolicy.lookback,
        const Duration(days: 370),
      );
    });

    test(
      'market chart fixtures include month and year ranges beyond seven bars',
      () {
        expect(marketFixtureChartBars, hasLength(greaterThan(7)));
        expect(
          marketFixtureChartBarsByInterval[MarketChartInterval.oneMonth],
          hasLength(greaterThanOrEqualTo(20)),
        );
        expect(
          marketFixtureChartBarsByInterval[MarketChartInterval.oneYear],
          hasLength(greaterThanOrEqualTo(120)),
        );
      },
    );

    test('market search result converts to selectable market symbol', () {
      const result = MarketSearchResult(
        symbol: ' aapl ',
        name: 'Apple Inc.',
        exchange: 'NASD',
        productTypeCode: '512',
        dataStatus: MarketDataStatus.fresh,
      );

      final symbol = result.toMarketSymbol();

      expect(symbol.normalizedSymbol, 'AAPL');
      expect(symbol.name, 'Apple Inc.');
      expect(symbol.normalizedExchange, 'NASD');
      expect(symbol.quoteExchangeCode, 'NAS');
      expect(result.productTypeCode, '512');
    });

    test('market detail snapshot preserves quote chart and status', () {
      final quote = marketFixtureWatchItems().first.quote;
      final snapshot = MarketDetailSnapshot(
        symbol: quote.symbol,
        quote: quote,
        chartBars: marketFixtureChartBars,
        fetchedAt: marketFixtureFetchedAt,
        status: MarketDataStatus.fresh,
      );
      final unavailable = MarketDetailSnapshot.unavailable(
        symbol: marketFixtureSymbols.last,
        message: '검색 종목의 시세를 불러오지 못했습니다',
        fetchedAt: marketFixtureFetchedAt,
      );

      expect(snapshot.quote?.symbol.symbol, 'SOXL');
      expect(snapshot.chartBars, isNotEmpty);
      expect(snapshot.status, MarketDataStatus.fresh);
      expect(unavailable.quote, isNull);
      expect(unavailable.chartBars, isEmpty);
      expect(unavailable.status, MarketDataStatus.unavailable);
      expect(unavailable.message, contains('시세'));
    });
  });
}
