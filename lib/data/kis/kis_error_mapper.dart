import 'package:dio/dio.dart';

import '../../core/error.dart';
import '../broker/broker_http_error.dart';

AppError mapKisDioError(DioException e, {void Function()? onUnauthorized}) {
  final nested = e.error;
  if (nested is AppError) return nested;
  if (nested is DioException) {
    return mapKisDioError(nested, onUnauthorized: onUnauthorized);
  }

  final statusCode = e.response?.statusCode;
  if (statusCode == 401) {
    onUnauthorized?.call();
    return KisAuthError('인증 만료: ${_rawMessage(e)}');
  }
  if (isBrokerRequestRejection(statusCode) && e.response?.data is Map) {
    final body = e.response!.data as Map;
    final rtCd = body['rt_cd']?.toString().trim();
    if (rtCd != null && rtCd.isNotEmpty && rtCd != '0') {
      final msg1 = body['msg1']?.toString().trim();
      final msgCd = body['msg_cd']?.toString().trim();
      return KisApiError(
        (msg1 != null && msg1.isNotEmpty) ? msg1 : _rawMessage(e),
        code: (msgCd != null && msgCd.isNotEmpty) ? msgCd : null,
        rtCd: rtCd,
      );
    }
  }

  if (isBrokerRequestRejection(statusCode)) {
    return KisApiError(brokerRejectionMessage('KIS', statusCode!));
  }
  return NetworkError(_networkMessage(e), statusCode: statusCode);
}

String describeKisDioError(DioException e) => _rawMessage(e);

bool isKisProductUnavailableError(Object error) {
  final message = switch (error) {
    AppError(:final message) => message,
    _ => error.toString(),
  };
  return message.contains('상품이 없습니다');
}

String formatKisConnectionError(Object error) {
  if (isKisProductUnavailableError(error)) {
    return 'KIS 계좌 상품 정보를 찾지 못했습니다. '
        '모의/실전 환경, 계좌번호 앞 8자리, 상품코드 뒤 2자리가 실제 KIS 계좌와 맞는지 확인하세요. '
        '원문: 상품이 없습니다.';
  }

  if (error case AppError(:final message)) {
    return message;
  }
  return error.toString();
}

/// This text can appear in the order history or in a shared screenshot.
/// Keep actionable local checks, never echo a broker body, URL or exception.
String formatOrderSubmitFailure(Object error) {
  if (isOrderResultUnknown(error)) {
    return '접수 미확인 · 다시 보내지 말고 증권사 주문·체결 기록과 대조하세요.';
  }
  return switch (error) {
    BusinessError(:final message) || LiveGateError(:final message) => message,
    KisAuthError() || KiwoomAuthError() => '증권사 인증 상태와 선택한 실전·모의 계좌를 확인하세요.',
    KisApiError(:final message) => _orderSubmitGuidance('KIS', message),
    KiwoomApiError(:final message) => _orderSubmitGuidance('키움', message),
    NetworkError() => '연결을 확인하고 추가 전송 전에 증권사 주문·체결 기록과 대조하세요.',
    StorageError() => '기기 저장 상태와 주문 기록을 확인하세요. 접수 여부를 확인하기 전에는 다시 보내지 마세요.',
    ParseError() => '증권사 응답을 읽지 못했습니다. 추가 전송 전에 주문·체결 기록과 대조하세요.',
    SecuritySettingsRecoveryError(:final message) => message,
    _ => '주문 처리 상태를 확인하세요. 추가 전송 전에 증권사 주문·체결 기록과 대조하세요.',
  };
}

