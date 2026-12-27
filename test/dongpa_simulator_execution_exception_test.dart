// ADR-0008 골든/의미론: 집행예외는 기본 빈 목록일 때 기존 simulate와 전 행
// 필드 단위로 100% 동일해야 하고(수식 불변의 증거), buySkipped/sellMissed는
// "집행 사실"만 반영해야 한다. 픽스처는 dongpa_capital_adjustment_test.dart와
// 동형(주말 제외 연속 거래일 + 사인파 종가).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa/dongpa_simulator.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_execution_exception.dart';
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
  expect(a.buyCommission, b.buyCommission, reason: reason);
  expect(a.sellTargetPrice, b.sellTargetPrice, reason: reason);
  expect(a.stopLossDate, b.stopLossDate, reason: reason);
  expect(a.sellDate, b.sellDate, reason: reason);
  expect(a.sellFillPrice, b.sellFillPrice, reason: reason);
  expect(a.sellAmount, b.sellAmount, reason: reason);
  expect(a.sellCommissionSec, b.sellCommissionSec, reason: reason);
  expect(a.realizedPnl, b.realizedPnl, reason: reason);
  expect(a.holdingQty, b.holdingQty, reason: reason);
  expect(a.evaluationAmount, b.evaluationAmount, reason: reason);
  expect(a.cashBalance, b.cashBalance, reason: reason);
  expect(a.totalAssets, b.totalAssets, reason: reason);
  expect(a.capital, b.capital, reason: reason);
  expect(a.isRenewed, b.isRenewed, reason: reason);
  expect(a.compoundAmount, b.compoundAmount, reason: reason);
  expect(a.periodRealizedPnl, b.periodRealizedPnl, reason: reason);
  expect(a.withdrawalRate, b.withdrawalRate, reason: reason);
  expect(a.withdrawalAmount, b.withdrawalAmount, reason: reason);
  expect(
    a.effectiveProfitCompoundRate,
    b.effectiveProfitCompoundRate,
    reason: reason,
  );
  expect(
    a.effectiveLossCompoundRate,
    b.effectiveLossCompoundRate,
    reason: reason,
  );
}

DongpaExecutionException _buySkipped(DateTime date) => DongpaExecutionException(
  id: DongpaExecutionException.buySkippedId('dongpa_soxl', date),
  type: DongpaExecutionExceptionType.buySkipped,
  date: date,
  reason: 'self_trade_guard',
);

