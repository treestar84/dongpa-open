/// 큰루프의 상태와 동작. 도메인 순수 함수(allocation_policy/plan_lifecycle/plan_apply/
/// drawdown_gate)와 영속 저장소([BigLoopStore])를 조립해 UI([BigLoopCard])가
/// 소비할 상태·액션을 제공한다.
///
/// P1 게이트(§16): (1) 승인 없이는 StrategyAllocation·자본 조정이 절대 바뀌지
/// 않는다 — 다이얼 조정·플랜 제안 자체는 순수 조회/계산이다. (2) 큰루프
/// 비활성([bigloopEnabledProvider] == false)이면 [dongpaStateProvider]에는
/// 항상 빈 capitalAdjustments가 전달되어 기존 동작이 100% 유지된다.
library;

import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/date_format.dart';
import '../core/error.dart';
import '../domain/account/account_evidence.dart';
import 'dongpa_tqqq_provider.dart';
import '../data/bigloop/bigloop_store.dart';
import '../domain/bigloop/advisory_adapter.dart';
import '../domain/bigloop/advisory_scorecard.dart';
import '../domain/bigloop/allocation_policy.dart';
import '../domain/bigloop/asset_universe.dart';
import '../domain/bigloop/bigloop_models.dart';
import '../domain/bigloop/drawdown_gate.dart';
import '../domain/bigloop/performance_stats.dart';
import '../domain/bigloop/plan_lifecycle.dart';
import '../domain/bigloop/market_assessment.dart';
import 'market_allocation_provider.dart';
import '../domain/breakout/breakout_types.dart' show BreakoutState;
import '../domain/broker/broker_types.dart';
import '../domain/dongpa/dongpa_types.dart' show DongpaState;
import '../domain/indicators/indicator_models.dart';
import '../domain/macro/macro_models.dart';
import 'breakout_provider.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';
import 'indicator_provider.dart';
import 'kis_provider.dart';
import 'macro_provider.dart';
import 'regime_provider.dart';

/// selectedBrokerProvider 스코프를 반영한 저장소. strategySettingsStoreProvider와
/// 동일 패턴(lib/providers/dongpa_provider.dart 참조).
final bigLoopStoreProvider = Provider<BigLoopStore>((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return BigLoopStore(
    brokerScope: brokerScope,
    documents: ref.watch(accountPolicyDocumentsProvider),
    registeredBudgets: () async {
      final policy = await ref.read(marketPolicyProvider.future);
      return [
        for (final e in policy.defaultBudgets.entries)
          RiskBudget(strategyId: e.key, budget: e.value),
      ];
    },
  );
});

/// 큰루프 활성 토글(REQ-057). 기본 false — 비활성이 안전 기본 상태다.
final bigloopEnabledProvider = FutureProvider<bool>((ref) async {
  return ref.watch(bigLoopStoreProvider).loadEnabled();
});

/// 공격성 다이얼. 저장값이 없으면 기본 30(§0 DEC-1 "권장 보수 기본")을 'user'
/// 주체로 채워 반환한다(REQ-001 로드 실패 시 안전 기본).
final bigloopDialProvider = FutureProvider<AggressivenessDial>((ref) async {
  final loaded = await ref.watch(bigLoopStoreProvider).loadDial();
  if (loaded != null) return loaded;
  return AggressivenessDial(
    value: 30,
    updatedAt: ref.watch(dongpaNowProvider),
    updatedBy: 'user',
  );
});

/// 위험 루프 리스크 예산(REQ-003). 저장값이 없으면 store가 이미 기본 예산으로
/// 폴백한다.
final bigloopRiskBudgetsProvider = FutureProvider<List<RiskBudget>>((
  ref,
) async {
  return ref.watch(bigLoopStoreProvider).loadRiskBudgets();
});

final bigloopCurrentPlanProvider = FutureProvider<AllocationPlan?>((ref) async {
  return ref.watch(bigLoopStoreProvider).loadCurrentPlan();
});

final bigloopPlanHistoryProvider = FutureProvider<List<AllocationPlan>>((
  ref,
) async {
  return ref.watch(bigLoopStoreProvider).loadPlanHistory();
});

