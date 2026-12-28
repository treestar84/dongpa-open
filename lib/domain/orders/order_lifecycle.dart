// 주문 생명주기 상태머신 및 마감 동시호가(LOC/MOC) 제출 시각 판정 도메인 모델.
// 도메인 레이어만: 실제 브로커 제출/알림 배선은 이 파일의 책임이 아니다.

import '../../core/broker_fields.dart';
import '../nyse/nyse_calendar_store.dart';
import '../broker/broker_types.dart';
import 'reservation_submission.dart';

enum CloseOrderAction { submit, revise, cancel }

/// KIS published broker limits, separate from generic exchange assumptions.
Duration? kisCloseOrderCutoff(String exchange, CloseOrderAction action) {
  if (!const {'NASD', 'NASDAQ', 'NYSE', 'AMEX'}.contains(exchange)) return null;
  return Duration(
    minutes:
        action == CloseOrderAction.submit &&
            const {'NASD', 'NASDAQ'}.contains(exchange)
        ? 5
        : 10,
  );
}

/// 주문 한 건이 거칠 수 있는 상태.
enum OrderPhase {
  draft,
  validated,
  submitted,
  partiallyFilled,
  filled,
  cancelled,
  rejected,
  expired,
}

/// 허용된 상태 전이 테이블. 여기 없는 전이는 [TrackedOrder.transition]에서
/// [StateError]로 거부된다. 종결 상태(filled/cancelled/rejected/expired)는
/// 전이 없음(빈 집합) — 재제출은 새 [TrackedOrder]를 만드는 것으로 표현한다.
const Map<OrderPhase, Set<OrderPhase>> allowedTransitions = {
  OrderPhase.draft: {OrderPhase.validated, OrderPhase.cancelled},
  OrderPhase.validated: {
    OrderPhase.submitted,
    OrderPhase.cancelled,
    OrderPhase.expired,
  },
  OrderPhase.submitted: {
    OrderPhase.partiallyFilled,
    OrderPhase.filled,
    OrderPhase.cancelled,
    OrderPhase.rejected,
    OrderPhase.expired,
  },
  OrderPhase.partiallyFilled: {
    OrderPhase.filled,
    OrderPhase.cancelled,
    // 부분체결 후 잔량이 세션 마감으로 소멸(예: LOC/MOC 잔량 미체결)하는
    // 거래소 실무를 반영한다.
    OrderPhase.expired,
  },
  OrderPhase.filled: {},
  OrderPhase.cancelled: {},
  OrderPhase.rejected: {},
  OrderPhase.expired: {},
};

/// 매수/매도 방향.
enum OrderSide { buy, sell }

/// 한 전이의 기록.
class PhaseTransition {
  const PhaseTransition({
    required this.from,
    required this.to,
    required this.at,
    this.note,
  });

  final OrderPhase from;
  final OrderPhase to;
  final DateTime at;
  final String? note;
}

/// 불변 주문 추적 객체. [transition]은 새 인스턴스를 반환한다(원본은 변경되지 않음).
class TrackedOrder {
  const TrackedOrder({
    required this.id,
    required this.phase,
    required this.method,
    required this.side,
    required this.qty,
    required this.price,
    required this.createdAt,
    this.history = const [],
    this.orderNo,
    this.symbol,
    this.exchange,
    this.strategyId,
    String? tradingDate,
    bool tradingDateInferred = false,
    this.isReservation = false,
    this.reservationReceiptDate,
    this.reservationReceiptNo,
  }) : _tradingDate = tradingDate,
       hasRecordedTradingDate = tradingDate != null && !tradingDateInferred;

  final String id;
  final OrderPhase phase;

  /// 주문유형 원문 유지(LOC/MOC 등) — [DongpaOrderLine.orderType]과 동일한 규약.
  final String method;
  final OrderSide side;
  final int qty;
  final double price;
  final DateTime createdAt;
  final List<PhaseTransition> history;

  /// 브로커가 부여한 실제 주문번호. 제출 성공 시에만 채워진다 — 결과불명
  /// (전송 타임아웃 등)으로 응답을 못 받은 주문은 null로 남는다.
  final String? orderNo;
  final bool isReservation;

  /// A reservation can have a confirmed reservation receipt before execution.
  bool get awaitingReceipt =>
      phase == OrderPhase.submitted &&
      !hasBrokerIdentifier(orderNo) &&
      !(isReservation &&
          hasBrokerIdentifier(reservationReceiptNo) &&
          brokerDate(reservationReceiptDate) != null);
  final String? reservationReceiptDate;
  final String? reservationReceiptNo;

  /// 실제 제출 경로에서 함께 기록하는 주문 식별 정보. 레거시 감사 항목은 null일
  /// 수 있으며, 비용 보정은 null 항목을 절대 추정 매칭하지 않는다.
  final String? symbol;
  final String? exchange;

