// run_history_decay.dart 순수 함수 테스트. 같은 configHash 기록열에서 감쇠
// 상태를 결정론적으로 파생하는지 검증한다.
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/strategy/decay_state_machine.dart';
import 'package:trade_bot/domain/strategy/run_history_decay.dart';

RunHistoryDecayPoint _p(int day, double sharpe) =>
    RunHistoryDecayPoint(executedAt: DateTime(2026, 1, day), sharpe: sharpe);

void main() {
  test('1건이면 null(판정 불가)', () {
    expect(deriveRunHistoryDecayState([_p(1, 1.2)]), isNull);
  });

  test('기준선 샤프가 0 이하이면 null(비율 정의 불가)', () {
    expect(
      deriveRunHistoryDecayState([_p(1, 0), _p(2, 0.5), _p(3, 0.8)]),
      isNull,
    );
    expect(
      deriveRunHistoryDecayState([_p(1, -0.3), _p(2, 0.5)]),
      isNull,
    );
  });

  test('건강한 성과 유지면 active', () {
    final state = deriveRunHistoryDecayState([
      _p(1, 1.2),
      _p(2, 1.3),
      _p(3, 1.1),
      _p(4, 1.25),
    ]);
    expect(state, DecayState.active);
  });

  test('건강 이하가 3회 연속이면 monitoring으로 전환', () {
    // 기준선 1.2 → 이후 비율 0.5 미만(샤프 0.5)로 3회 연속 악화.
    final state = deriveRunHistoryDecayState([
      _p(1, 1.2),
      _p(2, 0.5),
      _p(3, 0.5),
      _p(4, 0.5),
    ]);
    expect(state, DecayState.monitoring);
  });

  test('악화 후 건강 관측 1회로 active 복귀(히스테리시스)', () {
    final state = deriveRunHistoryDecayState([
      _p(1, 1.2),
      _p(2, 0.5),
      _p(3, 0.5),
      _p(4, 0.5), // monitoring 진입
      _p(5, 1.3), // 건강 1회 → active 복귀
    ]);
    expect(state, DecayState.active);
  });

  test('입력 순서와 무관하게 executedAt 기준으로 정렬해 판정한다', () {
    final ordered = deriveRunHistoryDecayState([
      _p(1, 1.2),
      _p(2, 0.5),
      _p(3, 0.5),
      _p(4, 0.5),
    ]);
    final shuffled = deriveRunHistoryDecayState([
      _p(4, 0.5),
      _p(1, 1.2),
      _p(3, 0.5),
      _p(2, 0.5),
    ]);
    expect(shuffled, ordered);
  });
}
