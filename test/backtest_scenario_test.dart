// 모듈 D 검증: BacktestLabRunner(시나리오 조립+실행)가 기간 절단, 슬리피지→
// commissionRate 가산, 동파/breakout 각각의 시리즈·통계·벤치마크 산출, MC
// null 케이스(트레이드<2)를 올바르게 처리하는지 확인한다. 가짜 가격/설정만
// 주입해 실제 네트워크·영속 없이 검증한다.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trade_bot/data/backtest/backtest_price_cache.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';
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
    d = d.add(const Duration(days: 1));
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
  const totalDays = 300;
  final dates = _tradingDates(DateTime(2022, 1, 3), totalDays);
  final priceData = _buildDongpaPriceData(dates);
  final dongpaConfig = _dongpaConfig(dates.first);
  final breakoutConfig = _breakoutConfig(dates.first);

  group('BacktestLabRunner — 동파', () {
    test('SOXL 시나리오가 시리즈·통계·벤치마크를 산출한다', () async {
      final runner = _runnerWithFailingService();
      final scenario = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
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

    test('최신 봉보다 조금 늦은 종료일 경고는 실제 마지막 봉으로 입력을 고정한다', () async {
      final runner = _runnerWithFailingService();
      final prepared = await runner.prepare(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpa,
          startDate: dates[1],
          endDate: dates.last.add(const Duration(days: 1)),
        ),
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
      );
      final withSlippage = BacktestScenario(
        strategy: BacktestStrategy.dongpa,
        startDate: dates[1],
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
      expect(result.monteCarlo, isNull);
    });

    test('종료일 강제청산 대기 포지션을 완료 거래로 오인하지 않는다', () async {
      final runner = _runnerWithFailingService();
      final result = await runner.run(
        scenario: BacktestScenario(
          strategy: BacktestStrategy.dongpa,
          startDate: dates[1],
          endDate: dates[2],
        ),
        dongpaBaseConfig: dongpaConfig.copyWith(
          seedSplit: 1,
          safeBuyRate: 0.5,
          aggressiveBuyRate: 0.5,
          safeSellRate: 10,
          aggressiveSellRate: 10,
          safeHoldDays: 1,
          aggressiveHoldDays: 1,
        ),
        breakoutBaseConfig: breakoutConfig,
        dongpaPriceData: priceData,
      );

      expect(result.pendingForcedExitCount, 1);
      expect(result.stats.tradeCount, 0);
    });
  });

  group('BacktestLabRunner — 데이터 부족', () {
    test('엄격 지표 입력 검증은 돌파에만 적용되고 동파 V1은 호환 결과를 유지한다', () async {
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
        clock: () => dates.last.add(const Duration(days: 1)),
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
        clock: () => dates.last.add(const Duration(days: 1)),
      );

      expect(dongpaPrepared.canExecute, isTrue);
      expect(breakoutPrepared.canExecute, isFalse);
      expect(
        breakoutPrepared.coverage.issues.map((issue) => issue.code),
        contains('MISSING_ENGINE_INPUT_DAYS'),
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
      expect(
        result.totalWealthStats!.totalReturnRate,
        greaterThan(result.stats.totalReturnRate),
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