/// 다이얼 변경 이력(운용 탭 "최근 의사결정" 타임라인용). 저장값이 없으면 빈
/// 목록(REQ-084와 동일한 손상/부재 폴백 관례).
final bigloopDialHistoryProvider = FutureProvider<List<DialChangeRecord>>((
  ref,
) async {
  return ref.watch(bigLoopStoreProvider).loadDialHistory();
});

/// 계좌 총자산(§8.3 "계좌 총자산 스냅샷") — 현금 + 평가액. 스냅샷이 없거나
/// 손상(비유한·0 이하)이면 null(REQ-014 fail-closed의 입력 신호).
final bigLoopTotalCapitalProvider = FutureProvider<double?>((ref) async {
  final snapshot = await ref.watch(accountSnapshotProvider.future);
  if (snapshot == null ||
      !ref.watch(accountEvidenceFreshProvider(snapshot.fetchedAt))) {
    return null;
  }
  return verifiedAccountCapital(snapshot, ref.watch(orderClockProvider)());
});

/// DrawdownGate 레코드(상태 + 마지막 적용일, §16 P3 실계좌 연동). 저장값이
/// 없으면 검증한 총자산으로 시작한다. 조회 실패는 보류하고, 악화는 즉시
/// 반영하며 회복은 ET 운영일당 한 번만 인정한다.
final bigloopDrawdownRecordProvider = FutureProvider<DrawdownGateRecord>((
  ref,
) async {
  final store = ref.watch(bigLoopStoreProvider);
  final totalCapital = await ref.watch(bigLoopTotalCapitalProvider.future);
  final now = ref.watch(orderClockProvider)();

  if (totalCapital == null) {
    throw const BusinessError('신선하고 완전한 계좌 조회가 필요합니다. 낙폭 기준을 초기화하지 않습니다.');
  }

  return store.observeDrawdown(totalCapital, now);
});

/// [bigloopDrawdownRecordProvider]의 상태만 노출하는 하위호환 표면 — 기존
/// bigloop_card.dart·플랜 계산 호출부는 그대로 이 provider를 쓴다.
final bigloopDrawdownStateProvider = FutureProvider<DrawdownGateState>((
  ref,
) async {
  final record = await ref.watch(bigloopDrawdownRecordProvider.future);
  return record.state;
});

/// 전략별 성과 이력·틸트 배수(§11). 손상 파일은 store가 이미 빈 맵으로
/// 폴백한다(REQ-084 — σ_i는 시드로, 틸트는 자동 중립으로 자연 수렴).
final bigloopPerfStatsProvider =
    FutureProvider<Map<String, StrategyPerformanceStats>>((ref) async {
      return ref.watch(bigLoopStoreProvider).loadPerfStats();
    });

/// 운영 정책에 변동성 기준이 등록된 전략만 실제 성과 또는 등록 시드를 사용한다.
final bigloopSigmaByStrategyProvider = FutureProvider<Map<String, double>>((
  ref,
) async {
  final catalog = ref.watch(marketPolicyProvider.future);
  final perfStats = await ref.watch(bigloopPerfStatsProvider.future);
  final seeds = (await catalog).seedVolatility;
  return {
    for (final entry in seeds.entries)
      entry.key: computeRealizedSigma(
        dailyReturns: perfStats[entry.key]?.dailyReturns ?? const [],
        seedSigma: entry.value,
      ),
  };
});

/// REQ-083 감사용 임시 큐 — tiltEnabled on/off 전환 시 UI가 여기 사유 문장을
/// 쌓아두면, 가장 가까운 다음 [proposeBigloopPlan] 호출이 그 문장들을
/// rationale에 옮겨 담고 큐를 비운다(별도 로그 파일을 새로 만들지 않는다).
final bigloopPendingRationaleProvider = StateProvider<List<String>>(
  (ref) => [],
);

String _planIdSeed(DateTime now) {
  final hh = now.hour.toString().padLeft(2, '0');
  final mm = now.minute.toString().padLeft(2, '0');
  final ss = now.second.toString().padLeft(2, '0');
  final random = Random.secure();
  final nonce = List.generate(
    2,
    (_) => random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ).join();
  return 'plan-${dateCompact(now)}-$hh$mm$ss-$nonce';
}

