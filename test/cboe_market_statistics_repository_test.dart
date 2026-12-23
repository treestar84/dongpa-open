import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/cboe/cboe_market_statistics_repository.dart';

void main() {
  test(
    'uses the date and total from one embedded report, ignoring other dates',
    () {
      const html = r'''<header>2010-10-10</header>
<script>self.__next_f.push([1,"25:[{\"data\":{\"optionsData\":{\"ratios\":[{\"name\":\"EQUITY PUT/CALL RATIO\",\"value\":\"0.13\"},{\"name\":\"TOTAL PUT/CALL RATIO\",\"value\":\"1."])</script><script>self.__next_f.push([1,"21\"}]},\"selectedDate\":\"2026-12-21\",\"minDate\":\"2019-10-07\"}}]\n"])</script>''';
      final result = parseCboeDailyStatistics(html);
      expect(result.date, DateTime.utc(2026, 12, 21));
      expect(result.ratio, 1.21);
    },
  );

  for (final date in ['', '2026-02-30', '2026-04-05 2026-04-06']) {
    test(
      'does not guess a report date from missing or ambiguous data "$date"',
      () {
        expect(
          () => parseCboeDailyStatistics('$date TOTAL PUT/CALL RATIO 1.0'),
          throwsA(isA<CboeMarketStatisticsException>()),
        );
      },
    );
  }

  test('Cboe repository parses total put call ratio from daily page', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://www.cboe.com'))
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                data: '''
                  <html>
                    <body>As of 12/21/2026
                      <table>
                        <tr><td>TOTAL PUT/CALL RATIO</td><td>0.89</td></tr>
                        <tr><td>EQUITY PUT/CALL RATIO</td><td>0.54</td></tr>
                      </table>
                    </body>
                  </html>
                ''',
              ),
            );
          },
        ),
      );
    final repository = CboeMarketStatisticsRepository(dio: dio);

    final snapshot = await repository.getTotalPutCallRatio();

    expect(snapshot.date, DateTime.utc(2026, 12, 21));
    expect(snapshot.ratio, 0.89);
    expect(snapshot.source, 'Cboe daily market statistics');
  });
}
