import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';
import 'package:trade_bot/data/kis/kis_market_repository.dart';
import 'package:trade_bot/domain/market/market_models.dart';

import 'fixtures/market_fixtures.dart';

void main() {
  group('KisMarketRepository', () {
    test(
      'KIS market endpoint constants preserve current dailyprice and add search',
      () {
        expect(
          KisEndpoints.overseasDailyPrice,
          '/uapi/overseas-price/v1/quotations/dailyprice',
        );
        expect(TrIds.overseasDailyPrice, 'HHDFS76240000');
        expect(
          KisEndpoints.inquireSearch,
          '/uapi/overseas-price/v1/quotations/inquire-search',
        );
        expect(TrIds.inquireSearch, 'HHDFS76410000');
        expect(
          KisEndpoints.searchInfo,
          '/uapi/overseas-price/v1/quotations/search-info',
        );
        expect(TrIds.searchInfo, 'CTPF1702R');
      },
    );

    test('getQuote sends official overseas current-price params', () async {
      final client = _FakeKisMarketClient([
        _priceOutput(
          symbol: 'SOXL',
          price: '44.20',
          base: '42.10',
          rate: '4.99',
        ),
      ]);
      final limiter = _RecordingMarketRateLimiter();
      final repository = KisMarketRepository(
        client: client,
        rateLimiter: limiter,
        now: () => marketFixtureFetchedAt,
      );

      final quote = await repository.getQuote(marketFixtureSymbols.first);

      expect(quote.symbol.symbol, 'SOXL');
      expect(quote.price, 44.2);
      expect(client.requests.single.path, KisEndpoints.currentPrice);
      expect(client.requests.single.trId, TrIds.overseasPrice);
      expect(client.requests.single.params, const {
        'AUTH': '',
        'EXCD': 'AMS',
        'SYMB': 'SOXL',
      });
      expect(limiter.waitCount, 1);
    });

    test('getWatchQuotes preserves order and spaces KIS requests', () async {
      final client = _FakeKisMarketClient([
        _priceOutput(
          symbol: 'SOXL',
          price: '44.20',
          base: '42.10',
          rate: '4.99',
        ),
        _priceOutput(
          symbol: 'QQQ',
          price: '430.50',
          base: '435.00',
          rate: '-1.03',
        ),
        _priceOutput(
          symbol: 'TQQQ',
          price: '64.00',
          base: '64.00',
          rate: '0.00',
        ),
        _priceOutput(
          symbol: 'SPY',
          price: '530.00',
          base: '529.00',
          rate: '0.19',
        ),
        _priceOutput(
          symbol: 'AAPL',
          price: '190.25',
          base: '188.00',
          rate: '1.20',
        ),
      ]);
      final limiter = _RecordingMarketRateLimiter();
      final repository = KisMarketRepository(
        client: client,
        rateLimiter: limiter,
        now: () => marketFixtureFetchedAt,
      );

      final rows = await repository.getWatchQuotes(marketFixtureSymbols);

      expect(rows.map((row) => row.symbol.symbol), [
        'SOXL',
        'QQQ',
        'TQQQ',
        'SPY',
        'AAPL',
      ]);
      expect(client.requests.map((request) => request.params['SYMB']), [
        'SOXL',
        'QQQ',
        'TQQQ',
        'SPY',
        'AAPL',
      ]);
      expect(limiter.waitCount, 5);
      expect(rows[1].quote.direction, MarketPriceDirection.down);
      expect(rows[2].quote.direction, MarketPriceDirection.flat);
    });

    test('rate limit error marks only affected quote stale', () async {
      final client = _FakeKisMarketClient([
        _priceOutput(
          symbol: 'SOXL',
          price: '44.20',
          base: '42.10',
          rate: '4.99',
        ),
        const KisApiError('초당 거래건수를 초과했습니다', code: 'EGW00201'),
        _priceOutput(
          symbol: 'TQQQ',
          price: '64.00',
          base: '64.00',
          rate: '0.00',
        ),
      ]);
      final limiter = _RecordingMarketRateLimiter();
      final repository = KisMarketRepository(
        client: client,
        rateLimiter: limiter,
        now: () => marketFixtureFetchedAt,
      );

      final rows = await repository.getWatchQuotes(
        marketFixtureSymbols.take(3).toList(),
      );

      expect(rows.map((row) => row.symbol.symbol), ['SOXL', 'QQQ', 'TQQQ']);
      expect(rows[0].quote.status, MarketDataStatus.fresh);
      expect(rows[1].quote.status, MarketDataStatus.stale);
      expect(rows[1].quote.message, contains('EGW00201'));
      expect(rows[2].quote.status, MarketDataStatus.fresh);
      expect(limiter.backoffErrors.single, isA<KisApiError>());
    });

    test('getChartBars maps official overseas dailyprice candles', () async {
      final client = _FakeKisMarketClient([_dailyPriceOutput()]);
      final limiter = _RecordingMarketRateLimiter();
      final repository = KisMarketRepository(
        client: client,
        rateLimiter: limiter,
        now: () => DateTime.utc(2026, 6, 3),
      );

      final bars = await repository.getChartBars(
        marketFixtureSymbols.first,
        MarketChartInterval.oneDay,
      );

      expect(client.requests.single.path, KisEndpoints.overseasDailyPrice);
      expect(client.requests.single.trId, TrIds.overseasDailyPrice);
      expect(client.requests.single.params, const {
        'AUTH': '',
        'EXCD': 'AMS',
        'SYMB': 'SOXL',
        'GUBN': '0',
        'BYMD': '20260603',
        'MODP': '1',
      });
      expect(limiter.waitCount, 1);
      expect(bars, hasLength(2));
      expect(bars.first.time, DateTime.utc(2026, 6, 1));
      expect(bars.first.open, 41.0);
      expect(bars.first.high, 42.4);
      expect(bars.first.low, 40.7);
      expect(bars.first.close, 41.8);
      expect(bars.first.volume, 900000);
    });

    test(
      'getDailyChartBars pages backward until long-window indicators have enough bars',
      () async {
        final firstPage = _dailyPricePage(
          start: DateTime.utc(2025, 11, 5),
          count: 150,
        );
        final secondPage = _dailyPricePage(
          start: DateTime.utc(2025, 6, 28),
          count: 130,
        );
        final client = _FakeKisMarketClient([firstPage, secondPage]);
        final limiter = _RecordingMarketRateLimiter();
        final repository = KisMarketRepository(
          client: client,
          rateLimiter: limiter,
          now: () => DateTime.utc(2026, 6, 3),
        );

        final bars = await repository.getDailyChartBars(
          marketFixtureSymbols.first,
          minimumBars: 260,
        );

        expect(bars, hasLength(280));
        expect(bars.first.time, DateTime.utc(2025, 6, 28));
        expect(bars.last.time, DateTime.utc(2026, 4, 3));
        expect(client.requests.map((request) => request.params['GUBN']), [
          '0',
          '0',
        ]);
        expect(client.requests.map((request) => request.params['BYMD']), [
          '20260603',
          '20251104',
        ]);
        expect(limiter.waitCount, 2);
      },
    );

    test(
      'getChartBars retries alternate KIS exchange when primary is empty',
      () async {
        final client = _FakeKisMarketClient([
          const {'output2': []},
          _dailyPriceOutput(),
        ]);
        final limiter = _RecordingMarketRateLimiter();
        final repository = KisMarketRepository(
          client: client,
          rateLimiter: limiter,
          now: () => DateTime.utc(2026, 6, 3),
        );
        const symbol = MarketSymbol(
          symbol: 'SOXL',
          name: 'Direxion Daily Semiconductor Bull 3X',
          exchange: 'NASD',
        );

        final bars = await repository.getChartBars(
          symbol,
          MarketChartInterval.oneDay,
        );

        expect(client.requests.map((request) => request.params['EXCD']), [
          'NAS',
          'AMS',
        ]);
        expect(limiter.waitCount, 2);
        expect(bars, hasLength(2));
      },
    );

    test(
      'getChartBars retries alternate KIS exchange when primary errors',
      () async {
        final client = _FakeKisMarketClient([
          const KisApiError('해당 거래소에 종목이 없습니다.', code: 'APBK0918'),
          _dailyPriceOutput(),
        ]);
        final limiter = _RecordingMarketRateLimiter();
        final repository = KisMarketRepository(
          client: client,
          rateLimiter: limiter,
          now: () => DateTime.utc(2026, 6, 3),
        );
        const symbol = MarketSymbol(
          symbol: 'SOXL',
          name: 'Direxion Daily Semiconductor Bull 3X',
          exchange: 'NASD',
        );

        final bars = await repository.getChartBars(
          symbol,
          MarketChartInterval.oneDay,
        );

        expect(client.requests.map((request) => request.params['EXCD']), [
          'NAS',
          'AMS',
        ]);
        expect(limiter.waitCount, 2);
        expect(bars, hasLength(2));
      },
    );

    test('getChartBars does not retry KIS rate limit errors', () async {
      final client = _FakeKisMarketClient([
        const KisApiError('초당 거래건수를 초과했습니다', code: 'EGW00201'),
      ]);
      final limiter = _RecordingMarketRateLimiter();
      final repository = KisMarketRepository(
        client: client,
        rateLimiter: limiter,
        now: () => DateTime.utc(2026, 6, 3),
      );
      const symbol = MarketSymbol(
        symbol: 'SOXL',
        name: 'Direxion Daily Semiconductor Bull 3X',
        exchange: 'NASD',
      );

      await expectLater(
        repository.getChartBars(symbol, MarketChartInterval.oneDay),
        throwsA(isA<KisApiError>()),
      );

      expect(client.requests.map((request) => request.params['EXCD']), ['NAS']);
      expect(limiter.waitCount, 1);
      expect(limiter.backoffErrors.single, isA<KisApiError>());
    });
  });
}

