// 결과불명·장기 미해소 실경로 주문을 계좌 스냅샷과 대조해 판정 노트를
// 남기는 대사(reconciliation) 델타. 순수 함수 — 저장은 호출측 책임이고,
// 자동 재주문·재시도는 하지 않는다(기록 전용, report-only).

import '../../domain/account/account_models.dart';
import '../../domain/orders/order_lifecycle.dart';

/// 대사 판정 노트 접두어. 같은 판정은 반복 기록하지 않지만 후속 체결은 다시 확인한다.
const resolutionNotePrefix = '[대사]';

/// [trackedOrders] 중 [결과불명] 마커가 붙었거나 제출 후 [staleAfter]가
/// 지나도록 submitted에 머문 항목을 찾아 [snapshot]의 체결/미체결 내역과
/// 대조한다. 판정이 바뀐(새 노트가 붙거나 filled로 전이된) 항목만 반환한다.
List<TrackedOrder> resolveUnknownOrders({
  required List<TrackedOrder> trackedOrders,
  required AccountSnapshot snapshot,
  DateTime Function()? clock,
  Duration staleAfter = const Duration(hours: 2),
}) {
  final now = (clock ?? DateTime.now)();
  final resolved = <TrackedOrder>[];

  for (final order in trackedOrders) {
    if (order.phase != OrderPhase.submitted &&
        order.phase != OrderPhase.partiallyFilled) {
      continue;
    }
    final hasUnknownMarker = order.history.any(
      (t) => t.note?.contains('[결과불명]') ?? false,
    );
    final isStale = now.difference(order.createdAt) > staleAfter;
    if (!hasUnknownMarker &&
        !isStale &&
        order.orderNo != null &&
        order.phase != OrderPhase.partiallyFilled) {
      continue;
    }

    final filledMatch = _findFilledMatch(order, snapshot.filledOrders);
    if (filledMatch != null) {
      resolved.add(_confirmFilled(order, filledMatch, now));
      continue;
    }

    final pendingMatch = _findPendingMatch(order, snapshot.pendingOrders);
    if (pendingMatch != null) {
      resolved.add(
        order.annotate(
          '$resolutionNotePrefix 미체결 확인 (주문번호 ${pendingMatch.orderNo})',
          now,
        ),
      );
      continue;
    }

    resolved.add(order.annotate('$resolutionNotePrefix 내역 미발견(수동 확인 필요)', now));
  }

  return resolved.where((updated) {
    final previous = trackedOrders.firstWhere((o) => o.id == updated.id);
    return previous.phase != updated.phase ||
        previous.history.isEmpty ||
        previous.history.last.note != updated.history.last.note;
  }).toList();
}

/// 계좌 탭 대사 카드가 쓰는 요약 카운트. [trackedOrders]는 이미 저장된
/// (=[resolveUnknownOrders]가 반영된) 최신 목록이어야 한다.
class UnknownOrderSummary {
  const UnknownOrderSummary({
    required this.candidateCount,
    required this.resolvedCount,
  });

  final int candidateCount;
  final int resolvedCount;
}

UnknownOrderSummary summarizeUnknownOrders(List<TrackedOrder> trackedOrders) {
  var candidateCount = 0;
  var resolvedCount = 0;
  for (final order in trackedOrders) {
    final hasUnknownMarker = order.history.any(
      (t) => t.note?.contains('[결과불명]') ?? false,
    );
    final wasProcessed = order.history.any(
      (t) => t.note?.startsWith(resolutionNotePrefix) ?? false,
    );
    if (!hasUnknownMarker && !wasProcessed) continue;
    candidateCount += 1;

    final confirmed = order.history.any(
      (t) =>
          (t.note?.startsWith('$resolutionNotePrefix 체결 확인') ?? false) ||
          (t.note?.startsWith('$resolutionNotePrefix 미체결 확인') ?? false),
    );
    if (confirmed) resolvedCount += 1;
  }
  return UnknownOrderSummary(
    candidateCount: candidateCount,
    resolvedCount: resolvedCount,
  );
}

TrackedOrder _confirmFilled(
  TrackedOrder order,
  FilledOrder match,
  DateTime at,
) {
  final filled = double.tryParse(match.filledQty);
  if (filled == null ||
      !filled.isFinite ||
      filled <= 0 ||
      filled > order.qty ||
      filled != filled.truncateToDouble()) {
    return order.annotate('$resolutionNotePrefix 체결 수량 확인 필요', at);
  }
  final phase = filled == order.qty
      ? OrderPhase.filled
      : OrderPhase.partiallyFilled;
  final note =
      '$resolutionNotePrefix ${phase == OrderPhase.filled ? '체결 확인' : '부분체결 확인'} (주문번호 ${match.orderNo}, $filled/${order.qty}주)';
  try {
    return phase == order.phase
        ? order.annotate(note, at)
        : order.transition(phase, at, note: note);
  } on StateError {
    // 상태머신 전이 표가 막는 경로 — 우회하지 않고 노트만 남긴다.
    return order.annotate(note, at);
  }
}

FilledOrder? _findFilledMatch(TrackedOrder order, List<FilledOrder> filled) {
  for (final f in filled) {
    if (_matches(
      order,
      f.orderNo,
      f.side,
      f.ordQty,
      f.symbol,
      f.exchange,
      f.tradingDate,
    )) {
      return f;
    }
  }
  return null;
}

PendingOrder? _findPendingMatch(
  TrackedOrder order,
  List<PendingOrder> pending,
) {
  for (final p in pending) {
    if (_matches(
      order,
      p.orderNo,
      p.side,
      p.qty,
      p.symbol,
      p.exchange,
      p.tradingDate,
    )) {
      return p;
    }
  }
  return null;
}

/// Never infer a broker receipt from similar price/quantity. A different
/// strategy or manual trade can have the same attributes.
bool _matches(
  TrackedOrder order,
  String candidateOrderNo,
  String side,
  String qtyRaw,
  String symbol,
  String exchange,
  String? tradingDate,
) {
  if (order.orderNo == null || order.orderNo!.isEmpty) return false;
  return tradingDate == order.tradingDate &&
      order.orderNo == candidateOrderNo &&
      side == order.side.name &&
      double.tryParse(qtyRaw) == order.qty &&
      (order.symbol == null || order.symbol == symbol) &&
      (order.exchange == null || order.exchange == exchange);
}