/// 현재 저장된 입력(다이얼·예산·자본·Gate·전략 상태)으로 [AllocationPlan]을
/// 제안한다. totalCapital을 얻을 수 없으면(REQ-014) 플랜 자체를 만들지 않고
/// null을 반환한다 — 호출자(UI)는 사유를 별도로 표시해야 한다. 기존 current가
/// proposed이고 동일 입력이면 재계산 없이 그대로 재사용한다(REQ-050).
Future<AllocationPlan?> proposeBigloopPlan(Ref ref) async {
  final totalCapital = await ref.watch(bigLoopTotalCapitalProvider.future);
  if (totalCapital == null) return null;

  final dial = await ref.watch(bigloopDialProvider.future);
  final riskBudgets = await ref.watch(bigloopRiskBudgetsProvider.future);
  final perfStats = await ref.watch(bigloopPerfStatsProvider.future);
  final sigmaByStrategy = await ref.watch(
    bigloopSigmaByStrategyProvider.future,
  );
  final runStates = await ref.watch(strategyRunStatesProvider.future);
  final allocations = await ref.watch(strategyAllocationsProvider.future);
  final drawdownState = await ref.watch(bigloopDrawdownStateProvider.future);
  final current = await ref.watch(bigloopCurrentPlanProvider.future);
  final now = ref.watch(orderClockProvider)();

  final runModeByStrategy = {for (final s in runStates) s.strategyId: s.mode};
  final currentNotionalByStrategy = {
    for (final a in allocations) a.strategyId: a.maxNotional,
  };
  final tiltedBudgets = applyTilt(riskBudgets, {
    for (final entry in perfStats.entries)
      entry.key: entry.value.tiltMultiplier,
  });

  // 국면 방어분배 입력. 레짐 미확정이면
  // 조회 실패 시 제안을 보류한다. 불확실성은 중립 국면이 아니다.
  var regimeLevel = 'neutral';
  try {
    final decision = await ref.watch(regimeDecisionProvider.future);
    regimeLevel = decision.level.name;
  } catch (_) {
    throw const BusinessError('시장 국면 조회가 불완전합니다. 다시 조회하세요.');
  }

  final staged = ref.watch(stagedMarketReviewProvider);
  final marketReview = staged == null
      ? null
      : await ref.watch(validatedMarketReviewProvider.future);
  final candidate = computeAllocationPlan(
    marketReview: marketReview,
    dial: dial.value,
    riskBudgets: tiltedBudgets,
    sigmaByStrategy: sigmaByStrategy,
    totalCapital: totalCapital,
    drawdownFactor: drawdownState.level.factor,
    currentNotionalByStrategy: currentNotionalByStrategy,
    runModeByStrategy: runModeByStrategy,
    asOf: now,
    planIdSeed: _planIdSeed(now),
    regimeLevel: regimeLevel,
    verifiedDefenseSymbols: verifiedDefenseStrategyIds,
  );
  if (candidate == null && staged != null) {
    throw const BusinessError('분석 시점·전략 목록·위험 예산을 확인하고 새 제안을 만드세요.');
  }
  if (candidate == null) return null;

  if (current != null &&
      isSamePlanInputs(current, candidate) &&
      (planOperatingDaysElapsed(current.asOf, now) ?? planExpiryOperatingDays) <
          planExpiryOperatingDays) {
    return current;
  }

  final pendingRationale = ref.read(bigloopPendingRationaleProvider);
  if (pendingRationale.isEmpty) return candidate;

  ref.read(bigloopPendingRationaleProvider.notifier).state = [];
  return AllocationPlan(
    planId: candidate.planId,
    asOf: candidate.asOf,
    dialValue: candidate.dialValue,
    sigmaTarget: candidate.sigmaTarget,
    drawdownFactor: candidate.drawdownFactor,
    totalCapital: candidate.totalCapital,
    allocations: candidate.allocations,
    instrumentWeights: candidate.instrumentWeights,
    archivedMarketDecision: candidate.archivedMarketDecision,
    rationale: [...candidate.rationale, ...pendingRationale],
    verdict: candidate.verdict,
    decidedAt: candidate.decidedAt,
    inputsHash: candidate.inputsHash,
  );
}

