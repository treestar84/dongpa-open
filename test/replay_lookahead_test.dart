// 시뮬레이터 미래 데이터 참조(lookahead) 방지 결정론적 회귀 테스트.
//
// simulate()를 (a) 전체 기간을 today=T로 실행한 결과와 (b) 동일한 가격
// 시계열을 today=T-30거래일(절단)로 실행한 결과와 비교한다. 겹치는 구간
// (day 0..cutoffIndex)의 SimRow가 필드 단위로 완전히 일치해야 한다 — 그렇지
// 않다면 엔진이 today 시점 이후의 데이터를 몰래 참조하는 lookahead 버그이다.
// 앱은 이 패턴(prices는 전체, today만 다르게)을 simCutoff 드리프트 투영에
// 그대로 사용하므로(lib/data/dongpa/dongpa_state_builder.dart), 이 테스트는
// 그 전제를 지켜준다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa/dongpa_simulator.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

/// 주말을 건너뛰고 [count]개의 거래일 날짜를 결정론적으로 생성한다.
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

/// 사인파 + 완만한 상승 트렌드로 만든 결정론적 종가 시계열. 진폭이 충분히
/// 커서 매수 체결/목표가 도달/스탑로스 만기 등 시뮬레이터 분기를 두루 지난다.
double _closeFor(int i) => 100 + 15 * math.sin(i * 0.3) + 0.1 * i;

