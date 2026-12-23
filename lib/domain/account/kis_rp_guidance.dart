import '../../core/error.dart';

const kisRpDirectRedemptionAvailability =
    'RP 직접 환매: 현재 동파 앱에서 실행할 수 없습니다. 공개 KIS OpenAPI에서 USD RP 환매의 호출 주소·거래 코드·응답 계약을 확인하지 못했습니다. '
    '잔액 조회나 원장에 RP 이동을 기록하는 기능은 실제 환매가 아닙니다. 한투 앱에서 직접 매도한 뒤 USD 주문 가능 금액을 재조회하세요.';

const kisRpRepurchaseGuidance =
    '자동RP 가입 계좌는 한국 영업일 16:00경 USD가 다시 RP로 매수될 수 있습니다. 오전에 RP를 매도하고 예수금을 조회해도 밤 주문 자금이 확보됐다는 뜻은 아닙니다. 예약 접수도 자금 확보를 보장하지 않습니다. 동파 주문 자금과 RP 운용 자금을 구분하고, 주문 직전 USD 주문 가능 금액을 다시 확인하세요. 이 앱은 RP 환매·서비스 해지를 실행하지 않습니다.';

/// 한국투자증권 외화RP 자동매매서비스 안내(2026-10-01 기준).
/// 한국 영업일 달력을 추정하거나 RP 매도/예수금 반영을 보증하지 않는다.
class KisRpServiceWindow {
  KisRpServiceWindow(DateTime instant)
    : koreaTime = instant.toUtc().add(const Duration(hours: 9));

  // UTC 객체의 필드를 한국 시각 표시에만 사용한다. 거래 시각으로 전달하지 않는다.
  final DateTime koreaTime;
  bool get directSaleMaintenance {
    final minutes = koreaTime.hour * 60 + koreaTime.minute;
    return minutes >= 23 * 60 + 30 || minutes < 10;
  }

  String get timeLabel =>
      '${koreaTime.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} KST';
  String get guidance => directSaleMaintenance
      ? '안내 기준 $timeLabel: RP 직접 매도 점검시간(23:30~00:10)입니다. 한국시간 00:10 이후 한투 앱에서 매도 가능 여부를 확인하세요. 이 앱의 조회 버튼은 RP를 매도하지 않습니다.'
      : '안내 기준 $timeLabel: 공시된 RP 직접 매도 점검시간 밖입니다. 주말·공휴일에도 직접 매도가 가능하지만, 보유 RP·계좌 상태와 실제 매도 결과는 한투 앱에서 확인해야 합니다.';
}

String kisFundingFailureGuidance(Object error) => switch (error) {
  KisAuthError() => '인증 실패 — KIS 연결·토큰을 확인한 뒤 다시 조회하세요.',
  NetworkError() => '통신 실패 — 네트워크 연결을 확인한 뒤 다시 조회하세요.',
  ParseError() =>
    '응답 확인 실패 — USD 금액·수량 또는 SOXL 가격을 검증하지 못했습니다. 한투 앱의 주문 가능 금액을 대조하세요.',
  KisApiError() =>
    '증권사 조회 거절 — 한투 앱에서 계좌·해외주식 거래 설정을 확인하세요. 이 오류만으로 RP 매도 시간 제한이라고 판단할 수 없습니다.',
  BusinessError() => 'KIS 계좌 연결을 먼저 확인하세요.',
  _ => '조회 실패 — 연결과 계좌 상태를 확인하고 다시 조회하세요.',
};

String kisFundingAmountGuidance(double amount, int qty) {
  if (amount == 0) {
    return 'USD 주문 가능 금액이 0입니다. RP 매도 미완료·반영 지연·예약 주문 등으로 사용할 현금이 없을 수 있습니다. 0이라는 값만으로 시간 제한이나 가입 요건 부족을 확정할 수 없습니다. 한투 앱에서 RP 잔고·매도 완료·USD 주문 가능 금액을 확인하세요.';
  }
  if (qty == 0) {
    return 'USD 주문 가능 금액은 있지만 현재 기준 가격에서 1주도 살 수 없습니다. 실제 주문 가격·비용·주문 예약을 확인하세요.';
  }
  return '이 가격 기준의 조회 결과이며 RP 전환 완료나 주문 승인이 아닙니다. 실제 매수 가격·비용으로 제출 직전 다시 확인합니다. 현금이 바뀌어 원장 확인이 필요하면 운용의 실제 회차·잔액 확인에서 재대조하세요.';
}
