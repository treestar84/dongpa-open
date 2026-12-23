/// ProtectionChain의 공통 데이터 모델(룩백 기반 서킷브레이커).
/// 전부 순수 데이터 클래스로 외부 의존성이 없다.
library;

/// 개별 Protection의 판정 결과 종류.
enum ProtectionVerdictKind { allow, lock }

/// Protection 하나의 판정 결과.
class ProtectionVerdict {
  const ProtectionVerdict._({
    required this.kind,
    required this.sourceId,
    this.lockedUntil,
    this.reason,
    this.overridable = false,
  });

  /// 통과(잠금 없음) 판정. [reason]은 통과이지만 기록으로 남길 사유가 있을 때
  /// 채운다(예: ExposureGate가 오버라이드 활성으로 한도 초과를 허용한 경우).
  factory ProtectionVerdict.allow(String sourceId, {String? reason}) =>
      ProtectionVerdict._(
        kind: ProtectionVerdictKind.allow,
        sourceId: sourceId,
        reason: reason,
      );

  /// 잠금 판정. [lockedUntil]이 null이면 해당 판정 시점 즉시 차단(시간 기반
  /// 해제 없음, 예: ExposureGate)을 의미한다. [overridable]이 true면 상위
  /// 설정(오버라이드 토글)으로 해제 가능한 잠금임을 나타낸다.
  factory ProtectionVerdict.lock(
    String sourceId, {
    DateTime? lockedUntil,
    String? reason,
    bool overridable = false,
  }) => ProtectionVerdict._(
    kind: ProtectionVerdictKind.lock,
    sourceId: sourceId,
    lockedUntil: lockedUntil,
    reason: reason,
    overridable: overridable,
  );

  final ProtectionVerdictKind kind;
  final String sourceId;
  final DateTime? lockedUntil;
  final String? reason;

  /// 잠금이 상위 설정으로 해제 가능한지 여부(ExposureGate 오버라이드용).
  final bool overridable;

  bool get isLock => kind == ProtectionVerdictKind.lock;
  bool get isAllow => kind == ProtectionVerdictKind.allow;
}

/// 청산 완료된 거래 1건의 요약. equity 계열이 아니라 손절/쿨다운 판정용.
class ClosedTradeSummary {
  const ClosedTradeSummary({
    required this.date,
    required this.realizedPnl,
    required this.wasStopLoss,
  });

  final DateTime date;
  final double realizedPnl;
  final bool wasStopLoss;
}

/// equity 곡선 위의 한 점(날짜별 총자산). MaxDrawdownGuard가 소비한다.
class EquityPoint {
  const EquityPoint({required this.date, required this.totalAssets});

  final DateTime date;
  final double totalAssets;
}

/// 주문 제출 시도 1건. StagnationBreaker가 소비한다.
class SubmitAttempt {
  const SubmitAttempt({
    required this.timestamp,
    required this.succeeded,
    this.errorKey,
  });

  final DateTime timestamp;
  final bool succeeded;

  /// 실패 사유 분류 키(예: 'PRICE_OUT_OF_RANGE'). 성공 시도는 보통 null.
  final String? errorKey;
}

/// Protection이 판정에 필요한 모든 데이터를 담는 불변 컨텍스트.
/// 동파 엔진(SimRow)이나 브로커 구현을 직접 참조하지 않는다 — 호출부가
/// 조립해서 넘긴다.
class ProtectionContext {
  const ProtectionContext({
    required this.recentClosedTrades,
    required this.equityCurve,
    required this.currentExposure,
    required this.totalAssets,
    required this.proposedOrderNotional,
    required this.recentSubmitAttempts,
    required this.asOf,
  });

  final List<ClosedTradeSummary> recentClosedTrades;
  final List<EquityPoint> equityCurve;
  final double currentExposure;
  final double totalAssets;
  final double proposedOrderNotional;
  final List<SubmitAttempt> recentSubmitAttempts;
  final DateTime asOf;
}

/// 단일 Protection 계약. 순수 함수적 판정만 수행하고 외부 상태를 갖지 않는다.
abstract interface class Protection {
  String get id;

  ProtectionVerdict evaluate(ProtectionContext ctx);
}
