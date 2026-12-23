/// 자전가드는 주문 조정 결과에 따라 매도를 유지하고 반대 방향 매수를 제외한다.
/// 원거리 목표가 비교는 가정별 수량만 보여 주며 주문 조정 결과에 개입하지 않는다.
library;

import '../bigloop/order_coordinator.dart';
import '../dongpa/dongpa_types.dart';

/// 마스터가 꺼져 있으면 하위 설정은 전부
/// 무효다(각 `*Active` getter가 유일한 소비 계약).
class KisSelfTradeGuardSettings {
  const KisSelfTradeGuardSettings({
    this.enabled = false,
    this.conflictResolutionEnabled = false,
    this.autoApplyEnabled = false,
    this.missedActionAdjustEnabled = false,
    this.smartTargetFilterEnabled = false,
    this.unreachableTargetGapPct = 0.15,
  });

  /// 마스터. false면 하위 토글은 전부 무효.
  final bool enabled;

  /// [기능1] 자전해소 — 당일 매도·매수 충돌 시 매도만 제출 대상으로 확정,
  /// 매수는 당일 제외 표시(코디네이터 판정 소비).
  final bool conflictResolutionEnabled;

  /// [기능2] 무승인 자동적용 — 충돌 해소·집행예외 기록을 확인 다이얼로그 없이
  /// 자동 적용. **실주문 브로커 제출은 여전히 기존 승인 초크포인트를 통과한다.**
  final bool autoApplyEnabled;

  /// [기능3] 누락보정 — 집행예외를 원장 재계산에 반영 + 수동 누락 기록 UI 활성화.
  final bool missedActionAdjustEnabled;

  /// 목표가가 기준종가에서 멀 때 유예 시나리오를 비교한다. 표시 전용이다.
  final bool smartTargetFilterEnabled;
  final double unreachableTargetGapPct;

  static const KisSelfTradeGuardSettings defaults = KisSelfTradeGuardSettings();

  bool get conflictResolutionActive => enabled && conflictResolutionEnabled;
  bool get autoApplyActive => enabled && autoApplyEnabled;
  bool get missedActionAdjustActive => enabled && missedActionAdjustEnabled;
  bool get smartTargetFilterActive =>
      conflictResolutionActive &&
      smartTargetFilterEnabled &&
      unreachableTargetGapPct > 0 &&
      unreachableTargetGapPct <= 2;

  KisSelfTradeGuardSettings copyWith({
    bool? enabled,
    bool? conflictResolutionEnabled,
    bool? autoApplyEnabled,
    bool? missedActionAdjustEnabled,
    bool? smartTargetFilterEnabled,
    double? unreachableTargetGapPct,
  }) => KisSelfTradeGuardSettings(
    enabled: enabled ?? this.enabled,
    conflictResolutionEnabled:
        conflictResolutionEnabled ?? this.conflictResolutionEnabled,
    autoApplyEnabled: autoApplyEnabled ?? this.autoApplyEnabled,
    missedActionAdjustEnabled:
        missedActionAdjustEnabled ?? this.missedActionAdjustEnabled,
    smartTargetFilterEnabled:
        smartTargetFilterEnabled ?? this.smartTargetFilterEnabled,
    unreachableTargetGapPct:
        unreachableTargetGapPct ?? this.unreachableTargetGapPct,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'conflict_resolution_enabled': conflictResolutionEnabled,
    'auto_apply_enabled': autoApplyEnabled,
    'missed_action_adjust_enabled': missedActionAdjustEnabled,
    if (smartTargetFilterEnabled)
      'smart_target_filter_enabled': smartTargetFilterEnabled,
    if (smartTargetFilterEnabled)
      'unreachable_target_gap_pct': unreachableTargetGapPct,
  };

  /// 손상 필드는 false(OFF)로 fail-closed — 안전 방향은 항상 "기능 꺼짐"이다.
  static KisSelfTradeGuardSettings fromJson(Map<String, dynamic> j) {
    bool flag(String key) => j[key] == true;
    final value = j['unreachable_target_gap_pct'];
    final valid = value is num && value.isFinite && value > 0 && value <= 2;
    final gap = valid ? value.toDouble() : 0.15;
    return KisSelfTradeGuardSettings(
      enabled: flag('enabled'),
      conflictResolutionEnabled: flag('conflict_resolution_enabled'),
      autoApplyEnabled: flag('auto_apply_enabled'),
      missedActionAdjustEnabled: flag('missed_action_adjust_enabled'),
      smartTargetFilterEnabled: valid && flag('smart_target_filter_enabled'),
      unreachableTargetGapPct: gap,
    );
  }
}

enum KisSelfTradeGuardStatus {
  /// guard off 또는 coordination null(계산 불가) — 기존 동작 그대로.
  /// fail-open 원칙은 기존 [evaluateCoordinationGate]와 동일하다.
  inactive,

  /// guard on이지만 오늘 라인에 해소할 충돌이 없다.
  noConflict,

  /// 오늘 매도·매수 충돌을 "매도 유지·매수 당일 스킵"으로 해소했다.
  resolved,
}

class KisSelfTradeGuardDecision {
  const KisSelfTradeGuardDecision({
    required this.status,
    required this.submitLines,
    required this.skippedBuyLines,
    required this.reason,
    required this.shouldRecordBuySkipped,
    required this.todayDate,
  });

