import 'package:dio/dio.dart';

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../../domain/nyse/nyse_calendar_store.dart';

/// A daily candle is keyed by its New York session even when UTC has rolled
/// into the following day. Require the IANA rules, including daylight time.
String usPriceDay(int seconds) => dateDash(
  toEt(DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)),
);

Future<List<(String, double)>> fetchUsDailyPrices(
  Dio dio,
  String symbol,
  int from,
  int to, {
  DateTime? asOfUtc,
}) async {
  // Use the start of the request, even if a retry finishes after the bell.
  final asOf = toEt(asOfUtc ?? DateTime.now());
  final today = dateDash(asOf);
  final closed =
      asOf.hour * 60 + asOf.minute >= NyseCalendarStore.closeMinute(asOf);
  final response = await dio.get<Map<String, dynamic>>(
    'https://query2.finance.yahoo.com/v8/finance/chart/$symbol'
    '?interval=1d&period1=$from&period2=$to',
  );
  final chart = response.data?['chart'];
  final results = chart is Map ? chart['result'] : null;
  final result = results is List && results.length == 1 ? results.first : null;
  final meta = result is Map ? result['meta'] : null;
  if (result is! Map ||
      meta is! Map ||
      meta['symbol'] != symbol ||
      meta['currency'] != 'USD' ||
      meta['exchangeTimezoneName'] != 'America/New_York' ||
      meta['dataGranularity'] != '1d') {
    throw FormatException('$symbol 미국 일봉의 종목·통화·시간대를 확인할 수 없습니다.');
  }
  final times = result['timestamp'];
  final indicators = result['indicators'];
  final quotes = indicators is Map ? indicators['quote'] : null;
  final quote = quotes is List ? quotes.firstOrNull : null;
  final closes = quote is Map ? quote['close'] : null;
  if (times is! List || closes is! List || times.length != closes.length) {
    throw FormatException('$symbol 일봉의 날짜와 종가 수가 다릅니다.');
  }
  final prices = <String, double>{};
  for (var i = 0; i < times.length; i++) {
    final close = closes[i], ts = times[i];
    if (close == null) continue;
    if (ts is! int || close is! num || !close.isFinite || close <= 0) {
      throw FormatException('$symbol 일봉에 잘못된 날짜 또는 가격이 있습니다.');
    }
    final day = usPriceDay(ts);
    if (day.compareTo(today) > 0) {
      throw FormatException('$symbol 미래 날짜의 일봉을 받았습니다.');
    }
    if (day == today && !closed) continue;
    final price = (close * 100).round() / 100;
    if (price <= 0 || (prices.containsKey(day) && prices[day] != price)) {
      throw FormatException('$symbol $day 종가를 하나로 확정할 수 없습니다.');
    }
    prices[day] = price;
  }
  if (prices.isEmpty) throw FormatException('$symbol 종가가 없습니다.');
  return prices.entries.map((p) => (p.key, p.value)).toList()
    ..sort((a, b) => a.$1.compareTo(b.$1));
}