  /// 이 주문을 제출한 전략(예: 'dongpa_soxl'). 2026-07-27 이전 레거시 감사
  /// 항목은 null — 같은 심볼을 여러 전략이 매매할 때(동파·돌파 SOXL) UI가
  /// "어느 전략 주문인지" 식별하는 용도다. null은 미상으로 취급하고 절대
  /// 추정 매칭하지 않는다(다른 식별 필드와 동일한 원칙).
  final String? strategyId;
  final String? _tradingDate;

  /// A legacy display date is not an exchange receipt. Carry its provenance
  /// through transitions so a save/reload cannot turn it into trading evidence.
  final bool hasRecordedTradingDate;
  String? get recordedTradingDate =>
      hasRecordedTradingDate ? _tradingDate : null;

  /// Exchange wall date is stored independently of the timestamp's UTC offset.
  String get tradingDate =>
      _tradingDate ??
      '${createdAt.year.toString().padLeft(4, '0')}${createdAt.month.toString().padLeft(2, '0')}${createdAt.day.toString().padLeft(2, '0')}';

  /// [to]로 전이한 새 [TrackedOrder]를 반환한다. [allowedTransitions]에 없는
  /// 전이는 [StateError]를 던진다(원본은 변경되지 않음).
  TrackedOrder transition(OrderPhase to, DateTime at, {String? note}) {
    final allowed = allowedTransitions[phase] ?? const {};
    if (!allowed.contains(to)) {
      throw StateError('불법 전이: $phase -> $to (주문 $id)');
    }
    return TrackedOrder(
      id: id,
      phase: to,
      method: method,
      side: side,
      qty: qty,
      price: price,
      createdAt: createdAt,
      orderNo: orderNo,
      isReservation: isReservation,
      reservationReceiptDate: reservationReceiptDate,
      reservationReceiptNo: reservationReceiptNo,
      symbol: symbol,
      exchange: exchange,
      strategyId: strategyId,
      tradingDate: tradingDate,
      tradingDateInferred: !hasRecordedTradingDate,
      history: [
        ...history,
        PhaseTransition(from: phase, to: to, at: at, note: note),
      ],
    );
  }

  /// 제출 성공 후 브로커가 돌려준 [orderNo]를 부여한 새 [TrackedOrder]를
  /// 반환한다. phase/history는 그대로 유지(전이 아님).
  TrackedOrder attachOrderNo(String orderNo) => TrackedOrder(
    id: id,
    phase: phase,
    method: method,
    side: side,
    qty: qty,
    price: price,
    createdAt: createdAt,
    orderNo: orderNo,
    isReservation: isReservation,
    reservationReceiptDate: reservationReceiptDate,
    reservationReceiptNo: reservationReceiptNo,
    symbol: symbol,
    exchange: exchange,
    strategyId: strategyId,
    tradingDate: tradingDate,
    tradingDateInferred: !hasRecordedTradingDate,
    history: history,
  );

  TrackedOrder attachReservationReceipt(ReservationReceipt receipt) {
    if (!isReservation || reservationReceiptNo != null || orderNo != null) {
      throw StateError('예약 접수번호를 변경하거나 실주문번호로 대체할 수 없습니다.');
    }
    return TrackedOrder(
      id: id,
      phase: phase,
      method: method,
      side: side,
      qty: qty,
      price: price,
      createdAt: createdAt,
      history: history,
      symbol: symbol,
      exchange: exchange,
      strategyId: strategyId,
      tradingDate: tradingDate,
      tradingDateInferred: !hasRecordedTradingDate,
      isReservation: true,
      reservationReceiptDate: receipt.date,
      reservationReceiptNo: receipt.number,
    );
  }

  /// phase는 바꾸지 않고(전이 표에 없는 자기 자신으로의 전이는
  /// [transition]이 거부하므로) 히스토리에 감사 노트만 덧붙인다. 결과불명
  /// 마킹, 대사 판정 노트 등 "상태는 그대로, 기록만 남긴다" 용도의 공용 경로.
  TrackedOrder annotate(String note, DateTime at) => TrackedOrder(
    id: id,
    phase: phase,
    method: method,
    side: side,
    qty: qty,
    price: price,
    createdAt: createdAt,
    orderNo: orderNo,
    isReservation: isReservation,
    reservationReceiptDate: reservationReceiptDate,
    reservationReceiptNo: reservationReceiptNo,
    symbol: symbol,
    exchange: exchange,
    strategyId: strategyId,
    tradingDate: tradingDate,
    tradingDateInferred: !hasRecordedTradingDate,
    history: [
      ...history,
      PhaseTransition(from: phase, to: phase, at: at, note: note),
    ],
  );
}

