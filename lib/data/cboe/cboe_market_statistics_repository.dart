import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/trading_date.dart';
import '../../domain/macro/macro_models.dart';

class CboeMarketStatisticsException implements Exception {
  const CboeMarketStatisticsException(this.message);

  final String message;

  @override
  String toString() => message;
}

class CboeMarketStatisticsRepository {
  CboeMarketStatisticsRepository({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://www.cboe.com',
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 12),
            ),
          );

  final Dio _dio;

  Future<MacroPutCallRatioSnapshot> getTotalPutCallRatio() async {
    late final Response<String> response;
    try {
      response = await _dio.get<String>(
        '/markets/us/options/market-statistics/daily/',
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
                'AppleWebKit/537.36 (KHTML, like Gecko) '
                'Chrome/126.0 Safari/537.36',
          },
        ),
      );
    } on DioException catch (error) {
      throw CboeMarketStatisticsException(_safeDioMessage(error));
    }
    final body = response.data;
    if (body == null || body.trim().isEmpty) {
      throw const CboeMarketStatisticsException('Cboe 응답이 비어 있습니다.');
    }
    return parseCboeDailyStatistics(body);
  }
}

/// Match the ratio and date within the same daily report. Site navigation,
/// old notices and the first calendar date are not an observation date.
MacroPutCallRatioSnapshot parseCboeDailyStatistics(String html) {
  final scripts = RegExp(
    r'<script\b[^>]*>(.*?)</script>',
    caseSensitive: false,
    dotAll: true,
  );
  // Flight strings can split one report in the middle of a JSON field.
  // Decode and join the fragments in document order. Never execute scripts.
  final chunks = StringBuffer();
  final push = RegExp(r'__next_f\.push\((\[.*\])\)\s*;?\s*$', dotAll: true);
  for (final script in scripts.allMatches(html)) {
    final source = script.group(1)!;
    final wrapper = push.firstMatch(source);
    if (wrapper == null) continue;
    try {
      final payload = jsonDecode(wrapper.group(1)!);
      if (payload is List &&
          payload.length == 2 &&
          payload.first == 1 &&
          payload.last is String) {
        chunks.write(payload.last);
      }
    } on FormatException {
      continue;
    }
  }
  for (final line in const LineSplitter().convert(chunks.toString())) {
    if (!line.contains('"optionsData"')) continue;
    try {
      final row = jsonDecode(line.substring(line.indexOf(':') + 1));
      if (row is! List || row.lastOrNull is! Map) continue;
      final report = (row.last as Map)['data'];
      final options = report is Map ? report['optionsData'] : null;
      final ratios = options is Map ? options['ratios'] : null;
      if (ratios is! List) continue;
      for (final item in ratios) {
        if (item is! Map || item['name'] != 'TOTAL PUT/CALL RATIO') continue;
        return _snapshot(item['value'], report['selectedDate']);
      }
    } on FormatException {
      continue;
    }
  }

  // Earlier versions published a dated HTML table instead.
  final plain = html
      .replaceAll(scripts, ' ')
      .replaceAll(RegExp(r'<[^>]+>|&nbsp;'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
  final ratio = RegExp(
    r'\bTOTAL PUT/CALL RATIO\s+(\d+(?:\.\d+)?)(?=\s|$)',
    caseSensitive: false,
  ).firstMatch(plain);
  if (ratio != null) {
    final dates = RegExp(
      r'\b(?:20\d\d-\d\d-\d\d|\d{1,2}/\d{1,2}/20\d\d)\b',
    ).allMatches(plain).map((m) => m.group(0)!).toSet();
    if (dates.length == 1) {
      return _snapshot(ratio.group(1), dates.single);
    }
  }
  throw const CboeMarketStatisticsException(
    'Cboe 전체 풋콜 비율과 기준일을 함께 확인할 수 없습니다.',
  );
}

MacroPutCallRatioSnapshot _snapshot(Object? rawRatio, Object? rawDate) {
  final ratio = double.tryParse(rawRatio.toString());
  if (ratio == null || !ratio.isFinite || ratio <= 0 || rawDate is! String) {
    throw const CboeMarketStatisticsException('Cboe 일별 통계 형식이 잘못되었습니다.');
  }
  final parts = rawDate.split('/');
  final date = parts.length == 3
      ? '${parts[2]}${parts[0].padLeft(2, '0')}${parts[1].padLeft(2, '0')}'
      : rawDate.replaceAll('-', '');
  try {
    return MacroPutCallRatioSnapshot(
      ratio: ratio,
      date: parseTradingDate(date),
      source: 'Cboe daily market statistics',
    );
  } on FormatException {
    throw const CboeMarketStatisticsException('Cboe 기준일이 올바르지 않습니다.');
  }
}

String _safeDioMessage(DioException error) {
  final host = error.requestOptions.uri.host.isEmpty
      ? 'www.cboe.com'
      : error.requestOptions.uri.host;
  final statusCode = error.response?.statusCode;
  final status = statusCode == null ? '' : ' ($statusCode)';
  return switch (error.type) {
    DioExceptionType.connectionTimeout => 'Cboe 서버($host) 연결 시간이 초과되었습니다.',
    DioExceptionType.sendTimeout => 'Cboe 요청 전송 시간이 초과되었습니다.',
    DioExceptionType.receiveTimeout => 'Cboe 응답 시간이 초과되었습니다.',
    DioExceptionType.badCertificate => 'Cboe 서버($host) 인증서를 신뢰할 수 없습니다.',
    DioExceptionType.badResponse => 'Cboe 응답 오류$status',
    DioExceptionType.cancel => 'Cboe 요청이 취소되었습니다.',
    DioExceptionType.connectionError => 'Cboe 서버($host)에 연결할 수 없습니다.',
    DioExceptionType.unknown => 'Cboe 네트워크 오류',
  };
}