void main() {
  const totalDays = 120;
  const cutoffIndex = 89; // T-30 (마지막 인덱스 119에서 30 거래일 이전)

  final dates = _tradingDates(DateTime(2024, 1, 1), totalDays);
  final prices = [for (var i = 0; i < totalDays; i++) (dates[i], _closeFor(i))];

  // weekMode 경계를 절단 시점(cutoffIndex)과 정확히 맞물리게 배치한다:
  // safe(0..49) -> aggressive(50..89) -> safe(90..119). cutoffIndex(89)가
  // 바로 aggressive 구간의 마지막 날이라, 절단이 모드 전환 경계와 교차한다.
  final weekModes = [
    WeekMode(start: dates[0], end: dates[49], mode: DongpaMode.safe),
    WeekMode(start: dates[50], end: dates[89], mode: DongpaMode.aggressive),
    WeekMode(
      start: dates[90],
      end: dates[totalDays - 1],
      mode: DongpaMode.safe,
    ),
  ];

  final holidays = <DateTime>{};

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

  test('UTC 일봉과 현지 설정의 시작일·종료일·모드를 거래일 기준으로 맞춘다', () {
    final from = DateTime(2026, 3, 6);
    final to = DateTime(2026, 3, 9);
    final bars = [
      (DateTime.utc(2026, 3, 6), 100.0),
      (DateTime.utc(2026, 3, 9), 100.0),
    ];
    final rows = simulate(
      config.copyWith(startDate: from, aggressiveHoldDays: 1),
      bars,
      [WeekMode(start: from, end: to, mode: DongpaMode.aggressive)],
      holidays,
      to,
    );
    expect(rows.map((r) => r.date), bars.map((p) => p.$1));
    expect(rows.map((r) => r.mode), everyElement(DongpaMode.aggressive));
    expect(rows.first.stopLossDate, bars.last.$1);
    expect(
      rows.first.sellDate,
      isNull,
      reason: '진행 중인 주문표의 당일 MOC는 체결로 미리 계산하지 않는다',
    );
  });

  // sellDate/sellFillPrice/sellAmount/sellCommissionSec/realizedPnl은 매수일
  // 행에 "체결 시점에 앞으로 언제 팔릴지"를 findSellDate()로 미리 계산해
  // 기록한다(스탑로스/목표가 도달 시점 탐색은 today 경계까지만 허용). 그 매도
  // 시점이 today보다 미래이면 아직 "확정되지 않은 미래"이므로 null이 맞고,
  // today 경계 안(<= cutoffDate)에서 확정되면 두 실행 모두 같은 값을 내야
  // 한다. 즉 절단 실행에서 조기에 null이 나오는 것 자체는 버그가 아니라
  // "아직 모르는 미래"를 정직하게 비워두는 것 — 실제 버그라면 두 실행이
  // *서로 다른(둘 다 non-null인) 값*을 내거나, 확정 가능한 구간인데 절단
  // 쪽이 틀린 값을 낸다.
  void expectResolvedOrDeferred<T>(
    T? fullValue,
    T? truncatedValue,
    bool fullResolvedWithinCutoff,
    String label,
    String reason,
  ) {
    if (fullResolvedWithinCutoff) {
      expect(truncatedValue, fullValue, reason: '$reason: $label');
    } else {
      expect(
        truncatedValue,
        anyOf(isNull, equals(fullValue)),
        reason: '$reason: $label (미래 미확정 구간은 null 또는 full과 동일해야 함)',
      );
    }
  }

  void expectRowsEqual(SimRow a, SimRow b, int i, DateTime cutoffDate) {
    final reason = 'day index $i (${a.date})';
    expect(b.date, a.date, reason: '$reason: date');
    expect(b.tradingDay, a.tradingDay, reason: '$reason: tradingDay');
    expect(b.season, a.season, reason: '$reason: season');
    expect(b.mode, a.mode, reason: '$reason: mode');
    expect(b.seedAmount, a.seedAmount, reason: '$reason: seedAmount');
    expect(b.buyOrderPrice, a.buyOrderPrice, reason: '$reason: buyOrderPrice');
    expect(b.closePrice, a.closePrice, reason: '$reason: closePrice');
    expect(b.buyFillPrice, a.buyFillPrice, reason: '$reason: buyFillPrice');
    expect(b.buyQty, a.buyQty, reason: '$reason: buyQty');
    expect(b.buyAmount, a.buyAmount, reason: '$reason: buyAmount');
    expect(b.buyCommission, a.buyCommission, reason: '$reason: buyCommission');
    expect(
      b.sellTargetPrice,
      a.sellTargetPrice,
      reason: '$reason: sellTargetPrice',
    );
    expect(b.stopLossDate, a.stopLossDate, reason: '$reason: stopLossDate');

    final fullResolvedWithinCutoff =
        a.sellDate != null && !a.sellDate!.isAfter(cutoffDate);
    expectResolvedOrDeferred(
      a.sellDate,
      b.sellDate,
      fullResolvedWithinCutoff,
      'sellDate',
      reason,
    );
    expectResolvedOrDeferred(
      a.sellFillPrice,
      b.sellFillPrice,
      fullResolvedWithinCutoff,
      'sellFillPrice',
      reason,
    );
    expectResolvedOrDeferred(
      a.sellAmount,
      b.sellAmount,
      fullResolvedWithinCutoff,
      'sellAmount',
      reason,
    );
    expectResolvedOrDeferred(
      a.sellCommissionSec,
      b.sellCommissionSec,
      fullResolvedWithinCutoff,
      'sellCommissionSec',
      reason,
    );
    expectResolvedOrDeferred(
      a.realizedPnl,
      b.realizedPnl,
      fullResolvedWithinCutoff,
      'realizedPnl',
      reason,
    );
    expect(b.holdingQty, a.holdingQty, reason: '$reason: holdingQty');
    expect(
      b.evaluationAmount,
      a.evaluationAmount,
      reason: '$reason: evaluationAmount',
    );
    expect(b.cashBalance, a.cashBalance, reason: '$reason: cashBalance');
    expect(b.totalAssets, a.totalAssets, reason: '$reason: totalAssets');
    expect(b.capital, a.capital, reason: '$reason: capital');
    expect(b.isRenewed, a.isRenewed, reason: '$reason: isRenewed');
    expect(
      b.compoundAmount,
      a.compoundAmount,
      reason: '$reason: compoundAmount',
    );
    expect(
      b.periodRealizedPnl,
      a.periodRealizedPnl,
      reason: '$reason: periodRealizedPnl',
    );
    expect(
      b.withdrawalRate,
      a.withdrawalRate,
      reason: '$reason: withdrawalRate',
    );
    expect(
      b.withdrawalAmount,
      a.withdrawalAmount,
      reason: '$reason: withdrawalAmount',
    );
    expect(
      b.effectiveProfitCompoundRate,
      a.effectiveProfitCompoundRate,
      reason: '$reason: effectiveProfitCompoundRate',
    );
    expect(
      b.effectiveLossCompoundRate,
      a.effectiveLossCompoundRate,
      reason: '$reason: effectiveLossCompoundRate',
    );
  }

  group('replay lookahead', () {
    test('전체 기간 실행과 T-30 절단 실행이 겹치는 구간에서 필드 단위로 일치한다', () {
      final full = simulate(config, prices, weekModes, holidays, dates.last);
      final truncated = simulate(
        config,
        prices,
        weekModes,
        holidays,
        dates[cutoffIndex],
      );

      expect(full.length, totalDays);
      expect(truncated.length, cutoffIndex + 1);

      for (var i = 0; i <= cutoffIndex; i++) {
        expectRowsEqual(full[i], truncated[i], i, dates[cutoffIndex]);
      }
    });

    test('절단 시점이 weekMode 경계보다 하루 이전이어도 겹치는 구간이 일치한다', () {
      const earlierCutoffIndex = 88; // 경계(89) 바로 앞
      final full = simulate(config, prices, weekModes, holidays, dates.last);
      final truncated = simulate(
        config,
        prices,
        weekModes,
        holidays,
        dates[earlierCutoffIndex],
      );

      expect(truncated.length, earlierCutoffIndex + 1);
      for (var i = 0; i <= earlierCutoffIndex; i++) {
        expectRowsEqual(full[i], truncated[i], i, dates[earlierCutoffIndex]);
      }
    });
  });
}
