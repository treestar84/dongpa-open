// 모듈 A(공용 시리즈 모델 + 확장 통계 + 스윕 축 확장) 회귀 테스트.
// - 어댑터(seriesFromSimRows/seriesFromBreakoutRows) 변환 정확성
// - computeStatsFromSeries 확장 필드 수기 검증
// - computeBacktestStats(구경로) ↔ computeStatsFromSeries(신경로) 수치 동치성
// - 스윕 새 축(safeSellRates/aggressiveSellRates/renewalPeriods) 반영 확인
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/data/backtest/sweep_driver.dart';
import 'package:trade_bot/domain/backtest/sweep_models.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

SimRow _simRow({
  required DateTime date,
  required double totalAssets,
  DongpaMode mode = DongpaMode.safe,
  double? buyFillPrice,
  int? buyQty,
  DateTime? stopLossDate,
  DateTime? sellDate,
  double? sellFillPrice,
  double? realizedPnl,
  int holdingQty = 0,
}) {
  return SimRow(
    date: date,
    tradingDay: 1,
    season: 0,
    mode: mode,
    seedAmount: 0,
    buyOrderPrice: 0,
    closePrice: 0,
    buyFillPrice: buyFillPrice,
    buyQty: buyQty,
    stopLossDate: stopLossDate,
    sellDate: sellDate,
    sellFillPrice: sellFillPrice,
    realizedPnl: realizedPnl,
    holdingQty: holdingQty,
    evaluationAmount: 0,
    cashBalance: totalAssets,
    totalAssets: totalAssets,
    capital: totalAssets,
    isRenewed: false,
  );
}

BreakoutSimRow _breakoutRow({
  required DateTime date,
  required double close,
  required double totalAssets,
  int holdingQty = 0,
  int? fillQty,
  double? fillPrice,
  double? realizedPnl,
  BreakoutSignal? fillReason,
}) {
  return BreakoutSimRow(
    date: date,
    close: close,
    n: 1,
    channelHigh: 0,
    channelLow: 0,
    exitChannelLow: 0,
    signal: BreakoutSignal.none,
    unitCount: 0,
    holdingQty: holdingQty,
    avgEntryPrice: 0,
    stopPrice: 0,
    cashBalance: totalAssets,
    evaluationAmount: 0,
    totalAssets: totalAssets,
    tradeCount: 0,
    fillQty: fillQty,
    fillPrice: fillPrice,
    realizedPnl: realizedPnl,
    fillReason: fillReason,
  );
}

