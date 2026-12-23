sealed class AppError {
  const AppError(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

final class NetworkError extends AppError {
  const NetworkError(super.message, {this.statusCode});
  final int? statusCode;
}

final class KisApiError extends AppError {
  const KisApiError(super.message, {this.code, this.rtCd});
  final String? code;
  final String? rtCd;
}

final class KisAuthError extends AppError {
  const KisAuthError(super.message);
}

final class KiwoomApiError extends AppError {
  const KiwoomApiError(super.message, {this.code, this.returnCode});
  final String? code;
  final String? returnCode;
}

final class KiwoomAuthError extends AppError {
  const KiwoomAuthError(super.message);
}

/// POST 요청이 send/receive 타임아웃으로 실패해 서버 처리 여부를 알 수 없는 경우.
final class KisOrderResultUnknownError extends AppError {
  const KisOrderResultUnknownError([
    super.message = '주문 결과 확인 중입니다. 추가 전송을 멈추고 증권사 미체결·체결 기록을 확인하세요.',
  ]);
}

/// 브로커 중립 버전의 "주문 전송 결과 불명" 에러. POST(주문 제출/취소 등
/// 변이 요청)가 send/receive 타임아웃으로 실패해 서버 처리 여부를 알 수
/// 없는 경우 각 브로커 클라이언트가 이 sealed 클래스의 구체 서브클래스를
/// 던진다. 기존 KisOrderResultUnknownError는 KIS 전용으로 남겨두고 건드리지
/// 않는다 — 신규 브로커는 이 클래스를 확장한다.
sealed class OrderResultUnknownError extends AppError {
  const OrderResultUnknownError(super.message);
}

bool isOrderResultUnknown(Object error) =>
    error is KisOrderResultUnknownError || error is OrderResultUnknownError;

final class UnconfirmedOrderError extends OrderResultUnknownError {
  const UnconfirmedOrderError()
    : super('접수 여부를 확인할 수 없습니다. 증권사 주문·체결 기록과 대조하세요.');
}

final class KiwoomOrderResultUnknownError extends OrderResultUnknownError {
  const KiwoomOrderResultUnknownError([
    super.message = '주문 결과 확인 중입니다. 추가 전송을 멈추고 증권사 미체결·체결 기록을 확인하세요.',
  ]);
}

final class ParseError extends AppError {
  const ParseError(super.message);
}

final class StorageError extends AppError {
  const StorageError(super.message);
}

final class SecuritySettingsRecoveryError extends AppError {
  const SecuritySettingsRecoveryError()
    : super('보안 설정을 확인할 수 없습니다. 기기 인증 후 보호 설정을 복구하세요.');
}

final class BusinessError extends AppError {
  const BusinessError(super.message);
}

final class LiveGateError extends AppError {
  const LiveGateError(super.message);
}
