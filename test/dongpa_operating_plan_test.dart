import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_plan.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';

void main() {
  test('real cash and occupied slots determine next-day buy, not replay', () {
    final state = DongpaOperatingState(
      asOf: '20261002',
      capital: 13000,
      cash: 90,
      completedDays: 3,
      season: 1,
      outsideQty: 0,
      lots: const [],
      note: 'broker statement checked',
    );
    final plan = buildDongpaOperatingPlan(
      state: state,
      config: DongpaConfig.defaultConfig,
      tradingDate: '20261005',
      previousClose: 40,
      mode: DongpaMode.safe,
      holidays: {},
    );
    expect(plan.single.side, 'buy');
    expect(plan.single.qty, 2);
    expect(plan.single.price, 41.2);
  });
  test('cannot silently skip days after the confirmed state', () {
    final state = DongpaOperatingState(
      asOf: '20261002',
      capital: 13000,
      cash: 13000,
      completedDays: 3,
      season: 1,
      outsideQty: 0,
      lots: const [],
      note: 'broker statement checked',
    );
    expect(
      () => buildDongpaOperatingPlan(
        state: state,
        config: DongpaConfig.defaultConfig,
        tradingDate: '20261006',
        previousClose: 40,
        mode: DongpaMode.safe,
        holidays: {},
      ),
      throwsA(anything),
    );
  });
  test('occupied slots are not freed by same-day MOC; targets stay frozen', () {
    final state = DongpaOperatingState(
      asOf: '20261002',
      capital: 13000,
      cash: 13000,
      completedDays: 8,
      season: 1,
      outsideQty: 0,
      note: 'verified',
      lots: const [
        DongpaOperatingLot(
          id: 'a',
          buyDate: '20260930',
          qty: 7,
          costBasis: 280.4,
          targetPrice: 41.11,
          stopDate: '20261005',
          evidence: 'statement',
        ),
        DongpaOperatingLot(
          id: 'b',
          buyDate: '20261001',
          qty: 3,
          costBasis: 123.5,
          targetPrice: 43.25,
          stopDate: '20261006',
          evidence: 'statement',
        ),
      ],
    );
    final plan = buildDongpaOperatingPlan(
      state: state,
      config: DongpaConfig.defaultConfig.copyWith(seedSplit: 2),
      tradingDate: '20261005',
      previousClose: 40,
      mode: DongpaMode.aggressive,
      holidays: {},
    );
    expect(plan.length, 2);
    expect(plan.first.method, 'MOC');
    expect(plan.first.qty, 7);
    expect(plan.last.method, 'LOC');
    expect(plan.last.price, 43.25);
  });
  test(
    'verified overdue lot is proposed as next-session MOC with frozen quantity',
    () {
      final state = DongpaOperatingState(
        asOf: '20261002',
        capital: 13000,
        cash: 13000,
        completedDays: 8,
        season: 1,
        outsideQty: 0,
        note: 'verified',
        lots: const [
          DongpaOperatingLot(
            id: 'a',
            buyDate: '20260901',
            qty: 7,
            costBasis: 280.4,
            targetPrice: 41.11,
            stopDate: '20261002',
            evidence: 'statement',
          ),
        ],
      );
      final lines = buildDongpaOperatingPlan(
        state: state,
        config: DongpaConfig.defaultConfig,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
        holidays: {},
      );
      final sell = lines.singleWhere((l) => l.side == 'sell');
      expect(sell.method, 'MOC');
      expect(sell.qty, 7);
      expect(sell.price, 0);
      expect(sell.lotId, 'a');
      expect(state.lots.single.stopDate, '20261002');
    },
  );
  test('first-day unrounded seed cannot exceed actual allocated cash', () {
    final state = DongpaOperatingState(
      asOf: '20261002',
      capital: 13000,
      cash: 90,
      completedDays: 0,
      season: 1,
      outsideQty: 0,
      note: 'verified',
      lots: const [],
    );
    expect(
      () => buildDongpaOperatingPlan(
        state: state,
        config: DongpaConfig.defaultConfig,
        tradingDate: '20261005',
        previousClose: 40,
        mode: DongpaMode.safe,
        holidays: {},
      ),
      throwsA(anything),
    );
  });
}
