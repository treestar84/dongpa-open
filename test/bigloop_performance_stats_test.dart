// 성과 집계·σ_i·틸트(§11, REQ-080~084) 골든 테스트.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/performance_stats.dart';

void main() {
  group('appendDailyReturn(REQ-080)', () {
    test('90일 창을 넘으면 오래된 항목부터 버린다', () {
      var history = <double>[];
      for (var i = 0; i < 95; i++) {
        history = appendDailyReturn(history, i.toDouble());
      }
      expect(history.length, 90);
      expect(history.first, 5.0); // 0..4가 버려짐
      expect(history.last, 94.0);
    });

    test('비유한 값은 이력을 바꾸지 않고 무시한다(fail-closed)', () {
      final history = appendDailyReturn([0.01, 0.02], double.nan);
      expect(history, [0.01, 0.02]);
      final history2 = appendDailyReturn([0.01], double.infinity);
      expect(history2, [0.01]);
    });
  });

  group('computeRealizedSigma(REQ-081)', () {
    test('표본 20개 미만이면 시드 σ를 그대로 쓴다', () {
      final returns = List.filled(19, 0.01);
      expect(
        computeRealizedSigma(dailyReturns: returns, seedSigma: 0.42),
        0.42,
      );
    });

    test('정확히 20개면 계산값을 쓴다(경계)', () {
      final returns = List.filled(20, 0.0)..[0] = 0.05; // 편차 있는 표본
      final sigma = computeRealizedSigma(
        dailyReturns: returns,
        seedSigma: 0.99,
      );
      expect(sigma, isNot(0.99));
      expect(sigma, greaterThan(0));
    });

    test('상수(무변동) 수익률은 표준편차 0 → 시드로 폴백(REQ-084 정신)', () {
      final returns = List.filled(60, 0.001);
      expect(
        computeRealizedSigma(dailyReturns: returns, seedSigma: 0.35),
        0.35,
      );
    });

    test('60일 초과 이력은 최근 60일만 사용한다', () {
      // 앞쪽 30일은 변동 0(상수), 뒤 60일은 변동 있는 값 — 60일 창만 봤을 때
      // 유효 표본 수(60)와 변동성 계산 결과가 "60일만 사용" 가정과 일치해야 한다.
      final noisy = List.generate(60, (i) => 0.001 * (i.isEven ? 1 : -1));
      final withOldFlat = [...List.filled(30, 0.001), ...noisy];
      final sigmaWithOld = computeRealizedSigma(
        dailyReturns: withOldFlat,
        seedSigma: 0.5,
      );
      final sigmaWithoutOld = computeRealizedSigma(
        dailyReturns: noisy,
        seedSigma: 0.5,
      );
      expect(sigmaWithOld, closeTo(sigmaWithoutOld, 1e-12));
    });

    test('수치 검산: 일 표준편차 σd → 연환산 σd×√252', () {
      // 20개, 절반 +0.02 절반 -0.02 → mean=0, sample variance = 0.02^2 * 20/19
      final returns = [for (var i = 0; i < 20; i++) (i.isEven ? 0.02 : -0.02)];
      final expectedDailySigma = math.sqrt((0.02 * 0.02 * 20) / 19);
      final expectedAnnualized = expectedDailySigma * math.sqrt(252);
      final sigma = computeRealizedSigma(
        dailyReturns: returns,
        seedSigma: 0.99,
      );
      expect(sigma, closeTo(expectedAnnualized, 1e-9));
    });
  });

  group('computeTiltTargets(REQ-082)', () {
    test('대상 전략이 1개면 순위가 무의미 → 목표 1.0(중립)', () {
      final returns = {'a': List.filled(30, 0.01)};
      final targets = computeTiltTargets(
        returnsByStrategy: returns,
        tiltEnabledIds: {'a'},
      );
      expect(targets, {'a': 1.0});
    });

    test('2개 전략 순위: 최저 성과 0.8, 최고 성과 1.2', () {
      final returns = {
        'low': List.filled(30, -0.01),
        'high': List.filled(30, 0.01),
      };
      final targets = computeTiltTargets(
        returnsByStrategy: returns,
        tiltEnabledIds: {'low', 'high'},
      );
      expect(targets['low'], closeTo(0.8, 1e-9));
      expect(targets['high'], closeTo(1.2, 1e-9));
    });

    test('3개 전략 순위: 중간은 정확히 1.0', () {
      final returns = {
        'low': List.filled(30, -0.02),
        'mid': [for (var i = 0; i < 30; i++) (i.isEven ? 0.001 : -0.001)],
        'high': List.filled(30, 0.02),
      };
      final targets = computeTiltTargets(
        returnsByStrategy: returns,
        tiltEnabledIds: {'low', 'mid', 'high'},
      );
      expect(targets['low'], closeTo(0.8, 1e-9));
      expect(targets['mid'], closeTo(1.0, 1e-9));
      expect(targets['high'], closeTo(1.2, 1e-9));
    });

    test('표본 부족 전략은 결과에서 제외된다', () {
      final returns = {
        'enough': List.filled(30, 0.01),
        'not-enough': List.filled(5, 0.01),
      };
      final targets = computeTiltTargets(
        returnsByStrategy: returns,
        tiltEnabledIds: {'enough', 'not-enough'},
      );
      expect(targets.containsKey('not-enough'), isFalse);
      // 유효 전략이 1개뿐이라 순위 무의미 → 1.0.
      expect(targets['enough'], 1.0);
    });

    test('tiltEnabled가 아닌 전략은 애초에 대상에 안 들어간다', () {
      final returns = {
        'low': List.filled(30, -0.01),
        'high': List.filled(30, 0.01),
        'off': List.filled(30, 0.05),
      };
      final targets = computeTiltTargets(
        returnsByStrategy: returns,
        tiltEnabledIds: {'low', 'high'},
      );
      expect(targets.containsKey('off'), isFalse);
    });
  });

  group('smoothTiltMultiplier(REQ-082 지수평활)', () {
    test('target이 previous와 같으면 변화 없다', () {
      expect(
        smoothTiltMultiplier(previous: 1.0, target: 1.0),
        closeTo(1.0, 1e-12),
      );
    });

    test('반감기 90일 후 목표까지 거리의 절반만큼 이동(근사)', () {
      // alpha = 1-0.5^(1/90). 1스텝은 하루치 이동. 90 스텝을 반복하면 초기
      // 격차의 절반이 남아야 한다(지수평활의 정의).
      var value = 0.8;
      const target = 1.2;
      for (var i = 0; i < 90; i++) {
        value = smoothTiltMultiplier(previous: value, target: target);
      }
      final remainingGap = (target - value).abs();
      final initialGap = (target - 0.8).abs();
      expect(remainingGap, closeTo(initialGap / 2, 1e-6));
    });

    test('target null(비활성·표본부족)이면 1.0을 향해 서서히 감쇠한다', () {
      final next = smoothTiltMultiplier(previous: 1.2, target: null);
      expect(next, lessThan(1.2));
      expect(next, greaterThan(1.0));
    });

    test('결과는 항상 [0.8, 1.2]로 클램프된다', () {
      // 극단적인 halfLife=1(사실상 즉시 도달)로도 범위를 벗어나지 않는지 확인.
      final next = smoothTiltMultiplier(
        previous: 0.8,
        target: 1.2,
        halfLifeDays: 1,
      );
      expect(next, lessThanOrEqualTo(1.2));
      expect(next, greaterThanOrEqualTo(0.8));
    });
  });

  group('applyTilt(REQ-082 배선)', () {
    test('tiltEnabled인 전략만 배수가 곱해진다', () {
      const budgets = [
        RiskBudget(strategyId: 'dongpa_soxl', budget: 0.7, tiltEnabled: true),
        RiskBudget(strategyId: 'breakout_soxl', budget: 0.3),
      ];
      final tilted = applyTilt(budgets, {
        'dongpa_soxl': 1.2,
        'breakout_soxl': 0.8,
      });
      final byId = {for (final b in tilted) b.strategyId: b};
      expect(byId['dongpa_soxl']!.budget, closeTo(0.84, 1e-9));
      // tiltEnabled가 아니므로 배수를 무시하고 원래 budget을 유지한다.
      expect(byId['breakout_soxl']!.budget, 0.3);
    });

    test('배수 맵에 없는 전략은 tiltEnabled여도 그대로 유지된다', () {
      const budgets = [
        RiskBudget(strategyId: 'dongpa_soxl', budget: 0.7, tiltEnabled: true),
      ];
      final tilted = applyTilt(budgets, const {});
      expect(tilted.single.budget, 0.7);
    });

    test('결과 합은 정규화되지 않는다(단일 정규화 지점은 allocation_policy)', () {
      const budgets = [
        RiskBudget(strategyId: 'dongpa_soxl', budget: 0.7, tiltEnabled: true),
        RiskBudget(strategyId: 'breakout_soxl', budget: 0.3, tiltEnabled: true),
      ];
      final tilted = applyTilt(budgets, {
        'dongpa_soxl': 1.2,
        'breakout_soxl': 1.2,
      });
      final sum = tilted.fold<double>(0.0, (s, b) => s + b.budget);
      expect(sum, closeTo(1.2, 1e-9)); // 0.84+0.36 — 1.0이 아니다.
    });
  });

  group('결정론', () {
    test('같은 입력은 항상 같은 결과', () {
      final returns = {
        'a': List.filled(30, 0.015),
        'b': List.filled(30, -0.005),
      };
      final t1 = computeTiltTargets(
        returnsByStrategy: returns,
        tiltEnabledIds: {'a', 'b'},
      );
      final t2 = computeTiltTargets(
        returnsByStrategy: returns,
        tiltEnabledIds: {'a', 'b'},
      );
      expect(t1, t2);
    });
  });
}
