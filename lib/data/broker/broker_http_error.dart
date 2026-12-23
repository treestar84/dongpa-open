import 'package:dio/dio.dart';

import '../../core/error.dart';

/// A timeout or a closed connection at a proxy does not establish rejection.
bool isBrokerRequestRejection(int? status) =>
    status != null &&
    status >= 400 &&
    status < 500 &&
    status != 408 &&
    status != 499;

/// Shared by order creation, correction and cancellation. A contradictory
/// successful payload inside a 4xx response must be reconciled, as must a
/// bare conflict that could refer to an order already recorded by the broker.
bool isBrokerMutationUncertain(
  DioException error, {
  required String codeField,
}) {
  final cause = error.error;
  if (cause is AppError) return isOrderResultUnknown(cause);
  if (cause is DioException) {
    return isBrokerMutationUncertain(cause, codeField: codeField);
  }
  final status = error.response?.statusCode;
  if (error.type == DioExceptionType.badResponse) {
    if (!isBrokerRequestRejection(status)) return true;
    final data = error.response?.data;
    final code = data is Map ? data[codeField]?.toString().trim() : null;
    if (status == 409 && int.tryParse(code ?? '') == null) return true;
    return int.tryParse(code ?? '') == 0;
  }
  return switch (error.type) {
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.connectionError ||
    DioExceptionType.cancel ||
    DioExceptionType.unknown => true,
    _ => false,
  };
}

/// Use a local explanation when the endpoint returns no broker error object.
/// In particular, do not echo a proxy HTML document or a raw request URL.
String brokerRejectionMessage(String broker, int status) {
  final advice = switch (status) {
    400 || 422 => '요청 항목과 입력값을 확인하세요.',
    403 => '계좌의 API 이용 권한과 모의·실전 설정을 확인하세요.',
    404 || 405 => '지원하는 API와 모의·실전 환경을 확인하세요.',
    409 => '증권사의 미체결·체결 내역과 현재 상태를 대조하세요.',
    429 => '호출 한도에 도달했습니다. 잠시 기다린 뒤 조회하세요.',
    _ => '증권사 앱에서 계좌 상태와 요청 조건을 확인하세요.',
  };
  return '$broker 요청 거절 (HTTP $status) · $advice';
}
