/// AllocationPlan 수명주기(§8) — 순수 함수만. I/O 없음, DateTime.now() 금지
/// (모든 시각은 호출자가 주입한다).
library;

import 'allocation_policy.dart' show bondStrategyId;
import 'bigloop_models.dart';
import '../../core/time.dart';
import '../dongpa/dongpa_sell_logic.dart' show isTradingDay;
import '../nyse/nyse_calendar_store.dart';

/// PlanThrottle(§5.4) 재승인 잠금 기간(REQ-019).
const Duration planThrottleDuration = Duration(days: 7);

/// proposed 플랜이 만료로 전이되는 운영일 경과(REQ-054).
const int planExpiryOperatingDays = 3;

/// REQ-050: [current]가 proposed 상태이고 [candidate]와 inputsHash가 같으면
/// 재제안을 생략해야 한다는 판단에 쓰인다. current가 없거나 proposed가 아니면
/// (이미 결정됐거나 없음) 항상 false — 재제안 생략 대상이 아니다.
bool isSamePlanInputs(AllocationPlan? current, AllocationPlan candidate) {
  if (current == null) return false;
  if (current.verdict != AllocationVerdict.proposed) return false;
  return current.inputsHash == candidate.inputsHash;
}

/// 위험 루프(bond_sgov 제외) notional 합이 감소하는 방향이면 true(§5.4 스로틀
/// 면제 판정, REQ-019).
bool isRiskReducing(AllocationPlan plan) {
  double targetSum = 0.0;
  double currentSum = 0.0;
  for (final a in plan.allocations) {
    if (a.strategyId == bondStrategyId) continue;
    targetSum += a.targetNotional;
    currentSum += a.currentNotional;
  }
  return targetSum < currentSum;
}

/// 승인 가능 여부 판정 결과(§8.2/§5.4).
sealed class ApprovalCheck {
  const ApprovalCheck();
}

class ApprovalAllowed extends ApprovalCheck {
  const ApprovalAllowed();
}

class ApprovalDenied extends ApprovalCheck {
  const ApprovalDenied(this.reason);

  final String reason;
}

/// 승인 가능 여부: (a) REQ-056 동시성 — 재계산한 inputsHash가 plan의 것과 다르면
/// 거부(입력이 변경되어 재제안 필요). (b) REQ-019 스로틀 — 직전 승인 후 7일 이내면
/// 거부(단 [isRiskReducing]이면 면제). (c) 그 외 허용.
ApprovalCheck canApprove({
  required AllocationPlan plan,
  required String recomputedInputsHash,
  required DateTime? lastApprovedAt,
  required DateTime now,
}) {
  if (plan.verdict != AllocationVerdict.proposed) {
    return const ApprovalDenied('이미 결정되었거나 만료된 플랜입니다. 새 제안을 확인하세요.');
  }
  if (now.isBefore(plan.asOf)) {
    return const ApprovalDenied('제안 시각보다 현재 시각이 이전입니다. 시각과 제안을 다시 확인하세요.');
  }
  final elapsed = planOperatingDaysElapsed(plan.asOf, now);
  if (elapsed == null || isExpired(plan: plan, operatingDaysElapsed: elapsed)) {
    return const ApprovalDenied(
      '제안의 유효 거래일이 지났거나 달력을 확인할 수 없습니다. 새 제안을 확인하세요.',
    );
  }
  if (recomputedInputsHash != plan.inputsHash) {
    return const ApprovalDenied('입력이 변경되어 재제안 필요');
  }
  if (lastApprovedAt != null &&
      now.difference(lastApprovedAt) < planThrottleDuration &&
      !isRiskReducing(plan)) {
    return const ApprovalDenied('직전 승인 후 7일 이내 재승인 잠금(PlanThrottle)');
  }
  return const ApprovalAllowed();
}

/// ET civil dates and the existing exchange calendar; stop once expired.
int? planOperatingDaysElapsed(DateTime proposedAt, DateTime now) {
  final start = toEt(proposedAt), end = toEt(now);
  if (start.year < 2024 || end.year > NyseCalendarStore.lastCoveredYear) {
    return null;
  }
  var day = DateTime(start.year, start.month, start.day);
  final through = DateTime(end.year, end.month, end.day);
  var elapsed = 0;
  final holidays = NyseCalendarStore.holidays;
  while (day.isBefore(through) && elapsed < planExpiryOperatingDays) {
    day = DateTime(day.year, day.month, day.day + 1);
    if (isTradingDay(day, holidays)) elapsed++;
  }
  return elapsed;
}

/// REQ-054: proposed 상태이고 운영일 경과가 3일 이상이면 만료.
bool isExpired({
  required AllocationPlan plan,
  required int operatingDaysElapsed,
}) {
  if (plan.verdict != AllocationVerdict.proposed) return false;
  return operatingDaysElapsed >= planExpiryOperatingDays;
}

/// verdict·decidedAt만 바뀐 사본.
AllocationPlan markDecided(
  AllocationPlan plan, {
  required AllocationVerdict verdict,
  required DateTime decidedAt,
}) => plan.copyWith(verdict: verdict, decidedAt: decidedAt);
