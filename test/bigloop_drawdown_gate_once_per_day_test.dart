// advanceOncePerDay(§16 P3) — 같은 운영일 중복 호출 방지 래퍼.
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';

void main() {
  test('같은 날짜의 추가 낙폭도 즉시 반영한다', () {
    final initial = DrawdownGateState.initial(1000);
    final day1 = DateTime(2026, 7, 25);

    final first = advanceOncePerDay(
      prev: initial,
      totalAssets: 880, // soft로 전이
      operatingDate: day1,
      lastAdvancedDate: null,
    );
    expect(first.level, DrawdownGateLevel.soft);

    // 회복 카운트의 중복 방지가 손실 악화를 숨겨서는 안 된다.
    final secondSameDay = advanceOncePerDay(
      prev: first,
      totalAssets: 700,
      operatingDate: day1,
      lastAdvancedDate: day1,
    );
    expect(secondSameDay.level, DrawdownGateLevel.critical);
    expect(secondSameDay.recoveryStreak, 0);
  });

  test('같은 날짜의 저녁 급락을 아침 상태로 숨기지 않는다', () {
    final initial = DrawdownGateState.initial(1000);
    final morning = DateTime(2026, 7, 25, 9, 0);
    final evening = DateTime(2026, 7, 25, 21, 30);

    final first = advanceOncePerDay(
      prev: initial,
      totalAssets: 880,
      operatingDate: morning,
      lastAdvancedDate: null,
    );
    final second = advanceOncePerDay(
      prev: first,
      totalAssets: 700,
      operatingDate: evening,
      lastAdvancedDate: morning,
    );
    expect(second.level, DrawdownGateLevel.critical);
  });

  test('날짜가 바뀌면 실제로 advance가 적용된다', () {
    final initial = DrawdownGateState.initial(1000);
    final day1 = DateTime(2026, 7, 25);
    final day2 = DateTime(2026, 7, 26);

    final first = advanceOncePerDay(
      prev: initial,
      totalAssets: 880,
      operatingDate: day1,
      lastAdvancedDate: null,
    );
    expect(first.level, DrawdownGateLevel.soft);

    final second = advanceOncePerDay(
      prev: first,
      totalAssets: 700,
      operatingDate: day2,
      lastAdvancedDate: day1,
    );
    expect(second.level, DrawdownGateLevel.critical);
  });

  test('lastAdvancedDate가 null이면(최초 실행) 항상 advance된다', () {
    final initial = DrawdownGateState.initial(1000);
    final result = advanceOncePerDay(
      prev: initial,
      totalAssets: 880,
      operatingDate: DateTime(2026, 7, 25),
      lastAdvancedDate: null,
    );
    expect(result.level, DrawdownGateLevel.soft);
  });
}
