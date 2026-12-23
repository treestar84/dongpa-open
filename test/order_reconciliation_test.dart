import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';

TrackedOrder _tracked({
  String id = 'ord-1',
  OrderPhase phase = OrderPhase.submitted,
  String? orderNo,
  String symbol = 'SOXL',
  List<PhaseTransition> history = const [],
}) => TrackedOrder(
  id: id,
  phase: phase,
  method: 'LOC',
  side: OrderSide.buy,
  qty: 1,
  price: 30,
  createdAt: DateTime(2026, 7, 24, 10),
  orderNo: orderNo,
  symbol: symbol,
  exchange: 'AMEX',
  history: history,
);

FilledOrder _fill({String orderNo = 'B001', String symbol = 'SOXL'}) =>
    FilledOrder(
      orderNo: orderNo,
      symbol: symbol,
      exchange: 'AMEX',
      side: 'buy',
      ordQty: '1',
      filledQty: '1',
      filledPrice: 30,
      orderTime: '100000',
      tradingDate: '20260724',
    );

PendingOrder _pending({String orderNo = 'P001', String symbol = 'SOXL'}) =>
    PendingOrder(
      orderNo: orderNo,
      symbol: symbol,
      exchange: 'AMEX',
      side: 'buy',
      qty: '1',
      remainingQty: '1',
      price: 30,
      orderTime: '100000',
      tradingDate: '20260724',
    );

