/// 전략별 성과 집계·σ_i 갱신·성과 틸트(§11, REQ-080~084) — 순수 함수.
///
/// I/O 없음. 저장은 호출자(provider/store) 몫이다. 수익률 이력은 전략별로
/// 최대 [performanceWindowDays](90일)만 보관하며, σ_i는 그중 최근 60거래일
/// (REQ-081)을, 틸트는 90일 전체(REQ-082)를 사용한다.
library;

import 'dart:math' as math;

import 'bigloop_models.dart';

/// 성과 이력 보관 상한(틸트가 요구하는 90일 창).
const int performanceWindowDays = 90;

/// σ_i 계산에 쓰는 최근 창(REQ-081).
const int sigmaWindowDays = 60;

/// σ_i·틸트 산정에 필요한 최소 표본 수. 미만이면 시드/중립으로 폴백한다.
const int performanceMinSamples = 20;

/// 틸트 배수의 클램프 범위(REQ-082).
const double tiltMultiplierMin = 0.8;
const double tiltMultiplierMax = 1.2;

/// 틸트 지수평활 반감기(운영일 기준, REQ-082).
const int tiltHalfLifeDays = 90;

/// [history]에 [newReturn]을 덧붙이고 [performanceWindowDays]를 넘는 오래된
/// 항목을 버린다. [newReturn]이 비유한이면(REQ-084 유사 fail-closed) 이력을
/// 바꾸지 않고 그대로 반환한다 — 손상된 하루 표본이 이후 60/90일 창 전체를
/// 오염시키는 것을 막는다.
List<double> appendDailyReturn(
  List<double> history,
  double newReturn, {
  int maxWindow = performanceWindowDays,
}) {
  if (!newReturn.isFinite) return history;
  final next = [...history, newReturn];
  if (next.length <= maxWindow) return next;
  return next.sublist(next.length - maxWindow);
}

/// σ_i(연환산 실현변동성). 최근 [sigmaWindowDays] 표본 중 유효(유한) 표본이
/// [performanceMinSamples] 미만이면 [seedSigma]를 그대로 쓴다(REQ-081). 계산
/// 결과가 비정상(0 이하·비유한)이어도 seedSigma로 폴백한다(REQ-084 정신 —
/// 손상된 산출값으로 배분을 왜곡하지 않는다).
double computeRealizedSigma({
  required List<double> dailyReturns,
  required double seedSigma,
}) {
  final window = dailyReturns.length <= sigmaWindowDays
      ? dailyReturns
      : dailyReturns.sublist(dailyReturns.length - sigmaWindowDays);
  final valid = window.where((r) => r.isFinite).toList();
  if (valid.length < performanceMinSamples) return seedSigma;

  final mean = valid.reduce((a, b) => a + b) / valid.length;
  final variance =
      valid.fold<double>(0.0, (s, r) => s + (r - mean) * (r - mean)) /
      (valid.length - 1);
  final dailySigma = math.sqrt(variance);
  final annualized = dailySigma * math.sqrt(252);
  // 상수(무변동) 수익률은 이론상 분산 0이지만 부동소수점 뺄셈 잔차로 아주
  // 작은 양수가 나올 수 있다(예: 1e-17 수준). 이런 "잡음 수준" 변동성은
  // 실질적으로 변동이 없다는 뜻이므로 시드로 폴백한다.
  if (!annualized.isFinite || annualized <= 1e-8) return seedSigma;
  return annualized;
}

/// 위험조정성과(평균/표준편차, 90일 창). 표본 부족·비정상이면 null —
/// 틸트 순위 산정에서 제외된다.
double? _riskAdjustedScore(List<double> dailyReturns) {
  final window = dailyReturns.length <= performanceWindowDays
      ? dailyReturns
      : dailyReturns.sublist(dailyReturns.length - performanceWindowDays);
  final valid = window.where((r) => r.isFinite).toList();
  if (valid.length < performanceMinSamples) return null;

  final mean = valid.reduce((a, b) => a + b) / valid.length;
  final variance =
      valid.fold<double>(0.0, (s, r) => s + (r - mean) * (r - mean)) /
      (valid.length - 1);
  final stdev = math.sqrt(variance);
  if (!stdev.isFinite || stdev <= 0) return null;
  final score = mean / stdev;
  return score.isFinite ? score : null;
}

