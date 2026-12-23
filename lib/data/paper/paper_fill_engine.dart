import 'paper_session_models.dart';

/// 종가 확정 후 가상 주문 하나를 정산하는 순수 함수.
///
/// 체결 규칙 출처: NYSE Limit-On-Close(LOC) 주문 규칙 — LOC 주문은 매수는
/// 지정가 ≥ 당일 공식 종가, 매도는 지정가 ≤ 당일 공식 종가일 때만 참가
/// 자격이 있고, 체결가는 (지정가가 아니라) 항상 공식 종가다. MOC(시장가
/// 동시호가)는 자격 조건 없이 무조건 종가에 체결된다.
///
/// LIMIT은 이 앱의 단순화된 페이퍼 모델에서는 LOC와 동일 규칙(지정가 vs
/// 종가 비교 후 종가 체결)으로 보수적으로 취급한다 — 장중 체결 타이밍을
/// 시뮬레이션하지 않으므로 실제 리밋오더보다 불리하게(더 엄격하게) 판정될
/// 수 있음을 문서화해둔다.
///
/// 이미 pending이 아닌 주문(filled/cancelled/expired)은 그대로 반환한다
/// (재정산 방지 — 멱등성은 [PaperSessionStore]의 settledDates가 보장).
PaperOrder settleAtClose(
  PaperOrder order,
  double closePrice,
  DateTime closeDate,
) {
  if (order.status != PaperOrderStatus.pending) return order;

  final qualifies = switch (order.method) {
    'MOC' => true,
    'LOC' || 'LIMIT' => order.side == 'buy'
        ? order.price >= closePrice
        : order.price <= closePrice,
    _ => false,
  };

  if (!qualifies) {
    return order.copyWith(status: PaperOrderStatus.expired);
  }

  return order.copyWith(
    status: PaperOrderStatus.filled,
    fillPrice: closePrice,
    filledAt: closeDate,
  );
}