/// 큰루프 플랜 승인/거부 결과. UI가 사유를 표시할 수 있게 승인 실패도 값으로
/// 반환한다(예외를 던지지 않음).
sealed class BigloopDecisionResult {
  const BigloopDecisionResult();
}

class BigloopDecisionApplied extends BigloopDecisionResult {
  const BigloopDecisionApplied(this.plan);
  final AllocationPlan plan;
}

class BigloopDecisionDenied extends BigloopDecisionResult {
  const BigloopDecisionDenied(this.reason);
  final String reason;
}

/// Freeze the visible input generations. Switching accounts/settings while an
/// async approval is preparing must revoke that approval, even with equal totals.
Future<void> Function() _captureDecisionContext(
  WidgetRef ref,
  AllocationPlan displayed, {
  required bool checkHalt,
}) {
  final review = checkHalt ? ref.read(stagedMarketReviewProvider) : null;
  final readers = <Object? Function()>[
    () => ref.read(bigloopProposedPlanProvider.future),
    () => ref.read(stagedMarketReviewProvider),
    if (review != null) ...[
      () => ref.read(orderAccountScopeProvider.future),
      () => ref.read(marketModelConnectionProvider.future),
      () => ref.read(marketEvidenceProvider.future),
    ],
    () => ref.read(selectedBrokerProvider),
    () => ref.read(bigLoopStoreProvider),
    () => ref.read(bigloopEnabledProvider.future),
    () => ref.read(strategySettingsStoreProvider),
    () => ref.read(accountSnapshotProvider.future),
    () => ref.read(bigloopDialProvider.future),
    () => ref.read(bigloopRiskBudgetsProvider.future),
    () => ref.read(bigloopPerfStatsProvider.future),
    () => ref.read(bigloopSigmaByStrategyProvider.future),
    () => ref.read(strategyRunStatesProvider.future),
    () => ref.read(strategyAllocationsProvider.future),
    () => ref.read(bigloopDrawdownStateProvider.future),
    () => ref.read(regimeDecisionProvider.future),
  ];
  final values = readers.map((read) => read()).toList();
  void check() {
    if (!ref.context.mounted) throw const BusinessError('배분 화면이 닫혔습니다.');
    final latest = ref.read(bigloopProposedPlanProvider);
    if (latest.isLoading || latest.asData?.value?.planId != displayed.planId) {
      throw const BusinessError('화면의 제안이 갱신되었습니다. 새 제안을 확인하세요.');
    }
    for (var i = 0; i < readers.length; i++) {
      if (!identical(values[i], readers[i]())) {
        throw const BusinessError('계좌 또는 정책 입력이 변경되었습니다. 새 제안을 확인하세요.');
      }
    }
  }

  return () async {
    check();
    if (review != null) {
      final verified = await ref.read(validatedMarketReviewProvider.future);
      if (!identical(verified, review.assessment) ||
          !review.assessment.evidence.validAt(ref.read(orderClockProvider)())) {
        throw const BusinessError('AI 배분 근거가 만료되거나 변경되었습니다. 다시 분석하세요.');
      }
    }
    if (checkHalt && await ref.read(haltSwitchProvider).isTripped()) {
      throw const BusinessError('HALT 상태에서는 큰루프 플랜을 승인할 수 없습니다.');
    }
    if (checkHalt) {
      final snapshot = await ref.read(accountSnapshotProvider.future);
      if (verifiedAccountCapital(snapshot, ref.read(orderClockProvider)()) ==
          null) {
        throw const BusinessError('계좌 조회가 만료되었거나 불완전합니다. 새로 조회하고 승인하세요.');
      }
    }
    check();
    if (review != null &&
        !review.assessment.evidence.validAt(ref.read(orderClockProvider)())) {
      throw const BusinessError('AI 배분 근거가 만료되었습니다. 다시 분석하세요.');
    }
  };
}

