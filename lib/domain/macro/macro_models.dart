import 'package:flutter/material.dart';

import '../compact_card_decision.dart';
import '../../presentation/theme/colors.dart';

enum MacroSignalState {
  verySupportive,
  supportive,
  stable,
  neutral,
  caution,
  risk,
  stress;

  String get label {
    return switch (this) {
      MacroSignalState.verySupportive => '매우 우호적',
      MacroSignalState.supportive => '우호적',
      MacroSignalState.stable => '양호',
      MacroSignalState.neutral => '중립',
      MacroSignalState.caution => '주의',
      MacroSignalState.risk => '위험',
      MacroSignalState.stress => '강한 위험',
    };
  }

  Color get color {
    return switch (this) {
      MacroSignalState.verySupportive => AppColors.indicatorStrongBuy,
      MacroSignalState.supportive => AppColors.indicatorBuy,
      MacroSignalState.stable => AppColors.indicatorHealthy,
      MacroSignalState.neutral => AppColors.indicatorNeutral,
      MacroSignalState.caution => AppColors.indicatorCaution,
      MacroSignalState.risk => AppColors.indicatorDanger,
      MacroSignalState.stress => AppColors.indicatorAvoid,
    };
  }

  int get score {
    return switch (this) {
      MacroSignalState.verySupportive => 95,
      MacroSignalState.supportive => 82,
      MacroSignalState.stable => 68,
      MacroSignalState.neutral => 52,
      MacroSignalState.caution => 36,
      MacroSignalState.risk => 20,
      MacroSignalState.stress => 8,
    };
  }
}

enum MacroIndicatorId {
  financialConditions,
  creditRisk,
  yieldCurve,
  realYield,
  inflationExpectations,
  volatility,
  fedLiquidity,
  growthCycle,
  dollarPressure,
  marketBreadth,
  economicCalendarRisk,
  putCallRatio,
  consumerExpectationStress,
  sectorRelativeStrength,
  laborMomentum,
  sahmRule,
  moneySupply,
  semiconductorCycle,
  capexCycle,
}

final class MacroDataPoint {
  const MacroDataPoint({required this.date, required this.value});

  final DateTime date;
  final double value;
}

final class MacroSeries {
  MacroSeries({
    required this.id,
    required this.title,
    required List<MacroDataPoint> points,
  }) : points = List.unmodifiable(points);

  final String id;
  final String title;
  final List<MacroDataPoint> points;

  MacroDataPoint? get latest => points.isEmpty ? null : points.last;

  double? valueDaysAgo(int days) {
    final latestPoint = latest;
    if (latestPoint == null) return null;
    final cutoff = latestPoint.date.subtract(Duration(days: days));
    for (var index = points.length - 1; index >= 0; index--) {
      final point = points[index];
      if (!point.date.isAfter(cutoff)) return point.value;
    }
    return points.first.value;
  }
}

final class MacroCalendarEvent {
  const MacroCalendarEvent({
    required this.title,
    required this.date,
    required this.source,
    this.importance = 1,
  });

  final String title;
  final DateTime date;
  final String source;
  final int importance;
}

final class MacroPutCallRatioSnapshot {
  const MacroPutCallRatioSnapshot({
    required this.ratio,
    required this.date,
    required this.source,
  });

  final double ratio;
  final DateTime date;
  final String source;
}

final class MacroIndicatorStatus {
  MacroIndicatorStatus({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.state,
    required this.valueLabel,
    required this.updatedAt,
    required List<String> detailLines,
    this.isAvailable = true,
    Map<String, double> metrics = const {},
    CompactCardDecision? compactDecision,
  }) : detailLines = List.unmodifiable(detailLines),
       metrics = Map.unmodifiable(metrics),
       _compactDecision = compactDecision;

  factory MacroIndicatorStatus.unavailable({
    required MacroIndicatorId id,
    required String title,
    required String subtitle,
    required String reason,
  }) {
    return MacroIndicatorStatus(
      id: id,
      title: title,
      subtitle: subtitle,
      state: MacroSignalState.neutral,
      valueLabel: '데이터 없음',
      updatedAt: null,
      detailLines: [reason],
      isAvailable: false,
      compactDecision: CompactCardDecision.unavailable(reason: reason),
    );
  }

  final MacroIndicatorId id;
  final String title;
  final String subtitle;
  final MacroSignalState state;
  final String valueLabel;
  final DateTime? updatedAt;
  final List<String> detailLines;
  final bool isAvailable;
  final Map<String, double> metrics;
  final CompactCardDecision? _compactDecision;

  bool get needsAttention =>
      isAvailable &&
      const {
        MacroSignalState.caution,
        MacroSignalState.risk,
        MacroSignalState.stress,
      }.contains(state);

  Color get color => isAvailable ? state.color : AppColors.indicatorUnavailable;

  String get displayLabel => isAvailable ? state.label : '데이터 없음';

  int get score => isAvailable ? state.score : 50;

