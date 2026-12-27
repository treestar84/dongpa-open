// 랜덤 서치(sampleRandomCandidates) + runSweep(candidates:) 오버로드 회귀
// 테스트. 결정론·범위 준수·중복 제거·정수 축 유효성·기존 그리드 경로 무영향을
// 검증한다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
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
  final dates = _tradingDates(DateTime(2022, 1, 3), 260);
  final prices = [
    for (var i = 0; i < dates.length; i++) (dates[i], _closeFor(i)),
  ];
  final weekModes = <WeekMode>[];
  final holidays = <DateTime>{};
  final baseConfig = _baseConfig(dates[0]);
  final today = dates.last;

  group('sampleRandomCandidates', () {
    test('같은 seed는 같은 후보 목록을 만든다(결정론)', () {
      final spec = RandomSweepSpec(
        sampleCount: 30,
        seed: 7,
        seedSplitRange: (min: 3, max: 7),
        safeBuyRateRange: (min: 0.015, max: 0.045),
      );
      final first = sampleRandomCandidates(spec, baseConfig);
      final second = sampleRandomCandidates(spec, baseConfig);

      expect(first.length, second.length);
      for (var i = 0; i < first.length; i++) {
        expect(first[i].changedParams, second[i].changedParams);
        expect(first[i].config.seedSplit, second[i].config.seedSplit);
        expect(first[i].config.safeBuyRate, second[i].config.safeBuyRate);
      }
    });

    test('다른 seed는(대체로) 다른 후보 목록을 만든다', () {
      final specA = RandomSweepSpec(
        sampleCount: 30,
        seed: 1,
        seedSplitRange: (min: 3, max: 7),
      );
      final specB = RandomSweepSpec(
        sampleCount: 30,
        seed: 2,
        seedSplitRange: (min: 3, max: 7),
      );
      final a = sampleRandomCandidates(specA, baseConfig);
      final b = sampleRandomCandidates(specB, baseConfig);
      final aSeeds = a.map((c) => c.config.seedSplit).toList();
      final bSeeds = b.map((c) => c.config.seedSplit).toList();
      expect(aSeeds, isNot(equals(bSeeds)));
    });

    test('범위 지정된 축은 min/max를 벗어나지 않는다', () {
      final spec = RandomSweepSpec(
        sampleCount: 200,
        seed: 42,
        seedSplitRange: (min: 2, max: 8),
        safeBuyRateRange: (min: 0.01, max: 0.05),
        aggressiveBuyRateRange: (min: 0.02, max: 0.08),
        safeHoldDaysRange: (min: 10, max: 30),
        aggressiveHoldDaysRange: (min: 3, max: 12),
        safeSellRateRange: (min: 0.01, max: 0.03),
        aggressiveSellRateRange: (min: 0.02, max: 0.06),
        renewalPeriodRange: (min: 5, max: 20),
      );
      final candidates = sampleRandomCandidates(spec, baseConfig);
      expect(candidates, isNotEmpty);
      for (final c in candidates) {
        expect(c.config.seedSplit, inInclusiveRange(2, 8));
        expect(c.config.safeBuyRate, inInclusiveRange(0.01, 0.05));
        expect(c.config.aggressiveBuyRate, inInclusiveRange(0.02, 0.08));
        expect(c.config.safeHoldDays, inInclusiveRange(10, 30));
        expect(c.config.aggressiveHoldDays, inInclusiveRange(3, 12));
        expect(c.config.safeSellRate, inInclusiveRange(0.01, 0.03));
        expect(c.config.aggressiveSellRate, inInclusiveRange(0.02, 0.06));
        expect(c.config.renewalPeriod, inInclusiveRange(5, 20));
      }
    });

    test('범위가 지정되지 않은 축은 base 값으로 고정되고 changedParams에 나타나지 않는다', () {
      final spec = RandomSweepSpec(
        sampleCount: 20,
        seed: 42,
        seedSplitRange: (min: 3, max: 7),
      );
      final candidates = sampleRandomCandidates(spec, baseConfig);
      for (final c in candidates) {
        expect(c.config.safeBuyRate, baseConfig.safeBuyRate);
        expect(c.changedParams.keys, ['seedSplit']);
      }
    });

    test('정수 축은 base×0.5~×1.5여도 1 미만으로 내려가지 않는다', () {
      // base 2로 정수 축을 설정해 하한이 1 미만(1)까지 눌리는 상황을 만든다.
      final spec = RandomSweepSpec(
        sampleCount: 100,
        seed: 42,
        seedSplitRange: (min: 0, max: 1),
      );
      final candidates = sampleRandomCandidates(spec, baseConfig);
      for (final c in candidates) {
        expect(c.config.seedSplit, greaterThanOrEqualTo(1));
      }
    });

    test('같은 값 조합의 중복 후보는 제거된다', () {
      // 범위를 한 점(min==max)으로 좁히면 모든 표본이 동일 값이 되어 중복
      // 제거 후 후보는 1개만 남아야 한다.
      final spec = RandomSweepSpec(
        sampleCount: 50,
        seed: 42,
        seedSplitRange: (min: 5, max: 5),
      );
      final candidates = sampleRandomCandidates(spec, baseConfig);
      expect(candidates.length, 1);
    });

    test('sampleCount는 kSweepGridMaxCandidates(500)를 상한으로 클램프된다', () {
      final spec = RandomSweepSpec(
        sampleCount: 10000,
        seed: 42,
        seedSplitRange: (min: 1, max: 20),
      );
      final candidates = sampleRandomCandidates(spec, baseConfig);
      expect(candidates.length, lessThanOrEqualTo(kSweepGridMaxCandidates));
    });

    test('축을 하나도 지정하지 않으면 후보는 모두 base와 동일하며 중복 제거로 1개만 남는다', () {
      final spec = RandomSweepSpec(sampleCount: 10, seed: 1);
      final candidates = sampleRandomCandidates(spec, baseConfig);
      expect(candidates.length, 1);
      expect(candidates.single.changedParams, isEmpty);
      expect(candidates.single.config.seedSplit, baseConfig.seedSplit);
    });
  });

  group('runSweep(candidates:)', () {
    test('candidates를 넘기면 그리드(expandGrid) 대신 해당 후보로 리플레이한다', () async {
      final randomSpec = RandomSweepSpec(
        sampleCount: 5,
        seed: 42,
        seedSplitRange: (min: 3, max: 7),
        objective: SweepObjective.calmar,
      );
      final candidates = sampleRandomCandidates(randomSpec, baseConfig);

      final result = await runSweep(
        spec: const SweepSpec(objective: SweepObjective.calmar),
        baseConfig: baseConfig,
        prices: prices,
        weekModes: weekModes,
        holidays: holidays,
        today: today,
        candidates: candidates,
      );

      expect(result.rows.length, candidates.length);
      for (var i = 1; i < result.rows.length; i++) {
        expect(
          result.rows[i - 1].objectiveScore,
          greaterThanOrEqualTo(result.rows[i].objectiveScore),
        );
      }
    });

    test('candidates를 생략하면 기존 그리드 경로가 그대로 동작한다(하위호환)', () async {
      final spec = SweepSpec(
        seedSplits: const [3, 5],
        safeBuyRates: const [0.02, 0.03],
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
    });
  });
}