/// [plan] 승인(§8): (a) HALT 체크, (b) 동시성·스로틀 재검([canApprove]),
/// (c) 통과 시 결정 기록 → StrategyAllocation 반영 → dongpa 자본 조정 기록 →
/// 관련 provider invalidate. 거부되면 아무 파일도 바뀌지 않는다(P1 게이트).
Future<BigloopDecisionResult> approveBigloopPlan(
  WidgetRef ref,
  AllocationPlan plan,
) async {
  final store = ref.read(bigLoopStoreProvider);
  final initialReview = ref.read(stagedMarketReviewProvider);
  final validateContext = _captureDecisionContext(ref, plan, checkHalt: true);
  if (!await ref.read(bigloopEnabledProvider.future)) {
    return const BigloopDecisionDenied('큰루프를 활성화한 뒤 새 제안을 확인하세요.');
  }
  final halted = await ref.read(haltTrippedProvider.future);
  if (halted) {
    return const BigloopDecisionDenied('HALT 발동 중에는 큰루프 플랜을 승인할 수 없습니다');
  }

  final totalCapital = verifiedAccountCapital(
    await ref.read(accountSnapshotProvider.future),
    ref.read(orderClockProvider)(),
  );
  if (totalCapital == null) {
    return const BigloopDecisionDenied('계좌 스냅샷을 확인할 수 없어 승인할 수 없습니다');
  }

  final now = ref.read(orderClockProvider)();
  final dial = await ref.read(bigloopDialProvider.future);
  final riskBudgets = await ref.read(bigloopRiskBudgetsProvider.future);
  final perfStats = await ref.read(bigloopPerfStatsProvider.future);
  final sigmaByStrategy = await ref.read(bigloopSigmaByStrategyProvider.future);
  final runStates = await ref.read(strategyRunStatesProvider.future);
  final allocations = await ref.read(strategyAllocationsProvider.future);
  final drawdownState = await ref.read(bigloopDrawdownStateProvider.future);
  final history = await ref.read(bigloopPlanHistoryProvider.future);

  final runModeByStrategy = {for (final s in runStates) s.strategyId: s.mode};
  final currentNotionalByStrategy = {
    for (final a in allocations) a.strategyId: a.maxNotional,
  };
  final tiltedBudgets = applyTilt(riskBudgets, {
    for (final entry in perfStats.entries)
      entry.key: entry.value.tiltMultiplier,
  });

  // §8.2 동시성 검사(REQ-056)는 승인 대상 plan과 "지금 다시 계산하면 같은
  // 입력인가"를 inputsHash로 비교한다 — bigloopProposedPlanProvider의 후보
  // 계산(위 candidate)과 반드시 동일한 regimeLevel/verifiedDefenseSymbols
  // 조회 방식을 써야 한다. 다르면 국면 입력만 달라져도 매 승인이 "입력 변경"
  // 으로 오판되어 거부된다.
  var regimeLevel = 'neutral';
  try {
    final decision = await ref.read(regimeDecisionProvider.future);
    regimeLevel = decision.level.name;
  } catch (_) {
    return const BigloopDecisionDenied('시장 국면 조회가 불완전합니다. 다시 조회하세요.');
  }

  MarketAssessment? marketReview;
  if (ref.read(stagedMarketReviewProvider) != null) {
    try {
      marketReview = await ref.read(validatedMarketReviewProvider.future);
    } catch (_) {
      return const BigloopDecisionDenied(
        '계좌·시장 자료·AI 연결 또는 유효 시간이 변경되었습니다. 새 제안을 확인하세요.',
      );
    }
  }
  final recomputed = computeAllocationPlan(
    marketReview: marketReview,
    dial: dial.value,
    riskBudgets: tiltedBudgets,
    sigmaByStrategy: sigmaByStrategy,
    totalCapital: totalCapital,
    drawdownFactor: drawdownState.level.factor,
    currentNotionalByStrategy: currentNotionalByStrategy,
    runModeByStrategy: runModeByStrategy,
    asOf: now,
    planIdSeed: plan.planId,
    regimeLevel: regimeLevel,
    verifiedDefenseSymbols: verifiedDefenseStrategyIds,
  );
  if (recomputed == null) {
    return const BigloopDecisionDenied('현재 입력으로는 플랜을 재계산할 수 없습니다');
  }
  if (!const DeepCollectionEquality().equals(
        plan.allocations.map((a) => a.toJson()).toList(),
        recomputed.allocations.map((a) => a.toJson()).toList(),
      ) ||
      !const MapEquality<String, double>().equals(
        plan.instrumentWeights,
        recomputed.instrumentWeights,
      ) ||
      plan.archivedMarketDecision != recomputed.archivedMarketDecision ||
      plan.totalCapital != recomputed.totalCapital ||
      plan.dialValue != recomputed.dialValue ||
      plan.sigmaTarget != recomputed.sigmaTarget ||
      plan.drawdownFactor != recomputed.drawdownFactor) {
    return const BigloopDecisionDenied('제안 금액과 현재 계산 결과가 다릅니다. 새 제안을 확인하세요.');
  }

  if (marketReview != null &&
      !const ListEquality<String>().equals(
        plan.rationale.take(recomputed.rationale.length).toList(),
        recomputed.rationale,
      )) {
    return const BigloopDecisionDenied('시황 근거와 배분 설명이 달라졌습니다. 새 제안을 확인하세요.');
  }

  final lastApprovedAt = history
      .where(
        (p) => p.verdict == AllocationVerdict.approved && p.decidedAt != null,
      )
      .map((p) => p.decidedAt!)
      .fold<DateTime?>(
        null,
        (best, at) => best == null || at.isAfter(best) ? at : best,
      );

  final check = canApprove(
    plan: plan,
    recomputedInputsHash: recomputed.inputsHash,
    lastApprovedAt: lastApprovedAt,
    now: now,
  );
  if (check is ApprovalDenied) {
    return BigloopDecisionDenied(check.reason);
  }

  late AllocationPlan decided;
  try {
    decided = await store.commitDecision(
      plan: plan,
      verdict: AllocationVerdict.approved,
      now: now,
      expectedAllocations: allocations,
      validateContext: () async {
        await validateContext();
        final finalCheck = canApprove(
          plan: plan,
          recomputedInputsHash: recomputed.inputsHash,
          lastApprovedAt: lastApprovedAt,
          now: ref.read(orderClockProvider)(),
        );
        if (finalCheck is ApprovalDenied) {
          throw BusinessError(finalCheck.reason);
        }
      },
    );
  } on BusinessError catch (error) {
    return BigloopDecisionDenied(error.message);
  }

  ref.invalidate(bigloopCurrentPlanProvider);
  ref.invalidate(bigloopPlanHistoryProvider);
  ref.invalidate(strategyAllocationsProvider);
  ref.invalidate(dongpaStateProvider);
  ref.invalidate(dongpaTqqqStateProvider);
  if (initialReview != null &&
      identical(ref.read(stagedMarketReviewProvider), initialReview)) {
    ref.read(stagedMarketReviewProvider.notifier).state = null;
  }

  return BigloopDecisionApplied(decided);
}

