// REQ-058(DEC-8) 골든: 큰루프 자본 조정은 발효일 이후 첫 투자금갱신 경계에서만
// capital에 반영되고, 그 이전 구간의 SimRow는 조정이 없을 때와 필드 단위로
// 완전히 동일해야 한다(소급 재작성 금지). 기본 빈 목록은 기존 동작과 100%
// 동일해야 한다 — 이 파일이 그 계약의 골든 증거다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa/dongpa_simulator.dart';
import 'package:trade_bot/domain/dongpa/dongpa_capital_adjustment.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

List<DateTime> _tradingDates(DateTime start, int count) {
  final dates = <DateTime>[];
  var d = start;
  while (dates.length < count) {
    if (d.weekday != DateTime.saturday && d.weekday != DateTime.sunday) {
      dates.add(d);
    }
    d = shiftCivilDate(d, 1);
  }
  return dates;
}

double _closeFor(int i) => 100 + 15 * math.sin(i * 0.3) + 0.1 * i;

void _expectRowEquals(SimRow a, SimRow b, int index) {
  final reason = 'row $index (${a.date})';
  expect(a.date, b.date, reason: reason);
  expect(a.tradingDay, b.tradingDay, reason: reason);
  expect(a.season, b.season, reason: reason);
  expect(a.mode, b.mode, reason: reason);
  expect(a.seedAmount, b.seedAmount, reason: reason);
  expect(a.buyOrderPrice, b.buyOrderPrice, reason: reason);
  expect(a.closePrice, b.closePrice, reason: reason);
  expect(a.buyFillPrice, b.buyFillPrice, reason: reason);
  expect(a.buyQty, b.buyQty, reason: reason);
  expect(a.buyAmount, b.buyAmount, reason: reason);
  expect(a.sellTargetPrice, b.sellTargetPrice, reason: reason);
  expect(a.stopLossDate, b.stopLossDate, reason: reason);
  expect(a.sellDate, b.sellDate, reason: reason);
  expect(a.sellFillPrice, b.sellFillPrice, reason: reason);
  expect(a.realizedPnl, b.realizedPnl, reason: reason);
  expect(a.holdingQty, b.holdingQty, reason: reason);
  expect(a.cashBalance, b.cashBalance, reason: reason);
  expect(a.totalAssets, b.totalAssets, reason: reason);
  expect(a.capital, b.capital, reason: reason);
  expect(a.isRenewed, b.isRenewed, reason: reason);
}

