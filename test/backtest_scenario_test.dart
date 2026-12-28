// 모듈 D 검증: BacktestLabRunner(시나리오 조립+실행)가 기간 절단, 슬리피지→
// commissionRate 가산, 동파/breakout 각각의 시리즈·통계·벤치마크 산출, MC
// null 케이스(트레이드<2)를 올바르게 처리하는지 확인한다. 가짜 가격/설정만
// 주입해 실제 네트워크·영속 없이 검증한다.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/backtest_price_cache.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';
import 'package:trade_bot/data/backtest/backtest_run_history_store.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/providers/backtest_lab_provider.dart';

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

double _closeFor(int i) => 100 + 15 * math.sin(i * 0.3) + 0.1 * i;

DongpaPriceData _buildDongpaPriceData(List<DateTime> dates) {
  final prices = <(String, double)>[];
  final rsi = <(String, double)>[];
  for (var i = 0; i < dates.length; i++) {
    prices.add((_dateStr(dates[i]), _closeFor(i)));
    rsi.add((_dateStr(dates[i]), 90 + 20 * math.cos(i * 0.2)));
  }
  return DongpaPriceData(
    prices: prices,
    rsiPrices: rsi,
    symbolPrices: {'SOXL': prices},
  );
}

DongpaConfig _dongpaConfig(DateTime startDate) => DongpaConfig(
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

BreakoutConfig _breakoutConfig(DateTime startDate) =>
    BreakoutConfig(startDate: startDate, initialCapital: 10000000);

DongpaV2Settings _dongpaV2Settings(
  DateTime inception, {
  List<DongpaV2CashAdjustment> adjustments = const [],
}) => DongpaV2Settings(
  startDate: inception,
  initialCapital: 10000000,
  periods: [
    DongpaV2ConfigPeriod(
      effectiveDate: inception,
      maxHorses: 7,
      profitCompoundRate: 0.75,
      lossCompoundRate: 0.30,
      monthlyWithdrawalRate: 0.05,
      monthlyWithdrawalDay: 20,
      commissionRate: 0,
      secFeeRate: 0,
      renewalPeriod: 10,
      aggressiveBuyRate: 0.05,
      aggressiveSellRate: 0.025,
      aggressiveHoldDays: 7,
      safeBuyRate: 0.03,
      safeSellRate: 0.002,
      safeHoldDays: 30,
    ),
  ],
  adjustments: adjustments,
);

BacktestLabRunner _runnerWithFailingService() => BacktestLabRunner(
  priceService: BacktestPriceService(
    client: MockClient((request) async {
      throw StateError('네트워크가 호출되면 안 되는 테스트 경로');
    }),
  ),
  priceCache: BacktestPriceCache(
    directoryResolver: () async =>
        Directory.systemTemp.createTemp('backtest_scenario_test_unused'),
  ),
);

void main() {
  setUpAll(tz.initializeTimeZones);
  const totalDays = 300;
  final dates = _tradingDates(DateTime(2022, 1, 3), totalDays);
  final priceData = _buildDongpaPriceData(dates);
  final dongpaConfig = _dongpaConfig(dates.first);
  final breakoutConfig = _breakoutConfig(dates.first);

  group('직접 전달한 입력 검증', () {
    final runner = _runnerWithFailingService();
    Future<PreparedBacktestRun> prepare(
      DongpaPriceData input, {
      BacktestStrategy kind = BacktestStrategy.dongpa,
      DateTime? cutoff,
    }) => runner.prepare(
      scenario: BacktestScenario(
        strategy: kind,
        startDate: dates[50],
        endDate: cutoff ?? dates[220],
      ),
      dongpaBaseConfig: dongpaConfig,
      dongpaV2BaseSettings: _dongpaV2Settings(dates.first),
      breakoutBaseConfig: breakoutConfig,
      dongpaPriceData: input,
    );
    const sentinel = 'synthetic-private-field';
    final guarded = throwsA(
      isA<FormatException>()
          .having((e) => e.source, 'source', isNull)
          .having((e) => e.toString(), 'message', isNot(contains(sentinel))),
    );
    for (final raw in [
      '0000-01-01',
      '2022-01-+3',
      '2022-+1-03',
      '2022-01- 3',
      '2021-02-29',
      '2022-02-30',
      '2022-01-03T00:00:00Z',
      sentinel,
    ]) {
      test('일봉 날짜의 부호·공백·자동 보정과 예외 원문을 거부한다 · $raw', () async {
        final data = priceData.copyWith(
          prices: [
            (raw, priceData.prices.first.$2),
            ...priceData.prices.skip(1),
          ],
        );
        await expectLater(prepare(data), guarded);
      });
    }
    for (final kind in [BacktestStrategy.dongpa, BacktestStrategy.dongpaV2]) {
      test('${kind.name} · QQQ 일봉과 주별 날짜·구간·지표를 검증한다', () async {
        for (final raw in ['2022-01-+3', sentinel]) {
          final broken = priceData.copyWith(
            rsiPrices: [(raw, 100), ...priceData.rsiPrices.skip(1)],
          );
          await expectLater(prepare(broken, kind: kind), guarded);
        }
        const valid = ('2022-01-03', '2022-01-07', 50.0);
        for (final invalid in [
          (sentinel, '2022-01-14', 42.0),
          ('2022-01-10', sentinel, 42.0),
          ('2022-02-29', '2022-03-04', 42.0),
          ('2022-01-10', '2022-01-0+', 42.0),
          ('2022-01-10', '2022-01-09', 42.0),
          ('2022-01-10', '2022-01-14', double.nan),
          ('2022-01-10', '2022-01-14', double.infinity),
          ('2022-01-10', '2022-01-14', -0.01),
          ('2022-01-10', '2022-01-14', 100.01),
          ('2022-01-07', '2022-01-14', 43.0),
          ('2022-01-04', '2022-01-07', 43.0),
          ('2022-01-03', '2022-01-06', 43.0),
        ]) {
          final broken = priceData.copyWith(weeklyRsiValues: [valid, invalid]);
          await expectLater(
            prepare(broken, kind: kind),
            guarded,
            reason: '${kind.name} accepted invalid weekly input',
          );
        }
      });
    }
    test('V2는 주별 자료가 있는 주중 실행에서도 QQQ 일봉 전체를 먼저 검사한다', () async {
      final wed = dates
          .skip(210)
          .firstWhere((d) => d.weekday == DateTime.wednesday);
      final signals = priceData.rsiPrices;
      final bars = priceData.prices;
      const supplied = [('2022-01-03', '2022-01-07', 55.0)];
      for (final raw in [
        for (final price in [0.0, -1.0, double.nan, double.infinity])
          [(signals.first.$1, price), ...signals.skip(1)],
        [signals.first, ...signals],
        [signals[1], signals.first, ...signals.skip(2)],
        [...signals, ('synthetic-private-field', 1.0)],
        [('0000-01-01', 10.0), ...signals],
      ]) {
        final input = priceData.copyWith(
          rsiPrices: raw,
          weeklyRsiValues: supplied,
        );
        await expectLater(
          prepare(input, kind: BacktestStrategy.dongpaV2, cutoff: wed),
          guarded,
        );
      }
      expect(priceData.prices, same(bars));
      expect(priceData.rsiPrices, same(signals));
    });
    test('정렬·기간 절단 전에 중복, 역순, 잘못된 종가를 거부한다', () async {
      final bars = priceData.prices;
      for (final raw in [
        for (final price in [0.0, -0.01, double.nan, double.infinity])
          [...bars.take(bars.length - 1), (bars.last.$1, price)],
        [bars.first, ...bars],
        [bars[1], bars.first, ...bars.skip(2)],
      ]) {
        for (final kind in BacktestStrategy.values) {
          await expectLater(
            prepare(priceData.copyWith(prices: raw), kind: kind),
            guarded,
          );
        }
      }
    });
    test('V2의 준비 기간이 모자라면 내부 엔진 오류와 원시 날짜를 전달하지 않는다', () async {
      final complete = priceData.copyWith(
        weeklyRsiValues: const [('2022-09-19', '2022-09-23', 42.0)],
        rsiPrices: const [],
      );
      await expectLater(
        prepare(complete, kind: BacktestStrategy.dongpaV2),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'safe message',
            allOf(
              contains('V2'),
              isNot(contains('Bad state')),
              isNot(contains('2022-')),
            ),
          ),
        ),
      );
    });
    test('QQQ 시세를 쓰지 않는 돌파의 계산은 영향받지 않는다', () async {
      final unused = priceData.copyWith(
        rsiPrices: const [(sentinel, 1.0)],
        weeklyRsiValues: const [(sentinel, sentinel, double.nan)],
      );
      final normal = await prepare(priceData, kind: BacktestStrategy.breakout);
      final other = await prepare(unused, kind: BacktestStrategy.breakout);
      expect(other.canExecute, isTrue);
      expect(
        other.provenance.marketDataSha256,
        normal.provenance.marketDataSha256,
      );
    });
    test('과거·윤일·하루짜리 주간과 RSI 양 끝값은 그대로 계산한다', () async {
      final old = priceData.copyWith(
        weeklyRsiValues: const [
          ('1999-12-31', '1999-12-31', 0.0),
          ('2000-02-29', '2000-02-29', 100.0),
        ],
      );
      // The sparse signal history does not cover the requested interval.
      // It is well formed, so it reaches the separate coverage check.
      final result = await prepare(old);
      expect(result.canExecute, isFalse);
      expect(result.coverage.issues.any((i) => i.isBlocking), isTrue);
    });
  });
  test('V1은 종가를 미리 보지 않고 지정가와 비용 전액을 낼 수 있는 매수만 계산한다', () async {
    final input = dates.take(6).toList();
    final bars = [
      for (final date in input)
        (_dateStr(date), date == input.last ? 85.0 : 100.0),
    ];
    final runner = _runnerWithFailingService();
    Future<PreparedBacktestRun> prepare(double fee) => runner.prepare(
      scenario: BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: input[1],
        endDate: input.last,
      ),
      dongpaBaseConfig: dongpaConfig.copyWith(
        initialCapital: 1000,
        seedSplit: 1,
        safeBuyRate: 0,
        aggressiveBuyRate: 0,
        commissionRate: fee,
      ),
      breakoutBaseConfig: breakoutConfig,
      dongpaPriceData: DongpaPriceData(
        prices: bars,
        rsiPrices: bars,
        symbolPrices: {'SOXL': bars},
      ),
    );
    final base = await prepare(0);
    final funded = await runner.execute(base);
    expect(funded.series.trades.single.qty, 10);
    final withCost = await runner.execute(await prepare(.001));
    expect(withCost.series.trades, isEmpty);
    expect(withCost.series.equity.map((p) => p.equity), everyElement(1000));
    expect(withCost.stats.totalReturnRate, 0);
    expect(withCost.stats.cashBlockedBuys, 5);
    expect(funded.stats.cashBlockedBuys, 0);
    final stressed = await runner.stressCosts(base);
    expect(stressed.totalReturnRate, 0);
    expect(stressed.cashBlockedBuys, 5);
  });

  test('완료된 마지막 날의 기한 매도만 청산하며 하루를 더 넣어도 과거 평가액이 같다', () async {
    final flat = [for (final date in dates) (_dateStr(date), 100.0)];
    final data = DongpaPriceData(
      prices: flat,
      rsiPrices: priceData.rsiPrices,
      symbolPrices: {'SOXL': flat},
    );
    final runner = _runnerWithFailingService();
    final base = dongpaConfig.copyWith(safeHoldDays: 2, aggressiveHoldDays: 2);
    Future<BacktestRunResult> through(int index) => runner.run(
      scenario: BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[120],
        endDate: dates[index],
      ),
      dongpaBaseConfig: base,
      breakoutBaseConfig: breakoutConfig,
      dongpaPriceData: data,
    );
    final short = await through(122);
    final longer = await through(123);
    final first = short.series.trades.first;
    expect(first.scheduledExitDate, dates[122]);
    expect(first.exitDate, first.scheduledExitDate);
    expect(first.pnl, lessThan(0), reason: '변동이 없는 가격에도 양방향 수수료는 발생한다');
    expect(short.stats.tradeCount, 1);
    expect(short.series.trades.last.exitDate, isNull);
    expect(
      short.series.equity.last.equity,
      longer.series.equity.firstWhere((e) => e.date == dates[122]).equity,
    );
  });

  test('V1 화요일에 검증을 끝내면 미래 종가를 제거해도 모드와 데이터 해시가 같다', () async {
    final runner = _runnerWithFailingService();
    final cutoff = dates
        .skip(180)
        .firstWhere((d) => d.weekday == DateTime.tuesday);
    final scenario = BacktestScenario(
      strategy: BacktestStrategy.dongpa,
      startDate: dates[120],
      endDate: cutoff,
    );
    Future<PreparedBacktestRun> prepare(DongpaPriceData data) => runner.prepare(
      scenario: scenario,
      dongpaBaseConfig: dongpaConfig,
      breakoutBaseConfig: breakoutConfig,
      dongpaPriceData: data,
    );
    final full = await prepare(priceData);
    final truncated = await prepare(
      _buildDongpaPriceData(
        dates.takeWhile((d) => !d.isAfter(cutoff)).toList(),
      ),
    );
    expect(full.canExecute, isTrue);
    expect(truncated.canExecute, isTrue);
    expect(full.weekModes.last.end, cutoff);
    expect(full.prices.last.$1, cutoff);
    expect(
      full.provenance.marketDataSha256,
      truncated.provenance.marketDataSha256,
    );
    final changed = await prepare(
      DongpaPriceData(
        prices: priceData.prices,
        symbolPrices: priceData.symbolPrices,
        rsiPrices: [
          for (final (date, close) in priceData.rsiPrices)
            (date, DateTime.parse(date).isAfter(cutoff) ? close * 999 : close),
        ],
      ),
    );
    expect(
      full.provenance.marketDataSha256,
      changed.provenance.marketDataSha256,
    );
  });

  group('추가 비용 단계 비교', () {
    final runner = _runnerWithFailingService();
    final base = _dongpaV2Settings(dates[100]);
    final settings = DongpaV2Settings(
      startDate: base.startDate,
      initialCapital: base.initialCapital,
      periods: [
        for (final (i, rate) in [
          (100, .0003123),
          (145, .002341),
          (204, .00093),
        ])
          DongpaV2ConfigPeriod.fromJson({
            ...base.periods.single.toJson(),
            'effective_date': _dateStr(dates[i]),
            'commission_rate': rate,
            'sec_fee_rate': .000021,
          }),
      ],
      adjustments: [
        for (final i in [102, 142, 163])
          DongpaV2CashAdjustment(
            id: 'adjust-$i',
            date: dates[i],
            amount: i.toDouble(),
            createdAt: DateTime.utc(2026, 1, 1),
            type: i.isEven
                ? DongpaV2AdjustmentType.seedIncrease
                : DongpaV2AdjustmentType.manualWithdrawal,
          ),
      ],
    );
    Future<PreparedBacktestRun> prepare(BacktestStrategy kind, double bps) =>
        runner.prepare(
          scenario: BacktestScenario(
            strategy: kind,
            startDate: dates[120],
            endDate: dates[235],
            extraCostPerSideBps: bps,
            dongpaV2Override: settings,
          ),
          dongpaBaseConfig: dongpaConfig,
          dongpaV2BaseSettings: base,
          breakoutBaseConfig: breakoutConfig,
          dongpaPriceData: priceData,
        );

    for (final kind in BacktestStrategy.values) {
      for (final original in [0.0, 2.0, 7.0]) {
        test(
          '${kind.name} · 원래 ${original}bp에서 네 개 증분을 새로 준비한 실행과 정확히 대조',
          () async {
            final prepared = await prepare(kind, original);
            expect(prepared.canExecute, isTrue);
            final snapshot = prepared.dongpaV2Settings?.toJson();
            final initialPrices = List.of(prepared.prices);
            final reference = await runner.execute(prepared);
            if (kind == BacktestStrategy.dongpaV2) {
              expect(identical(prepared.v2CostBasis, settings), isTrue);
              expect(
                prepared.v2CostBasis!.periods.clear,
                throwsUnsupportedError,
              );
              expect(
                prepared.v2CostBasis!.adjustments.clear,
                throwsUnsupportedError,
              );
              expect(prepared.dongpaV2Settings!.periods, hasLength(3));
              expect(prepared.dongpaV2Settings!.adjustments, hasLength(2));
              expect(reference.cumulativeContributions, 142);
              expect(
                reference.cumulativeWithdrawals,
                greaterThanOrEqualTo(163),
              );
              expect(prepared.dongpaV2Settings!.startDate, dates[120]);
              expect(reference.hasAlignedBenchmark, isTrue);
            }
            for (final delta in [5.0, 10.0, 25.0, 50.0]) {
              final trial = await runner.stressCosts(
                prepared,
                additionalBps: delta,
              );
              final other = await prepare(kind, original + delta);
              expect(
                other.provenance.marketDataSha256,
                prepared.provenance.marketDataSha256,
              );
              final truth = await runner.execute(other);
              expect(trial.totalReturnRate, truth.stats.totalReturnRate);
              expect(trial.maxDrawdownRate, truth.stats.maxDrawdownRate);
              expect(trial.tradeCount, truth.stats.tradeCount);
              expect(trial.cashBlockedBuys, truth.stats.cashBlockedBuys);
              expect(trial.expectancy, truth.stats.expectancy);
              expect(prepared.costModel.extraCostPerSideBps, original);
              expect(prepared.dongpaV2Settings?.toJson(), snapshot);
              expect(prepared.prices, initialPrices);
            }
            final repeated = await runner.execute(prepared);
            expect(
              repeated.stats.totalReturnRate,
              reference.stats.totalReturnRate,
            );
            expect(
              repeated.stats.cashBlockedBuys,
              reference.stats.cashBlockedBuys,
            );
          },
          timeout: const Timeout(Duration(minutes: 2)),
        );
      }

      test('${kind.name} · 상한 직전·정확히 1,000bp·초과 및 비유한 증분', () async {
        final start = await prepare(kind, 950);
        for (final delta in [49.999999, 50.0]) {
          final stress = await runner.stressCosts(start, additionalBps: delta);
          final normal = await runner.execute(await prepare(kind, 950 + delta));
          expect(stress.totalReturnRate, normal.stats.totalReturnRate);
        }
        for (final delta in [
          50.000001,
          -.001,
          double.nan,
          double.infinity,
          double.negativeInfinity,
        ]) {
          await expectLater(
            runner.stressCosts(start, additionalBps: delta),
            throwsStateError,
          );
        }
      });
    }
    PreparedBacktestRun replace(
      PreparedBacktestRun source, {
      DongpaV2Settings? basis,
      double? scenarioBps,
      double? capital,
      DongpaConfig? effective,
      DateTime? engineStart,
      DateTime? end,
    }) => PreparedBacktestRun(
      scenario: scenarioBps == null
          ? source.scenario
          : BacktestScenario(
              strategy: source.scenario.strategy,
              startDate: source.scenario.startDate,
              endDate: source.scenario.endDate,
              extraCostPerSideBps: scenarioBps,
            ),
      prices: source.prices,
      weekModes: source.weekModes,
      dongpaV2WeeklyRsi: source.dongpaV2WeeklyRsi,
      observedClosedWeekdays: source.observedClosedWeekdays,
      simulationEnd: end ?? source.simulationEnd,
      initialCapital: capital ?? source.initialCapital,
      coverage: source.coverage,
      provenance: source.provenance,
      costModel: source.costModel,
      dongpaConfig: engineStart == null
          ? effective ?? source.dongpaConfig
          : source.dongpaConfig?.copyWith(startDate: engineStart),
      dongpaV2Settings: source.dongpaV2Settings,
      v2CostBasis: basis,
      breakoutConfig: engineStart == null
          ? source.breakoutConfig
          : source.breakoutConfig?.copyWith(startDate: engineStart),
    );

    test('동파 V1과 돌파의 추가 비용 비교에서 설정 시작일이 하루라도 달라지면 멈춘다', () async {
      for (final kind in [BacktestStrategy.dongpa, BacktestStrategy.breakout]) {
        final input = await prepare(kind, 7);
        final start = input.scenario.startDate;
        for (final delta in [-1, 1]) {
          final different = start.add(Duration(days: delta));
          await expectLater(
            runner.stressCosts(replace(input, engineStart: different)),
            throwsStateError,
            reason: '$kind · $delta',
          );
        }
        final expected = await runner.execute(await prepare(kind, 17));
        final actual = await runner.stressCosts(input, additionalBps: 10);
        expect(actual.totalReturnRate, expected.stats.totalReturnRate);
        expect(actual.tradeCount, expected.stats.tradeCount);
      }
    });

    test('V2 원본이나 후반기 수수료가 다르면 추가 실험만 보류하고 원래 실행을 보존', () async {
      final input = await prepare(BacktestStrategy.dongpaV2, 2);
      final alternate = DongpaV2Settings(
        startDate: settings.startDate,
        initialCapital: settings.initialCapital,
        periods: [
          ...settings.periods.take(2),
          DongpaV2ConfigPeriod.fromJson({
            ...settings.periods.last.toJson(),
            'commission_rate': 0.003,
          }),
        ],
        adjustments: settings.adjustments,
      );
      for (final invalid in [
        replace(input),
        replace(input, basis: alternate),
        replace(input, basis: input.dongpaV2Settings),
      ]) {
        await expectLater(runner.stressCosts(invalid), throwsStateError);
        expect((await runner.execute(invalid)).hasAlignedBenchmark, isTrue);
      }
    });
    test('기록과 시나리오의 원래 비용, 기간, 자본과 엔진 수수료 불일치를 보류', () async {
      final input = await prepare(BacktestStrategy.dongpa, 7);
      for (final invalid in [
        for (final bps in [2.0, -1.0, double.nan, double.infinity, 1001.0])
          replace(input, scenarioBps: bps),
        replace(
          input,
          effective: input.dongpaConfig!.copyWith(commissionRate: 0.005),
        ),
        replace(input, end: dates[230]),
        replace(input, capital: 100),
      ]) {
        await expectLater(runner.stressCosts(invalid), throwsStateError);
      }
    });
  });

  for (final strategy in BacktestStrategy.values) {
    test('${strategy.name} 같은 입력의 편도 +10bp가 독립 재실행과 같다', () async {
      final runner = _runnerWithFailingService();
      Future<PreparedBacktestRun> at(double bps) => runner.prepare(
        scenario: BacktestScenario(
          strategy: strategy,
          startDate: dates[120],
          endDate: dates.last,
          extraCostPerSideBps: bps,
        ),
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(dates[100]),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );
      final input = await at(7);
      expect(() => input.prices.clear(), throwsUnsupportedError);
      final stressed = await runner.stressCosts(input);
      final rerun = await runner.execute(await at(17));
      final capture = BacktestRunHistoryEntry.fromPrepared(
        input,
        await runner.execute(input),
        now: DateTime.utc(2026, 12, 28, 3, 0),
      );
      final stored = BacktestRunHistoryEntry.fromJson(
        jsonDecode(jsonEncode(capture.toJson())) as Map<String, dynamic>,
      );
      expect(stored.isLegacy, isFalse);
      expect(stored.schemaVersion, 3);
      expect(stored.costModel!.extraCostPerSideBps, 7);
      expect(stored.coverage!.effectiveEnd, input.simulationEnd);
      expect(
        stored.provenance!.marketDataSha256,
        input.provenance.marketDataSha256,
      );
      expect(stored.toJson(), capture.toJson());
      expect(
        stored.configHash,
        computeBacktestConfigHash(
          symbol: stored.symbol,
          startDate: stored.startDate,
          endDate: stored.endDate,
          slippageBps: stored.slippageBps,
          configSnapshot: stored.configSnapshot,
          engineConfigSnapshot: stored.engineConfigSnapshot,
        ),
      );
      expect(rerun.hasAlignedBenchmark, isTrue);
      expect(rerun.simulationEnd, rerun.coverage!.effectiveEnd);
      expect(rerun.tradeBook.unverifiedCount, 0);
      expect(rerun.tradeBook.matchesSummary(rerun.stats.tradeCount), isTrue);
      expect(rerun.tradeBook.dueCount, rerun.pendingForcedExitCount);
      expect(
        stressed.totalReturnRate,
        closeTo(rerun.stats.totalReturnRate, 1e-10),
      );
      expect(
        stressed.maxDrawdownRate,
        closeTo(rerun.stats.maxDrawdownRate, 1e-10),
      );
      expect(stressed.tradeCount, rerun.stats.tradeCount);
      expect(input.costModel.extraCostPerSideBps, 7);
      await expectLater(runner.stressCosts(await at(991)), throwsStateError);
    });

    test('${strategy.name} 과거 종료일을 골라도 미래 일봉은 차단한다', () async {
      final prepared = await _runnerWithFailingService().prepare(
        scenario: BacktestScenario(
          strategy: strategy,
          startDate: dates[120],
          endDate: dates[180],
        ),
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(dates[100]),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
        clock: () => dates[200],
      );
      expect(prepared.canExecute, isFalse);
      expect(
        prepared.coverage.issues.map((i) => i.code),
        contains('FUTURE_PRICE_BARS'),
      );
    });

    test('${strategy.name} 미완료 일봉은 사용하지 않고 마감일 누락은 차단한다', () async {
      final runner = _runnerWithFailingService();
      Future<PreparedBacktestRun> prepare(DateTime time) => runner.prepare(
        scenario: BacktestScenario(strategy: strategy, startDate: dates[120]),
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(dates[100]),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
        clock: () => time,
      );
      final partial = await prepare(dates.last.add(const Duration(hours: 11)));
      expect(partial.canExecute, isTrue);
      expect(partial.prices.last.$1, dates[dates.length - 2]);
      expect(
        partial.coverage.issues.map((i) => i.code),
        contains('UNFINISHED_SESSION_EXCLUDED'),
      );
      final stale = await prepare(shiftCivilDate(dates.last, 7));
      expect(stale.canExecute, isFalse);
      expect(
        stale.coverage.issues.map((i) => i.code),
        contains('LATEST_SESSION_NOT_COVERED'),
      );
    });
  }

  group('BacktestLabRunner — 동파', () {
    test('SOXL 시나리오가 시리즈·통계·벤치마크를 산출한다', () async {
      final runner = _runnerWithFailingService();
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: dates.last,
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.series.equity.length, dates.length);
      expect(result.series.equity.first.date, dates.first);
      expect(result.series.equity.last.date, dates.last);
      // stats.tradeCount는 청산 완료(pnl != null) 트레이드만 센다 — series.trades에는
      // 구간 종료 시점 미청산 포지션도 포함될 수 있어 둘은 같지 않을 수 있다.
      expect(
        result.stats.tradeCount,
        result.series.trades.where((t) => t.pnl != null).length,
      );
      expect(
        result.stats.tradeCount,
        lessThanOrEqualTo(result.series.trades.length),
      );
      expect(result.benchmark.totalReturnRate, isNotNaN);
    });

    test('endDate로 기간을 절단하면 그 날짜까지만 리플레이한다', () async {
      final runner = _runnerWithFailingService();
      final cutoff = dates[100];
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: cutoff,
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.series.equity.length, 101); // dates[0..100] 포함.
      expect(result.series.equity.last.date, cutoff);
      expect(
        result.series.equity.every((e) => !e.date.isAfter(cutoff)),
        isTrue,
      );
    });

    test('장중에 오늘을 종료일로 선택하면 직전 마감 종가까지로 고정한다', () async {
      final runner = _runnerWithFailingService();
      final prepared = await runner.prepare(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpa,
          startDate: dates[1],
          endDate: shiftCivilDate(dates.last, 1),
        ),
        clock: () =>
            shiftCivilDate(dates.last, 1).add(const Duration(hours: 11)),
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(prepared.canExecute, isTrue);
      expect(prepared.coverage.effectiveEnd, dates.last);
      expect(prepared.simulationEnd, dates.last);
      expect(prepared.prices.last.$1, dates.last);
    });

    test('슬리피지가 클수록 commissionRate 가산으로 수익률이 낮거나 같다', () async {
      final runner = _runnerWithFailingService();
      final noSlippage = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: dates.last,
      );
      final withSlippage = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: dates.last,
        slippageBps: 500, // 5% — 아주 크게 잡아 효과가 반드시 드러나게 한다.
      );

      final base = await runner.run(
        scenario: noSlippage,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );
      final slipped = await runner.run(
        scenario: withSlippage,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(
        slipped.stats.totalReturnRate,
        lessThan(base.stats.totalReturnRate),
      );
    });

    test('트레이드가 2건 미만이면 monteCarlo는 null이다', () async {
      final runner = _runnerWithFailingService();
      // 아주 짧은 구간(워밍업도 부족)이라 트레이드가 거의 발생하지 않는다.
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: dates[2],
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      final closedTrades = result.series.trades
          .where((t) => t.pnl != null)
          .length;
      expect(closedTrades, lessThan(2));
      expect(
        result.coverage!.issues.map((i) => i.code),
        contains('QQQ_RSI_WARMUP'),
      );
      expect(result.monteCarlo, isNull);
    });

    test('기한일 장중에는 MOC를 확정하지 않고, 종가가 확정된 뒤에만 반영한다', () async {
      final runner = _runnerWithFailingService();
      final input = _buildDongpaPriceData(dates.take(4).toList());
      Future<BacktestRunResult> at(int hour) async {
        final prepared = await runner.prepare(
          scenario: BacktestScenario(
            strategy: BacktestStrategy.dongpa,
            startDate: dates[1],
            endDate: dates[3],
          ),
          dongpaBaseConfig: dongpaConfig.copyWith(
            seedSplit: 1,
            commissionRate: 0, // 만기 시각과 별개인 자금 부족은 위에서 검사한다.
            safeBuyRate: 0.5,
            aggressiveBuyRate: 0.5,
            safeSellRate: 10,
            aggressiveSellRate: 10,
            safeHoldDays: 2,
            aggressiveHoldDays: 2,
          ),
          breakoutBaseConfig: breakoutConfig,
          dongpaPriceData: input,
          clock: () => dates[3].add(Duration(hours: hour)),
        );
        return runner.execute(prepared);
      }

      final pending = await at(15);
      expect(pending.series.equity.last.date, dates[2]);
      expect(pending.series.trades.single.scheduledExitDate, dates[3]);
      expect(pending.series.trades.single.exitDate, isNull);
      expect(pending.stats.tradeCount, 0);
      expect(pending.simulationEnd, dates[2]);
      expect(pending.tradeBook.openCount, 1);
      expect(pending.pendingForcedExitCount, 0);
      final closed = await at(16);
      expect(closed.series.trades.single.exitDate, dates[3]);
      expect(closed.stats.tradeCount, 1);
      expect(closed.pendingForcedExitCount, 0);
    });
  });

  group('BacktestLabRunner — 데이터 부족', () {
    test('동파 V1과 돌파 모두 빠진 워밍업 일봉을 차단한다', () async {
      final runner = _runnerWithFailingService();
      final prices = <(String, double)>[
        for (var i = 0; i < priceData.prices.length; i++)
          if (i != 10) priceData.prices[i],
      ];
      final missingWarmupData = priceData.copyWith(
        prices: prices,
        symbolPrices: {'SOXL': prices},
      );

      final dongpaPrepared = await runner.prepare(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpa,
          startDate: dates[25],
          endDate: dates.last,
        ),
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: missingWarmupData,
        clock: () => shiftCivilDate(dates.last, 1),
      );
      final breakoutPrepared = await runner.prepare(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.breakout,
          startDate: dates[25],
          endDate: dates.last,
        ),
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: missingWarmupData,
        clock: () => shiftCivilDate(dates.last, 1),
      );

      expect(dongpaPrepared.canExecute, isFalse);
      expect(
        dongpaPrepared.coverage.issues.map((i) => i.code),
        contains('MISSING_ENGINE_INPUT_DAYS'),
      );
      expect(breakoutPrepared.canExecute, isFalse);
      expect(
        breakoutPrepared.coverage.issues.map((issue) => issue.code),
        contains('MISSING_ENGINE_INPUT_DAYS'),
      );
    });

    for (final strategy in [
      BacktestStrategy.dongpa,
      BacktestStrategy.dongpaV2,
    ]) {
      test('${strategy.name}의 가격은 완전해도 QQQ가 누락되면 차단한다', () async {
        final broken = priceData.copyWith(
          rsiPrices: [...priceData.rsiPrices]..removeAt(160),
        );
        final prepared = await _runnerWithFailingService().prepare(
          scenario: BacktestScenario(
            strategy: strategy,
            startDate: dates[120],
            endDate: dates[180],
          ),
          dongpaBaseConfig: dongpaConfig,
          breakoutBaseConfig: breakoutConfig,
          dongpaV2BaseSettings: _dongpaV2Settings(dates[100]),
          dongpaPriceData: broken,
        );
        expect(prepared.canExecute, isFalse);
        expect(
          prepared.coverage.issues.map((i) => i.code),
          contains('QQQ_SIGNAL_INCOMPLETE'),
        );
      });
    }

    test('V2 주간 지표를 계산할 자료가 비어 있으면 먼저 발견한 QQQ 누락을 유지한다', () async {
      final runner = _runnerWithFailingService();
      final prepared = await runner.prepare(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpaV2,
          startDate: dates[120],
          endDate: dates[180],
        ),
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(dates[100]),
        dongpaPriceData: priceData.copyWith(rsiPrices: const []),
      );
      expect(prepared.canExecute, isFalse);
      expect(prepared.dongpaV2WeeklyRsi, isEmpty);
      expect(
        prepared.coverage.issues.where((e) => e.isBlocking).map((e) => e.code),
        contains('QQQ_SIGNAL_INCOMPLETE'),
      );
      await expectLater(
        runner.execute(prepared),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'issue',
            contains('QQQ_SIGNAL_INCOMPLETE'),
          ),
        ),
      );
    });

    test('V2 비지원 심볼은 네트워크 조회 전에 명확히 거부한다', () async {
      final runner = _runnerWithFailingService();

      expect(
        () => runner.prepare(
          scenario: BacktestScenario(
            strategy: BacktestStrategy.dongpaV2,
            symbol: 'QQQ',
            startDate: dates[120],
            endDate: dates.last,
          ),
          dongpaBaseConfig: dongpaConfig,
          dongpaV2BaseSettings: _dongpaV2Settings(dates[100]),
          breakoutBaseConfig: breakoutConfig,
          dongpaPriceData: priceData,
        ),
        throwsA(
          predicate(
            (error) =>
                error is ArgumentError && error.toString().contains('SOXL 매매만'),
          ),
        ),
      );
    });

    test('음수 편도 체결비용으로 수수료를 역보정할 수 없다', () async {
      final runner = _runnerWithFailingService();

      expect(
        () => runner.prepare(
          scenario: BacktestScenario(
            strategy: BacktestStrategy.dongpa,
            startDate: dates[1],
            endDate: dates.last,
            extraCostPerSideBps: -1,
          ),
          dongpaBaseConfig: dongpaConfig,
          breakoutBaseConfig: breakoutConfig,
          dongpaPriceData: priceData,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('손상된 날짜를 조용히 누락하지 않고 즉시 차단한다', () async {
      final runner = _runnerWithFailingService();
      final badPriceData = DongpaPriceData(
        prices: const [('2025-02-30', 100), ('2025-03-03', 101)],
        rsiPrices: priceData.rsiPrices,
        symbolPrices: const {},
      );

      expect(
        () => runner.prepare(
          scenario: BacktestScenario(
            strategy: BacktestStrategy.dongpa,
            startDate: DateTime(2025, 3, 3),
          ),
          dongpaBaseConfig: dongpaConfig,
          breakoutBaseConfig: breakoutConfig,
          dongpaPriceData: badPriceData,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('심볼 가격이 비어 있으면 조용히 통과하지 않고 명확한 예외를 던진다', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'backtest_scenario_empty_test',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      final service = BacktestPriceService(
        client: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {
                      'symbol': 'NODATA',
                      'currency': 'USD',
                      'exchangeTimezoneName': 'America/New_York',
                      'dataGranularity': '1d',
                    },
                    'timestamp': <int>[],
                    'indicators': {
                      'quote': [
                        {'close': <double>[]},
                      ],
                    },
                  },
                ],
                'error': null,
              },
            }),
            200,
          );
        }),
      );

      final runner = BacktestLabRunner(
        priceService: service,
        priceCache: cache,
      );
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        symbol: 'NODATA',
        startDate: dates[1],
        endDate: dates.last,
      );

      expect(
        () => runner.run(
          scenario: scenario,
          dongpaBaseConfig: dongpaConfig,
          breakoutBaseConfig: breakoutConfig,
          dongpaPriceData: priceData,
        ),
        throwsA(
          predicate(
            (e) =>
                e is Exception &&
                e.toString().contains("'NODATA' 가격 데이터가 없습니다"),
          ),
        ),
      );
    });

    test('시나리오 구간 내 봉이 1개뿐이면 명확한 예외를 던진다', () async {
      final runner = _runnerWithFailingService();
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: dates[1],
      );

      expect(
        () => runner.run(
          scenario: scenario,
          dongpaBaseConfig: dongpaConfig,
          breakoutBaseConfig: breakoutConfig,
          dongpaPriceData: priceData,
        ),
        throwsA(
          predicate((e) => e is StateError && e.toString().contains('차단 오류')),
        ),
      );
    });
  });

  group('BacktestLabRunner — 동파 V2', () {
    test('V2 엔진을 공식 경로로 실행하고 출금 포함 성과를 분리한다', () async {
      final runner = _runnerWithFailingService();
      final inception = dates[100];
      final start = dates[120];
      final withdrawalDate = dates[130];
      final settings = _dongpaV2Settings(
        inception,
        adjustments: [
          DongpaV2CashAdjustment(
            id: 'backtest-withdrawal',
            date: withdrawalDate,
            type: DongpaV2AdjustmentType.manualWithdrawal,
            amount: 100,
            createdAt: DateTime.utc(2026, 1, 1),
          ),
        ],
      );

      final result = await runner.run(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpaV2,
          startDate: start,
          endDate: dates.last,
        ),
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: settings,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.series.equity.first.date, dates[119]);
      expect(result.series.equity.last.date, dates.last);
      expect(result.cumulativeWithdrawals, greaterThanOrEqualTo(100));
      expect(result.totalWealthStats, isNotNull);
      final raw = result.series.equity;
      final rawReturn = raw.last.equity / raw.first.equity - 1;
      expect(result.totalWealthStats!.totalReturnRate, greaterThan(rawReturn));
      expect(result.stats.totalReturnRate, greaterThan(rawReturn));
      expect(
        result.performanceSeries.equity.last.equity / raw.first.equity - 1,
        closeTo(result.stats.totalReturnRate, 1e-10),
      );
      expect(
        result.permutation!.observedSharpe,
        closeTo(result.stats.sharpe, 1e-8),
      );
      expect(result.scenario.strategy, BacktestStrategy.dongpaV2);
    });

    test('V2 추가비용은 전략 파일 변경 없이 유효기간 설정에 가산된다', () async {
      final runner = _runnerWithFailingService();
      final inception = dates[100];
      final prepared = await runner.prepare(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpaV2,
          startDate: dates[120],
          endDate: dates.last,
          extraCostPerSideBps: 7,
        ),
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(inception),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(prepared.canExecute, isTrue);
      expect(prepared.dongpaV2Settings, isNotNull);
      expect(
        prepared.dongpaV2Settings!.effectiveAt(dates[120]).commissionRate,
        closeTo(0.0007, 1e-12),
      );
      expect(prepared.costModel.extraCostPerSideBps, 7);
      expect(prepared.provenance.marketDataSha256, hasLength(64));
      expect(prepared.coverage.engineInputBarCount, prepared.prices.length);
      expect(prepared.prices.first.$1, dates[99]);
    });

    test('V2 도입일보다 빠른 시작일은 예외 대신 사전점검으로 차단한다', () async {
      final runner = _runnerWithFailingService();
      final inception = dates[100];
      final prepared = await runner.prepare(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpaV2,
          startDate: dates[50],
          endDate: dates.last,
        ),
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(inception),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(prepared.canExecute, isFalse);
      expect(
        prepared.coverage.issues.map((issue) => issue.code),
        contains('V2_START_BEFORE_INCEPTION'),
      );
      expect(prepared.dongpaV2Settings!.startDate, inception);
      for (final step in costStressSteps) {
        await expectLater(
          runner.stressCosts(prepared, additionalBps: step),
          throwsStateError,
        );
      }
    });

    test('과거 수요일 컷오프는 미래 QQQ 종가와 해시에 영향받지 않는다', () async {
      final runner = _runnerWithFailingService();
      final inception = dates[100];
      final cutoff = dates
          .skip(180)
          .firstWhere((date) => date.weekday == DateTime.wednesday);
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpaV2,
        startDate: dates[120],
        endDate: cutoff,
      );
      final truncated = DongpaPriceData(
        prices: priceData.prices,
        rsiPrices: [
          for (final row in priceData.rsiPrices)
            if (!DateTime.parse(row.$1).isAfter(cutoff)) row,
        ],
        symbolPrices: priceData.symbolPrices,
      );

      final fullPrepared = await runner.prepare(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(inception),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );
      final truncatedPrepared = await runner.prepare(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        dongpaV2BaseSettings: _dongpaV2Settings(inception),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: truncated,
      );

      expect(fullPrepared.canExecute, isTrue);
      expect(truncatedPrepared.canExecute, isTrue);
      expect(
        fullPrepared.dongpaV2WeeklyRsi,
        truncatedPrepared.dongpaV2WeeklyRsi,
      );
      expect(
        fullPrepared.provenance.marketDataSha256,
        truncatedPrepared.provenance.marketDataSha256,
      );
    });
  });

  group('BacktestLabRunner — benchmarkEquity', () {
    test('시나리오 구간 종가를 initialCapital 스케일로 환산한 실측 곡선을 반환한다', () async {
      final runner = _runnerWithFailingService();
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: dates.last,
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.benchmarkEquity.length, result.series.equity.length);
      expect(result.benchmarkEquity.first.date, dates.first);
      expect(result.benchmarkEquity.last.date, dates.last);
      // 초기 기준점은 dates[0]이지만 매수후보유 기준 가격은 실제 시작 봉
      // dates[1]이다.
      expect(
        result.benchmarkEquity.first.equity,
        closeTo(dongpaConfig.initialCapital, 1e-6),
      );
      final expectedLast =
          dongpaConfig.initialCapital *
          _closeFor(dates.length - 1) /
          _closeFor(1);
      expect(result.benchmarkEquity.last.equity, closeTo(expectedLast, 1e-6));
    });

    test('endDate로 절단하면 benchmarkEquity도 같은 길이로 절단된다', () async {
      final runner = _runnerWithFailingService();
      final cutoff = dates[100];
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
        endDate: cutoff,
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.benchmarkEquity.length, 101);
      expect(result.benchmarkEquity.last.date, cutoff);
    });
  });

  group('BacktestLabRunner — 돌파', () {
    test('breakout 시나리오가 시리즈·통계·벤치마크를 산출한다', () async {
      final runner = _runnerWithFailingService();
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.breakout,
        startDate: dates[25],
        endDate: dates.last,
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.series.equity.length, dates.length - 24);
      expect(
        result.stats.tradeCount,
        result.series.trades.where((t) => t.pnl != null).length,
      );
      expect(result.benchmark.totalReturnRate, isNotNaN);
    });

    test('breakoutOverride가 있으면 base 대신 override 설정을 쓴다', () async {
      final runner = _runnerWithFailingService();
      final overrideConfig = breakoutConfig.copyWith(entryChannelDays: 5);
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.breakout,
        startDate: dates[25],
        endDate: dates.last,
        breakoutOverride: overrideConfig,
      );

      final overridden = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );
      final baseline = await runner.run(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.breakout,
          startDate: dates[25],
          endDate: dates.last,
        ),
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      // 채널 길이를 20일→5일로 바꾸면 진입 신호 타이밍이 달라져 트레이드
      // 구성이 baseline과 달라진다 — override가 실제로 적용됐다는 증거.
      expect(
        overridden.series.trades.length,
        isNot(baseline.series.trades.length),
      );
    });
  });

  group('BacktestLabRunner — 임의 심볼(모듈 C 연동)', () {
    test('SOXL이 아니면 캐시가 당일이면 재사용하고 서비스는 호출하지 않는다', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'backtest_scenario_cache_test',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      final cachedPrices = [
        for (var i = 0; i < dates.length; i++)
          (_dateStr(dates[i]), _closeFor(i)),
      ];
      await cache.save('AAPL', cachedPrices);

      final runner = BacktestLabRunner(
        priceService: BacktestPriceService(
          client: MockClient((request) async {
            fail('캐시가 당일이면 네트워크를 호출하면 안 된다');
          }),
        ),
        priceCache: cache,
      );

      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        symbol: 'AAPL',
        startDate: dates[1],
        endDate: dates.last,
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.series.equity.length, dates.length);
    });

    test('캐시가 없으면 서비스로 조회 후 캐시에 저장한다', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'backtest_scenario_fetch_test',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      var callCount = 0;
      final service = BacktestPriceService(
        client: MockClient((request) async {
          callCount++;
          final timestamps = [
            for (final d in dates)
              DateTime.utc(d.year, d.month, d.day, 12).millisecondsSinceEpoch ~/
                  1000,
          ];
          final closes = [for (var i = 0; i < dates.length; i++) _closeFor(i)];
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {
                      'symbol': 'MSFT',
                      'currency': 'USD',
                      'exchangeTimezoneName': 'America/New_York',
                      'dataGranularity': '1d',
                    },
                    'timestamp': timestamps,
                    'indicators': {
                      'quote': [
                        {'close': closes},
                      ],
                    },
                  },
                ],
                'error': null,
              },
            }),
            200,
          );
        }),
      );

      final runner = BacktestLabRunner(
        priceService: service,
        priceCache: cache,
      );
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        symbol: 'MSFT',
        startDate: dates[1],
        endDate: dates.last,
      );

      final result = await runner.run(
        scenario: scenario,
        dongpaBaseConfig: dongpaConfig,
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(callCount, 1);
      expect(result.series.equity, isNotEmpty);
      final cached = await cache.load('MSFT');
      expect(cached, isNotNull);
    });
  });
}