/// UI가 보여줄 현재 플랜 제안. [proposeBigloopPlan]을 감싸 다이얼·예산·자본·
/// Gate 등 의존 provider가 바뀌면 자동 재계산된다.
final bigloopProposedPlanProvider = FutureProvider.autoDispose<AllocationPlan?>(
  (ref) => proposeBigloopPlan(ref),
);

/// [plan] 거부(§8): 결정만 기록하고 current는 직전 approved로 복원한다(없으면
/// 삭제). **StrategyAllocation·자본 조정은 절대 건드리지 않는다.**
Future<BigloopDecisionResult> rejectBigloopPlan(
  WidgetRef ref,
  AllocationPlan plan,
) async {
  final store = ref.read(bigLoopStoreProvider);
  final initialReview = ref.read(stagedMarketReviewProvider);
  final validateContext = _captureDecisionContext(ref, plan, checkHalt: false);
  late AllocationPlan decided;
  try {
    decided = await store.commitDecision(
      plan: plan,
      verdict: AllocationVerdict.rejected,
      now: ref.read(orderClockProvider)(),
      expectedAllocations: const [],
      validateContext: validateContext,
    );
  } on BusinessError catch (error) {
    return BigloopDecisionDenied(error.message);
  }

  ref.invalidate(bigloopCurrentPlanProvider);
  ref.invalidate(bigloopPlanHistoryProvider);
  if (initialReview != null &&
      identical(ref.read(stagedMarketReviewProvider), initialReview)) {
    ref.read(stagedMarketReviewProvider.notifier).state = null;
  }

  return BigloopDecisionApplied(decided);
}

