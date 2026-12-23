// 재시작 대사(reconciliation) — 브로커 실제 상태와 로컬 감사 기록의 차이를
// 분류하는 순수 로직. 거래는 비멱등이라 크래시 후 순진한 재개·재전송은
// 이중매매를 부른다. 대사는 **읽기 전용**이며 자동 수정·재전송을 하지 않는다
// — 위험 델타는 HALT 트립과 표면화로만 대응한다.

import 'dart:convert';
import '../account/account_models.dart';
import 'order_lifecycle.dart';

/// 대사 델타 분류.
enum ReconcileDeltaType {
  /// 브로커 체결이 로컬 감사 기록과 일치.
  matched,

  /// Cumulative execution is incomplete; strategy cycle/cash need review.
  partialFill,

  /// Latched until strategy cycle/cash are explicitly reconciled, not a broker
  /// fact acknowledgement. A later full fill does not erase the earlier gap.
  operationalReview,

  /// Outstanding reservations cannot be cleared by acknowledging broker facts
  /// or by reviewing strategy lots/cash. Explicit order linkage is necessary.
  reservationReview,

  /// 로컬 기록에 없는 브로커 체결 — 앱이 모르는 매매가 일어났다.
  unknownFill,

  /// 로컬 기록에 없는 브로커 미체결 주문 — 신규 매수 보류, 자동 HALT는 아님.
  orphanOrder,

  /// 제출 후 결과 미확인 상태로 종료된 주문 — 브로커가 접수했는지 알 수 없다.
  midOrderAmbiguous,
}

class ReconcileFinding {
  const ReconcileFinding({
    required this.type,
    required this.detail,
    this.orderNo,
    this.symbol,
    this.trackedOrderId,
    this.ackKey,
  });

  final ReconcileDeltaType type;
  final String detail;
  final String? orderNo;
  final String? symbol;
  final String? trackedOrderId;

  /// 브로커 측 항목의 표면화 완료(ack) 식별 키 — unknownFill·orphanOrder만
  /// 갖는다. orderNo가 없어도 내용 기반 키로 반복 트립을 막을 수 있다.
  final String? ackKey;

  /// unknownFill·midOrderAmbiguous만 HALT를 요구한다. orphanOrder는 표면화만
  /// — 미체결은 취소로 해소 가능하고 아직 자본이 움직이지 않았다.
  bool get requiresHalt =>
      type == ReconcileDeltaType.unknownFill ||
      type == ReconcileDeltaType.midOrderAmbiguous;
}

class ReconcileReport {
  const ReconcileReport({
    required this.asOf,
    required this.findings,
    this.queryFailed = false,
    this.failureReason,
    this.changeSummary,
  });

  final DateTime asOf;
  final List<ReconcileFinding> findings;

  /// 조회·검증·저장 실패. 신규 매수는 중단하되 이것만으로 HALT를 트립하지 않는다.
  final bool queryFailed;
  final String? failureReason;
  final ({DateTime? previousAt, int newOrIncreasedFills, int pending})?
  changeSummary;

  bool get requiresHalt => findings.any((f) => f.requiresHalt);

  Iterable<ReconcileFinding> byType(ReconcileDeltaType type) =>
      findings.where((f) => f.type == type);

  String get summaryLine {
    final unknown = byType(ReconcileDeltaType.unknownFill).length;
    final ambiguous = byType(ReconcileDeltaType.midOrderAmbiguous).length;
    final orphan = byType(ReconcileDeltaType.orphanOrder).length;
    final partial = byType(ReconcileDeltaType.partialFill).length;
    final reviews = byType(ReconcileDeltaType.operationalReview).length;
    final reservations = byType(ReconcileDeltaType.reservationReview).length;
    return '미기록 체결 $unknown건, 결과불명 $ambiguous건, 미기록 미체결 $orphan건, 부분체결 보류 $partial건'
        '${reviews > 0 ? ', 회차·잔액 확인 대기 $reviews건' : ''}'
        '${reservations > 0 ? ', 예약 연결 확인 대기 $reservations건' : ''}';
  }
}

/// 결과불명 마커 — LifecycleTrackedBrokerRepository가 전송 타임아웃 등으로
/// 제출 결과를 확정하지 못했을 때 남기는 노트 접두어.
const String unknownResultMarker = '[결과불명]';

/// 대사 판정 마커 — 감사 노트 중복만 방지한다. 미확인 제출을 해소하지 않는다.
const String reconcileVerdictMarker = '[대사판정]';