void main() {
  group('seriesFromSimRows', () {
    test('진입~청산 트레이드를 진입 행에서 정확히 구성한다', () {
      final rows = [
        _simRow(
          date: DateTime(2024, 1, 1),
          totalAssets: 1000,
          mode: DongpaMode.safe,
          buyFillPrice: 100,
          buyQty: 10,
          sellDate: DateTime(2024, 1, 3),
          sellFillPrice: 110,
          realizedPnl: 95,
          holdingQty: 10,
        ),
        _simRow(date: DateTime(2024, 1, 2), totalAssets: 1010, holdingQty: 10),
        _simRow(date: DateTime(2024, 1, 3), totalAssets: 1095, holdingQty: 0),
      ];

      final series = seriesFromSimRows(rows);

      expect(series.equity.length, 3);
      expect(series.equity[0].equity, 1000);
      expect(series.equity[2].equity, 1095);

      expect(series.trades.length, 1);
      final trade = series.trades.single;
      expect(trade.entryDate, DateTime(2024, 1, 1));
      expect(trade.entryPrice, 100);
      expect(trade.qty, 10);
      expect(trade.exitDate, DateTime(2024, 1, 3));
      expect(trade.exitPrice, 110);
      expect(trade.pnl, 95);
      expect(trade.holdingDays, 2);
      expect(trade.tag, 'SF');

      // holdingQty>0인 1/1, 1/2 두 행만 포지션 보유.
      expect(series.barsInPosition, 2);
    });

    test('공격모드는 tag AG, 미청산 트레이드는 exit 필드가 모두 null', () {
      final rows = [
        _simRow(
          date: DateTime(2024, 2, 1),
          totalAssets: 500,
          mode: DongpaMode.aggressive,
          buyFillPrice: 50,
          buyQty: 4,
          stopLossDate: DateTime(2024, 2, 2),
          holdingQty: 4,
        ),
      ];

      final series = seriesFromSimRows(rows);
      final trade = series.trades.single;
      expect(trade.tag, 'AG');
      expect(trade.exitDate, isNull);
      expect(trade.exitPrice, isNull);
      expect(trade.pnl, isNull);
      expect(trade.holdingDays, isNull);
      expect(trade.scheduledExitDate, DateTime(2024, 2, 2));
    });

    test('빈 rows는 equity/trades 모두 비고 barsInPosition 0', () {
      final series = seriesFromSimRows(const []);
      expect(series.equity, isEmpty);
      expect(series.trades, isEmpty);
      expect(series.barsInPosition, 0);
    });
  });

  group('시간가중수익률', () {
    final d = [for (var i = 1; i <= 4; i++) DateTime(2026, 6, i)];
    BacktestSeries series(List<double> values, List<BacktestCashFlow> flows) =>
        BacktestSeries(
          equity: [
            for (var i = 0; i < values.length; i++)
              EquityPoint(date: d[i], equity: values[i]),
          ],
          trades: const [],
          barsInPosition: 0,
          cashFlows: flows,
        );

    test('매매 전 입금과 매매 후 출금을 같은 날 반영하며 원잔액을 보존한다', () {
      // Day 1 +10% on 200, withdraw 40. Day 2 -10% on 180, withdraw 12.
      final raw = series(
        [100, 180, 150],
        [
          BacktestCashFlow(date: d[1], contribution: 100),
          BacktestCashFlow(date: d[1], withdrawal: 40),
          BacktestCashFlow(date: d[2], withdrawal: 12),
        ],
      );
      final twr = timeWeightedSeries(raw);
      final stats = computeStatsFromSeries(twr);
      expect(stats.totalReturnRate, closeTo(-.01, 1e-10));
      expect(stats.maxDrawdownRate, closeTo(.10, 1e-10));
      expect(twr.equity.last.equity, closeTo(99, 1e-10));
      expect(raw.equity.last.equity, 150);
      expect(timeWeightedSeries(twr), same(twr));
    });

    test('수익 없이 전액 인출 후 재입금해도 낙폭과 수익이 생기지 않는다', () {
      final raw = series(
        [100, 0, 0, 200],
        [
          BacktestCashFlow(date: d[1], withdrawal: 100),
          BacktestCashFlow(date: d[3], contribution: 200),
        ],
      );
      final twr = timeWeightedSeries(raw);
      expect(twr.equity.map((p) => p.equity), [100, 100, 100, 100]);
      expect(computeStatsFromSeries(twr).maxDrawdownRate, 0);
    });

    test('기준점·다른 날의 자금과 잘못된 금액을 묵인하지 않는다', () {
      for (final flow in [
        BacktestCashFlow(date: d.first, contribution: 50),
        BacktestCashFlow(date: d.last, withdrawal: 50),
        BacktestCashFlow(date: d[1], contribution: -10),
        BacktestCashFlow(date: d[1], withdrawal: double.nan),
      ]) {
        expect(
          () => timeWeightedSeries(series([100, 110], [flow])),
          throwsStateError,
        );
      }
    });
  });

  group('wealthAdjustedSeries', () {
    test('추가 입금은 빼고 계좌 밖 출금은 더해 총자산을 복원한다', () {
      final series = BacktestSeries(
        equity: [
          EquityPoint(date: DateTime(2024, 1, 1), equity: 1000),
          EquityPoint(date: DateTime(2024, 1, 2), equity: 1200),
          EquityPoint(date: DateTime(2024, 1, 3), equity: 1150),
        ],
        trades: const [],
        barsInPosition: 0,
        cashFlows: [
          BacktestCashFlow(date: DateTime(2024, 1, 2), contribution: 100),
          BacktestCashFlow(date: DateTime(2024, 1, 3), withdrawal: 50),
        ],
      );

      final adjusted = wealthAdjustedSeries(series);

      expect(adjusted.equity.map((point) => point.equity), [1000, 1100, 1100]);
      expect(adjusted.cashFlows, same(series.cashFlows));
    });
  });

  group('seriesFromBreakoutRows', () {
    test('피라미딩 포함 라운드트립을 수량가중평균 진입가로 구성한다', () {
      final rows = [
        _breakoutRow(
          date: DateTime(2024, 1, 1),
          close: 100,
          totalAssets: 10000,
          holdingQty: 10,
          fillQty: 10,
          fillPrice: 100,
          fillReason: BreakoutSignal.entry,
        ),
        _breakoutRow(
          date: DateTime(2024, 1, 2),
          close: 105,
          totalAssets: 10500,
          holdingQty: 15,
          fillQty: 5,
          fillPrice: 105,
          fillReason: BreakoutSignal.pyramid,
        ),
        _breakoutRow(
          date: DateTime(2024, 1, 3),
          close: 110,
          totalAssets: 11200,
          holdingQty: 0,
          fillQty: -15,
          fillPrice: 110,
          realizedPnl: 1200,
          fillReason: BreakoutSignal.exitChannel,
        ),
      ];

      final series = seriesFromBreakoutRows(rows);

      expect(series.equity.length, 3);
      expect(series.equity[1].equity, 10500);

      expect(series.trades.length, 1);
      final trade = series.trades.single;
      expect(trade.entryDate, DateTime(2024, 1, 1));
      expect(trade.qty, 15);
      // (100*10 + 105*5) / 15 = 101.666...
      expect(trade.entryPrice, closeTo(1525 / 15, 1e-9));
      expect(trade.exitDate, DateTime(2024, 1, 3));
      expect(trade.exitPrice, 110);
      expect(trade.pnl, 1200);
      expect(trade.holdingDays, 2);
      expect(trade.tag, 'breakout');

      // holdingQty>0인 1/1, 1/2 두 행만 포지션 보유(1/3은 청산 후 0).
      expect(series.barsInPosition, 2);
    });

    test('구간 종료까지 미청산이면 exit 필드가 모두 null인 트레이드를 남긴다', () {
      final rows = [
        _breakoutRow(
          date: DateTime(2024, 3, 1),
          close: 50,
          totalAssets: 5000,
          holdingQty: 20,
          fillQty: 20,
          fillPrice: 50,
          fillReason: BreakoutSignal.entry,
        ),
      ];

      final series = seriesFromBreakoutRows(rows);
      expect(series.trades.length, 1);
      final trade = series.trades.single;
      expect(trade.entryDate, DateTime(2024, 3, 1));
      expect(trade.qty, 20);
      expect(trade.exitDate, isNull);
      expect(trade.pnl, isNull);
      expect(trade.holdingDays, isNull);
    });

    test('체결이 없는 행(fillQty/fillPrice null)은 트레이드에 영향 없다', () {
      final rows = [
        _breakoutRow(date: DateTime(2024, 4, 1), close: 10, totalAssets: 1000),
        _breakoutRow(date: DateTime(2024, 4, 2), close: 11, totalAssets: 1000),
      ];
      final series = seriesFromBreakoutRows(rows);
      expect(series.trades, isEmpty);
      expect(series.barsInPosition, 0);
    });
  });

  group('computeStatsFromSeries 확장 필드 수기 검증', () {
    test('트레이드 통계(승률/기대값/Kelly 등)가 수식과 일치한다', () {
      final equity = [
        for (var i = 0; i < 5; i++)
          EquityPoint(date: DateTime(2024, 1, 1 + i), equity: 100.0 + i),
      ];
      final trades = [
        TradeRecord(
          entryDate: DateTime(2024, 1, 1),
          entryPrice: 10,
          qty: 1,
          pnl: 10,
          holdingDays: 2,
          tag: 't',
        ),
        TradeRecord(
          entryDate: DateTime(2024, 1, 2),
          entryPrice: 10,
          qty: 1,
          pnl: -4,
          holdingDays: 3,
          tag: 't',
        ),
        TradeRecord(
          entryDate: DateTime(2024, 1, 3),
          entryPrice: 10,
          qty: 1,
          pnl: 6,
          holdingDays: 1,
          tag: 't',
        ),
      ];
      final series = BacktestSeries(
        equity: equity,
        trades: trades,
        barsInPosition: 3,
      );

      final stats = computeStatsFromSeries(series);

      expect(stats.tradeCount, 3);
      expect(stats.winRate, closeTo(2 / 3, 1e-9));
      expect(stats.bestTradePnl, 10);
      expect(stats.worstTradePnl, -4);
      expect(stats.avgWinPnl, closeTo(8, 1e-9));
      expect(stats.avgLossPnl, closeTo(-4, 1e-9));
      expect(stats.avgHoldingDays, closeTo(2, 1e-9));
      // expectancy = winRate*avgWin + (1-winRate)*avgLoss = 2/3*8 + 1/3*(-4) = 4
      expect(stats.expectancy, closeTo(4, 1e-9));
      // kelly = winRate - (1-winRate)/(avgWin/|avgLoss|) = 2/3 - (1/3)/(2) = 0.5
      expect(stats.kellyFraction, closeTo(0.5, 1e-9));
      // exposureTimeRate = barsInPosition / equity.length = 3/5
      expect(stats.exposureTimeRate, closeTo(0.6, 1e-9));
    });

    test('annualVolatility는 일수익률 표본표준편차 x sqrt(tradingDaysPerYear)다', () {
      final equity = [100.0, 105.0, 103.0, 108.0, 110.0];
      final series = BacktestSeries(
        equity: [
          for (var i = 0; i < equity.length; i++)
            EquityPoint(date: DateTime(2024, 1, 1 + i), equity: equity[i]),
        ],
        trades: const [],
        barsInPosition: 0,
      );

      final stats = computeStatsFromSeries(series);

      final dailyReturns = <double>[];
      for (var i = 1; i < equity.length; i++) {
        dailyReturns.add((equity[i] - equity[i - 1]) / equity[i - 1]);
      }
      final mean = dailyReturns.reduce((a, b) => a + b) / dailyReturns.length;
      final variance =
          dailyReturns
              .map((r) => (r - mean) * (r - mean))
              .reduce((a, b) => a + b) /
          (dailyReturns.length - 1);
      final expectedVol = math.sqrt(variance) * math.sqrt(252);

      expect(stats.annualVolatility, closeTo(expectedVol, 1e-9));
    });

    test('totalBars가 주어지면 exposureTimeRate 분모로 쓴다', () {
      final series = BacktestSeries(
        equity: [
          EquityPoint(date: DateTime(2024, 1, 1), equity: 100),
          EquityPoint(date: DateTime(2024, 1, 2), equity: 101),
        ],
        trades: const [],
        barsInPosition: 5,
      );
      final stats = computeStatsFromSeries(series, totalBars: 10);
      expect(stats.exposureTimeRate, closeTo(0.5, 1e-9));
    });

    test('전승 트레이드(손실 표본 없음)는 kellyFraction이 1.0 상한 캡', () {
      final trades = [
        TradeRecord(
          entryDate: DateTime(2024, 1, 1),
          entryPrice: 10,
          qty: 1,
          pnl: 10,
          holdingDays: 1,
          tag: 't',
        ),
        TradeRecord(
          entryDate: DateTime(2024, 1, 2),
          entryPrice: 10,
          qty: 1,
          pnl: 5,
          holdingDays: 1,
          tag: 't',
        ),
      ];
      final series = BacktestSeries(
        equity: [
          EquityPoint(date: DateTime(2024, 1, 1), equity: 100),
          EquityPoint(date: DateTime(2024, 1, 2), equity: 110),
        ],
        trades: trades,
        barsInPosition: 2,
      );
      final stats = computeStatsFromSeries(series);
      expect(stats.kellyFraction, 1.0);
    });

    test('전패 트레이드(승리 표본 없음)는 kellyFraction이 0.0', () {
      final trades = [
        TradeRecord(
          entryDate: DateTime(2024, 1, 1),
          entryPrice: 10,
          qty: 1,
          pnl: -10,
          holdingDays: 1,
          tag: 't',
        ),
        TradeRecord(
          entryDate: DateTime(2024, 1, 2),
          entryPrice: 10,
          qty: 1,
          pnl: -5,
          holdingDays: 1,
          tag: 't',
        ),
      ];
      final series = BacktestSeries(
        equity: [
          EquityPoint(date: DateTime(2024, 1, 1), equity: 100),
          EquityPoint(date: DateTime(2024, 1, 2), equity: 90),
        ],
        trades: trades,
        barsInPosition: 2,
      );
      final stats = computeStatsFromSeries(series);
      expect(stats.kellyFraction, 0.0);
    });

    test('혼합 트레이드는 kellyFraction이 유한한 표준 공식값', () {
      final trades = [
        TradeRecord(
          entryDate: DateTime(2024, 1, 1),
          entryPrice: 10,
          qty: 1,
          pnl: 10,
          holdingDays: 1,
          tag: 't',
        ),
        TradeRecord(
          entryDate: DateTime(2024, 1, 2),
          entryPrice: 10,
          qty: 1,
          pnl: -4,
          holdingDays: 1,
          tag: 't',
        ),
      ];
      final series = BacktestSeries(
        equity: [
          EquityPoint(date: DateTime(2024, 1, 1), equity: 100),
          EquityPoint(date: DateTime(2024, 1, 2), equity: 106),
        ],
        trades: trades,
        barsInPosition: 2,
      );
      final stats = computeStatsFromSeries(series);
      // winRate=0.5, avgWin=10, avgLoss=-4 → 0.5 - 0.5/(10/4) = 0.3.
      expect(stats.kellyFraction, closeTo(0.3, 1e-9));
      expect(stats.kellyFraction.isFinite, isTrue);
    });

    test('트레이드/행이 비면 확장 필드도 안전한 기본값(0)', () {
      final stats = computeStatsFromSeries(
        const BacktestSeries(equity: [], trades: [], barsInPosition: 0),
      );
      expect(stats.annualVolatility, 0);
      expect(stats.exposureTimeRate, 0);
      expect(stats.avgHoldingDays, 0);
      expect(stats.bestTradePnl, 0);
      expect(stats.worstTradePnl, 0);
      expect(stats.avgWinPnl, 0);
      expect(stats.avgLossPnl, 0);
      expect(stats.expectancy, 0);
      expect(stats.kellyFraction, 0);
    });
  });

  group('신·구 경로 동치성', () {
    List<SimRow> equitySeries(List<double> equity) => [
      for (var i = 0; i < equity.length; i++)
        _simRow(
          date: DateTime(2024, 1, 1).add(Duration(days: i)),
          totalAssets: equity[i],
        ),
    ];

    void expectSameStats(BacktestStats a, BacktestStats b) {
      expect(a.totalReturnRate, b.totalReturnRate);
      expect(a.cagr, b.cagr);
      expect(a.sharpe, b.sharpe);
      expect(a.sortino, b.sortino);
      expect(a.calmar, b.calmar);
      expect(a.maxDrawdownRate, b.maxDrawdownRate);
      expect(a.maxDrawdownDays, b.maxDrawdownDays);
      expect(a.sqn, b.sqn);
      expect(a.meanProfitPValue, b.meanProfitPValue);
      expect(a.profitFactor, b.profitFactor);
      expect(a.winRate, b.winRate);
      expect(a.maxConsecutiveWins, b.maxConsecutiveWins);
      expect(a.maxConsecutiveLosses, b.maxConsecutiveLosses);
      expect(a.tradeCount, b.tradeCount);
    }

    test('빈 입력', () {
      expectSameStats(
        computeBacktestStats(const []),
        computeStatsFromSeries(seriesFromSimRows(const [])),
      );
    });

    test('단조상승 equity', () {
      final rows = equitySeries([for (var i = 0; i < 30; i++) 100.0 + i * 2]);
      expectSameStats(
        computeBacktestStats(rows),
        computeStatsFromSeries(seriesFromSimRows(rows)),
      );
    });

    test('드로다운 계열', () {
      final rows = equitySeries([100, 120, 90, 110]);
      expectSameStats(
        computeBacktestStats(rows),
        computeStatsFromSeries(seriesFromSimRows(rows)),
      );
    });

    test('실현손익 섞인 트레이드 계열', () {
      final rows = [
        _simRow(
          date: DateTime(2024, 1, 1),
          totalAssets: 100,
          buyFillPrice: 10,
          buyQty: 1,
          sellDate: DateTime(2024, 1, 1),
          realizedPnl: 10,
        ),
        _simRow(
          date: DateTime(2024, 1, 2),
          totalAssets: 105,
          buyFillPrice: 10,
          buyQty: 1,
          sellDate: DateTime(2024, 1, 2),
          realizedPnl: -5,
        ),
        _simRow(
          date: DateTime(2024, 1, 3),
          totalAssets: 115,
          buyFillPrice: 10,
          buyQty: 1,
          sellDate: DateTime(2024, 1, 3),
          realizedPnl: 20,
        ),
        _simRow(
          date: DateTime(2024, 1, 4),
          totalAssets: 110,
          buyFillPrice: 10,
          buyQty: 1,
          sellDate: DateTime(2024, 1, 4),
          realizedPnl: -8,
        ),
      ];
      expectSameStats(
        computeBacktestStats(rows),
        computeStatsFromSeries(seriesFromSimRows(rows)),
      );
    });

    test('riskFreeRate/tradingDaysPerYear 커스텀값도 동일하게 위임된다', () {
      final rows = equitySeries([100, 101, 99, 103, 108]);
      expectSameStats(
        computeBacktestStats(rows, riskFreeRate: 0.02, tradingDaysPerYear: 365),
        computeStatsFromSeries(
          seriesFromSimRows(rows),
          riskFreeRate: 0.02,
          tradingDaysPerYear: 365,
        ),
      );
    });
  });

  group('스윕 새 축(safeSellRates/aggressiveSellRates/renewalPeriods)', () {
    final baseConfig = DongpaConfig(
      startDate: DateTime(2022, 1, 3),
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

    test('safeSellRates 축이 후보에 반영되고 changedParams에 나타난다', () {
      final spec = SweepSpec(safeSellRates: const [0.01, 0.03]);
      final candidates = expandGrid(spec, baseConfig);
      expect(candidates.length, 2);
      for (final c in candidates) {
        expect(c.changedParams.keys, ['safeSellRate']);
        expect(c.changedParams['safeSellRate'], c.config.safeSellRate);
      }
    });

    test('aggressiveSellRates 축이 후보에 반영된다', () {
      final spec = SweepSpec(aggressiveSellRates: const [0.02, 0.06]);
      final candidates = expandGrid(spec, baseConfig);
      expect(candidates.length, 2);
      expect(candidates.map((c) => c.config.aggressiveSellRate).toSet(), {
        0.02,
        0.06,
      });
    });

    test('renewalPeriods 축이 후보에 반영된다', () {
      final spec = SweepSpec(renewalPeriods: const [5, 15]);
      final candidates = expandGrid(spec, baseConfig);
      expect(candidates.length, 2);
      expect(candidates.map((c) => c.config.renewalPeriod).toSet(), {5, 15});
    });

    test('빈 축은 base 값 1개로 고정되고 changedParams에 나타나지 않는다', () {
      final spec = SweepSpec(seedSplits: const [3, 5]);
      final candidates = expandGrid(spec, baseConfig);
      for (final c in candidates) {
        expect(c.config.safeSellRate, baseConfig.safeSellRate);
        expect(c.config.aggressiveSellRate, baseConfig.aggressiveSellRate);
        expect(c.config.renewalPeriod, baseConfig.renewalPeriod);
        expect(c.changedParams.keys, ['seedSplit']);
      }
    });

    test('세 축을 동시에 스윕해도 카티전 곱이 정확하다', () {
      final spec = SweepSpec(
        safeSellRates: const [0.01, 0.02],
        aggressiveSellRates: const [0.03, 0.05],
        renewalPeriods: const [5, 10, 20],
      );
      final candidates = expandGrid(spec, baseConfig);
      expect(candidates.length, 2 * 2 * 3);
    });

    test('runSweep이 새 축 후보로도 정상 동작한다(결정론 결과 행 수 일치)', () async {
      List<DateTime> tradingDates(DateTime start, int count) {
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

      double closeFor(int i) => 100 + 15 * math.sin(i * 0.3) + 0.1 * i;

      const totalDays = 120;
      final dates = tradingDates(DateTime(2022, 1, 3), totalDays);
      final prices = [
        for (var i = 0; i < totalDays; i++) (dates[i], closeFor(i)),
      ];

      final spec = SweepSpec(
        safeSellRates: const [0.015, 0.025],
        renewalPeriods: const [8, 12],
      );

      final result = await runSweep(
        spec: spec,
        baseConfig: baseConfig.copyWith(startDate: dates[0]),
        prices: prices,
        weekModes: const [],
        holidays: const {},
        today: dates.last,
      );

      expect(result.rows.length, 4);
      expect(result.baseRow.candidate.changedParams, isEmpty);
    });
  });
}