void main() {
  final asOf = DateTime(2026, 7, 24, 12);

  ReconcileReport run({
    List<TrackedOrder> tracked = const [],
    List<FilledOrder> fills = const [],
    List<PendingOrder> pending = const [],
    Set<String> acked = const {},
  }) => reconcileOrders(
    tracked: tracked,
    fills: fills,
    pending: pending,
    asOf: asOf,
    ackedKeys: acked,
  );

  group('reconcileOrders', () {
    test('전송 직후 종료돼 결과불명 노트가 없어도 미확인 제출은 감지한다', () {
      final report = run(tracked: [_tracked()]);
      expect(report.byType(ReconcileDeltaType.midOrderAmbiguous), hasLength(1));
      expect(report.requiresHalt, isTrue);
    });
    test('orderNo가 일치하는 체결은 matched', () {
      final report = run(
        tracked: [_tracked(orderNo: 'B001')],
        fills: [_fill(orderNo: 'B001')],
      );
      expect(report.findings.single.type, ReconcileDeltaType.matched);
      expect(report.requiresHalt, isFalse);
    });

    test('기록에 없는 관리 심볼 체결은 unknownFill — HALT 요구', () {
      final report = run(
        tracked: [_tracked(orderNo: 'B001')],
        fills: [_fill(orderNo: 'B999')],
      );
      expect(report.findings.single.type, ReconcileDeltaType.unknownFill);
      expect(report.requiresHalt, isTrue);
      expect(
        report.findings.single.ackKey,
        reconcileKeyForFill(_fill(orderNo: 'B999')),
      );
    });

    test('다른 종목 외부 체결도 계좌 자산을 바꾸므로 보고한다', () {
      final report = run(
        tracked: [_tracked(orderNo: 'B001', symbol: 'SOXL')],
        fills: [_fill(orderNo: 'B999', symbol: 'AAPL')],
      );
      expect(report.findings.single.type, ReconcileDeltaType.unknownFill);
    });

    test('추적 기록이 비어 있어도 외부 체결과 미체결을 검사한다', () {
      final report = run(fills: [_fill()], pending: [_pending()]);
      expect(report.findings, hasLength(2));
    });

    test('이미 ack된 unknownFill은 재보고하지 않는다', () {
      final report = run(
        tracked: [_tracked(orderNo: 'B001')],
        fills: [_fill(orderNo: 'B999')],
        acked: {reconcileKeyForFill(_fill(orderNo: 'B999'))},
      );
      expect(report.findings, isEmpty);
      expect(report.requiresHalt, isFalse);
    });

    test('결과불명 마커가 있는 submitted 주문은 midOrderAmbiguous — HALT 요구', () {
      final order = _tracked(
        history: [
          PhaseTransition(
            from: OrderPhase.submitted,
            to: OrderPhase.submitted,
            at: DateTime(2026, 7, 24, 10),
            note: '$unknownResultMarker 전송 타임아웃',
          ),
        ],
      );
      final report = run(tracked: [order]);
      final finding = report.findings.single;
      expect(finding.type, ReconcileDeltaType.midOrderAmbiguous);
      expect(finding.trackedOrderId, 'ord-1');
      expect(report.requiresHalt, isTrue);
    });

    test('표시 마커만으로 미확인 제출을 해소하지 않는다', () {
      final order = _tracked(
        history: [
          PhaseTransition(
            from: OrderPhase.submitted,
            to: OrderPhase.submitted,
            at: DateTime(2026, 7, 24, 10),
            note: '$unknownResultMarker 전송 타임아웃',
          ),
          PhaseTransition(
            from: OrderPhase.submitted,
            to: OrderPhase.submitted,
            at: DateTime(2026, 7, 24, 11),
            note: '$reconcileVerdictMarker 표면화 완료',
          ),
        ],
      );
      expect(
        run(tracked: [order]).findings.single.type,
        ReconcileDeltaType.midOrderAmbiguous,
      );
    });

    test('orderNo가 붙은 정상 submitted 주문은 결과불명이 아니다', () {
      final report = run(tracked: [_tracked(orderNo: 'B001')]);
      expect(report.findings, isEmpty);
    });

    test('기록에 없는 미체결은 orphanOrder — 표면화만, HALT 없음', () {
      final report = run(
        tracked: [_tracked(orderNo: 'B001')],
        pending: [_pending(orderNo: 'P999')],
      );
      expect(report.findings.single.type, ReconcileDeltaType.orphanOrder);
      expect(report.requiresHalt, isFalse);
    });

    test('orderNo 없는 체결은 내용 기반 ackKey를 갖는다', () {
      final report = run(
        tracked: [_tracked(orderNo: 'B001')],
        fills: [_fill(orderNo: '')],
      );
      final finding = report.findings.single;
      expect(finding.type, ReconcileDeltaType.unknownFill);
      expect(finding.ackKey, reconcileKeyForFill(_fill(orderNo: '')));
    });

    test('summaryLine은 유형별 건수를 요약한다', () {
      final report = run(
        tracked: [_tracked(orderNo: 'B001')],
        fills: [_fill(orderNo: 'B999')],
        pending: [_pending(orderNo: 'P999')],
      );
      expect(report.summaryLine, contains('미기록 체결 1건'));
      expect(report.summaryLine, contains('미기록 미체결 1건'));
    });
  });

  test(
    'explicit allocation evidence is required for two strategies sharing an order number',
    () {
      final report = run(
        tracked: [
          _tracked(id: 'a', orderNo: 'B001'),
          _tracked(id: 'b', orderNo: 'B001'),
        ],
        fills: [_fill()],
      );
      expect(report.findings.single.type, ReconcileDeltaType.unknownFill);
    },
  );
  test('historical fill matches its own date, not the reconciliation day', () {
    final report = reconcileOrders(
      tracked: [_tracked(orderNo: 'B001')],
      fills: [_fill()],
      pending: [],
      asOf: DateTime(2026, 7, 27),
    );
    expect(report.findings.single.type, ReconcileDeltaType.matched);
  });
  test('same receipt on another day or exchange never matches', () {
    final other = FilledOrder(
      orderNo: 'B001',
      symbol: 'SOXL',
      exchange: 'AMEX',
      side: 'buy',
      ordQty: '1',
      filledQty: '1',
      filledPrice: 30,
      orderTime: '100000',
      tradingDate: '20260723',
    );
    expect(
      run(
        tracked: [_tracked(orderNo: 'B001')],
        fills: [other],
      ).findings.single.type,
      ReconcileDeltaType.unknownFill,
    );
    expect(reconcileKeyForFill(other), isNot(reconcileKeyForFill(_fill())));
  });
  test('acknowledged external partial fills retain their buy hold', () {
    const partial = FilledOrder(
      orderNo: 'B1',
      symbol: 'SOXL',
      exchange: 'AMEX',
      side: 'buy',
      ordQty: '10',
      filledQty: '6',
      filledPrice: 30,
      orderTime: '120000',
      tradingDate: '20260724',
    );
    final report = run(fills: [partial], acked: {reconcileKeyForFill(partial)});
    expect(report.findings.single.type, ReconcileDeltaType.partialFill);
    expect(report.findings.single.ackKey, isNull);
    expect(
      report.requiresHalt,
      false,
      reason: 'partial-fill buy hold does not itself prohibit liquidation',
    );
  });

  test('acknowledging an external pending order does not remove buy hold', () {
    final pending = _pending(orderNo: 'external');
    final report = run(
      pending: [pending],
      acked: {reconcileKeyForPending(pending)},
    );
    expect(report.findings.single.type, ReconcileDeltaType.orphanOrder);
    expect(report.findings.single.ackKey, isNull);
  });
}
