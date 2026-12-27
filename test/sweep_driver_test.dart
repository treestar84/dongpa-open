// SweepDriver(runSweep/runWalkForward/expandGrid) 회귀 테스트. 합성 가격
// 시계열로 실제 simulate()를 돌려 결정론·정렬·상한·워크포워드 창 분할을
// 검증한다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/data/backtest/sweep_driver.dart';
import 'package:trade_bot/domain/backtest/sweep_models.dart';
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

DongpaConfig _baseConfig(DateTime startDate) => DongpaConfig(
  startDate: startDate,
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

void main() {
  const totalDays = 260; // 워크포워드 창(24개월/6개월)이 굴러갈 만큼 넉넉히.
  final dates = _tradingDates(DateTime(2022, 1, 3), totalDays);
  final prices = [for (var i = 0; i < totalDays; i++) (dates[i], _closeFor(i))];
  final weekModes = <WeekMode>[];
  final holidays = <DateTime>{};
  final baseConfig = _baseConfig(dates[0]);
  final today = dates.last;

  group('expandGrid', () {
    test('2x2 그리드는 정확히 4개 후보를 만든다', () {
      final spec = SweepSpec(
        seedSplits: const [3, 5],
        safeBuyRates: const [0.02, 0.03],
      );
      final candidates = expandGrid(spec, baseConfig);
      expect(candidates.length, 4);
      for (final c in candidates) {
        expect(c.changedParams.containsKey('seedSplit'), isTrue);
        expect(c.changedParams.containsKey('safeBuyRate'), isTrue);
        expect(c.changedParams.containsKey('aggressiveBuyRate'), isFalse);
      }
    });

    test('빈 축은 base 값으로 고정되어 changedParams에 나타나지 않는다', () {
      final spec = SweepSpec(seedSplits: const [3, 5]);
      final candidates = expandGrid(spec, baseConfig);
      expect(candidates.length, 2);
      for (final c in candidates) {
        expect(c.config.safeBuyRate, baseConfig.safeBuyRate);
        expect(c.changedParams.keys, ['seedSplit']);
      }
    });

    test('500개 초과 그리드는 ArgumentError를 던진다', () {
      final spec = SweepSpec(
        seedSplits: List.generate(10, (i) => i + 1),
        safeBuyRates: List.generate(10, (i) => 0.01 * (i + 1)),
        aggressiveBuyRates: List.generate(6, (i) => 0.01 * (i + 1)),
      ); // 10*10*6 = 600 > 500
      expect(() => expandGrid(spec, baseConfig), throwsArgumentError);
    });
  });

  group('runSweep', () {
    test('2x2 그리드 스윕 결과 행 수가 후보 수와 일치하고 정렬이 일관된다', () async {
      final spec = SweepSpec(
        seedSplits: const [3, 5],
        safeBuyRates: const [0.02, 0.03],
        objective: SweepObjective.calmar,
      );

      final result = await runSweep(
        spec: spec,
        baseConfig: baseConfig,
        prices: prices,
        weekModes: weekModes,
        holidays: holidays,
        today: today,
      );

      expect(result.rows.length, 4);
      expect(result.baseRow.candidate.changedParams, isEmpty);

      for (var i = 1; i < result.rows.length; i++) {
        expect(
          result.rows[i - 1].objectiveScore,
          greaterThanOrEqualTo(result.rows[i].objectiveScore),
        );
      }
    });

    test('multiMetric base 점수는 후보와 동일 정규화 풀에서 계산된다', () async {
      // base(seedSplit=5)와 값이 같은 후보(seedSplit=5)를 그리드에 포함시킨다.
      // base row와 그 후보는 통계가 동일하므로, 같은 min-max 풀로 정규화하면
      // objectiveScore도 정확히 일치해야 한다(base를 홀로 정규화하던 버그면
      // base는 0.3 고정값이 되어 어긋난다).
      final spec = SweepSpec(
        seedSplits: const [5, 3, 7],
        objective: SweepObjective.multiMetric,
      );

      final result = await runSweep(
        spec: spec,
        baseConfig: baseConfig,
        prices: prices,
        weekModes: weekModes,
        holidays: holidays,
        today: today,
      );

      final twinRow = result.rows.firstWhere(
        (r) => r.candidate.config.seedSplit == baseConfig.seedSplit,
      );
      expect(
        twinRow.stats.totalReturnRate,
        closeTo(result.baseRow.stats.totalReturnRate, 1e-12),
      );
      expect(
        result.baseRow.objectiveScore,
        closeTo(twinRow.objectiveScore, 1e-12),
      );
    });

    test('동일 입력을 두 번 실행하면 동일한 결과가 나온다(결정론)', () async {
      final spec = SweepSpec(
        seedSplits: const [3, 5],
        aggressiveHoldDaysList: const [5, 7],
        objective: SweepObjective.multiMetric,
      );

      final first = await runSweep(
        spec: spec,
        baseConfig: baseConfig,
        prices: prices,
        weekModes: weekModes,
        holidays: holidays,
        today: today,
      );
      final second = await runSweep(
        spec: spec,
        baseConfig: baseConfig,
        prices: prices,
        weekModes: weekModes,
        holidays: holidays,
        today: today,
      );

      expect(first.rows.length, second.rows.length);
      for (var i = 0; i < first.rows.length; i++) {
        expect(
          first.rows[i].candidate.changedParams,
          second.rows[i].candidate.changedParams,
        );
        expect(
          first.rows[i].objectiveScore,
          closeTo(second.rows[i].objectiveScore, 1e-12),
        );
        expect(
          first.rows[i].stats.totalReturnRate,
          closeTo(second.rows[i].stats.totalReturnRate, 1e-12),
        );
      }
    });
  });

  group('runWalkForward', () {
    test('창 경계가 train/validate 개월수대로 정확히 분할된다', () async {
      final spec = SweepSpec(seedSplits: const [3, 5]);

      final result = await runWalkForward(
        spec: spec,
        baseConfig: baseConfig,
        prices: prices,
        weekModes: weekModes,
        holidays: holidays,
        today: today,
        trainMonths: 6,
        validateMonths: 2,
      );

      expect(result.windows, isNotEmpty);
      final priceDates = prices.map((p) => p.$1).toSet();
      for (final window in result.windows) {
        final (trainStart, trainEnd) = window.trainRange;
        final (validateStart, validateEnd) = window.validateRange;
        // 경계 배타: validate는 trainEnd 다음 거래일부터 시작한다(trainEnd 봉이
        // train·validate 양쪽에 중복되지 않음).
        expect(validateStart.isAfter(trainEnd), isTrue);
        expect(priceDates.contains(validateStart), isTrue);
        // trainEnd와 validateStart 사이에 다른 거래일이 없다(바로 다음 거래일).
        expect(
          priceDates.where(
            (d) => d.isAfter(trainEnd) && d.isBefore(validateStart),
          ),
          isEmpty,
        );
        expect(validateEnd.isAfter(validateStart), isTrue);
        expect(trainEnd.isAfter(trainStart), isTrue);
        expect(validateEnd.isBefore(today) || validateEnd == today, isTrue);
      }
      // 롤링 창은 validate 개월수만큼 전진한다. 이전 validate 시작으로 점프해
      // 검증 구간 사이에 공백이 생기면 안 된다.
      for (var i = 1; i < result.windows.length; i++) {
        final expectedAtOrAfter = DateTime(
          result.windows[i - 1].trainRange.$1.year,
          result.windows[i - 1].trainRange.$1.month + 2,
          result.windows[i - 1].trainRange.$1.day,
        );
        expect(
          result.windows[i].trainRange.$1.isBefore(expectedAtOrAfter),
          isFalse,
        );
      }
    });

    test('월말 시작일 + 개월 가산은 대상 월 말일로 클램프된다', () async {
      // 1/31 + 1개월은 3/3으로 롤오버되면 안 되고 2월 말일(2/28)이어야 한다.
      // startDate를 1/31로 두고 trainMonths=1이면 배타 경계는 2/28이고
      // 마지막 train 봉은 직전 거래일인 2/25다.
      final wfDates = _tradingDates(DateTime(2022, 1, 31), 80);
      final wfPrices = [
        for (var i = 0; i < wfDates.length; i++) (wfDates[i], _closeFor(i)),
      ];

      final result = await runWalkForward(
        spec: SweepSpec(seedSplits: const [5]),
        baseConfig: _baseConfig(wfDates.first),
        prices: wfPrices,
        weekModes: const [],
        holidays: const {},
        today: wfDates.last,
        trainMonths: 1,
        validateMonths: 1,
      );
      expect(result.windows, isNotEmpty);
      // 롤오버 버그(DateTime(2022,2,31)→3/3)라면 경계가 3월로 샌다.
      expect(result.windows.first.trainRange.$2, DateTime(2022, 2, 25));
    });
  });

  group('applyMultipleTestingAdjustment', () {
    const stats = BacktestStats(
      totalReturnRate: 0,
      cagr: 0,
      sharpe: 0,
      sortino: 0,
      calmar: 0,
      maxDrawdownRate: 0,
      maxDrawdownDays: 0,
      sqn: 0,
      meanProfitPValue: null,
      profitFactor: 0,
      winRate: 0,
      maxConsecutiveWins: 0,
      maxConsecutiveLosses: 0,
      tradeCount: 0,
      annualVolatility: 0,
      exposureTimeRate: 0,
      avgHoldingDays: 0,
      bestTradePnl: 0,
      worstTradePnl: 0,
      avgWinPnl: 0,
      avgLossPnl: 0,
      expectancy: 0,
      kellyFraction: 0,
    );

    SweepResultRow row(double? p) => SweepResultRow(
      candidate: SweepCandidate(
        config: _baseConfig(DateTime(2024, 1, 2)),
        changedParams: const {},
      ),
      stats: stats,
      objectiveScore: 0,
      permutationPValue: p,
    );

    test('BH 5%: 충분히 작은 p만 보정 후 유의로 남는다', () {
      final rows = [row(0.001), row(0.20), row(0.60), row(null)];
      final adjusted = applyMultipleTestingAdjustment(rows);
      expect(adjusted[0].significantAfterAdjustment, isTrue);
      expect(adjusted[1].significantAfterAdjustment, isFalse);
      expect(adjusted[2].significantAfterAdjustment, isFalse);
      // p-value 없는 행은 판정 불가(null) 유지.
      expect(adjusted[3].significantAfterAdjustment, isNull);
    });

    test('후보가 많을수록 같은 p라도 기각되기 쉽다(다중검정의 목적)', () {
      // m=1: p=0.04 → 유의. m=10(나머지 9개는 큰 p): 0.04 > 0.05*1/10 → 기각.
      final single = applyMultipleTestingAdjustment([row(0.04)]);
      expect(single.single.significantAfterAdjustment, isTrue);

      final many = applyMultipleTestingAdjustment([
        row(0.04),
        for (var i = 0; i < 9; i++) row(0.9),
      ]);
      expect(many.first.significantAfterAdjustment, isFalse);
    });

    test('행 순서는 보존된다', () {
      final rows = [row(0.9), row(0.001)];
      final adjusted = applyMultipleTestingAdjustment(rows);
      expect(adjusted[0].permutationPValue, 0.9);
      expect(adjusted[1].permutationPValue, 0.001);
    });
  });
}