Map<String, dynamic> _priceOutput({
  required String symbol,
  required String price,
  required String base,
  required String rate,
}) {
  return {
    'output': {
      'rsym': marketFixtureSymbols
          .singleWhere((s) => s.symbol == symbol)
          .realtimeKey,
      'last': price,
      'base': base,
      'rate': rate,
      'tvol': '1,200',
    },
  };
}

Map<String, dynamic> _dailyPriceOutput() {
  return {
    'output2': [
      {
        'xymd': '20260601',
        'open': '41.00',
        'high': '42.40',
        'low': '40.70',
        'clos': '41.80',
        'tvol': '900000',
      },
      {
        'xymd': '20260602',
        'open': '41.80',
        'high': '43.20',
        'low': '41.40',
        'clos': '42.90',
        'tvol': '980000',
      },
    ],
  };
}

Map<String, dynamic> _dailyPricePage({
  required DateTime start,
  required int count,
}) {
  return {
    'output2': [
      for (var index = 0; index < count; index += 1)
        {
          'xymd': _ymd(start.add(Duration(days: index))),
          'open': (100 + index).toStringAsFixed(2),
          'high': (101 + index).toStringAsFixed(2),
          'low': (99 + index).toStringAsFixed(2),
          'clos': (100.5 + index).toStringAsFixed(2),
          'tvol': '${1000000 + index}',
        },
    ],
  };
}

String _ymd(DateTime value) {
  final year = value.year.toString().padLeft(4, '0');
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '$year$month$day';
}

final class _FakeKisMarketClient implements KisMarketClient {
  _FakeKisMarketClient(this._responses);

  final List<Object> _responses;
  final List<_RecordedRequest> requests = [];

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  }) async {
    requests.add(_RecordedRequest(path: path, trId: trId, params: params));
    final next = _responses.removeAt(0);
    if (next is Map<String, dynamic>) {
      return next;
    }
    throw next;
  }
}

final class _RecordedRequest {
  const _RecordedRequest({
    required this.path,
    required this.trId,
    required this.params,
  });

  final String path;
  final String trId;
  final Map<String, String> params;
}

final class _RecordingMarketRateLimiter implements MarketRateLimiter {
  int waitCount = 0;
  final List<Object> backoffErrors = [];

  @override
  Future<void> waitTurn() async {
    waitCount += 1;
  }

  @override
  Future<void> backoffFor(Object error) async {
    backoffErrors.add(error);
  }
}
