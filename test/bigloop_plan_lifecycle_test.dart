// plan_lifecycle.dart / plan_apply.dart 순수 함수 테스트.
import 'package:timezone/data/latest.dart' as tz;
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/plan_apply.dart';
import 'package:trade_bot/domain/bigloop/plan_lifecycle.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';

AllocationPlan _plan({
  String id = 'p1',
  AllocationVerdict verdict = AllocationVerdict.proposed,
  String inputsHash = 'hash-a',
  List<PlannedAllocation>? allocations,
}) => AllocationPlan(
  planId: id,
  asOf: DateTime(2026, 7, 24),
  dialValue: 30,
  sigmaTarget: 0.06,
  drawdownFactor: 1.0,
  totalCapital: 13000,
  allocations:
      allocations ??
      const [
        PlannedAllocation(
          strategyId: 'dongpa_soxl',
          targetWeight: 0.5,
          targetNotional: 6500,
          currentNotional: 6000,
          withinBand: true,
          action: AllocationAction.hold,
        ),
        PlannedAllocation(
          strategyId: 'bond_sgov',
          targetWeight: 0.5,
          targetNotional: 6500,
          currentNotional: 7000,
          withinBand: true,
          action: AllocationAction.hold,
        ),
      ],
  rationale: const ['test'],
  verdict: verdict,
  inputsHash: inputsHash,
);