DongpaExecutionException _sellMissed(DateTime buyDate, DateTime missedDate) =>
    DongpaExecutionException(
      id: DongpaExecutionException.sellMissedId(
        'dongpa_soxl',
        buyDate,
        missedDate,
      ),
      type: DongpaExecutionExceptionType.sellMissed,
      date: missedDate,
      positionBuyDate: buyDate,
      reason: 'manual',
    );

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
    safeSellRate: 0.05,
    safeHoldDays: 10,
    aggressiveBuyRate: 0.05,
    aggressiveSellRate: 0.04,
    aggressiveHoldDays: 7,
    renewalPeriod: 10,
    profitCompoundRate: 0.8,
    lossCompoundRate: 0.3,
    commissionRate: 0.0007,
  );

  List<SimRow> run({List<DongpaExecutionException> exceptions = const []}) =>
      simulate(
        config,
        prices,
        weekModes,
        holidays,
        today,
        executionExceptions: exceptions,
      );

  final baseline = run();

  int indexOfDate(DateTime d) => dates.indexWhere((x) => x == d);

  // 픽스처에서 시나리오별 대상 행을 찾는다. 미래 데이터 여유(runway)를 두어
  // 재계산된 매도일이 데이터 범위 안에 들어오게 한다.
  final targetSellIdx = baseline.indexWhere(
    (r) =>
        r.buyFillPrice != null &&
        r.sellDate != null &&
        r.stopLossDate != null &&
        r.sellDate!.isBefore(r.stopLossDate!) &&
        indexOfDate(r.sellDate!) < totalDays - 20,
  );
  final stopLossSellIdx = baseline.indexWhere(
    (r) =>
        r.buyFillPrice != null &&
        r.sellDate != null &&
        r.sellDate == r.stopLossDate &&
        indexOfDate(r.sellDate!) < totalDays - 20,
  );
  final noFillIdx = baseline.indexWhere((r) => r.buyFillPrice == null);
  final fillIdx = baseline.indexWhere((r) => r.buyFillPrice != null);

  test('픽스처 전제 — 목표가 매도·손절 매도·무체결일·체결일이 모두 존재한다', () {
    expect(targetSellIdx, greaterThanOrEqualTo(0));
    expect(stopLossSellIdx, greaterThanOrEqualTo(0));
    expect(noFillIdx, greaterThanOrEqualTo(0));
    expect(fillIdx, greaterThanOrEqualTo(0));
  });

  group('골든 — 기본 빈 목록', () {
    test('빈 목록은 인자 없는 기존 simulate와 전 행 동일하다', () {
      final legacy = simulate(config, prices, weekModes, holidays, today);
      expect(baseline.length, legacy.length);
      for (var i = 0; i < baseline.length; i++) {
        _expectRowEquals(baseline[i], legacy[i], i);
      }
    });

    test('인출 활성 설정에서도 빈 목록은 기존 simulate와 전 행 동일하다', () {
      // 갱신·복리·인출 필드(compoundAmount~effectiveLossCompoundRate)까지
      // 골든 비교가 실제로 그 경로를 지나가게 한다.
      final withdrawalConfig = config.copyWith(
        withdrawalStartDate: dates[0],
        withdrawalInitialRate: 0.2,
        withdrawalFinalRate: 0.5,
      );
      final withExceptionsArg = simulate(
        withdrawalConfig,
        prices,
        weekModes,
        holidays,
        today,
        executionExceptions: const [],
      );
      final legacy = simulate(
        withdrawalConfig,
        prices,
        weekModes,
        holidays,
        today,
      );
      expect(withExceptionsArg.length, legacy.length);
      var renewedRows = 0;
      for (var i = 0; i < withExceptionsArg.length; i++) {
        _expectRowEquals(withExceptionsArg[i], legacy[i], i);
        if (withExceptionsArg[i].isRenewed) renewedRows++;
      }
      expect(renewedRows, greaterThan(0));
    });

    test('손상·미래 예외만 있으면 sanitize에서 제외되어 기준선과 동일하다', () {
      final adjusted = run(
        exceptions: [
          // 빈 id — 손상.
          DongpaExecutionException(
            id: '',
            type: DongpaExecutionExceptionType.buySkipped,
            date: dates[10],
            reason: 'manual',
          ),
          // positionBuyDate 없는 sellMissed — 손상.
          DongpaExecutionException(
            id: 'bad-sellmiss',
            type: DongpaExecutionExceptionType.sellMissed,
            date: dates[10],
            reason: 'manual',
          ),
          // 미래(today 이후) — 제외.
          _buySkipped(today.add(const Duration(days: 30))),
        ],
      );
      expect(adjusted.length, baseline.length);
      for (var i = 0; i < baseline.length; i++) {
        _expectRowEquals(adjusted[i], baseline[i], i);
      }
    });
  });

  group('buySkipped', () {
    test('해당일 무체결·현금 불변·슬롯 미점유, 이전 행은 완전 동일', () {
      final k = fillIdx;
      final base = baseline[k];
      final adjusted = run(exceptions: [_buySkipped(base.date)]);

      for (var i = 0; i < k; i++) {
        _expectRowEquals(adjusted[i], baseline[i], i);
      }

      final row = adjusted[k];
      expect(row.buyFillPrice, isNull);
      expect(row.buyQty, isNull);
      expect(row.buyAmount, isNull);
      expect(row.sellTargetPrice, isNull);
      expect(row.stopLossDate, isNull);
      expect(row.sellDate, isNull);
      // 슬롯 미점유 → 보유수는 기준선에서 스킵된 수량만큼 줄어든다.
      expect(row.holdingQty, base.holdingQty - base.buyQty!);
      // 현금 불변 → 매수대금+수수료가 나가지 않는다(센트 반올림 허용).
      expect(
        row.cashBalance,
        closeTo(
          base.cashBalance + base.buyAmount! + base.buyCommission!,
          0.011,
        ),
      );
      // 이후 행도 원장 정합(총자산 = 평가 + 현금)이 유지된다.
      for (var i = k; i < adjusted.length; i++) {
        expect(
          adjusted[i].totalAssets,
          closeTo(
            adjusted[i].evaluationAmount + adjusted[i].cashBalance,
            0.011,
          ),
          reason: 'row $i',
        );
      }
    });

    test('체결이 원래 없던 날의 기록은 no-op — 전 행 동일', () {
      final adjusted = run(exceptions: [_buySkipped(baseline[noFillIdx].date)]);
      for (var i = 0; i < baseline.length; i++) {
        _expectRowEquals(adjusted[i], baseline[i], i);
      }
    });

    test('전 일자 스킵이면 포지션이 전혀 생기지 않는다(시즌/보유수 정합)', () {
      final adjusted = run(exceptions: [for (final d in dates) _buySkipped(d)]);
      for (var i = 0; i < adjusted.length; i++) {
        expect(adjusted[i].buyFillPrice, isNull, reason: 'row $i');
        expect(adjusted[i].holdingQty, 0, reason: 'row $i');
        expect(adjusted[i].season, 1, reason: 'row $i');
        expect(
          adjusted[i].cashBalance,
          config.initialCapital,
          reason: 'row $i',
        );
        expect(
          adjusted[i].totalAssets,
          config.initialCapital,
          reason: 'row $i',
        );
      }
    });
  });

  group('sellMissed', () {
    test('목표일 누락 → 다음 충족일(없으면 손절예정일) 종가 매도', () {
      final base = baseline[targetSellIdx];
      final missed = base.sellDate!;
      final adjusted = run(exceptions: [_sellMissed(base.date, missed)]);
      final row = adjusted[targetSellIdx];

      // 매수 자체는 불변.
      expect(row.buyFillPrice, base.buyFillPrice);
      expect(row.buyQty, base.buyQty);
      expect(row.sellTargetPrice, base.sellTargetPrice);
      expect(row.stopLossDate, base.stopLossDate);

      // 기대 매도일: 놓친 날 이후 첫 (날짜 < 손절예정일 && 종가 ≥ 목표가),
      // 없으면 손절예정일 — 스펙 §3.3 규칙을 테스트가 독립 계산한다.
      DateTime? expected;
      for (final (d, c) in prices) {
        if (d.isAfter(missed) &&
            d.isBefore(base.stopLossDate!) &&
            c >= base.sellTargetPrice!) {
          expected = d;
          break;
        }
      }
      expected ??= base.stopLossDate;

      expect(row.sellDate, expected);
      expect(row.sellDate, isNot(missed));
      // 매도체결가는 새 매도일의 종가다.
      final expectedClose = prices.firstWhere((p) => p.$1 == expected).$2;
      expect(row.sellFillPrice, expectedClose);
    });

    test('손절일 누락 → 다음 거래일 종가 매도', () {
      final base = baseline[stopLossSellIdx];
      final missed = base.sellDate!; // == stopLossDate
      final adjusted = run(exceptions: [_sellMissed(base.date, missed)]);
      final row = adjusted[stopLossSellIdx];

      final expected = dates[indexOfDate(missed) + 1];
      expect(row.sellDate, expected);
      final expectedClose = prices.firstWhere((p) => p.$1 == expected).$2;
      expect(row.sellFillPrice, expectedClose);
    });

    test('연속 누락 — 손절일과 그 다음 거래일 모두 누락이면 그 다음 날 매도', () {
      final base = baseline[stopLossSellIdx];
      final missed = base.sellDate!;
      final next = dates[indexOfDate(missed) + 1];
      final adjusted = run(
        exceptions: [
          _sellMissed(base.date, missed),
          _sellMissed(base.date, next),
        ],
      );
      final row = adjusted[stopLossSellIdx];
      expect(row.sellDate, dates[indexOfDate(missed) + 2]);
    });

    test('매도일 이동 후에도 시즌·보유수·원장 정합이 유지된다', () {
      final base = baseline[stopLossSellIdx];
      final adjusted = run(
        exceptions: [_sellMissed(base.date, base.sellDate!)],
      );
      var prevSeason = 0;
      for (var i = 0; i < adjusted.length; i++) {
        final r = adjusted[i];
        expect(r.holdingQty, greaterThanOrEqualTo(0), reason: 'row $i');
        expect(r.season, greaterThanOrEqualTo(1), reason: 'row $i');
        expect(r.season, greaterThanOrEqualTo(prevSeason), reason: 'row $i');
        prevSeason = r.season;
        expect(
          r.totalAssets,
          closeTo(r.evaluationAmount + r.cashBalance, 0.011),
          reason: 'row $i',
        );
      }
      // 놓친 날(원 매도일)에는 매도가 없고, 하루 더 보유된다.
      final missedDayIdx = indexOfDate(base.sellDate!);
      expect(
        adjusted[missedDayIdx].holdingQty,
        baseline[missedDayIdx].holdingQty + base.buyQty!,
      );
    });
  });
}