  final KisSelfTradeGuardStatus status;

  /// 제출 유지 대상(유효 매도 + 스킵되지 않은 매수 라인).
  final List<DongpaOrderLine> submitLines;

  /// 당일 스킵 대상 매수 라인.
  final List<DongpaOrderLine> skippedBuyLines;

  final String? reason;

  /// true면 매도 제출 성공 시점에 오늘 buySkipped 집행예외를 기록해야 한다
  /// (guard.enabled && missedActionAdjustEnabled && 충돌 해소 존재일 때만).
  final bool shouldRecordBuySkipped;

  /// 오늘 운영일(YYYY-MM-DD) — buySkipped 기록의 날짜/결정적 id 재료.
  final String todayDate;

  bool get hasResolvedConflict => status == KisSelfTradeGuardStatus.resolved;

  bool isSkippedBuy(DongpaOrderLine line) => skippedBuyLines.contains(line);
}

/// A what-if result has no order lines and cannot be fed into submission.
/// Only compare a real conflict on today's plan. Never suggest deferring an
/// overdue stop, malformed date, MOC or unverified/partially missing target.
({int sellShares, int buyShares, double threshold})? previewFarTargets({
  required KisSelfTradeGuardSettings settings,
  required KisSelfTradeGuardDecision decision,
  required double? referenceClose,
}) {
  if (!settings.smartTargetFilterActive ||
      !decision.hasResolvedConflict ||
      referenceClose == null ||
      !referenceClose.isFinite ||
      referenceClose <= 0 ||
      decision.submitLines.isEmpty ||
      decision.skippedBuyLines.isEmpty) {
    return null;
  }
  bool validDate(String? value) {
    if (value == null || value.length != 10) return false;
    final d = DateTime.tryParse(value);
    return d != null && d.toIso8601String().substring(0, 10) == value;
  }

  final day = decision.todayDate;
  if (!validDate(day)) return null;
  var buys = 0, sells = 0;
  for (final line in decision.skippedBuyLines) {
    if (line.orderType != 'BUY_LOC' ||
        line.sourceDate != day ||
        line.qty <= 0 ||
        !line.price.isFinite ||
        line.price <= 0) {
      return null;
    }
    buys += line.qty;
  }
  final ceiling = referenceClose * (1 + settings.unreachableTargetGapPct);
  for (final line in decision.submitLines) {
    final stop = line.stopLossDate;
    if (line.orderType != 'SELL_LOC' ||
        line.qty <= 0 ||
        !validDate(stop) ||
        stop!.compareTo(day) <= 0 ||
        !line.price.isFinite ||
        line.price <= ceiling + 1e-9) {
      return null;
    }
    sells += line.qty;
  }
  return (
    sellShares: sells,
    buyShares: buys,
    threshold: settings.unreachableTargetGapPct,
  );
}

KisSelfTradeGuardDecision _passThrough(
  KisSelfTradeGuardStatus status,
  List<DongpaOrderLine> lines,
  String todayDate,
) => KisSelfTradeGuardDecision(
  status: status,
  submitLines: lines,
  skippedBuyLines: const [],
  reason: null,
  shouldRecordBuySkipped: false,
  todayDate: todayDate,
);

/// [CoordinationResult]를 소비해 오늘 동파 라인의 자전 충돌 해소를 판정한다.
/// 순수 함수 — I/O·저장·주문 제출 없음. 기존 승인 차단([readCoordinationGate])
/// 은 그대로 추가 안전망으로 남는다.
KisSelfTradeGuardDecision evaluateSelfTradeGuard({
  required KisSelfTradeGuardSettings settings,
  required CoordinationResult? coordination,
  required List<DongpaOrderLine> lines,
  required String strategyId,
  required String todayDate,
}) {
  if (!settings.conflictResolutionActive || coordination == null) {
    return _passThrough(KisSelfTradeGuardStatus.inactive, lines, todayDate);
  }

  bool isBuy(DongpaOrderLine line) => line.orderType.startsWith('BUY');
  final hasBuy = lines.any(isBuy);
  final sellLines = lines.where((l) => !isBuy(l)).toList(growable: false);
  if (!hasBuy || sellLines.isEmpty) {
    return _passThrough(KisSelfTradeGuardStatus.noConflict, lines, todayDate);
  }

  bool suppressedByCoordinator(DongpaOrderLine line) =>
      coordination.suppressedLines.any(
        (s) =>
            s.line.strategyIds.contains(strategyId) &&
            s.line.sourceRefs.contains(line.sourceDate),
      );

  final skipped = lines
      .where((l) => isBuy(l) && suppressedByCoordinator(l))
      .toList(growable: false);
  if (skipped.isEmpty) {
    return _passThrough(KisSelfTradeGuardStatus.noConflict, lines, todayDate);
  }

  return KisSelfTradeGuardDecision(
    status: KisSelfTradeGuardStatus.resolved,
    submitLines: lines
        .where((l) => !skipped.contains(l))
        .toList(growable: false),
    skippedBuyLines: skipped,
    reason: '자전가드: 당일 제외 — 매도 우선 제출, 매수는 다음 운영일 재계산(DEC-7)',
    shouldRecordBuySkipped: settings.missedActionAdjustActive,
    todayDate: todayDate,
  );
}
