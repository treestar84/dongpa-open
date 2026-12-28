import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/orders/order_audit_query.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

TrackedOrder _order({
  OrderPhase phase = OrderPhase.submitted,
  String? number = 'R-42',
  bool reservation = false,
  String? receipt,
  String? receiptDay,
  String? day = '20261014',
}) => TrackedOrder(
  id: 'case#017',
  method: 'LOC',
  side: OrderSide.buy,
  phase: phase,
  symbol: 'SOXL',
  exchange: 'AMEX',
  strategyId: 'dongpa_soxl',
  qty: 4,
  price: 45,
  createdAt: DateTime(2026, 10, 14),
  tradingDate: day,
  orderNo: number,
  isReservation: reservation,
  reservationReceiptNo: receipt,
  reservationReceiptDate: receiptDay,
);

void main() {
  for (final (phrase, expected) in [
    ('  SOXL   lOc\nR-42 동파법 매수   ', true),
    ('  미국 R-42', false),
    ('동파 SOXL 20261014 case#017', true),
    ('2026-10-14 amex 일반 dongpa_soxl', true),
    ('SOXL LOC 매도', false),
    ('SOXL 예약', false),
    (' ', true),
  ]) {
    test('all terms across allowed fields · $phrase', () {
      expect(OrderAuditQuery(text: phrase).matches(_order()), expected);
    });
  }
  test('legacy creation day does not count as a reported trading day', () {
    for (final day in [null, '20261314', '20260229', '']) {
      expect(OrderAuditQuery(text: '2026').matches(_order(day: day)), isFalse);
      expect(recordedAuditDay(_order(day: day)), isNull);
    }
  });

  test(
    'receipt status distinguishes confirmed reservations from missing confirmation',
    () {
      final missing = OrderAuditQuery(status: AuditStatus.unconfirmed);
      final trackedReservation = _order(
        number: null,
        reservation: true,
        receipt: '12345',
        receiptDay: '20261013',
      );
      expect(missing.matches(trackedReservation), isFalse);
      expect(
        OrderAuditQuery(text: '예약 12345').matches(trackedReservation),
        isTrue,
      );
      for (final number in [null, '', '   ', '00000', 'A\u200b2']) {
        expect(missing.matches(_order(number: number)), isTrue);
        expect(
          missing.matches(
            _order(
              number: null,
              reservation: true,
              receipt: number,
              receiptDay: '20261013',
            ),
          ),
          isTrue,
        );
      }
      expect(
        missing.matches(
          _order(
            number: null,
            reservation: true,
            receipt: '12345',
            receiptDay: '20260230',
          ),
        ),
        isTrue,
      );
      expect(
        missing.matches(_order(number: null, phase: OrderPhase.filled)),
        isFalse,
      );
    },
  );
  for (final (filter, phases) in [
    (AuditStatus.all, OrderPhase.values),
    (
      AuditStatus.attention,
      [OrderPhase.partiallyFilled, OrderPhase.rejected, OrderPhase.expired],
    ),
    (AuditStatus.unsuccessful, [OrderPhase.rejected, OrderPhase.expired]),
    (AuditStatus.partial, [OrderPhase.partiallyFilled]),
    (
      AuditStatus.terminal,
      [
        OrderPhase.filled,
        OrderPhase.cancelled,
        OrderPhase.rejected,
        OrderPhase.expired,
      ],
    ),
    (AuditStatus.active, [OrderPhase.submitted, OrderPhase.partiallyFilled]),
    (AuditStatus.unconfirmed, <OrderPhase>[]),
  ]) {
    test('status matrix $filter', () {
      final q = OrderAuditQuery(status: filter);
      for (final phase in OrderPhase.values) {
        expect(q.matches(_order(phase: phase)), phases.contains(phase));
        expect(q.filtered, filter != AuditStatus.all);
      }
    });
  }

  test('combine filters and search for a long ledger without modifying it', () {
    final entries = List.generate(
      1800,
      (i) => _order(
        phase: OrderPhase.values[i % OrderPhase.values.length],
        reservation: i % 3 == 0,
      ),
    );
    final query = OrderAuditQuery(
      text: '  동파   loc 20261014',
      status: AuditStatus.partial,
      side: OrderSide.buy,
      reservation: true,
    );
    expect(query.filtered, isTrue);
    expect(entries.where(query.matches), hasLength(75));
    expect(
      entries.where(OrderAuditQuery(side: OrderSide.sell).matches),
      isEmpty,
    );
    expect(entries, hasLength(1800));
    expect(OrderAuditQuery(text: '  ').filtered, isFalse);
  });
}
