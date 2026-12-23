// bond_sgov 리밸런싱 규칙(§9.2, REQ-063~065) 골든·엣지 테스트.
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/bondsgov/bond_sgov_calc.dart';

void main() {
  group('isBondSgovRebalanceDay', () {
    test('평범한 월요일은 리밸런싱일이다', () {
      // 2026-07-27은 월요일.
      expect(isBondSgovRebalanceDay(DateTime(2026, 7, 27), {}), isTrue);
    });

    test('월요일이 휴장이면 화요일이 그 주의 리밸런싱일이 된다', () {
      final holidays = {DateTime(2026, 7, 27)};
      expect(isBondSgovRebalanceDay(DateTime(2026, 7, 27), holidays), isFalse);
      expect(isBondSgovRebalanceDay(DateTime(2026, 7, 28), holidays), isTrue);
    });

    test('월~화가 모두 휴장이면 수요일이 리밸런싱일이 된다', () {
      final holidays = {DateTime(2026, 7, 27), DateTime(2026, 7, 28)};
      expect(isBondSgovRebalanceDay(DateTime(2026, 7, 29), holidays), isTrue);
    });

    test('화요일(월요일이 평일)이면 리밸런싱일이 아니다', () {
      expect(isBondSgovRebalanceDay(DateTime(2026, 7, 28), {}), isFalse);
    });

    test('주말은 리밸런싱일이 아니다', () {
      // 2026-08-01은 토요일.
      expect(isBondSgovRebalanceDay(DateTime(2026, 8, 1), {}), isFalse);
    });

    test('오늘 자체가 휴장이면 리밸런싱일이 아니다', () {
      final holidays = {DateTime(2026, 7, 27)};
      expect(isBondSgovRebalanceDay(DateTime(2026, 7, 27), holidays), isFalse);
    });
  });

  group('computeBondSgovRebalance — 목표 주수(REQ-063)', () {
    final monday = DateTime(2026, 7, 27);

    test('목표 주수 = floor(배분×0.98/종가)', () {
      final plan = computeBondSgovRebalance(
        allocatedNotional: 10000,
        currentQty: 0,
        latestClose: 100.35,
        date: monday,
        holidays: {},
      )!;
      // 10000*0.98/100.35 = 97.658... → floor 97.
      expect(plan.targetQty, 97);
    });

    test('배분 0이면 목표 주수 0', () {
      final plan = computeBondSgovRebalance(
        allocatedNotional: 0,
        currentQty: 5,
        latestClose: 100,
        date: monday,
        holidays: {},
      )!;
      expect(plan.targetQty, 0);
      expect(plan.action, BondSgovRebalanceAction.sell);
    });
  });

  group('computeBondSgovRebalance — 밴드(REQ-063 ±1주)', () {
    final monday = DateTime(2026, 7, 27);

    test('차이가 밴드 이내면 hold', () {
      // 목표 97, 현재 96 → 차이 1 (밴드 초과 아님, "초과"만 트리거).
      final plan = computeBondSgovRebalance(
        allocatedNotional: 10000,
        currentQty: 96,
        latestClose: 100.35,
        date: monday,
        holidays: {},
      )!;
      expect(plan.action, BondSgovRebalanceAction.hold);
    });

    test('차이가 밴드를 초과하면 리밸런싱일에 매수/매도', () {
      final buy = computeBondSgovRebalance(
        allocatedNotional: 10000,
        currentQty: 90,
        latestClose: 100.35,
        date: monday,
        holidays: {},
      )!;
      expect(buy.action, BondSgovRebalanceAction.buy);
      expect(buy.diffQty, 7); // 97-90

      final sell = computeBondSgovRebalance(
        allocatedNotional: 5000,
        currentQty: 90,
        latestClose: 100.35,
        date: monday,
        holidays: {},
      )!;
      expect(sell.action, BondSgovRebalanceAction.sell);
      expect(sell.isImmediateReduction, isFalse); // 리밸런싱일이라 즉시성 아님
    });
  });

  group('computeBondSgovRebalance — 주기·즉시매도(REQ-063/064)', () {
    final tuesday = DateTime(2026, 7, 28); // 리밸런싱일 아님

    test('증가 방향은 리밸런싱일이 아니면 hold(대기)', () {
      final plan = computeBondSgovRebalance(
        allocatedNotional: 10000,
        currentQty: 50,
        latestClose: 100.35,
        date: tuesday,
        holidays: {},
      )!;
      expect(plan.action, BondSgovRebalanceAction.hold);
      expect(plan.diffQty, greaterThan(0));
    });

    test('축소 방향은 리밸런싱일이 아니어도 즉시 매도(REQ-064)', () {
      final plan = computeBondSgovRebalance(
        allocatedNotional: 3000,
        currentQty: 90,
        latestClose: 100.35,
        date: tuesday,
        holidays: {},
      )!;
      expect(plan.action, BondSgovRebalanceAction.sell);
      expect(plan.isImmediateReduction, isTrue);
    });

    test('축소 방향이라도 밴드 이내면 hold', () {
      final plan = computeBondSgovRebalance(
        allocatedNotional: 10000,
        currentQty: 97, // 목표 97과 동일
        latestClose: 100.35,
        date: tuesday,
        holidays: {},
      )!;
      expect(plan.action, BondSgovRebalanceAction.hold);
      expect(plan.isImmediateReduction, isFalse);
    });
  });

  group('fail-closed(REQ-065)', () {
    final monday = DateTime(2026, 7, 27);

    test('종가가 0/음수/NaN/Infinity면 null(산출 거부)', () {
      for (final bad in [0.0, -10.0, double.nan, double.infinity]) {
        final plan = computeBondSgovRebalance(
          allocatedNotional: 10000,
          currentQty: 0,
          latestClose: bad,
          date: monday,
          holidays: {},
        );
        expect(plan, isNull, reason: 'close=$bad');
      }
    });

    test('배분이 음수/비유한이면 null', () {
      for (final bad in [-1.0, double.nan, double.infinity]) {
        final plan = computeBondSgovRebalance(
          allocatedNotional: bad,
          currentQty: 0,
          latestClose: 100,
          date: monday,
          holidays: {},
        );
        expect(plan, isNull, reason: 'allocated=$bad');
      }
    });
  });

  group('결정론', () {
    test('같은 입력은 항상 같은 결과', () {
      final a = computeBondSgovRebalance(
        allocatedNotional: 10000,
        currentQty: 90,
        latestClose: 100.35,
        date: DateTime(2026, 7, 27),
        holidays: {},
      );
      final b = computeBondSgovRebalance(
        allocatedNotional: 10000,
        currentQty: 90,
        latestClose: 100.35,
        date: DateTime(2026, 7, 27),
        holidays: {},
      );
      expect(a!.targetQty, b!.targetQty);
      expect(a.action, b.action);
    });
  });
}