/// 틸트 대상 전략들의 목표 배수(REQ-082 전반부 — 지수평활 전 원시 목표).
///
/// [tiltEnabledIds] 중 위험조정성과가 산정 가능한(표본 충분) 전략만 상대
/// 순위를 매겨 [tiltMultiplierMin, tiltMultiplierMax]에 선형 매핑한다.
/// 비교 대상이 2개 미만(전략 1개 이하)이면 순위 자체가 무의미하므로 전원
/// 목표 1.0(중립)을 반환한다 — "승자독식"을 피하고 임의 극단값을 방지한다
/// (§3 총평 "완만한 틸트"). 표본이 부족해 점수를 못 낸 전략은 결과 맵에서
/// 아예 빠진다(호출자가 target=null로 간주해 중립로 감쇠시킨다).
Map<String, double> computeTiltTargets({
  required Map<String, List<double>> returnsByStrategy,
  required Set<String> tiltEnabledIds,
}) {
  final scored = <String, double>{};
  for (final id in tiltEnabledIds) {
    final score = _riskAdjustedScore(returnsByStrategy[id] ?? const []);
    if (score != null) scored[id] = score;
  }
  if (scored.length < 2) {
    return {for (final id in scored.keys) id: 1.0};
  }

  final ranked = scored.keys.toList()
    ..sort((a, b) => scored[a]!.compareTo(scored[b]!));
  final n = ranked.length;
  return {
    for (var i = 0; i < n; i++)
      ranked[i]:
          tiltMultiplierMin +
          (i / (n - 1)) * (tiltMultiplierMax - tiltMultiplierMin),
  };
}

/// 지수평활 1스텝(운영일 1일 경과 가정). [target]이 null이면(비활성·표본부족)
/// 중립(1.0)을 목표로 감쇠시켜, 틸트를 끄거나 데이터가 끊기면 서서히 원위치로
/// 돌아오게 한다. 결과는 항상 [tiltMultiplierMin, tiltMultiplierMax]로 클램프.
double smoothTiltMultiplier({
  required double previous,
  required double? target,
  int halfLifeDays = tiltHalfLifeDays,
}) {
  final effectiveTarget = target ?? 1.0;
  final alpha = 1 - math.pow(0.5, 1 / halfLifeDays);
  final next = previous + (effectiveTarget - previous) * alpha;
  return next.clamp(tiltMultiplierMin, tiltMultiplierMax);
}

/// [budgets] 중 `tiltEnabled`인 항목에만 [multiplierByStrategy]의 배수를 곱한다
/// (REQ-082 후반부). tiltEnabled가 아니거나 배수가 없는 전략은 원래 budget을
/// 그대로 유지한다. **여기서는 정규화하지 않는다** — 위험 루프 예산의 단일
/// 정규화 지점은 allocation_policy.dart의 computeAllocationPlan 내부다
/// (REQ-003). 이 함수의 결과를 그대로 computeAllocationPlan에 넘기면 그 안의
/// 정규화가 처리한다.
List<RiskBudget> applyTilt(
  List<RiskBudget> budgets,
  Map<String, double> multiplierByStrategy,
) {
  return [
    for (final b in budgets)
      if (b.tiltEnabled && multiplierByStrategy.containsKey(b.strategyId))
        RiskBudget(
          strategyId: b.strategyId,
          budget: b.budget * multiplierByStrategy[b.strategyId]!,
          tiltEnabled: b.tiltEnabled,
        )
      else
        b,
  ];
}
