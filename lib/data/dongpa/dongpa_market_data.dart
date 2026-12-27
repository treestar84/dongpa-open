import 'package:dio/dio.dart';

import '../../domain/dongpa/dongpa_types.dart';
import '../market/us_daily_prices.dart';

// Live, self-updating data source. Bumping this string invalidates any cached
// `dongpa_db.json` produced by an older static-snapshot build,
// forcing a fresh live fetch on next load.
const dongpaMarketDataSourceVersion = 'live-yahoo-et-closed-v3';

class DongpaMarketDataFetcher {
  DongpaMarketDataFetcher({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 '
                    '(KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36',
                'Accept': 'application/json',
              },
            ),
          );

  final Dio _dio;

  /// Fetches live market data directly from remote quote feeds.
  ///
  /// - SOXL daily close drives the traded order prices/quantities.
  /// - QQQ daily close drives the weekly RSI -> mode (SF/AG).
  ///
  /// No `referenceToday` is set, so the simulation runs to the latest available
  /// close and "today" is the real operating day. A user-set [existingSimCutoff]
  /// (null in normal live operation) is preserved across refreshes so the manual
  /// replay/cutoff feature keeps working.
  Future<DongpaPriceData> fetchPriceData({
    required DateTime startDate,
    String? existingSimCutoff,
  }) async {
    final epoch = DateTime.utc(1970, 1, 1);
    final now = DateTime.now().toUtc();
    final fetchTo = now.add(const Duration(days: 2));
    final period2 = fetchTo.difference(epoch).inSeconds;

    // SOXL needs enough history for the prev-close on the first strategy day;
    // QQQ needs years of weekly bars for a stable 14-week RSI.
    final soxlFrom = startDate.subtract(const Duration(days: 1460));
    final soxlPeriod1 = soxlFrom.difference(epoch).inSeconds;

    final qqq2010 = DateTime.utc(2010, 1, 1);
    final qqqPeriod1 = qqq2010.difference(epoch).inSeconds;

    // SOXL (traded prices) and QQQ (weekly RSI -> mode) are essential.
    final soxlPrices = await fetchUsDailyPrices(
      _dio,
      'SOXL',
      soxlPeriod1,
      period2,
      asOfUtc: now,
    );
    final qqqPrices = await fetchUsDailyPrices(
      _dio,
      'QQQ',
      qqqPeriod1,
      period2,
      asOfUtc: now,
    );
    // TQQQ is auxiliary display-only data; its outage must not break the
    // strategy, so a TQQQ failure is tolerated and simply omitted.
    List<(String, double)> tqqqPrices = const [];
    try {
      tqqqPrices = await fetchUsDailyPrices(
        _dio,
        'TQQQ',
        soxlPeriod1,
        period2,
        asOfUtc: now,
      );
    } catch (_) {
      tqqqPrices = const [];
    }

    // [DateTime.toIso8601String] already appends `Z` for UTC values. Appending
    // another `Z` produced `...ZZ`, which the cache validator correctly rejects
    // and could make the Today provider fail immediately after a live fetch.
    final fetchedAt = now.toIso8601String();

    return DongpaPriceData(
      prices: soxlPrices,
      rsiPrices: qqqPrices,
      symbolPrices: {
        'SOXL': soxlPrices,
        if (tqqqPrices.isNotEmpty) 'TQQQ': tqqqPrices,
      },
      fetchedAt: fetchedAt,
      simCutoff: existingSimCutoff,
      sourceVersion: dongpaMarketDataSourceVersion,
    );
  }
}
