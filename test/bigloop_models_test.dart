// bigloop_models.dart 모델 json 라운드트립 + AggressivenessDial clamp/updatedBy
// 거부 테스트(REQ-001/002).
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';

void main() {
  group('AggressivenessDial', () {
    test('정상 범위 값은 clamp 없이 통과', () {
      final result = AggressivenessDial.parse({
        'value': 42,
        'updated_at': '2026-07-25T00:00:00.000Z',
        'updated_by': 'user',
      });
      expect(result.dial.value, 42);
      expect(result.wasClamped, isFalse);
    });

    test('범위 밖 값(>100)은 100으로 clamp되고 wasClamped=true', () {
      final result = AggressivenessDial.parse({
        'value': 150,
        'updated_at': '2026-07-25T00:00:00.000Z',
        'updated_by': 'user',
      });
      expect(result.dial.value, 100);
      expect(result.wasClamped, isTrue);
    });

    test('범위 밖 값(<0)은 0으로 clamp되고 wasClamped=true', () {
      final result = AggressivenessDial.parse({
        'value': -10,
        'updated_at': '2026-07-25T00:00:00.000Z',
        'updated_by': 'user',
      });
      expect(result.dial.value, 0);
      expect(result.wasClamped, isTrue);
    });

    test('updatedBy가 user가 아니면 FormatException', () {
      expect(
        () => AggressivenessDial.parse({
          'value': 50,
          'updated_at': '2026-07-25T00:00:00.000Z',
          'updated_by': 'system',
        }),
        throwsFormatException,
      );
      expect(
        () => AggressivenessDial.parse({
          'value': 50,
          'updated_at': '2026-07-25T00:00:00.000Z',
          'updated_by': null,
        }),
        throwsFormatException,
      );
    });

    test('toJson/fromJson 라운드트립', () {
      final dial = AggressivenessDial(
        value: 30,
        updatedAt: DateTime.utc(2026, 7, 25, 9),
        updatedBy: 'user',
      );
      final restored = AggressivenessDial.fromJson(dial.toJson());
      expect(restored.value, dial.value);
      expect(restored.updatedAt, dial.updatedAt);
      expect(restored.updatedBy, dial.updatedBy);
    });
  });

  group('RiskBudget', () {
    test('toJson/fromJson 라운드트립', () {
      const budget = RiskBudget(
        strategyId: 'dongpa_soxl',
        budget: 0.7,
        tiltEnabled: true,
      );
      final restored = RiskBudget.fromJson(budget.toJson());
      expect(restored.strategyId, budget.strategyId);
      expect(restored.budget, budget.budget);
      expect(restored.tiltEnabled, budget.tiltEnabled);
    });
  });

  group('PlannedAllocation', () {
    test('toJson/fromJson 라운드트립', () {
      const allocation = PlannedAllocation(
        strategyId: 'breakout_soxl',
        targetWeight: 0.12,
        targetNotional: 2400,
        currentNotional: 2000,
        withinBand: true,
        action: AllocationAction.hold,
      );
      final restored = PlannedAllocation.fromJson(allocation.toJson());
      expect(restored.strategyId, allocation.strategyId);
      expect(restored.targetWeight, allocation.targetWeight);
      expect(restored.targetNotional, allocation.targetNotional);
      expect(restored.currentNotional, allocation.currentNotional);
      expect(restored.withinBand, allocation.withinBand);
      expect(restored.action, allocation.action);
    });
  });

  group('AllocationPlan', () {
    test('toJson/fromJson 라운드트립(allocations·rationale 포함)', () {
      final plan = AllocationPlan(
        planId: 'plan-20260725-090000',
        asOf: DateTime.utc(2026, 7, 25, 9),
        dialValue: 70,
        sigmaTarget: 0.14,
        drawdownFactor: 0.75,
        totalCapital: 20000,
        allocations: const [
          PlannedAllocation(
            strategyId: 'dongpa_soxl',
            targetWeight: 0.245,
            targetNotional: 4900,
            currentNotional: 4000,
            withinBand: false,
            action: AllocationAction.increase,
          ),
        ],
        rationale: const ['σ_target = 0.14'],
        verdict: AllocationVerdict.proposed,
        inputsHash: 'abc123',
      );

      final restored = AllocationPlan.fromJson(plan.toJson());
      expect(restored.planId, plan.planId);
      expect(restored.asOf, plan.asOf);
      expect(restored.dialValue, plan.dialValue);
      expect(restored.sigmaTarget, plan.sigmaTarget);
      expect(restored.drawdownFactor, plan.drawdownFactor);
      expect(restored.totalCapital, plan.totalCapital);
      expect(restored.allocations.length, plan.allocations.length);
      expect(restored.allocations.first.strategyId, 'dongpa_soxl');
      expect(restored.rationale, plan.rationale);
      expect(restored.verdict, plan.verdict);
      expect(restored.decidedAt, isNull);
      expect(restored.inputsHash, plan.inputsHash);
    });

    test('decidedAt/verdict 변경도 라운드트립된다', () {
      final plan = AllocationPlan(
        planId: 'plan-x',
        asOf: DateTime.utc(2026, 7, 25),
        dialValue: 0,
        sigmaTarget: 0.0,
        drawdownFactor: 1.0,
        totalCapital: 1000,
        allocations: const [],
        rationale: const [],
        verdict: AllocationVerdict.approved,
        decidedAt: DateTime.utc(2026, 7, 26),
        inputsHash: 'hash',
      );
      final restored = AllocationPlan.fromJson(plan.toJson());
      expect(restored.verdict, AllocationVerdict.approved);
      expect(restored.decidedAt, plan.decidedAt);
    });
  });
}