/// 어드바이저리 스코어카드(§7, REQ-040~047) 의견. 종목·거시 지표를
/// [buildAdvisoryInputs]로 접어 [computeAdvisoryOpinion]에 넘긴다.
///
/// **report-only(REQ-045)**: 이 provider는 어떤 저장소도 쓰지 않고, 값은 UI
/// 표시 전용이다 — 다이얼·플랜에 자동 반영되지 않는다.
///
/// 어느 입력 provider가 throw하면(시세 미조회 등) 그 계열 입력을 빈 목록으로
/// 처리해 판단 보류로 자연 수렴시킨다 — 어드바이저리 실패가 카드 전체를
/// 죽이면 안 된다.
final bigloopAdvisoryProvider = FutureProvider.autoDispose<AdvisoryOpinion>((
  ref,
) async {
  List<IndicatorStatus> indicators = const [];
  try {
    indicators = await ref.watch(selectedIndicatorStatusesProvider.future);
  } catch (_) {
    indicators = const [];
  }

  var macro = MacroDashboardSnapshot(
    statuses: const [],
    fetchedAt: ref.watch(dongpaNowProvider),
    sourceLabel: 'advisory-fallback',
  );
  try {
    macro = await ref.watch(macroDashboardProvider.future);
  } catch (_) {
    // 빈 스냅샷 유지 — 거시 입력 없이 종목만으로 계속 계산.
  }

  var regimeLevel = 'neutral';
  try {
    final decision = await ref.watch(regimeDecisionProvider.future);
    regimeLevel = decision.level.name;
  } catch (_) {
    // 레짐 미확정이면 캡 없는 기본값(neutral)으로 계속 계산.
  }

  final asOf = ref.watch(dongpaNowProvider);
  final inputs = marketReadingInputs(
    indicators: indicators,
    macro: macro,
    asOf: asOf,
  );

  return computeAdvisoryOpinion(
    inputs: inputs,
    regimeLevel: regimeLevel,
    asOf: asOf,
  );
});

bool _isSameOperatingDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// dongpa_soxl의 오늘 일 수익률 = (오늘 totalAssets − 어제 totalAssets) / 어제.
/// 어제 값이 0 이하·비유한이거나 이력이 2행 미만이면 스킵(null)한다.
double? _dongpaDailyReturn(DongpaState state) {
  final records = state.records;
  if (records.length < 2) return null;
  final yesterday = records[records.length - 2].totalAssets;
  final today = records[records.length - 1].totalAssets;
  if (!yesterday.isFinite || yesterday <= 0) return null;
  final ret = (today - yesterday) / yesterday;
  return ret.isFinite ? ret : null;
}

/// breakout_soxl의 오늘 일 수익률. [_dongpaDailyReturn]과 동일 규칙.
double? _breakoutDailyReturn(BreakoutState state) {
  final rows = state.rows;
  if (rows.length < 2) return null;
  final yesterday = rows[rows.length - 2].totalAssets;
  final today = rows[rows.length - 1].totalAssets;
  if (!yesterday.isFinite || yesterday <= 0) return null;
  final ret = (today - yesterday) / yesterday;
  return ret.isFinite ? ret : null;
}

