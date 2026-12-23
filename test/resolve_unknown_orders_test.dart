import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/account/resolve_unknown_orders.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

const _balance = AccountBalance(
  cashUsd: 9000,
  totalEvalUsd: 1000,
  unrealizedPnlUsd: 0,
  positions: [],
);

AccountSnapshot _snapshot({
  List<FilledOrder> filled = const [],
  List<PendingOrder> pending = const [],
}) => AccountSnapshot(
  environment: 'real',
  fetchedAt: DateTime(2026, 7, 15, 10),
  balance: _balance,
  pendingOrders: pending,
  filledOrders: filled,
);

TrackedOrder _unknownMarkedOrder({String? orderNo}) {
  final createdAt = DateTime(2026, 7, 15, 9);
  var order = TrackedOrder(
    id: 'ord-1',
    phase: OrderPhase.draft,
    method: 'MOC',
    side: OrderSide.buy,
    qty: 5,
    price: 44.0,
    createdAt: createdAt,
  ).transition(OrderPhase.validated, createdAt);
  order = order.transition(OrderPhase.submitted, createdAt);
  if (orderNo != null) order = order.attachOrderNo(orderNo);
  order = order.annotate('[결과불명] 전송 타임아웃', createdAt);
  return order;
}

void main() {
  test('주문번호가 정확히 일치하는 체결 내역 발견 시 filled로 전이하고 노트를 남긴다', () {
    final order = _unknownMarkedOrder(orderNo: 'REAL123');
    final snapshot = _snapshot(
      filled: const [
        FilledOrder(
          orderNo: 'REAL123',
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          ordQty: '5',
          filledQty: '5',
          filledPrice: 44.0,
          orderTime: '093000',
          tradingDate: '20260715',
        ),
      ],
    );

    final resolved = resolveUnknownOrders(
      trackedOrders: [order],
      snapshot: snapshot,
      clock: () => DateTime(2026, 7, 15, 11),
    );

    expect(resolved, hasLength(1));
    final updated = resolved.single;
    expect(updated.phase, OrderPhase.filled);
    expect(updated.history.last.note, contains('체결 확인'));
    expect(updated.history.last.note, contains('REAL123'));
  });

  test('미체결 목록에서 발견 시 phase는 유지하고 미체결 확인 노트만 남긴다', () {
    final order = _unknownMarkedOrder(orderNo: 'REAL123');
    final snapshot = _snapshot(
      pending: const [
        PendingOrder(
          orderNo: 'REAL123',
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          qty: '5',
          remainingQty: '5',
          price: 44.0,
          orderTime: '093000',
          tradingDate: '20260715',
        ),
      ],
    );

    final resolved = resolveUnknownOrders(
      trackedOrders: [order],
      snapshot: snapshot,
      clock: () => DateTime(2026, 7, 15, 11),
    );

    expect(resolved, hasLength(1));
    final updated = resolved.single;
    expect(updated.phase, OrderPhase.submitted);
    expect(updated.history.last.note, contains('미체결 확인'));
    expect(updated.history.last.note, contains('REAL123'));
  });

  test('체결·미체결 어디에도 없으면 수동 확인 필요 노트를 남긴다', () {
    final order = _unknownMarkedOrder(orderNo: 'REAL123');
    final snapshot = _snapshot();

    final resolved = resolveUnknownOrders(
      trackedOrders: [order],
      snapshot: snapshot,
      clock: () => DateTime(2026, 7, 15, 11),
    );

    expect(resolved, hasLength(1));
    final updated = resolved.single;
    expect(updated.phase, OrderPhase.submitted);
    expect(updated.history.last.note, contains('내역 미발견'));
    expect(updated.history.last.note, contains('수동 확인 필요'));
  });

  test('내역 미발견 노트가 있어도 후속 체결을 다시 확인한다', () {
    final order = _unknownMarkedOrder(orderNo: 'REAL123');
    final snapshot = _snapshot();

    final firstRun = resolveUnknownOrders(
      trackedOrders: [order],
      snapshot: snapshot,
      clock: () => DateTime(2026, 7, 15, 11),
    );
    expect(firstRun, hasLength(1));
    final alreadyResolved = firstRun.single;

    // 새 체결 내역이 나타나도 이미 노트가 붙은 항목은 다시 건드리지 않는다.
    final secondSnapshot = _snapshot(
      filled: const [
        FilledOrder(
          orderNo: 'REAL123',
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          ordQty: '5',
          filledQty: '5',
          filledPrice: 44.0,
          orderTime: '093000',
          tradingDate: '20260715',
        ),
      ],
    );
    final secondRun = resolveUnknownOrders(
      trackedOrders: [alreadyResolved],
      snapshot: secondSnapshot,
      clock: () => DateTime(2026, 7, 15, 12),
    );

    expect(secondRun.single.phase, OrderPhase.filled);
    expect(
      alreadyResolved.history.where((t) => t.note?.startsWith('[대사]') ?? false),
      hasLength(1),
    );
  });

  test('번호 없는 주문을 비슷한 수량/가격의 다른 체결로 확정하지 않는다', () {
    final unknown = _unknownMarkedOrder();
    final snapshot = _snapshot(
      filled: const [
        FilledOrder(
          orderNo: 'OTHER',
          symbol: 'TQQQ',
          exchange: 'NASD',
          side: 'buy',
          ordQty: '5',
          filledQty: '5',
          filledPrice: 44,
          orderTime: '093000',
          tradingDate: '20260715',
        ),
      ],
    );
    final resolved = resolveUnknownOrders(
      trackedOrders: [unknown],
      snapshot: snapshot,
      clock: () => DateTime(2026, 7, 15, 11),
    );
    expect(resolved.single.phase, OrderPhase.submitted);
    expect(resolved.single.orderNo, isNull);
  });

  test('부분체결 3/5를 완전체결로 기록하지 않고 다음 체결을 이어 확인한다', () {
    final original = _unknownMarkedOrder(orderNo: 'REAL123');
    FilledOrder fill(String quantity) => FilledOrder(
      orderNo: 'REAL123',
      symbol: 'SOXL',
      exchange: 'AMEX',
      side: 'buy',
      ordQty: '5',
      filledQty: quantity,
      filledPrice: 44,
      orderTime: '093000',
      tradingDate: '20260715',
    );
    final partial = resolveUnknownOrders(
      trackedOrders: [original],
      snapshot: _snapshot(filled: [fill('3')]),
      clock: () => DateTime(2026, 7, 15, 11),
    ).single;
    expect(partial.phase, OrderPhase.partiallyFilled);
    final full = resolveUnknownOrders(
      trackedOrders: [partial],
      snapshot: _snapshot(filled: [fill('5')]),
      clock: () => DateTime(2026, 7, 15, 12),
    ).single;
    expect(full.phase, OrderPhase.filled);
  });

  test('다른 거래일에서 재사용된 주문번호로 과거 주문을 체결 확정하지 않는다', () {
    final original = _unknownMarkedOrder(orderNo: 'REAL123');
    final snapshot = _snapshot(
      filled: const [
        FilledOrder(
          orderNo: 'REAL123',
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          ordQty: '5',
          filledQty: '5',
          filledPrice: 44,
          orderTime: '093000',
          tradingDate: '20260716',
        ),
      ],
    );
    expect(
      resolveUnknownOrders(
        trackedOrders: [original],
        snapshot: snapshot,
        clock: () => DateTime(2026, 7, 16, 11),
      ),
      predicate<List<TrackedOrder>>(
        (orders) => orders.every((o) => o.phase == OrderPhase.submitted),
      ),
    );
  });

  test('결과불명 마커 없이 오래 submitted에 머문 주문도 stale로 판정 대상이 된다', () {
    final createdAt = DateTime(2026, 7, 15, 9);
    var order = TrackedOrder(
      id: 'ord-2',
      phase: OrderPhase.draft,
      method: 'LOC',
      side: OrderSide.sell,
      qty: 2,
      price: 48.0,
      createdAt: createdAt,
    ).transition(OrderPhase.validated, createdAt);
    order = order.transition(OrderPhase.submitted, createdAt);
    order = order.attachOrderNo('REAL999');

    final snapshot = _snapshot();
    final resolved = resolveUnknownOrders(
      trackedOrders: [order],
      snapshot: snapshot,
      clock: () => createdAt.add(const Duration(hours: 5)),
      staleAfter: const Duration(hours: 2),
    );

    expect(resolved, hasLength(1));
    expect(resolved.single.history.last.note, contains('내역 미발견'));
  });

  test('summarizeUnknownOrders는 후보/해소 건수를 노트에서 집계한다', () {
    final filledConfirmed = _unknownMarkedOrder(
      orderNo: 'A',
    ).annotate('[대사] 체결 확인 (주문번호 A)', DateTime(2026, 7, 15, 11));
    final notFound = _unknownMarkedOrder(
      orderNo: 'B',
    ).annotate('[대사] 내역 미발견(수동 확인 필요)', DateTime(2026, 7, 15, 11));

    final summary = summarizeUnknownOrders([filledConfirmed, notFound]);
    expect(summary.candidateCount, 2);
    expect(summary.resolvedCount, 1);
  });
}
