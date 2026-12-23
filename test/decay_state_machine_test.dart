import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/strategy/decay_state_machine.dart';

void main() {
  group('classifySeverity', () {
    const t = DecayThresholds();

    test('둘 다 null이면 healthy(판단 유보)', () {
      expect(classifySeverity(thresholds: t), DecaySeverity.healthy);
    });

    test('performanceRatio 경계값: 0.7은 healthy, 0.69999는 warning', () {
      expect(
        classifySeverity(performanceRatio: 0.7, thresholds: t),
        DecaySeverity.healthy,
      );
      expect(
        classifySeverity(performanceRatio: 0.6999, thresholds: t),
        DecaySeverity.warning,
      );
    });

    test('performanceRatio 경계값: 0.5는 warning, 0.49999는 decayed', () {
      expect(
        classifySeverity(performanceRatio: 0.5, thresholds: t),
        DecaySeverity.warning,
      );
      expect(
        classifySeverity(performanceRatio: 0.4999, thresholds: t),
        DecaySeverity.decayed,
      );
    });

    test('performanceRatio 경계값: 0.3은 decayed, 0.29999는 critical', () {
      expect(
        classifySeverity(performanceRatio: 0.3, thresholds: t),
        DecaySeverity.decayed,
      );
      expect(
        classifySeverity(performanceRatio: 0.2999, thresholds: t),
        DecaySeverity.critical,
      );
    });

    test('rollingSharpe 경계값: 1.0/0.5/0.0 4단계', () {
      expect(
        classifySeverity(rollingSharpe: 1.0, thresholds: t),
        DecaySeverity.healthy,
      );
      expect(
        classifySeverity(rollingSharpe: 0.5, thresholds: t),
        DecaySeverity.warning,
      );
      expect(
        classifySeverity(rollingSharpe: 0.0, thresholds: t),
        DecaySeverity.decayed,
      );
      expect(
        classifySeverity(rollingSharpe: -0.1, thresholds: t),
        DecaySeverity.critical,
      );
    });

    test('두 지표 중 더 나쁜(worst-of) 쪽을 채택한다', () {
      // ratio는 healthy(0.9), sharpe는 critical(-1.0) -> critical.
      expect(
        classifySeverity(
          performanceRatio: 0.9,
          rollingSharpe: -1.0,
          thresholds: t,
        ),
        DecaySeverity.critical,
      );
      // ratio는 decayed(0.35), sharpe는 healthy(2.0) -> decayed.
      expect(
        classifySeverity(
          performanceRatio: 0.35,
          rollingSharpe: 2.0,
          thresholds: t,
        ),
        DecaySeverity.decayed,
      );
    });

    test('NaN/Infinity는 fail-closed로 critical 취급한다', () {
      expect(
        classifySeverity(performanceRatio: double.nan, thresholds: t),
        DecaySeverity.critical,
      );
      expect(
        classifySeverity(
          rollingSharpe: double.infinity,
          thresholds: t,
        ),
        DecaySeverity.critical,
      );
      expect(
        classifySeverity(
          performanceRatio: double.negativeInfinity,
          thresholds: t,
        ),
        DecaySeverity.critical,
      );
    });
  });

  group('DecayCounters.advance', () {
    test('healthy는 두 카운터 모두 리셋한다', () {
      const c = DecayCounters(consecutiveWorsening: 5, consecutiveCritical: 3);
      final next = c.advance(DecaySeverity.healthy);
      expect(next.consecutiveWorsening, 0);
      expect(next.consecutiveCritical, 0);
    });

    test('warning/decayed는 worsening만 증가하고 critical은 리셋한다', () {
      const c = DecayCounters(consecutiveWorsening: 1, consecutiveCritical: 2);
      final w = c.advance(DecaySeverity.warning);
      expect(w.consecutiveWorsening, 2);
      expect(w.consecutiveCritical, 0);

      final d = c.advance(DecaySeverity.decayed);
      expect(d.consecutiveWorsening, 2);
      expect(d.consecutiveCritical, 0);
    });

    test('critical은 두 카운터 모두 증가한다', () {
      const c = DecayCounters(consecutiveWorsening: 1, consecutiveCritical: 1);
      final next = c.advance(DecaySeverity.critical);
      expect(next.consecutiveWorsening, 2);
      expect(next.consecutiveCritical, 2);
    });
  });

  group('stepDecayState 히스테리시스 시나리오', () {
    test('active + warning 2회는 active 유지, 3회째에 monitoring 전환', () {
      var counters = const DecayCounters();
      var state = DecayState.active;

      for (var i = 0; i < 2; i++) {
        counters = counters.advance(DecaySeverity.warning);
        final r = stepDecayState(
          current: state,
          severity: DecaySeverity.warning,
          consecutiveWorsening: counters.consecutiveWorsening,
          consecutiveCritical: counters.consecutiveCritical,
        );
        expect(r.changed, isFalse);
        state = r.next;
      }
      expect(state, DecayState.active);

      counters = counters.advance(DecaySeverity.warning);
      final r3 = stepDecayState(
        current: state,
        severity: DecaySeverity.warning,
        consecutiveWorsening: counters.consecutiveWorsening,
        consecutiveCritical: counters.consecutiveCritical,
      );
      expect(r3.changed, isTrue);
      expect(r3.next, DecayState.monitoring);
    });

    test('monitoring에서 healthy 1회로 즉시 active 복귀', () {
      final counters = const DecayCounters(
        consecutiveWorsening: 3,
      ).advance(DecaySeverity.healthy);
      final r = stepDecayState(
        current: DecayState.monitoring,
        severity: DecaySeverity.healthy,
        consecutiveWorsening: counters.consecutiveWorsening,
        consecutiveCritical: counters.consecutiveCritical,
      );
      expect(r.changed, isTrue);
      expect(r.next, DecayState.active);
    });

    test('monitoring + critical 3회 연속 -> decayed', () {
      var counters = const DecayCounters();
      var state = DecayState.monitoring;
      DecayTransition? last;

      for (var i = 0; i < 3; i++) {
        counters = counters.advance(DecaySeverity.critical);
        last = stepDecayState(
          current: state,
          severity: DecaySeverity.critical,
          consecutiveWorsening: counters.consecutiveWorsening,
          consecutiveCritical: counters.consecutiveCritical,
        );
        state = last.next;
      }
      expect(last!.changed, isTrue);
      expect(state, DecayState.decayed);
    });

    test('decayed + critical 3회 연속 -> disabled', () {
      var counters = const DecayCounters();
      var state = DecayState.decayed;
      DecayTransition? last;

      for (var i = 0; i < 3; i++) {
        counters = counters.advance(DecaySeverity.critical);
        last = stepDecayState(
          current: state,
          severity: DecaySeverity.critical,
          consecutiveWorsening: counters.consecutiveWorsening,
          consecutiveCritical: counters.consecutiveCritical,
        );
        state = last.next;
      }
      expect(last!.changed, isTrue);
      expect(state, DecayState.disabled);
    });

    test('disabled + healthy는 여전히 disabled(수동 재활성화만 가능)', () {
      final counters = const DecayCounters().advance(DecaySeverity.healthy);
      final r = stepDecayState(
        current: DecayState.disabled,
        severity: DecaySeverity.healthy,
        consecutiveWorsening: counters.consecutiveWorsening,
        consecutiveCritical: counters.consecutiveCritical,
      );
      expect(r.changed, isFalse);
      expect(r.next, DecayState.disabled);
    });

    test('decayed + healthy 1회 -> monitoring(회복 경로)', () {
      final counters = const DecayCounters(
        consecutiveCritical: 2,
      ).advance(DecaySeverity.healthy);
      final r = stepDecayState(
        current: DecayState.decayed,
        severity: DecaySeverity.healthy,
        consecutiveWorsening: counters.consecutiveWorsening,
        consecutiveCritical: counters.consecutiveCritical,
      );
      expect(r.changed, isTrue);
      expect(r.next, DecayState.monitoring);
    });

    test('monitoring + decayed-or-worse 5회 연속(critical 미만) -> decayed', () {
      var counters = const DecayCounters();
      var state = DecayState.monitoring;
      DecayTransition? last;

      for (var i = 0; i < 5; i++) {
        counters = counters.advance(DecaySeverity.decayed);
        last = stepDecayState(
          current: state,
          severity: DecaySeverity.decayed,
          consecutiveWorsening: counters.consecutiveWorsening,
          consecutiveCritical: counters.consecutiveCritical,
        );
        state = last.next;
      }
      expect(last!.changed, isTrue);
      expect(state, DecayState.decayed);
    });
  });
}
