import '../../../core/error.dart';
import '../../../domain/orders/reservation_submission.dart';

/// Candidate close-order codes are deliberately separate from verified API
/// capabilities. Constructing a request is not proof KIS accepts its order type.
Map<String, String> kisReservationRequestBody(
  ReservationOrderRequest request, {
  required String accountNo,
  required String accountProductCode,
}) => {
  'CANO': accountNo,
  'ACNT_PRDT_CD': accountProductCode,
  'PDNO': request.symbol,
  'OVRS_EXCG_CD': request.exchange,
  'FT_ORD_QTY': request.qty,
  'FT_ORD_UNPR3': request.price,
  'ORD_DVSN': switch (request.method) {
    'LIMIT' => '00',
    'LOC' => '34',
    'MOC' => '33',
    _ => throw const BusinessError('알 수 없는 예약 주문 유형입니다.'),
  },
  'ORD_SVR_DVSN_CD': '0',
};

ReservationReceipt kisReservationReceipt(
  Map<String, dynamic> body,
  String receiptDate,
) {
  final output = body['output'];
  if (body['rt_cd'] != '0' || output is! Map || output['ODNO'] is! String) {
    throw const ParseError('예약 접수 응답을 확인하지 못했습니다. 자동 재접수하지 않습니다.');
  }
  return ReservationReceipt(
    date: receiptDate,
    number: output['ODNO'] as String,
  );
}
