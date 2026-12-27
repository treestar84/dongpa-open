import 'package:dio/dio.dart';

import '../../domain/dongpa/dongpa_types.dart';
import '../market/us_daily_prices.dart';

// Live, self-updating data source — 동일한 관례를 V1(dongpa_market_data.dart)
// 와 공유한다. 캐시 무효화 버전 문자열도 독립적으로 관리한다.
const dongpaTqqqMarketDataSourceVersion = 'live-yahoo-et-closed-v3';

/// 동파법 TQQQ(위험 슬리브 다변화, M4) 전용 가격 fetcher. `DongpaMarketDataFetcher`
/// 와 동일한 Yahoo 조회 방식을 쓰되, 거래 가격은 TQQQ(나스닥100 3배)로 하고
/// 국면 판정용 RSI는 V1과 동일하게 QQQ(광의 지수 신호, 종목 무관)를 그대로
/// 재사용한다 — 매매 신호(SF/AG 모드)가 이미 지수 레벨 신호라 종목별로 다시
/// 만들 이유가 없다.
class DongpaTqqqMarketDataFetcher {
  DongpaTqqqMarketDataFetcher({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  final Dio _dio;

  Future<DongpaPriceData> fetchPriceData({
    required DateTime startDate,
    String? existingSimCutoff,
  }) async {
    final epoch = DateTime.utc(1970, 1, 1);
    final now = DateTime.now().toUtc();
    final fetchTo = now.add(const Duration(days: 2));
    final period2 = fetchTo.difference(epoch).inSeconds;

    final tqqqFrom = startDate.subtract(const Duration(days: 1460));
    final tqqqPeriod1 = tqqqFrom.difference(epoch).inSeconds;

    final qqq2010 = DateTime.utc(2010, 1, 1);
    final qqqPeriod1 = qqq2010.difference(epoch).inSeconds;

    final tqqqPrices = await fetchUsDailyPrices(
      _dio,
      'TQQQ',
      tqqqPeriod1,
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

    final fetchedAt = now.toIso8601String();

    return DongpaPriceData(
      prices: tqqqPrices,
      rsiPrices: qqqPrices,
      symbolPrices: {'TQQQ': tqqqPrices},
      fetchedAt: fetchedAt,
      simCutoff: existingSimCutoff,
      sourceVersion: dongpaTqqqMarketDataSourceVersion,
    );
  }
}
