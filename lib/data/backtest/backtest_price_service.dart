import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/date_format.dart';
import '../market/us_daily_prices.dart';

/// 백테스트 랩(모듈 D) 전용 범용 가격 서비스.
///
/// `lib/data/dongpa/dongpa_market_data.dart`의 일봉 조회 패턴(쿼리 파라미터
/// 구성·파싱·null 종가 스킵·날짜 오름차순 정렬 및 중복 제거)을 그대로 따르되,
/// dongpa 계산 파이프라인과 완전히 독립된 구현이다. dongpa 쪽은 SOXL/QQQ 등
/// 고정 심볼만 다루지만, 이 서비스는 백테스트 랩에서 사용자가 입력한 임의
/// 심볼을 조회하기 위해 존재한다.
class BacktestPriceService {
  BacktestPriceService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  static const _base = 'https://query2.finance.yahoo.com';

  /// 연속 fetch 최소 간격. `dongpa_market_data.dart`의 라이브 SOXL/QQQ
  /// 파이프라인과 같은 Yahoo 호스트를 쓰므로, 백테스트 랩에서 임의 심볼을
  /// 빠르게 연타하면 그쪽까지 rate-limit(429)이 전염될 수 있어 단순
  /// 스로틀을 둔다.
  static const _minFetchInterval = Duration(seconds: 2);

  DateTime? _lastFetchAt;

  /// Yahoo v8 chart API에서 [symbol]의 일봉 종가를 [start]~[end] 범위로 가져온다.
  ///
  /// 결과는 날짜 오름차순 (dateStr 'yyyy-MM-dd', close) 목록이며, close가 null인
  /// 봉은 스킵하고 같은 날짜가 중복되면 마지막 값만 남긴다. 심볼이 존재하지
  /// 않거나(404) 응답에 result가 비어 있으면 예외를 던진다.
  Future<List<(String, double)>> fetchDailyCloses({
    required String symbol,
    required DateTime start,
    required DateTime end,
    bool requireVerifiedUsSeries = false,
  }) async {
    final epoch = DateTime.utc(1970, 1, 1);
    final period1 = start.toUtc().difference(epoch).inSeconds;
    final period2 = end.toUtc().difference(epoch).inSeconds;
    final uri = Uri.parse(
      '$_base/v8/finance/chart/$symbol?interval=1d&period1=$period1&period2=$period2',
    );

    await _throttle();

    http.Response resp;
    try {
      resp = await _client
          .get(
            uri,
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (compatible; trade-bot-backtest-lab/1.0)',
            },
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw Exception('$symbol 가격 조회 실패: 응답 시간이 초과됐습니다');
    } catch (e) {
      throw Exception('$symbol 가격 조회 실패: $e');
    }

    if (resp.statusCode == 404) {
      throw Exception('$symbol 가격 조회 실패: 존재하지 않는 심볼입니다');
    }
    if (resp.statusCode == 429) {
      throw Exception('요청이 너무 잦습니다. 잠시 후 다시 시도하세요.');
    }
    if (resp.statusCode != 200) {
      throw Exception('$symbol 가격 조회 실패: HTTP ${resp.statusCode}');
    }

    try {
      final body = jsonDecode(resp.body);
      if (body is! Map<String, dynamic>) {
        throw Exception('$symbol 가격 조회 실패: 응답 구조가 올바르지 않습니다');
      }
      final chart = body['chart'];
      if (chart is! Map<String, dynamic>) {
        throw Exception('$symbol 가격 조회 실패: 응답 구조가 올바르지 않습니다');
      }
      final results = chart['result'];
      if (results is! List || results.isEmpty) {
        throw Exception('$symbol 가격 조회 실패: 데이터 없음');
      }
      final result = results[0];
      if (result is! Map<String, dynamic>) {
        throw Exception('$symbol 가격 조회 실패: 응답 구조가 올바르지 않습니다');
      }
      if (requireVerifiedUsSeries) {
        final meta = result['meta'];
        if (meta is! Map ||
            meta['symbol'] != symbol ||
            meta['currency'] != 'USD' ||
            meta['exchangeTimezoneName'] != 'America/New_York' ||
            meta['dataGranularity'] != '1d') {
          throw FormatException('$symbol 종목·통화·거래소 시간·일봉 단위를 검증할 수 없습니다.');
        }
      }
      final timestampsRaw = result['timestamp'];
      if (timestampsRaw is! List) {
        throw Exception('$symbol 가격 조회 실패: timestamp 필드가 없습니다');
      }
      final timestamps = <int>[];
      for (var index = 0; index < timestampsRaw.length; index++) {
        final value = timestampsRaw[index];
        if (value is! int) {
          throw Exception('$symbol 가격 조회 실패: timestamp[$index]가 정수가 아닙니다');
        }
        timestamps.add(value);
      }

      final indicators = result['indicators'];
      final quote = indicators is Map<String, dynamic>
          ? indicators['quote']
          : null;
      if (quote is! List ||
          quote.isEmpty ||
          quote[0] is! Map<String, dynamic>) {
        throw Exception('$symbol 가격 조회 실패: quote 필드가 없습니다');
      }
      final closeList = (quote[0] as Map<String, dynamic>)['close'];
      if (closeList is! List) {
        throw Exception('$symbol 가격 조회 실패: close 필드가 없습니다');
      }
      if (timestamps.length != closeList.length) {
        throw Exception(
          '$symbol 가격 조회 실패: timestamp/close 개수가 다릅니다 '
          '(${timestamps.length}/${closeList.length})',
        );
      }

      final pricesByDate = <String, double>{};
      for (var i = 0; i < timestamps.length; i++) {
        final rawClose = closeList[i];
        if (rawClose == null) continue;
        if (rawClose is! num) {
          throw Exception('$symbol 가격 조회 실패: close[$i]가 숫자가 아닙니다');
        }
        final c = rawClose.toDouble();
        if (!c.isFinite || c <= 0) {
          throw Exception('$symbol 가격 조회 실패: close[$i]는 0보다 큰 유한값이어야 합니다');
        }
        final ts = timestamps[i];
        final dt = DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true);
        final meta = result['meta'];
        final dateStr =
            meta is Map && meta['exchangeTimezoneName'] == 'America/New_York'
            ? usPriceDay(ts)
            : dateDash(dt);
        final rounded = (c * 100).round() / 100;
        // Yahoo가 같은 세션 날짜를 두 번 보내면 응답의 마지막
        // 값을 권위 값으로 사용한다.
        if (requireVerifiedUsSeries && pricesByDate.containsKey(dateStr)) {
          throw FormatException('$symbol $dateStr 일봉이 중복되었습니다.');
        }
        pricesByDate[dateStr] = rounded;
      }

      final prices =
          pricesByDate.entries.map((entry) => (entry.key, entry.value)).toList()
            ..sort((a, b) => a.$1.compareTo(b.$1));
      return prices;
    } on FormatException catch (e) {
      throw Exception('$symbol 가격 조회 실패: 응답 파싱 오류 ($e)');
    }
  }

  /// 마지막 fetch로부터 [_minFetchInterval]이 지나지 않았으면 그 차이만큼
  /// 대기한다(단순 스로틀).
  Future<void> _throttle() async {
    final last = _lastFetchAt;
    if (last != null) {
      final elapsed = DateTime.now().difference(last);
      if (elapsed < _minFetchInterval) {
        await Future<void>.delayed(_minFetchInterval - elapsed);
      }
    }
    _lastFetchAt = DateTime.now();
  }

  void close() => _client.close();
}
