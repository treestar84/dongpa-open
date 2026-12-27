import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa_tqqq/dongpa_tqqq_market_data.dart';
import 'package:trade_bot/data/market/us_daily_prices.dart';

void main() {
  setUpAll(tz.initializeTimeZones);
  int seconds(int month, int hour) =>
      DateTime.utc(2026, month, 8, hour, 30).millisecondsSinceEpoch ~/ 1000;

  test('after UTC midnight uses the ET calendar and observes DST', () {
    expect(usPriceDay(seconds(1, 4)), '2026-01-07');
    expect(usPriceDay(seconds(7, 4)), '2026-07-08');
    expect(usPriceDay(seconds(7, 3)), '2026-07-07');
  });

  Dio fixture(List<int> seconds, List<double?> prices, {String? name}) {
    return Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) => h.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: o,
              data: {
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'symbol': name ?? o.uri.pathSegments.last,
                        'currency': 'USD',
                        'dataGranularity': '1d',
                        'exchangeTimezoneName': 'America/New_York',
                      },
                      'timestamp': seconds,
                      'indicators': {
                        'quote': [
                          {'close': prices},
                        ],
                      },
                    },
                  ],
                },
              },
            ),
          ),
        ),
      );
  }

  test('미 동부 장중 일봉과 미래 가격은 종가 캐시에 넣지 않는다', () async {
    int epoch(int day) =>
        DateTime.utc(2026, 11, day, 15).millisecondsSinceEpoch ~/ 1000;
    final dio = fixture([epoch(25), epoch(27)], [42, 43]);
    Future<List<(String, double)>> at(DateTime now) =>
        fetchUsDailyPrices(dio, 'SOXL', 0, epoch(28), asOfUtc: now);
    expect(await at(DateTime.utc(2026, 11, 27, 17, 59)), [
      ('2026-11-25', 42.0),
    ]);
    expect(await at(DateTime.utc(2026, 11, 27, 18)), [
      ('2026-11-25', 42.0),
      ('2026-11-27', 43.0),
    ]);
    await expectLater(at(DateTime.utc(2026, 11, 26)), throwsFormatException);
  });

  test(
    'SOXL and TQQQ share sorted ET dates and drop only identical duplicates',
    () async {
      final dio = fixture(
        [seconds(7, 4), seconds(1, 5), seconds(1, 4), seconds(1, 3)],
        [12.3456, null, 9, 9],
      );
      final start = DateTime(2026);
      final primary = await DongpaMarketDataFetcher(
        dio: dio,
      ).fetchPriceData(startDate: start);
      final alternate = await DongpaTqqqMarketDataFetcher(
        dio: dio,
      ).fetchPriceData(startDate: start);
      expect(primary.prices, [('2026-01-07', 9.0), ('2026-07-08', 12.35)]);
      expect(primary.rsiPrices, primary.prices);
      expect(primary.symbolPrices['TQQQ'], alternate.prices);
      expect(alternate.prices, primary.prices);
    },
  );

  test(
    'inconsistent dates, assets or invalid closes fail before cache writes',
    () async {
      final t = seconds(1, 4);
      for (final dio in [
        fixture([t], [9, 10]),
        fixture([t], [double.infinity]),
        fixture([t], [null]),
        fixture([t], [-1]),
        fixture([t], [9], name: 'OTHER'),
        fixture([t, t + 5], [9, 10]),
      ]) {
        await expectLater(
          fetchUsDailyPrices(dio, 'SOXL', 0, t),
          throwsFormatException,
        );
      }
    },
  );
}
