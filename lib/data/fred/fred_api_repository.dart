import 'package:dio/dio.dart';

import '../../core/date_format.dart';
import '../../domain/macro/macro_models.dart';

class FredApiException implements Exception {
  const FredApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

class FredApiRepository {
  FredApiRepository({required String apiKey, Dio? dio})
    : _apiKey = apiKey.trim(),
      _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://api.stlouisfed.org',
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
            ),
          );

  final String _apiKey;
  final Dio _dio;

  Future<Map<String, MacroSeries>> getSeriesBatch(List<String> ids) async {
    if (_apiKey.isEmpty) {
      throw const FredApiException('FRED API 키가 설정되지 않았습니다.');
    }
    final series = <String, MacroSeries>{};
    String? firstErrorMessage;
    for (final id in ids) {
      try {
        series[id] = await getSeries(id);
      } catch (error) {
        firstErrorMessage ??= _safeErrorMessage(error);
      }
    }
    if (series.isEmpty && firstErrorMessage != null) {
      throw FredApiException('FRED 데이터를 불러오지 못했습니다: $firstErrorMessage');
    }
    return series;
  }

  Future<List<MacroCalendarEvent>> getReleaseCalendar({
    required DateTime start,
    required DateTime end,
  }) async {
    late final Response<Map<String, dynamic>> response;
    try {
      response = await _dio.get<Map<String, dynamic>>(
        '/fred/releases/dates',
        queryParameters: {
          'api_key': _apiKey,
          'file_type': 'json',
          'realtime_start': dateDash(start.toUtc()),
          'realtime_end': dateDash(end.toUtc()),
          'limit': 1000,
        },
      );
    } on DioException catch (error) {
      throw FredApiException(
        _safeDioMessage('release calendar', error, apiKey: _apiKey),
      );
    }
    final data = response.data;
    if (data == null) {
      throw const FredApiException('FRED release calendar 응답이 비어 있습니다.');
    }
    if (data['error_message'] case final String message) {
      throw FredApiException(
        'FRED release calendar 오류: ${_redactSecrets(message, _apiKey)}',
      );
    }
    final releaseDates = data['release_dates'];
    if (releaseDates is! List) {
      throw const FredApiException('FRED release calendar 형식이 올바르지 않습니다.');
    }
    final events = <MacroCalendarEvent>[];
    for (final row in releaseDates) {
      if (row is! Map) continue;
      final dateText = row['date'] as String?;
      final releaseName = row['release_name'] as String?;
      if (dateText == null || releaseName == null) continue;
      final date = DateTime.tryParse(dateText);
      if (date == null) continue;
      final importance = _releaseImportance(releaseName);
      if (importance == 0) continue;
      events.add(
        MacroCalendarEvent(
          title: releaseName,
          date: date,
          source: 'FRED release calendar',
          importance: importance,
        ),
      );
    }
    events.sort((a, b) => a.date.compareTo(b.date));
    return events;
  }

  Future<MacroSeries> getSeries(String id) async {
    late final Response<Map<String, dynamic>> response;
    try {
      response = await _dio.get<Map<String, dynamic>>(
        '/fred/series/observations',
        queryParameters: {
          'series_id': id,
          'api_key': _apiKey,
          'file_type': 'json',
          'observation_start': dateDash(
            DateTime.now().toUtc().subtract(const Duration(days: 540)),
          ),
          'sort_order': 'asc',
        },
      );
    } on DioException catch (error) {
      throw FredApiException(_safeDioMessage(id, error, apiKey: _apiKey));
    }
    final data = response.data;
    if (data == null) {
      throw FredApiException('FRED $id 응답이 비어 있습니다.');
    }
    if (data['error_message'] case final String message) {
      throw FredApiException(
        'FRED $id 오류: ${_redactSecrets(message, _apiKey)}',
      );
    }
    final observations = data['observations'];
    if (observations is! List) {
      throw FredApiException('FRED $id observations 형식이 올바르지 않습니다.');
    }
    final points = <MacroDataPoint>[];
    for (final row in observations) {
      if (row is! Map) continue;
      final dateText = row['date'] as String?;
      final valueText = row['value'] as String?;
      if (dateText == null || valueText == null || valueText == '.') continue;
      final date = DateTime.tryParse(dateText);
      final value = double.tryParse(valueText);
      if (date == null || value == null) continue;
      points.add(MacroDataPoint(date: date, value: value));
    }
    if (points.isEmpty) {
      throw FredApiException('FRED $id에서 사용 가능한 숫자 데이터가 없습니다.');
    }
    return MacroSeries(id: id, title: id, points: points);
  }
}

