import '../../core/broker_fields.dart';
import '../../core/date_format.dart';
import '../../core/record_search.dart';
import '../strategy/strategy_allocation.dart';
import 'order_lifecycle.dart';

enum AuditStatus {
  all('전체'),
  active('진행 중'),
  attention('확인 필요'),
  unconfirmed('접수 미확인'),
  partial('부분체결만'),
  unsuccessful('거절·만료'),
  terminal('종결');

  const AuditStatus(this.label);
  final String label;
}

String? auditReason(TrackedOrder order) {
  if (order.awaitingReceipt) {
    return order.isReservation
        ? '예약 접수일과 번호를 증권사 내역에서 확인하세요.'
        : '주문번호가 확인되지 않았습니다. 증권사 접수 내역을 확인하세요.';
  }
  return switch (order.phase) {
    OrderPhase.partiallyFilled => '부분체결 · 남은 수량과 추가 체결을 확인하세요.',
    OrderPhase.rejected => '거절 · 주문 이력에서 사유를 확인하세요.',
    OrderPhase.expired => '만료 · 최종 체결 여부를 확인하세요.',
    _ => null,
  };
}

/// Date searches must never mistake a legacy creation timestamp for a
/// confirmed exchange date.
String? recordedAuditDay(TrackedOrder order) =>
    brokerDate(order.recordedTradingDate) == null
    ? null
    : order.recordedTradingDate;

class OrderAuditQuery {
  OrderAuditQuery({
    String text = '',
    this.status = AuditStatus.all,
    this.side,
    this.reservation,
  }) : terms = RecordSearch(text);

  final RecordSearch terms;
  final AuditStatus status;
  final OrderSide? side;
  final bool? reservation;
  bool get filtered =>
      !terms.isEmpty ||
      status != AuditStatus.all ||
      side != null ||
      reservation != null;

  bool matches(TrackedOrder order) {
    if (side != null && side != order.side ||
        reservation != null && reservation != order.isReservation) {
      return false;
    }
    final phase = order.phase;
    final included = switch (status) {
      AuditStatus.all => true,
      AuditStatus.active =>
        phase == OrderPhase.submitted || phase == OrderPhase.partiallyFilled,
      AuditStatus.attention => auditReason(order) != null,
      AuditStatus.unconfirmed => order.awaitingReceipt,
      AuditStatus.partial => phase == OrderPhase.partiallyFilled,
      AuditStatus.unsuccessful =>
        phase == OrderPhase.rejected || phase == OrderPhase.expired,
      AuditStatus.terminal =>
        phase == OrderPhase.filled ||
            phase == OrderPhase.cancelled ||
            phase == OrderPhase.expired ||
            phase == OrderPhase.rejected,
    };
    if (!included || terms.isEmpty) return included;
    final day = recordedAuditDay(order);
    return terms.matches([
      order.id,
      if (hasBrokerIdentifier(order.orderNo)) order.orderNo,
      if (order.isReservation &&
          hasBrokerIdentifier(order.reservationReceiptNo))
        order.reservationReceiptNo,
      order.symbol,
      order.exchange,
      order.strategyId,
      if (order.strategyId != null) strategyLabel(order.strategyId!),
      order.method,
      order.side == OrderSide.buy ? '매수' : '매도',
      order.isReservation ? '예약' : '일반',
      if (day != null) ...[day, displayTradingDate(day)],
    ]);
  }
}