int? closeOrderCutoffMinute(
  DateTime day, {
  required String method,
  Duration? cutoffBeforeClose,
  BrokerId? broker,
  String? exchange,
  CloseOrderAction action = CloseOrderAction.submit,
}) {
  final kis = broker == BrokerId.kis
      ? kisCloseOrderCutoff(exchange ?? '', action)
      : null;
  if (broker == BrokerId.kis && kis == null) return null;
  final lead =
      cutoffBeforeClose ??
      kis ??
      Duration(minutes: method.toUpperCase() == 'LOC' ? 5 : 10);
  return NyseCalendarStore.closeMinute(day) - lead.inMinutes;
}

/// LOC/MOC 주문이 지금 제출 가능한지 판정한다.
///
/// LOC(Limit-On-Close)/MOC(Market-On-Close)는 거래소 마감 동시호가 컷오프
/// 이전에만 접수된다.
/// KIS는 [exchange]와 [action]의 공식 채널 마감을 적용한다. NASDAQ 신규는
/// 폐장 5분 전, NYSE/AMEX 신규와 모든 정정·취소는 10분 전이다.
/// 브로커 미지정 시 기존 일반 LOC 5분/MOC 10분 기준을 유지한다.
/// [cutoffBeforeClose]는 테스트의 명시적 재정의다. 예약 접수 판정은 아니다.
bool canSubmitLocMoc({
  required DateTime nowEt,
  required DateTime tradingDate,
  String method = 'MOC',
  Duration? cutoffBeforeClose,
  BrokerId? broker,
  String? exchange,
  CloseOrderAction action = CloseOrderAction.submit,
}) {
  final cutoffMinuteOfDay = closeOrderCutoffMinute(
    tradingDate,
    method: method,
    cutoffBeforeClose: cutoffBeforeClose,
    broker: broker,
    exchange: exchange,
    action: action,
  );
  if (cutoffMinuteOfDay == null) return false;
  final normalizedTradingDate = DateTime(
    tradingDate.year,
    tradingDate.month,
    tradingDate.day,
  );
  if (normalizedTradingDate.year < 2024 ||
      normalizedTradingDate.year > NyseCalendarStore.lastCoveredYear) {
    return false;
  }
  if (NyseCalendarStore.holidays.contains(normalizedTradingDate)) {
    return false;
  }
  if (normalizedTradingDate.weekday == DateTime.saturday ||
      normalizedTradingDate.weekday == DateTime.sunday) {
    return false;
  }

  // [nowEt]은 ET 벽시계(TZDateTime)다. 컷오프도 ET 벽시계 '분 단위'로 비교한다
  // — 머신 로컬 타임존이 ET가 아니어도 정확히 판정하려면 인스턴트(isAfter/
  // isBefore) 비교를 써선 안 된다. DateTime(y,m,d,16,0)은 머신 로컬 인스턴트라
  // ET 벽시계와 축이 어긋난다(currentSlot과 동일하게 minute-of-day로 판정).
  final nowDate = DateTime(nowEt.year, nowEt.month, nowEt.day);
  if (nowDate != normalizedTradingDate) return false;
  const openMinuteOfDay = 9 * 60 + 30; // 09:30 ET 정규장 개장.
  final seconds = nowEt.hour * 3600 + nowEt.minute * 60 + nowEt.second;
  final micros =
      seconds * 1000000 + nowEt.millisecond * 1000 + nowEt.microsecond;
  return micros >= openMinuteOfDay * 60 * 1000000 &&
      micros <= cutoffMinuteOfDay * 60 * 1000000;
}

/// 리젝된 주문에 대한 재가격 제안. 자동 재제출은 하지 않는다(L1) — 제안 객체만
/// 반환하고, 실제 재제출 여부는 상위(UI/오퍼레이터)의 판단이다.
class RepriceProposal {
  const RepriceProposal({
    required this.rejectedOrderId,
    required this.originalPrice,
    required this.referencePrice,
    required this.proposedPrice,
  });

  final String rejectedOrderId;
  final double originalPrice;
  final double referencePrice;
  final double proposedPrice;
}

/// 리젝된 주문의 지정가와 기준가(현재가 등) 사이 델타를
/// [shrinkRate]만큼 축소해 새 가격을 제안한다. [rejected]가 rejected 상태가
/// 아니면 null을 반환한다(재가격은 리젝 주문에만 의미가 있음).
RepriceProposal? proposeReprice(
  TrackedOrder rejected, {
  required double referencePrice,
  double shrinkRate = 0.5,
}) {
  if (rejected.phase != OrderPhase.rejected) return null;

  final delta = referencePrice - rejected.price;
  final proposedPrice = rejected.price + delta * shrinkRate;
  return RepriceProposal(
    rejectedOrderId: rejected.id,
    originalPrice: rejected.price,
    referencePrice: referencePrice,
    proposedPrice: proposedPrice,
  );
}