String _orderSubmitGuidance(String broker, String raw) {
  final match = RegExp(r'요청 거절 \(HTTP (4\d{2})\)').firstMatch(raw);
  if (match != null) {
    return brokerRejectionMessage(broker, int.parse(match[1]!));
  }
  bool has(List<String> keywords) => keywords.any(raw.contains);
  if (has(const ['예수금', '주문가능금액', '증거금', '자금이 부족', '금액이 부족', '잔고가 부족'])) {
    return 'USD 예수금이나 주문가능금액이 부족할 수 있습니다. 증권사에서 주문 가능 수량, 미체결 주문과 환전 내역을 확인하세요.';
  }
  if (has(const ['자전', '동일종목', '동일 종목'])) {
    return '동일종목의 반대 주문이 있는지 계좌 탭에서 미체결 주문을 확인하세요.';
  }
  if (has(const ['주문시간', '장운영', '접수시간', '주문 가능 시간'])) {
    return '증권사의 해당 주문 유형 접수 시간과 미국 거래일을 확인하세요.';
  }
  return '$broker에서 요청을 거절했습니다. 증권사 앱에서 계좌 상태와 주문 조건을 확인하세요.';
}

String _networkMessage(DioException e) {
  final raw = _rawMessage(e);
  final host = _host(e);

  if (isKisFailedHostLookupMessage(raw)) {
    return 'KIS 서버 주소($host)를 찾지 못했습니다. '
        '인터넷 연결, Android INTERNET 권한, DNS/Private DNS 설정을 확인하세요.';
  }

  return switch (e.type) {
    DioExceptionType.connectionTimeout =>
      'KIS 서버($host) 연결 시간이 초과되었습니다. 네트워크 상태를 확인한 뒤 다시 시도하세요.',
    DioExceptionType.sendTimeout =>
      'KIS 서버($host)로 요청을 보내는 시간이 초과되었습니다. 네트워크 상태를 확인한 뒤 다시 시도하세요.',
    DioExceptionType.receiveTimeout =>
      'KIS 서버($host) 응답 시간이 초과되었습니다. 잠시 후 다시 시도하세요.',
    DioExceptionType.badCertificate =>
      'KIS 서버($host) 인증서를 신뢰할 수 없습니다. 기기 날짜/시간과 네트워크 보안 설정을 확인하세요.',
    DioExceptionType.badResponse =>
      'KIS 서버 응답 오류${e.response?.statusCode == null ? '' : ' (${e.response!.statusCode})'}: $raw',
    DioExceptionType.cancel => 'KIS 요청이 취소되었습니다.',
    DioExceptionType.connectionError =>
      'KIS 서버($host)에 연결할 수 없습니다. 인터넷 연결과 DNS 설정을 확인하세요. ($raw)',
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
    final msg1 = data['msg1']?.toString().trim();
    final msgCd = data['msg_cd']?.toString().trim();
    final rtCd = data['rt_cd']?.toString().trim();
    if (msg1 != null && msg1.isNotEmpty) {
      final parts = [
        msg1,
        if (msgCd != null && msgCd.isNotEmpty) 'msg_cd=$msgCd',
        if (rtCd != null && rtCd.isNotEmpty) 'rt_cd=$rtCd',
      ];
      return parts.join(' ');
    }
    final message = data['message']?.toString().trim();
    if (message != null && message.isNotEmpty) return message;
    final errorDescription = data['error_description']?.toString().trim();
    if (errorDescription != null && errorDescription.isNotEmpty) {
      return errorDescription;
    }
    final error = data['error']?.toString().trim();
    if (error != null && error.isNotEmpty) return error;
  }
  if (data is String && data.trim().isNotEmpty) return data.trim();
  return null;
}

String _host(DioException e) {
  final host = e.requestOptions.uri.host;
  return host.isEmpty ? 'openapi.koreainvestment.com' : host;
}

bool isKisFailedHostLookupError(DioException e) {
  final nested = e.error;
  if (nested is DioException) return isKisFailedHostLookupError(nested);
  return isKisFailedHostLookupMessage(_rawMessage(e));
}

bool isKisFailedHostLookupMessage(String raw) {
  return raw.contains('Failed host lookup') ||
      raw.contains('No address associated') ||
      raw.contains('nodename nor servname') ||
      raw.contains('Name or service not known');
}
