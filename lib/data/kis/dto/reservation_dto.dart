import '../../../core/error.dart';
import '../../../domain/orders/broker_reservation.dart';

class KisReservationDto {
  KisReservationDto._();
  static BrokerReservation fromJson(Map<String, dynamic> j) {
    try {
      String text(String key) {
        final v = j[key];
        if (v is! String) throw const FormatException('예약 응답 필드 누락');
        return v.trim();
      }

      String? optional(String key) {
        final v = text(key);
        return v.isEmpty || RegExp(r'^0+$').hasMatch(v) ? null : v;
      }

      int qty(String key) {
        final n = double.tryParse(text(key));
        if (n == null || !n.isFinite || n < 0 || n != n.roundToDouble()) {
          throw const FormatException('예약 수량 오류');
        }
        return n.toInt();
      }

      final side = switch (text('sll_buy_dvsn_cd')) {
        '01' => 'sell',
        '02' => 'buy',
        _ => throw const FormatException('예약 방향 오류'),
      };
      final cancelled = switch (text('cncl_yn')) {
        'Y' => true,
        'N' => false,
        _ => throw const FormatException('예약 취소 여부 오류'),
      };
      return BrokerReservation.fromJson({
        'receiptDate': text('rsvn_ord_rcit_dt'),
        'receiptNo': text('ovrs_rsvn_odno'),
        'actualOrderDate': optional('ord_dt'),
        'actualBranch': optional('ord_gno_brno'),
        'actualOrderNo': optional('odno'),
        'symbol': text('pdno'),
        'exchange': text('ovrs_excg_cd'),
        'side': side,
        'qty': qty('ft_ord_qty'),
        'price': double.tryParse(text('ft_ord_unpr3')),
        'filledQty': qty('ft_ccld_qty'),
        'cancelled': cancelled,
        'statusCode': text('ovrs_rsvn_ord_stat_cd'),
        'statusName': text('ovrs_rsvn_ord_stat_cd_name'),
        'forwardedTime': text('ord_fwdg_tmd'),
      });
    } catch (_) {
      throw const ParseError('KIS 예약 조회의 식별자·수량·금액·실제 주문 연결을 검증하지 못했습니다.');
    }
  }
}
