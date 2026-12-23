import 'package:dio/dio.dart';

import '../../core/error.dart';
import '../broker/broker_http_error.dart';

/// Transport/auth failures are distinct from business response failures.
AppError mapKiwoomDioError(DioException e, {void Function()? onUnauthorized}) {
  final nested = e.error;
  if (nested is AppError) return nested;
  if (nested is DioException) {
    return mapKiwoomDioError(nested, onUnauthorized: onUnauthorized);
  }

  final statusCode = e.response?.statusCode;
  if (statusCode == 401) {
    onUnauthorized?.call();
    return KiwoomAuthError('인증 만료: ${_rawMessage(e)}');
  }
  if (isBrokerRequestRejection(statusCode) && e.response?.data is Map) {
    final body = Map<String, dynamic>.from(e.response!.data as Map);
    final code = body['return_code'];
    if (code != null && code != 0 && code != '0') {
      return KiwoomApiError(
        _stringField(body, ['return_msg']) ?? _rawMessage(e),
        returnCode: code.toString(),
      );
    }
  }

  if (isBrokerRequestRejection(statusCode)) {
    return KiwoomApiError(brokerRejectionMessage('키움', statusCode!));
  }
  return NetworkError(_networkMessage(e), statusCode: statusCode);
}

/// Official runtime uses return_code (numeric/string 0) and return_msg.
/// Some query/auth responses omit the code; required response fields are still
/// checked by the endpoint parser. Do not accept unrelated brokers' aliases.
Map<String, dynamic> unwrapKiwoomBody(Map<String, dynamic> body) {
  final code = body['return_code'];
  if (code == null) return body;
  if (code == 0 || code == '0') return body;
  throw KiwoomApiError(
    _stringField(body, ['return_msg']) ?? '키움 API 오류',
    returnCode: code.toString(),
  );
}

String? _stringField(Map<String, dynamic> body, List<String> keys) {
  for (final key in keys) {
    final value = body[key];
    if (value == null) continue;
    final str = value.toString().trim();
    if (str.isNotEmpty) return str;
  }
  return null;
}

String _networkMessage(DioException e) {
  final raw = _rawMessage(e);
  final host = _host(e);

  if (isKiwoomFailedHostLookupMessage(raw)) {
    return '키움 서버 주소($host)를 찾지 못했습니다. '
        '인터넷 연결, Android INTERNET 권한, DNS/Private DNS 설정을 확인하세요.';
  }

  return switch (e.type) {
    DioExceptionType.connectionTimeout =>
      '키움 서버($host) 연결 시간이 초과되었습니다. 네트워크 상태를 확인한 뒤 다시 시도하세요.',
    DioExceptionType.sendTimeout =>
      '키움 서버($host)로 요청을 보내는 시간이 초과되었습니다. 네트워크 상태를 확인한 뒤 다시 시도하세요.',
    DioExceptionType.receiveTimeout =>
      '키움 서버($host) 응답 시간이 초과되었습니다. 잠시 후 다시 시도하세요.',
    DioExceptionType.badCertificate =>
      '키움 서버($host) 인증서를 신뢰할 수 없습니다. 기기 날짜/시간과 네트워크 보안 설정을 확인하세요.',
    DioExceptionType.badResponse =>
      '키움 서버 응답 오류${e.response?.statusCode == null ? '' : ' (${e.response!.statusCode})'}: $raw',
    DioExceptionType.cancel => '키움 요청이 취소되었습니다.',
    DioExceptionType.connectionError =>
      '키움 서버($host)에 연결할 수 없습니다. 인터넷 연결과 DNS 설정을 확인하세요. ($raw)',
    DioExceptionType.unknown => raw.isEmpty ? '네트워크 오류' : raw,
  };
}

String _rawMessage(DioException e) {
  final responseMessage = _responseMessage(e.response?.data);
  if (responseMessage != null) return responseMessage;
  final message = e.message;
  if (message != null && message.trim().isNotEmpty) return message;
  final error = e.error?.toString();
  if (error != null && error.trim().isNotEmpty) return error;
  return '네트워크 오류';
}

String? _responseMessage(Object? data) {
  if (data is Map) {
    final msg = _stringField(Map<String, dynamic>.from(data), [
      'return_msg',
      'msg1',
      'rslt_msg',
      'message',
      'error_description',
      'error',
    ]);
    if (msg != null) return msg;
  }
  if (data is String && data.trim().isNotEmpty) return data.trim();
  return null;
}

String _host(DioException e) {
  final host = e.requestOptions.uri.host;
  return host.isEmpty ? 'api.kiwoom.com' : host;
}

bool isKiwoomFailedHostLookupError(DioException e) {
  final nested = e.error;
  if (nested is DioException) return isKiwoomFailedHostLookupError(nested);
  return isKiwoomFailedHostLookupMessage(_rawMessage(e));
}

bool isKiwoomFailedHostLookupMessage(String raw) {
  return raw.contains('Failed host lookup') ||
      raw.contains('No address associated') ||
      raw.contains('nodename nor servname') ||
      raw.contains('Name or service not known');
}
