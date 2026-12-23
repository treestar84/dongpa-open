import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/orders/broker_reservation.dart';
import '../../domain/orders/order_lifecycle.dart';

/// Only a receipt saved after our approved POST establishes ownership. A
/// similar external reservation, or a timeout without a receipt, stays unknown.
List<TrackedOrder> resolveSubmittedReservations({
  required List<TrackedOrder> tracked,
  required List<BrokerReservation> reservations,
  required List<FilledOrder> fills,
  required List<PendingOrder> pending,
  required DateTime at,
}) {
  final updates = <TrackedOrder>[];
  final claimed = <String>{};
  final claimedActual = <String>{
    for (final o in tracked.where((o) => o.orderNo != null))
      '${o.tradingDate}:${o.exchange}:${o.symbol}:${o.orderNo}',
  };
  for (final order in tracked.where(
    (o) =>
        o.isReservation &&
        o.reservationReceiptNo != null &&
        const {
          OrderPhase.submitted,
          OrderPhase.partiallyFilled,
        }.contains(o.phase),
  )) {
    final key = '${order.reservationReceiptDate}:${order.reservationReceiptNo}';
    if (!claimed.add(key)) {
      throw const BusinessError('여러 주문이 같은 예약번호를 참조합니다. 수동 확인하세요.');
    }
    final matches = reservations.where((r) => r.key == key).toList();
    if (matches.isEmpty) continue; // Missing is not rejection/cancellation.
    if (matches.length != 1) throw const BusinessError('예약 접수 연결이 중복되었습니다.');
    final r = matches.single;
    if (r.symbol != order.symbol ||
        r.exchange != order.exchange ||
        r.side != order.side.name ||
        r.qty != order.qty ||
        r.price != order.price ||
        (r.actualOrderDate != null && r.actualOrderDate != order.tradingDate) ||
        (order.orderNo != null && r.actualOrderNo != order.orderNo)) {
      throw const BusinessError(
        '승인한 예약 조건과 실제 전달 내역이 다릅니다. 거래일 순연·정정 여부를 확인하세요.',
      );
    }
    if (order.orderNo != null ||
        r.actualOrderNo == null ||
        matchReservation(r, fills: fills, pending: pending).kind !=
            ReservationMatchKind.observed) {
      continue;
    }
    if (tracked.any(
      (other) =>
          other.id != order.id &&
          other.orderNo == r.actualOrderNo &&
          other.tradingDate == r.actualOrderDate &&
          other.symbol == r.symbol &&
          other.exchange == r.exchange,
    )) {
      throw const BusinessError('예약의 실제 주문이 다른 주문 기록에 이미 연결되었습니다.');
    }
    if (!claimedActual.add(
      '${r.actualOrderDate}:${r.exchange}:${r.symbol}:${r.actualOrderNo}',
    )) {
      throw const BusinessError('여러 예약이 같은 실제 주문을 참조합니다. 자동 배정하지 않습니다.');
    }
    updates.add(
      order
          .attachOrderNo(r.actualOrderNo!)
          .annotate(
            '[예약 연결] $key → ${r.actualOrderDate}/${r.actualBranch}/${r.actualOrderNo}',
            at,
          ),
    );
  }
  return updates;
}