/// [tracked](로컬 감사 기록)와 브로커 실상태([fills]·[pending])를 대사한다.
///
/// 계좌 전체를 검사한다. 외부 매매도 계좌의 현금과 보유수량을 바꾼다.
/// [ackedKeys]는 사람이 직접 대조 확인한 브로커 항목의 정확한 증거 키다.
ReconcileReport reconcileOrders({
  required List<TrackedOrder> tracked,
  required List<FilledOrder> fills,
  required List<PendingOrder> pending,
  required DateTime asOf,
  Set<String> ackedKeys = const {},
}) {
  final findings = <ReconcileFinding>[];

  // 1) 결과불명으로 종료된 제출 — 브로커가 접수했는지 알 수 없다.
  for (final order in tracked) {
    if (order.phase != OrderPhase.submitted) continue;
    if (order.orderNo != null && order.orderNo!.isNotEmpty) continue;
    if (order.isReservation && order.reservationReceiptNo != null) {
      findings.add(
        ReconcileFinding(
          type: ReconcileDeltaType.reservationReview,
          detail:
              '예약 ${order.reservationReceiptDate}/${order.reservationReceiptNo} 접수 확인 · 실제 주문 연결 대기. 체결이나 자금 확보를 뜻하지 않습니다.',
          symbol: order.symbol,
          trackedOrderId: order.id,
        ),
      );
      continue;
    }
    findings.add(
      ReconcileFinding(
        type: ReconcileDeltaType.midOrderAmbiguous,
        detail:
            '제출 결과 미확인 주문(${order.symbol ?? '?'} ${order.side.name} '
            '${order.qty}주) — 브로커 접수 여부를 알 수 없어 재전송하지 않습니다. '
            '브로커 내역을 직접 확인하세요.',
        symbol: order.symbol,
        trackedOrderId: order.id,
      ),
    );
  }

  // 2) 계좌 전체 체결과 부분 체결 보류 판정.
  for (final fill in fills) {
    final filledQty = double.tryParse(fill.filledQty);
    final orderedQty = double.tryParse(fill.ordQty);
    if (filledQty != null &&
        orderedQty != null &&
        filledQty > 0 &&
        filledQty < orderedQty) {
      findings.add(
        ReconcileFinding(
          type: ReconcileDeltaType.partialFill,
          detail:
              '${fill.tradingDate ?? '?'} ${fill.symbol} ${fill.side} ${fill.filledQty}/${fill.ordQty}주 부분체결 — 신규 매수 보류. 회차·잔액 확인이 필요하며 내역 확인만으로 해제되지 않습니다.',
          orderNo: fill.orderNo,
          symbol: fill.symbol,
        ),
      );
    }
    final key = reconcileKeyForFill(fill);
    if (isKnownBrokerFill(tracked, fill)) {
      findings.add(
        ReconcileFinding(
          type: ReconcileDeltaType.matched,
          detail: '${fill.symbol} ${fill.side} ${fill.filledQty}주 체결 일치',
          orderNo: fill.orderNo,
          symbol: fill.symbol,
        ),
      );
      continue;
    }
    if (ackedKeys.contains(key)) continue;
    findings.add(
      ReconcileFinding(
        type: ReconcileDeltaType.unknownFill,
        detail:
            '기록에 없는 체결 — ${fill.symbol} ${fill.side} ${fill.filledQty}주 '
            '@${fill.filledPrice}. 앱 주문과 일치함을 확인하지 못했습니다.',
        orderNo: fill.orderNo,
        symbol: fill.symbol,
        ackKey: key,
      ),
    );
  }

  // 3) 계좌 전체 미체결 대조. 알 수 없는 주문은 신규 매수를 보류한다.
  for (final order in pending) {
    if (isKnownBrokerPending(tracked, order)) {
      continue;
    }
    final key = reconcileKeyForPending(order);
    findings.add(
      ReconcileFinding(
        type: ReconcileDeltaType.orphanOrder,
        detail:
            '기록에 없는 미체결 — ${order.symbol} ${order.side} '
            '${order.remainingQty}주 @${order.price}',
        orderNo: order.orderNo,
        symbol: order.symbol,
        ackKey: ackedKeys.contains(key) ? null : key,
      ),
    );
  }

  return ReconcileReport(asOf: asOf, findings: findings);
}

/// Date and cumulative quantity are part of evidence identity. A later partial
/// fill or a reused broker number must not inherit an earlier acknowledgement.
String reconcileKeyForFill(FilledOrder f) =>
    'fill:${jsonEncode([f.tradingDate, f.orderNo, f.symbol, f.exchange, f.side, f.ordQty, f.filledQty, f.filledPrice])}';
String reconcileKeyForPending(PendingOrder o) =>
    'pending:${jsonEncode([o.tradingDate, o.orderNo, o.symbol, o.exchange, o.side, o.qty, o.remainingQty, o.price])}';

/// Exact ownership for one broker order; no guessed split between strategies.
bool isKnownBrokerFill(List<TrackedOrder> tracked, FilledOrder fill) {
  return _matchesBrokerOrder(
    tracked,
    fill.orderNo,
    fill.tradingDate,
    fill.symbol,
    fill.exchange,
    fill.side,
    fill.ordQty,
  );
}

bool isKnownBrokerPending(List<TrackedOrder> tracked, PendingOrder order) =>
    _matchesBrokerOrder(
      tracked,
      order.orderNo,
      order.tradingDate,
      order.symbol,
      order.exchange,
      order.side,
      order.qty,
    );

bool _matchesBrokerOrder(
  List<TrackedOrder> tracked,
  String no,
  String? date,
  String symbol,
  String exchange,
  String side,
  String qty,
) {
  if (date == null || no.isEmpty) return false;
  final candidates = tracked.where(
    (o) =>
        o.orderNo == no &&
        o.tradingDate == date &&
        o.symbol == symbol &&
        o.exchange == exchange &&
        o.side.name == side,
  );
  // A merged order needs an explicit allocation map; don't infer ownership.
  return candidates.length == 1 &&
      double.tryParse(qty) == candidates.single.qty;
}
