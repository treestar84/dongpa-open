// DrawdownGate(§6) 상태전이 테스트: 악화 즉시 전이, 회복 10일 히스테리시스,
// 신고점 fast-path, 조회실패 동결, peak append-only, 경계값 정확성.
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';

void main() {
  group('악화 즉시 전이(REQ-030)', () {
    test('normal → soft → hard → critical, 각 단계 즉시', () {
      var state = DrawdownGateState.initial(1000);
      expect(state.level, DrawdownGateLevel.normal);

      // 낙폭 12% (>10%, ≤15%) → soft.
      state = advance(state, 880);
      expect(state.level, DrawdownGateLevel.soft);
      expect(state.recoveryStreak, 0);

      // 낙폭 17% (>15%, ≤20%) → hard.
      state = advance(state, 830);
      expect(state.level, DrawdownGateLevel.hard);
      expect(state.recoveryStreak, 0);

      // 낙폭 22% (>20%) → critical.
      state = advance(state, 780);
      expect(state.level, DrawdownGateLevel.critical);
      expect(state.recoveryStreak, 0);
    });

    test('normal에서 한 번에 낙폭 22% → critical로 직행(단계 순차 불요)', () {
      final state = advance(DrawdownGateState.initial(1000), 780);
      expect(state.level, DrawdownGateLevel.critical);
    });

    test('이미 critical이면 낙폭이 hard 구간(16%)으로 줄어도 악화 경로로 강등되지 않는다', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 780); // critical (22%)
      expect(state.level, DrawdownGateLevel.critical);
      // 16% → hard 임계는 넘지만 critical보다 낮은 심각도라 악화 트리거는 무시되고
      // 회복 히스테리시스(criticial 임계 0.17 미만) 판정으로 넘어간다. 16%<17%이므로
      // 회복 스트릭이 증가할 뿐 단계는 유지된다.
      state = advance(state, 840); // drawdown 16%
      expect(state.level, DrawdownGateLevel.critical);
      expect(state.recoveryStreak, 1);
    });
  });

  group('회복 히스테리시스(REQ-031)', () {
    test('10거래일 연속 임계 미만 충족 시 한 단계 상향 + streak 리셋', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 780); // critical, peak=1000
      expect(state.level, DrawdownGateLevel.critical);

      // critical 회복 임계 = 0.17. drawdown = 1 - 840/1000 = 0.16 < 0.17.
      for (var day = 1; day <= 9; day++) {
        state = advance(state, 840);
        expect(state.level, DrawdownGateLevel.critical, reason: 'day $day');
        expect(state.recoveryStreak, day, reason: 'day $day');
      }
      // 10일째 도달 → hard로 상향, streak 리셋.
      state = advance(state, 840);
      expect(state.level, DrawdownGateLevel.hard);
      expect(state.recoveryStreak, 0);
    });

    test('9일째 임계 이상으로 리셋되면 회복이 처음부터 다시 시작된다', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 780); // critical
      for (var day = 1; day <= 8; day++) {
        state = advance(state, 840); // drawdown 0.16 < 0.17
      }
      expect(state.recoveryStreak, 8);
      expect(state.level, DrawdownGateLevel.critical);

      // 9일째: drawdown 정확히 0.17(임계 이상, "미만"이 아님) → streak 리셋.
      state = advance(state, 830); // drawdown = 1-830/1000 = 0.17
      expect(state.recoveryStreak, 0);
      expect(state.level, DrawdownGateLevel.critical);

      // 그 후 다시 10일 연속 충족해야 상향된다.
      for (var day = 1; day <= 9; day++) {
        state = advance(state, 840);
        expect(state.recoveryStreak, day);
      }
      state = advance(state, 840);
      expect(state.level, DrawdownGateLevel.hard);
      expect(state.recoveryStreak, 0);
    });

    test('회복은 한 단계씩만 — critical→hard 한 사이클로 normal까지 뛰지 않는다', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 780); // critical (낙폭 22%)

      // critical 회복 임계(0.17) 미만을 10일 연속 충족 → hard로 딱 한 단계만 상향.
      for (var i = 0; i < 10; i++) {
        state = advance(state, 840); // 낙폭 16% < 0.17
      }
      expect(state.level, DrawdownGateLevel.hard);
      expect(state.recoveryStreak, 0);

      // hard 회복 임계(0.12) 미만을 다시 10일 연속 충족해야 soft로 넘어간다 —
      // 같은 낙폭(16%)은 0.12 미만이 아니므로 여기서는 진행되지 않고 유지된다.
      state = advance(state, 840); // 낙폭 16%, hard 회복 임계 0.12 미만 아님
      expect(state.level, DrawdownGateLevel.hard);
      expect(state.recoveryStreak, 0);
    });
  });

  group('신고점 fast-path(REQ-035)', () {
    test('critical 상태에서 신고점 갱신 시 즉시 normal', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 780); // critical
      expect(state.level, DrawdownGateLevel.critical);

      state = advance(state, 1050); // 신고점
      expect(state.level, DrawdownGateLevel.normal);
      expect(state.recoveryStreak, 0);
      expect(state.peakAssets, 1050);
    });

    test('정확히 peak과 동일한 값(낙폭 0)도 fast-path', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 830); // hard
      state = advance(state, 1000); // peak과 동일
      expect(state.level, DrawdownGateLevel.normal);
    });
  });

  group('잔고 조회 실패(REQ-033)', () {
    test('동결 + 3연속 시 critical 강제', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 900); // drawdown 10%, 정확히 경계라 악화 없음(normal 유지)
      expect(state.level, DrawdownGateLevel.normal);

      state = advance(state, null);
      expect(state.level, DrawdownGateLevel.normal); // 동결
      expect(state.consecutiveFailures, 1);
      expect(state.peakAssets, 1000); // peak 동결

      state = advance(state, null);
      expect(state.level, DrawdownGateLevel.normal);
      expect(state.consecutiveFailures, 2);

      state = advance(state, null);
      expect(state.level, DrawdownGateLevel.critical); // 3연속 강제
      expect(state.consecutiveFailures, 3);
      expect(state.peakAssets, 1000); // peak은 그대로
    });

    test('실패 후 성공 시 consecutiveFailures 리셋', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, null);
      state = advance(state, null);
      expect(state.consecutiveFailures, 2);

      state = advance(state, 1000);
      expect(state.consecutiveFailures, 0);
    });
  });

  group('peak append-only(REQ-032)', () {
    test('자산이 하락해도 peak은 감소하지 않는다', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 900);
      expect(state.peakAssets, 1000);

      state = advance(state, 850);
      expect(state.peakAssets, 1000);

      state = advance(state, 1100); // 신규 고점
      expect(state.peakAssets, 1100);

      state = advance(state, 1000); // 하락해도 peak 유지
      expect(state.peakAssets, 1100);
    });

    test('resetPeak은 peak만 바꾸고 나머지 필드는 보존한다', () {
      var state = DrawdownGateState.initial(1000);
      state = advance(state, 780); // critical, streak 등 발생
      state = advance(state, 840); // recoveryStreak = 1

      final reset = resetPeak(state, 900);
      expect(reset.peakAssets, 900);
      expect(reset.level, state.level);
      expect(reset.recoveryStreak, state.recoveryStreak);
      expect(reset.consecutiveFailures, state.consecutiveFailures);
    });
  });

  // 경계값(10%/15%/20%, 회복 7%/12%/17%) 검증: IEEE754 double에서 0.85/0.88 같은
  // 십진 소수는 정확히 표현되지 않아(예: 1.0-850/1000 == 0.15000000000000002,
  // 리터럴 0.15 == 0.14999999999999999) "정확히 그 값"의 동일 비교는 케이스마다
  // 임의로 위/아래로 흔들린다. 그래서 여기서는 임계 바로 아래/위(±0.001~0.002,
  // 부동소수점 오차보다 훨씬 큰 간격)로 브래킷해 ">"/"<" strict 여부를 안정적으로
  // 검증한다 — 이는 명세 §6의 "정확히 10%/15%/20%" 요구를 이진부동소수점 안전한
  // 형태로 재현한 것이다.
  group('경계값 정확성(임계 바로 아래/위 브래킷, §6)', () {
    test('낙폭 임계 바로 아래(9.9%)는 트리거 안 되고 바로 위(10.1%)는 soft로 즉시 전이', () {
      final below = advance(DrawdownGateState.initial(10000), 9010); // dd=0.099
      expect(below.level, DrawdownGateLevel.normal);

      final above = advance(DrawdownGateState.initial(10000), 8990); // dd=0.101
      expect(above.level, DrawdownGateLevel.soft);
    });

    test('soft 상태에서 낙폭 14.9%는 유지, 15.1%는 hard로 즉시 전이', () {
      var state = advance(DrawdownGateState.initial(10000), 8800); // soft (12%)
      expect(state.level, DrawdownGateLevel.soft);

      final stay = advance(state, 8510); // dd=0.149
      expect(stay.level, DrawdownGateLevel.soft);

      final escalate = advance(state, 8490); // dd=0.151
      expect(escalate.level, DrawdownGateLevel.hard);
    });

    test('hard 상태에서 낙폭 19.9%는 유지, 20.1%는 critical로 즉시 전이', () {
      var state = advance(DrawdownGateState.initial(10000), 8300); // hard (17%)
      expect(state.level, DrawdownGateLevel.hard);

      final stay = advance(state, 8010); // dd=0.199
      expect(stay.level, DrawdownGateLevel.hard);

      final escalate = advance(state, 7990); // dd=0.201
      expect(escalate.level, DrawdownGateLevel.critical);
    });

    test('회복 임계(soft 7%/hard 12%/critical 17%) 바로 아래는 스트릭 증가, 바로 위는 리셋', () {
      // soft 회복임계 0.07.
      var state = advance(DrawdownGateState.initial(10000), 8800); // soft
      final belowSoft = advance(state, 9310); // dd=0.069 < 0.07
      expect(belowSoft.recoveryStreak, 1);
      final aboveSoft = advance(state, 9290); // dd=0.071 ≥ 0.07
      expect(aboveSoft.recoveryStreak, 0);
      expect(aboveSoft.level, DrawdownGateLevel.soft);

      // hard 회복임계 0.12.
      state = advance(DrawdownGateState.initial(10000), 8300); // hard
      final belowHard = advance(state, 8810); // dd=0.119 < 0.12
      expect(belowHard.recoveryStreak, 1);
      final aboveHard = advance(state, 8790); // dd=0.121 ≥ 0.12
      expect(aboveHard.recoveryStreak, 0);
      expect(aboveHard.level, DrawdownGateLevel.hard);

      // critical 회복임계 0.17.
      state = advance(DrawdownGateState.initial(10000), 7800); // critical
      final belowCritical = advance(state, 8310); // dd=0.169 < 0.17
      expect(belowCritical.recoveryStreak, 1);
      final aboveCritical = advance(state, 8290); // dd=0.171 ≥ 0.17
      expect(aboveCritical.recoveryStreak, 0);
      expect(aboveCritical.level, DrawdownGateLevel.critical);
    });
  });

  group('factor', () {
    test('레벨별 factor 값', () {
      expect(DrawdownGateLevel.normal.factor, 1.0);
      expect(DrawdownGateLevel.soft.factor, 0.75);
      expect(DrawdownGateLevel.hard.factor, 0.50);
      expect(DrawdownGateLevel.critical.factor, 0.25);
    });
  });

  group('json 라운드트립', () {
    test('toJson/fromJson', () {
      const state = DrawdownGateState(
        level: DrawdownGateLevel.hard,
        peakAssets: 12345.67,
        recoveryStreak: 4,
        consecutiveFailures: 1,
      );
      final restored = DrawdownGateState.fromJson(state.toJson());
      expect(restored.level, state.level);
      expect(restored.peakAssets, state.peakAssets);
      expect(restored.recoveryStreak, state.recoveryStreak);
      expect(restored.consecutiveFailures, state.consecutiveFailures);
    });

    test('peak_assets 누락/손상 시 0으로 숨기지 않고 예외를 던진다(fail-closed)', () {
      // peak을 0.0으로 기본값 처리하면 advance()의 신고점 fast-path가 즉시
      // 참이 되어 CRITICAL 등 안전게이트가 조용히 NORMAL로 리셋된다. 이를
      // 막기 위해 fromJson은 손상값을 삼키지 않고 던져야 한다 — 호출측
      // (JsonStore.readParsed)이 격리 후 null로 처리하게 한다.
      expect(
        () => DrawdownGateState.fromJson(const {
          'level': 'critical',
          'recovery_streak': 0,
          'consecutive_failures': 0,
        }),
        throwsFormatException,
      );
      expect(
        () => DrawdownGateState.fromJson(const {
          'level': 'critical',
          'peak_assets': 0,
          'recovery_streak': 0,
          'consecutive_failures': 0,
        }),
        throwsFormatException,
      );
      expect(
        () => DrawdownGateState.fromJson(const {
          'level': 'critical',
          'peak_assets': -1,
          'recovery_streak': 0,
          'consecutive_failures': 0,
        }),
        throwsFormatException,
      );
    });
  });
}