void main() {
  setUpAll(tz.initializeTimeZones);
  group('isSamePlanInputs', () {
    test('current가 proposed이고 inputsHash가 같으면 true', () {
      final current = _plan(inputsHash: 'same');
      final candidate = _plan(inputsHash: 'same');
      expect(isSamePlanInputs(current, candidate), isTrue);
    });

    test('inputsHash가 다르면 false', () {
      final current = _plan(inputsHash: 'a');
      final candidate = _plan(inputsHash: 'b');
      expect(isSamePlanInputs(current, candidate), isFalse);
    });

    test('current가 이미 결정(approved)됐으면 false', () {
      final current = _plan(
        inputsHash: 'same',
        verdict: AllocationVerdict.approved,
      );
      final candidate = _plan(inputsHash: 'same');
      expect(isSamePlanInputs(current, candidate), isFalse);
    });

    test('current가 없으면 false', () {
      expect(isSamePlanInputs(null, _plan()), isFalse);
    });
  });

  group('isRiskReducing', () {
    test('위험 루프(bond 제외) notional 합이 감소하면 true', () {
      final plan = _plan(
        allocations: const [
          PlannedAllocation(
            strategyId: 'dongpa_soxl',
            targetWeight: 0.3,
            targetNotional: 3000,
            currentNotional: 6000,
            withinBand: false,
            action: AllocationAction.decrease,
          ),
          PlannedAllocation(
            strategyId: 'bond_sgov',
            targetWeight: 0.7,
            targetNotional: 10000,
            currentNotional: 7000,
            withinBand: false,
            action: AllocationAction.increase,
          ),
        ],
      );
      expect(isRiskReducing(plan), isTrue);
    });

    test('위험 루프 notional 합이 증가하면 false', () {
      final plan = _plan(
        allocations: const [
          PlannedAllocation(
            strategyId: 'dongpa_soxl',
            targetWeight: 0.7,
            targetNotional: 9000,
            currentNotional: 6000,
            withinBand: false,
            action: AllocationAction.increase,
          ),
        ],
      );
      expect(isRiskReducing(plan), isFalse);
    });
  });

  group('canApprove', () {
    test('a still-proposed object expires after three exchange days', () {
      expect(
        canApprove(
          plan: _plan(),
          recomputedInputsHash: 'hash-a',
          lastApprovedAt: null,
          now: DateTime.utc(2026, 7, 29, 15),
        ),
        isA<ApprovalDenied>(),
      );
    });
    test('expiry excludes weekends and exchange holidays across DST', () {
      expect(
        planOperatingDaysElapsed(
          DateTime.utc(2026, 11, 25, 15),
          DateTime.utc(2026, 11, 30, 15),
        ),
        2,
      );
      expect(
        planOperatingDaysElapsed(
          DateTime.utc(2026, 11, 25, 15),
          DateTime.utc(2026, 12, 1, 15),
        ),
        3,
      );
      expect(
        planOperatingDaysElapsed(
          DateTime.utc(2026, 10, 30, 15),
          DateTime.utc(2026, 11, 3, 15),
        ),
        2,
      );
    });
    test(
      'unsupported exchange calendar and time moving backwards cannot approve',
      () {
        expect(
          canApprove(
            plan: _plan(),
            recomputedInputsHash: 'hash-a',
            lastApprovedAt: null,
            now: DateTime(2026, 7, 23),
          ),
          isA<ApprovalDenied>(),
        );
        expect(
          planOperatingDaysElapsed(
            DateTime.utc(2028, 12, 29, 15),
            DateTime.utc(2029, 1, 2, 15),
          ),
          isNull,
        );
      },
    );
    for (final verdict in [
      AllocationVerdict.approved,
      AllocationVerdict.rejected,
      AllocationVerdict.expired,
    ]) {
      test('already decided or expired plan cannot be approved: $verdict', () {
        final result = canApprove(
          plan: _plan(verdict: verdict),
          recomputedInputsHash: 'hash-a',
          lastApprovedAt: null,
          now: DateTime(2026, 7, 24),
        );
        expect(result, isA<ApprovalDenied>());
      });
    }
    test('동시성 거부: 재계산 해시가 다르면 거부', () {
      final plan = _plan(inputsHash: 'a');
      final result = canApprove(
        plan: plan,
        recomputedInputsHash: 'b',
        lastApprovedAt: null,
        now: DateTime(2026, 7, 24),
      );
      expect(result, isA<ApprovalDenied>());
    });

    test('스로틀 거부: 7일 이내 재승인은 거부(위험 확대 방향)', () {
      final plan = _plan(
        inputsHash: 'a',
        allocations: const [
          PlannedAllocation(
            strategyId: 'dongpa_soxl',
            targetWeight: 0.7,
            targetNotional: 9000,
            currentNotional: 6000,
            withinBand: false,
            action: AllocationAction.increase,
          ),
        ],
      );
      final result = canApprove(
        plan: plan,
        recomputedInputsHash: 'a',
        lastApprovedAt: DateTime(2026, 7, 20),
        now: DateTime(2026, 7, 24),
      );
      expect(result, isA<ApprovalDenied>());
    });

    test('위험 축소 방향이면 스로틀 면제로 통과', () {
      final plan = _plan(
        inputsHash: 'a',
        allocations: const [
          PlannedAllocation(
            strategyId: 'dongpa_soxl',
            targetWeight: 0.3,
            targetNotional: 3000,
            currentNotional: 6000,
            withinBand: false,
            action: AllocationAction.decrease,
          ),
        ],
      );
      final result = canApprove(
        plan: plan,
        recomputedInputsHash: 'a',
        lastApprovedAt: DateTime(2026, 7, 20),
        now: DateTime(2026, 7, 24),
      );
      expect(result, isA<ApprovalAllowed>());
    });

    test('7일 경과 후 재승인은 허용', () {
      final plan = _plan(
        inputsHash: 'a',
        allocations: const [
          PlannedAllocation(
            strategyId: 'dongpa_soxl',
            targetWeight: 0.7,
            targetNotional: 9000,
            currentNotional: 6000,
            withinBand: false,
            action: AllocationAction.increase,
          ),
        ],
      );
      final result = canApprove(
        plan: plan,
        recomputedInputsHash: 'a',
        lastApprovedAt: DateTime(2026, 7, 10),
        now: DateTime(2026, 7, 24),
      );
      expect(result, isA<ApprovalAllowed>());
    });
  });

  group('isExpired', () {
    test('2일 경과는 아직 만료가 아니다', () {
      final plan = _plan(verdict: AllocationVerdict.proposed);
      expect(isExpired(plan: plan, operatingDaysElapsed: 2), isFalse);
    });

    test('3일 경과는 만료다', () {
      final plan = _plan(verdict: AllocationVerdict.proposed);
      expect(isExpired(plan: plan, operatingDaysElapsed: 3), isTrue);
    });

    test('이미 approved면 경과일과 무관하게 만료가 아니다', () {
      final plan = _plan(verdict: AllocationVerdict.approved);
      expect(isExpired(plan: plan, operatingDaysElapsed: 10), isFalse);
    });
  });

  group('markDecided', () {
    test('verdict/decidedAt만 바뀐 사본을 반환한다', () {
      final plan = _plan();
      final decided = markDecided(
        plan,
        verdict: AllocationVerdict.approved,
        decidedAt: DateTime(2026, 7, 25),
      );
      expect(decided.verdict, AllocationVerdict.approved);
      expect(decided.decidedAt, DateTime(2026, 7, 25));
      expect(decided.planId, plan.planId);
      expect(decided.inputsHash, plan.inputsHash);
      expect(decided.allocations, plan.allocations);
    });
  });

  group('applyPlanToAllocations', () {
    test('기존 전략의 maxNotional을 targetNotional로 반영한다', () {
      final plan = _plan(
        allocations: const [
          PlannedAllocation(
            strategyId: 'dongpa_soxl',
            targetWeight: 0.5,
            targetNotional: 9000,
            currentNotional: 6000,
            withinBand: false,
            action: AllocationAction.increase,
          ),
        ],
      );
      final current = defaultAllocations(13000);
      final result = applyPlanToAllocations(plan, current);

      final dongpa = result.firstWhere((a) => a.strategyId == 'dongpa_soxl');
      expect(dongpa.maxNotional, 9000);
      expect(dongpa.maxSingleOrderNotional, 900);
    });

    test('enabled는 바뀌지 않는다', () {
      final plan = _plan(
        allocations: const [
          PlannedAllocation(
            strategyId: 'breakout_soxl',
            targetWeight: 0.3,
            targetNotional: 3000,
            currentNotional: 0,
            withinBand: false,
            action: AllocationAction.enroll,
          ),
        ],
      );
      final current = defaultAllocations(13000);
      final before = current.firstWhere((a) => a.strategyId == 'breakout_soxl');
      final result = applyPlanToAllocations(plan, current);
      final after = result.firstWhere((a) => a.strategyId == 'breakout_soxl');

      expect(after.enabled, before.enabled);
      expect(after.enabled, isFalse);
      expect(after.maxNotional, 3000);
    });

    test('목록에 전혀 없는 신규 전략은 disabled로 추가된다', () {
      final plan = _plan(
        allocations: const [
          PlannedAllocation(
            strategyId: 'future_strategy_x',
            targetWeight: 0.85,
            targetNotional: 11000,
            currentNotional: 0,
            withinBand: false,
            action: AllocationAction.enroll,
          ),
        ],
      );
      final current = defaultAllocations(13000);
      final result = applyPlanToAllocations(plan, current);

      final added = result.firstWhere(
        (a) => a.strategyId == 'future_strategy_x',
      );
      expect(added.enabled, isFalse);
      expect(added.maxNotional, 11000);
      expect(added.notes, contains('bigloop allocation'));
    });

    test('bond_sgov는 기본 레지스트리에 이미 등록돼 있어 갱신 경로를 탄다(P4)', () {
      final plan = _plan(
        allocations: const [
          PlannedAllocation(
            strategyId: 'bond_sgov',
            targetWeight: 0.85,
            targetNotional: 11000,
            currentNotional: 0,
            withinBand: false,
            action: AllocationAction.enroll,
          ),
        ],
      );
      final current = defaultAllocations(13000);
      // bond_sgov는 신규 추가가 아니라 기존 항목이어야 한다(defaultAllocations
      // 등록 여부 자체가 이 계약).
      expect(current.any((a) => a.strategyId == 'bond_sgov'), isTrue);

      final result = applyPlanToAllocations(plan, current);
      final bond = result.firstWhere((a) => a.strategyId == 'bond_sgov');
      expect(bond.enabled, isFalse); // enabled는 사다리 절차로만(REQ-016)
      expect(bond.maxNotional, 11000);
      // 신규 추가가 아니므로 기존(레지스트리) notes를 유지하고 'bigloop
      // allocation'으로 덮어쓰지 않는다.
      expect(bond.notes, isNot(contains('bigloop allocation')));
    });

    test('dongpa_v2_soxl은 플랜에 있어도 건드리지 않는다', () {
      final plan = _plan(
        allocations: [
          const PlannedAllocation(
            strategyId: dongpaV2StrategyId,
            targetWeight: 0.5,
            targetNotional: 9000,
            currentNotional: 0,
            withinBand: false,
            action: AllocationAction.enroll,
          ),
        ],
      );
      final current = defaultAllocations(13000);
      final before = current.firstWhere(
        (a) => a.strategyId == dongpaV2StrategyId,
      );
      final result = applyPlanToAllocations(plan, current);
      final after = result.firstWhere(
        (a) => a.strategyId == dongpaV2StrategyId,
      );

      expect(after.maxNotional, before.maxNotional);
      expect(after.enabled, before.enabled);
      expect(after.enabled, isFalse);
    });
  });
}