int _releaseImportance(String releaseName) {
  final normalized = releaseName.toLowerCase();
  if (normalized.contains('employment situation') ||
      normalized.contains('consumer price index') ||
      normalized.contains('personal income') ||
      normalized.contains('gross domestic product') ||
      normalized.contains('fomc') ||
      normalized.contains('ism')) {
    return 3;
  }
  if (normalized.contains('producer price index') ||
      normalized.contains('retail sales') ||
      normalized.contains('industrial production') ||
      normalized.contains('consumer sentiment') ||
      normalized.contains('housing starts')) {
    return 2;
  }
  return 0;
}

String _safeErrorMessage(Object error) {
  if (error case FredApiException(:final message)) return message;
  if (error case DioException dioError) {
    return _safeDioMessage('요청', dioError, apiKey: '');
  }
  return error.toString();
}

String _safeDioMessage(
  String id,
  DioException error, {
  required String apiKey,
}) {
  final responseMessage = _responseMessage(error.response?.data);
  final host = error.requestOptions.uri.host.isEmpty
      ? 'api.stlouisfed.org'
      : error.requestOptions.uri.host;
  final statusCode = error.response?.statusCode;
  final status = statusCode == null ? '' : ' ($statusCode)';
  final detail = responseMessage == null
      ? ''
      : ': ${_redactSecrets(responseMessage, apiKey)}';

  return switch (error.type) {
    DioExceptionType.connectionTimeout =>
      'FRED $id 연결 시간이 초과되었습니다. 네트워크 상태를 확인하세요.',
    DioExceptionType.sendTimeout =>
      'FRED $id 요청 전송 시간이 초과되었습니다. 네트워크 상태를 확인하세요.',
    DioExceptionType.receiveTimeout =>
      'FRED $id 응답 시간이 초과되었습니다. 잠시 후 다시 시도하세요.',
    DioExceptionType.badCertificate => 'FRED 서버($host) 인증서를 신뢰할 수 없습니다.',
    DioExceptionType.badResponse => 'FRED $id 응답 오류$status$detail',
    DioExceptionType.cancel => 'FRED $id 요청이 취소되었습니다.',
    DioExceptionType.connectionError =>
      'FRED 서버($host)에 연결할 수 없습니다. 인터넷 연결과 DNS 설정을 확인하세요.',
    DioExceptionType.unknown => 'FRED $id 네트워크 오류$detail',
  };
}

String _redactSecrets(String message, String apiKey) {
  var redacted = message;
  final normalizedKey = apiKey.trim();
  if (normalizedKey.isNotEmpty) {
    redacted = redacted.replaceAll(normalizedKey, '[redacted]');
  }
  redacted = redacted.replaceAll(
    RegExp(r'api_key\s*=\s*[^&\s]+', caseSensitive: false),
    'api_key=[redacted]',
  );
  redacted = redacted.replaceAll(
    RegExp(r'api_key\s*:\s*[^,\s]+', caseSensitive: false),
    'api_key: [redacted]',
  );
  return redacted;
}

String? _responseMessage(Object? data) {
  if (data is Map) {
    final errorMessage = data['error_message']?.toString().trim();
    if (errorMessage != null && errorMessage.isNotEmpty) return errorMessage;
    final message = data['message']?.toString().trim();
    if (message != null && message.isNotEmpty) return message;
    final error = data['error']?.toString().trim();
    if (error != null && error.isNotEmpty) return error;
  }
  if (data is String && data.trim().isNotEmpty) return data.trim();
  return null;
}