void main() {
  const totalDays = 120;
  final dates = _tradingDates(DateTime(2024, 1, 1), totalDays);
  final prices = [for (var i = 0; i < totalDays; i++) (dates[i], _closeFor(i))];
  final weekModes = [
    WeekMode(start: dates[0], end: dates[totalDays - 1], mode: DongpaMode.safe),
  ];
  final holidays = <DateTime>{};
  final today = dates[totalDays - 1];

  final config = DongpaConfig(
    startDate: dates[0],
    initialCapital: 10000000,
    seedSplit: 5,
    safeBuyRate: 0.03,
    safeSellRate: 0.02,
    safeHoldDays: 20,
    aggressiveBuyRate: 0.05,
    aggressiveSellRate: 0.04,
    aggressiveHoldDays: 7,
    renewalPeriod: 10,
    profitCompoundRate: 0.8,
    lossCompoundRate: 0.3,
    commissionRate: 0.0007,
  );

  List<SimRow> run({List<DongpaCapitalAdjustment> adjustments = const []}) =>
      simulate(
        config,
        prices,
        weekModes,
        holidays,
        today,
        capitalAdjustments: adjustments,
      );

  final baseline = run();

  test('기본(빈 목록)은 파라미터 없는 기존 호출과 완전히 동일하다', () {
    final legacy = simulate(config, prices, weekModes, holidays, today);
    expect(baseline.length, legacy.length);
    for (var i = 0; i < baseline.length; i++) {
      _expectRowEquals(baseline[i], legacy[i], i);
    }
  });

  test('조정은 발효일 이후 첫 갱신 경계에서만 반영되고 과거 행은 불변이다', () {
    // 발효일 dates[45] → renewalPeriod 10이므로 첫 반영 갱신일은
    // tradingDayCount 50 = index 49다.
    const target = 5000000.0;
    final adjusted = run(
      adjustments: [
        DongpaCapitalAdjustment(
          id: 'plan-test',
          effectiveFrom: dates[45],
          targetCapital: target,
        ),
      ],
    );

    expect(adjusted.length, baseline.length);
    // 반영 경계 이전(0..48)은 필드 단위 완전 동일 — 소급 재작성 금지의 증거.
    for (var i = 0; i < 49; i++) {
      _expectRowEquals(adjusted[i], baseline[i], i);
    }
    // 반영 갱신일(index 49): capital이 목표값으로 덮인다.
    expect(adjusted[49].isRenewed, isTrue);
    expect(adjusted[49].capital, target);
    expect(baseline[49].capital, isNot(target));
    // 이후 시드 사이징이 새 자본 기준으로 달라진다(전체가 같다면 반영 실패).
    final divergedSeed = List.generate(
      totalDays - 50,
      (i) => adjusted[50 + i].seedAmount != baseline[50 + i].seedAmount,
    ).any((d) => d);
    expect(divergedSeed, isTrue);
  });

  test('발효일이 갱신일과 같은 날이면 그 갱신에 즉시 반영된다', () {
    const target = 7000000.0;
    // index 49 = tradingDayCount 50 = 갱신일 그 자체를 발효일로 지정.
    final adjusted = run(
      adjustments: [
        DongpaCapitalAdjustment(
          id: 'plan-same-day',
          effectiveFrom: dates[49],
          targetCapital: target,
        ),
      ],
    );
    expect(adjusted[49].capital, target);
    for (var i = 0; i < 49; i++) {
      _expectRowEquals(adjusted[i], baseline[i], i);
    }
  });

  test('손상 조정(0/NaN/음수 자본)은 무시되어 기준선과 동일하다', () {
    final adjusted = run(
      adjustments: [
        DongpaCapitalAdjustment(
          id: 'bad-zero',
          effectiveFrom: dates[30],
          targetCapital: 0,
        ),
        DongpaCapitalAdjustment(
          id: 'bad-nan',
          effectiveFrom: dates[30],
          targetCapital: double.nan,
        ),
        DongpaCapitalAdjustment(
          id: 'bad-negative',
          effectiveFrom: dates[30],
          targetCapital: -1000,
        ),
      ],
    );
    for (var i = 0; i < baseline.length; i++) {
      _expectRowEquals(adjusted[i], baseline[i], i);
    }
  });

  test('같은 경계에 여러 조정이 밀려 있으면 마지막(최신 발효) 조정이 이긴다', () {
    final adjusted = run(
      adjustments: [
        DongpaCapitalAdjustment(
          id: 'older',
          effectiveFrom: dates[41],
          targetCapital: 3000000,
        ),
        DongpaCapitalAdjustment(
          id: 'newer',
          effectiveFrom: dates[45],
          targetCapital: 6000000,
        ),
      ],
    );
    expect(adjusted[49].capital, 6000000);
  });

  test('입력 순서와 무관하게 발효일 순으로 정렬되어 결정론적이다', () {
    final a = run(
      adjustments: [
        DongpaCapitalAdjustment(
          id: 'newer',
          effectiveFrom: dates[45],
          targetCapital: 6000000,
        ),
        DongpaCapitalAdjustment(
          id: 'older',
          effectiveFrom: dates[41],
          targetCapital: 3000000,
        ),
      ],
    );
    final b = run(
      adjustments: [
        DongpaCapitalAdjustment(
          id: 'older',
          effectiveFrom: dates[41],
          targetCapital: 3000000,
        ),
        DongpaCapitalAdjustment(
          id: 'newer',
          effectiveFrom: dates[45],
          targetCapital: 6000000,
        ),
      ],
    );
    for (var i = 0; i < a.length; i++) {
      _expectRowEquals(a[i], b[i], i);
    }
  });
}