/// 전략별 오늘 일 수익률을 계산해 [BigLoopStore.savePerfStats]에 append한다
/// (REQ-080). 같은 운영일에 이미 기록된 전략은 건너뛴다(멱등). 각 전략의
/// 자산 시계열 provider가 throw하면(시세 미조회 등) 그 전략만 이번 회차
/// 기록을 건너뛴다 — 한 전략의 실패가 다른 전략 기록을 막지 않는다.
Future<void> recordBigloopDailyPerformance(Ref ref) async {
  final now = ref.read(dongpaNowProvider);

  final returnsByStrategy = <String, double?>{};
  try {
    final dongpaState = await ref.read(dongpaStateProvider.future);
    returnsByStrategy['dongpa_soxl'] = _dongpaDailyReturn(dongpaState);
  } catch (_) {
    returnsByStrategy['dongpa_soxl'] = null;
  }
  try {
    final breakoutState = await ref.read(breakoutStateProvider.future);
    returnsByStrategy['breakout_soxl'] = _breakoutDailyReturn(breakoutState);
  } catch (_) {
    returnsByStrategy['breakout_soxl'] = null;
  }

  final store = ref.read(bigLoopStoreProvider);
  final perfStats = await ref.read(bigloopPerfStatsProvider.future);
  final next = Map<String, StrategyPerformanceStats>.of(perfStats);
  var changed = false;

  for (final entry in returnsByStrategy.entries) {
    final ret = entry.value;
    if (ret == null) continue;
    final existing =
        next[entry.key] ?? StrategyPerformanceStats(strategyId: entry.key);
    if (existing.lastRecordedDate != null &&
        _isSameOperatingDate(existing.lastRecordedDate!, now)) {
      continue;
    }
    next[entry.key] = existing.copyWith(
      dailyReturns: appendDailyReturn(existing.dailyReturns, ret),
      lastRecordedDate: now,
    );
    changed = true;
  }

  if (!changed) return;
  await store.savePerfStats(next);
  ref.invalidate(bigloopPerfStatsProvider);
}

/// 큰루프 카드가 열릴 때마다 일별 성과 기록·틸트 재계산을 트리거한다
/// (REQ-080/082 배선). [recordBigloopDailyPerformance]/[recomputeBigloopTiltAsync]
/// 모두 내부적으로 멱등(같은 운영일 재기록 방지, tiltEnabled 없으면 무동작)이라
/// 카드가 여러 번 리마운트돼도 안전하다. 비활성이면 아무 것도 하지 않는다 —
/// perfStats 파일이 쌓이지 않아야 P1 게이트("비활성 시 기존 동작 100%")가
/// 그대로 유지된다. 개별 실패는 조용히 무시하고 다음 기회에 재시도한다
/// (REQ-084 정신 — 하루치 기록 실패가 카드 전체를 막으면 안 된다).
final bigloopDailyCycleProvider = FutureProvider.autoDispose<void>((ref) async {
  final enabled = await ref.watch(bigloopEnabledProvider.future);
  if (!enabled) return;
  try {
    await recordBigloopDailyPerformance(ref);
  } catch (_) {
    // 다음 기회에 재시도.
  }
  try {
    await recomputeBigloopTiltAsync(ref);
  } catch (_) {
    // 다음 기회에 재시도.
  }
});

/// tiltEnabled인 위험 루프들의 성과 틸트 배수를 재계산해 저장한다(REQ-082).
/// tiltEnabled 전략이 없으면 아무 것도 하지 않는다(기본 off).
Future<void> recomputeBigloopTiltAsync(Ref ref) async {
  final riskBudgets = await ref.read(bigloopRiskBudgetsProvider.future);
  final tiltEnabledIds = riskBudgets
      .where((b) => b.tiltEnabled)
      .map((b) => b.strategyId)
      .toSet();
  if (tiltEnabledIds.isEmpty) return;

  final perfStats = await ref.read(bigloopPerfStatsProvider.future);
  final returnsByStrategy = {
    for (final entry in perfStats.entries) entry.key: entry.value.dailyReturns,
  };
  final targets = computeTiltTargets(
    returnsByStrategy: returnsByStrategy,
    tiltEnabledIds: tiltEnabledIds,
  );

  final store = ref.read(bigLoopStoreProvider);
  final next = Map<String, StrategyPerformanceStats>.of(perfStats);
  for (final strategyId in tiltEnabledIds) {
    final existing =
        next[strategyId] ?? StrategyPerformanceStats(strategyId: strategyId);
    next[strategyId] = existing.copyWith(
      tiltMultiplier: smoothTiltMultiplier(
        previous: existing.tiltMultiplier,
        target: targets[strategyId],
      ),
    );
  }

  await store.savePerfStats(next);
  ref.invalidate(bigloopPerfStatsProvider);
}