  CompactCardDecision get compactDecision {
    final decision = _compactDecision;
    if (decision != null) return decision;
    if (!isAvailable) {
      return CompactCardDecision.unavailable(
        reason: detailLines.isEmpty ? '데이터 없음' : detailLines.first,
      );
    }
    final compactQualityScore = _compactMacroQualityScore(metrics);
    final compactRiskScore = _compactMacroRiskScore(metrics);
    return CompactCardDecision.available(
      stateOrScore: '$score점 · ${state.label}',
      primaryValue: valueLabel,
      confirmationValue:
          compactQualityScore ??
          (detailLines.isEmpty ? state.label : detailLines.first),
      blockerRiskValue:
          compactRiskScore ??
          (detailLines.length < 2 ? '특이사항 없음' : detailLines[1]),
      freshnessAvailabilityLabel: _formatCompactDate(updatedAt),
    );
  }
}

const _compactMacroQualityKeys = [
  'nfciQualityScore',
  'highYieldOasQualityScore',
  'yieldCurveQualityScore',
  'realYieldQualityScore',
  'breakeven10yQualityScore',
  'breakeven5yQualityScore',
  'vixQualityScore',
  'fedLiquidityQualityScore',
  'cfnaiMa3QualityScore',
  'broadDollarQualityScore',
  'marketBreadthQualityScore',
  'economicCalendarQualityScore',
  'putCallQualityScore',
  'consumerExpectationQualityScore',
  'sectorRelativeQualityScore',
  'laborMomentumQualityScore',
  'sahmRuleQualityScore',
  'moneySupplyQualityScore',
  'semiconductorCycleQualityScore',
  'capexCycleQualityScore',
];

const _compactMacroRiskKeys = [
  'nfciStressIntensityScore',
  'highYieldOasStressIntensityScore',
  'yieldCurveRecessionPressureScore',
  'realYieldDiscountRatePressureScore',
  'breakeven10yTailRiskScore',
  'breakeven10yReaccelerationPressureScore',
  'vixShockIntensityScore',
  'vixRegimePressureScore',
  'fedLiquidityStressIntensityScore',
  'cfnaiMa3DownturnPressureScore',
  'broadDollarStressPressureScore',
  'marketBreadthFragilityScore',
  'economicCalendarRiskScore',
  'putCallRiskScore',
  'consumerExpectationStressScore',
  'sectorRelativeConcentrationRiskScore',
  'laborMomentumStressIntensityScore',
  'sahmRuleStressIntensityScore',
  'moneySupplyContractionPressureScore',
  'semiconductorCycleDownturnPressureScore',
  'capexCycleDownturnPressureScore',
];

String? _compactMacroQualityScore(Map<String, double> metrics) {
  final score = _firstFiniteMetric(metrics, _compactMacroQualityKeys);
  if (score == null) return null;
  return '품질 ${_formatCompactScore(score)}점';
}

String? _compactMacroRiskScore(Map<String, double> metrics) {
  final score = _firstFiniteMetric(metrics, _compactMacroRiskKeys);
  if (score == null) return null;
  return '위험 ${_formatCompactScore(score)}점';
}

double? _firstFiniteMetric(Map<String, double> metrics, List<String> keys) {
  for (final key in keys) {
    final value = metrics[key];
    if (value != null && value.isFinite) return value;
  }
  return null;
}

String _formatCompactScore(double value) {
  return value.round().clamp(0, 100).toString();
}

String _formatCompactDate(DateTime? date) {
  if (date == null) return '데이터 없음';
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

final class MacroDashboardSnapshot {
  MacroDashboardSnapshot({
    required List<MacroIndicatorStatus> statuses,
    required this.fetchedAt,
    required this.sourceLabel,
    this.fredConfigured = true,
    List<MacroDataPoint>? growthCyclePoints,
  }) : statuses = List.unmodifiable(statuses),
       growthCyclePoints = growthCyclePoints == null
           ? null
           : List.unmodifiable(growthCyclePoints);

  final List<MacroIndicatorStatus> statuses;
  final DateTime fetchedAt;
  final String sourceLabel;

  /// 경기 사이클(CFNAI/CFNAIMA3) 상세 모달의 레짐 셰이딩 차트용 원시
  /// 시계열. `growthCycleEffectiveSeries`가 판정에 쓰는 것과 같은 계열이며,
  /// 판정 로직에는 관여하지 않는 report-only 시각화 전용 데이터다.
  final List<MacroDataPoint>? growthCyclePoints;

  /// FRED API 키가 설정되어 거시 데이터가 실제로 조회되었는지 여부.
  /// false면 statuses가 FRED 계열 지표를 채우지 못한 채 비어 있을 수 있다.
  final bool fredConfigured;

  bool get hasScorableStatuses => statuses.any((status) => status.isAvailable);

  int? get riskScore {
    final scorableStatuses = statuses
        .where((status) => status.isAvailable)
        .toList(growable: false);
    if (scorableStatuses.isEmpty) return null;
    final total = scorableStatuses.fold<int>(
      0,
      (sum, status) => sum + status.score,
    );
    return (total / scorableStatuses.length).round().clamp(0, 100);
  }

  MacroSignalState? get overallState {
    final score = riskScore;
    if (score == null) return null;
    if (score >= 90) return MacroSignalState.verySupportive;
    if (score >= 76) return MacroSignalState.supportive;
    if (score >= 62) return MacroSignalState.stable;
    if (score >= 46) return MacroSignalState.neutral;
    if (score >= 30) return MacroSignalState.caution;
    if (score >= 15) return MacroSignalState.risk;
    return MacroSignalState.stress;
  }
}
