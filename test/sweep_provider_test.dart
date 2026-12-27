// sweep_provider 조립 로직 테스트. DongpaPriceData를 실제로 조립해 runSweep을
// 작은 그리드로 돌리고, 입력 조립(가격/휴일/기준일)과 결과 행 수·base 포함을
// 검증한다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/backtest_data_preflight.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/domain/backtest/sweep_models.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/providers/sweep_provider.dart';

String _dateStr(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

List<DateTime> _tradingDates(DateTime start, int count) {
  final dates = <DateTime>[];
  var d = start;
  while (dates.length < count) {
    if (UsEquityBacktestCalendar.isTradingDay(d)) {
      dates.add(d);
    }
    d = shiftCivilDate(d, 1);
  }
  return dates;
}

DongpaPriceData _buildPriceData(List<DateTime> dates) {
  final prices = <(String, double)>[];
  final rsi = <(String, double)>[];
  for (var i = 0; i < dates.length; i++) {
    final close = 100 + 15 * math.sin(i * 0.3) + 0.1 * i;
    prices.add((_dateStr(dates[i]), close));
    rsi.add((_dateStr(dates[i]), 90 + 20 * math.cos(i * 0.2)));
  }
  return DongpaPriceData(
    prices: prices,
    rsiPrices: rsi,
    symbolPrices: {'SOXL': prices},
  );
}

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
  // 워크포워드 기본 창(train 24개월 / validate 6개월)이 최소 1개 굴러가려면
  // 30개월 이상 필요하다 — 약 720거래일(≈34개월)로 넉넉히 잡는다.
  final dates = _tradingDates(DateTime(2022, 1, 3), 720);
  final priceData = _buildPriceData(dates);
  final config = _baseConfig(dates.first);

  group('buildSweepInputs', () {
    test('가격/휴일/기준일을 조립한다', () {
      final inputs = buildSweepInputs(config, priceData);
      expect(inputs.prices.length, priceData.prices.length);
      expect(inputs.today, dates.last);
      expect(inputs.holidays, buildObservedClosedWeekdays(inputs.prices));
      expect(inputs.holidays, contains(DateTime(2022, 1, 17)));
      // 가격은 날짜 오름차순으로 정렬된다.
      for (var i = 1; i < inputs.prices.length; i++) {
        expect(inputs.prices[i].$1.isAfter(inputs.prices[i - 1].$1), isTrue);
      }
    });

    test('빈 가격이면 today는 startDate로 폴백한다', () {
      final empty = DongpaPriceData(
        prices: const [],
        rsiPrices: const [],
        symbolPrices: const {},
      );
      final inputs = buildSweepInputs(config, empty);
      expect(inputs.prices, isEmpty);
      expect(inputs.today, config.startDate);
    });
  });

  group('runConfigSweep', () {
    test('작은 그리드가 후보 수만큼 행을 만들고 base를 포함한다', () async {
      final spec = SweepSpec(
        seedSplits: const [3, 5],
        objective: SweepObjective.calmar,
      );
      final result = await runConfigSweep(
        spec: spec,
        config: config,
        priceData: priceData,
      );

      expect(result.rows.length, 2);
      expect(result.baseRow.candidate.changedParams, isEmpty);
      expect(result.baseRow.candidate.config.seedSplit, config.seedSplit);
      // objectiveScore 내림차순 정렬.
      for (var i = 1; i < result.rows.length; i++) {
        expect(
          result.rows[i - 1].objectiveScore,
          greaterThanOrEqualTo(result.rows[i].objectiveScore),
        );
      }
    });

    test('매수율 축을 추가하면 카티전 곱만큼 후보가 늘어난다', () async {
      final spec = SweepSpec(
        seedSplits: const [4, 5],
        safeBuyRates: const [0.024, 0.03, 0.036],
        objective: SweepObjective.multiMetric,
      );
      final result = await runConfigSweep(
        spec: spec,
        config: config,
        priceData: priceData,
      );
      expect(result.rows.length, 6);
    });
  });

  group('runConfigWalkForward', () {
    test('창이 train/validate 개월수대로 분할된다', () async {
      final spec = SweepSpec(seedSplits: const [3, 5]);
      final result = await runConfigWalkForward(
        spec: spec,
        config: config,
        priceData: priceData,
      );
      expect(result.windows, isNotEmpty);
      for (final w in result.windows) {
        // 경계 배타: validate는 trainEnd 다음 거래일부터 시작한다(trainEnd 봉이
        // train·validate에 중복되지 않도록 sweep_driver에서 교정).
        expect(w.validateRange.$1.isAfter(w.trainRange.$2), isTrue);
      }
    });
  });
}
