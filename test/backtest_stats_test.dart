// computeBacktestStats() 손계산 검증. 알려진 입력에 대해 정확한 값(또는
// 그 방향성)을 기대한다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_stat_reliability.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

/// 통계 계산에는 date/totalAssets/realizedPnl만 관여하므로 나머지 필수
/// 필드는 안전한 더미값으로 채운다.
SimRow _row({
  required DateTime date,
  required double totalAssets,
  double? realizedPnl,
}) {
  return SimRow(
    date: date,
    tradingDay: 1,
    season: 0,
    mode: DongpaMode.safe,
    seedAmount: 0,
    buyOrderPrice: 0,
    closePrice: 0,
    realizedPnl: realizedPnl,
    holdingQty: 0,
    evaluationAmount: 0,
    cashBalance: totalAssets,
    totalAssets: totalAssets,
    capital: totalAssets,
    isRenewed: false,
  );
}

List<SimRow> _equitySeries(List<double> equity, {DateTime? start}) {
  final base = start ?? DateTime(2024, 1, 1);
  return [
    for (var i = 0; i < equity.length; i++)
      _row(
        date: base.add(Duration(days: i)),
        totalAssets: equity[i],
      ),
  ];
}

void main() {
  test('본전을 손실로 세지 않고 거래당 기대값과 변동 없는 표본을 처리한다', () {
    BacktestStats stats(List<double> pnl) => computeBacktestStats([
      for (final (i, amount) in pnl.indexed)
        _row(
          date: DateTime(2026, 4, 1 + i),
          totalAssets: 200,
          realizedPnl: amount,
        ),
    ]);
    final mixed = stats([10, -4, 0]);
    expect(mixed.expectancy, 2);
    expect(mixed.winRate, closeTo(1 / 3, 1e-12));
    expect(mixed.kellyFraction, closeTo(.3, 1e-12));
    final constant = stats(List.filled(30, 5));
    expect(constant.meanProfitPValue, isNull);
    expect(backtestStatReliability(constant).sqnRankingEligible, isFalse);
  });

  test('동일 고점은 최근 날짜로 잡고 최장 미회복 구간과 최대 낙폭의 회복일을 구분한다', () {
    DateTime day(int d) => DateTime(2026, 3, d);
    DrawdownSummary result(List<double> values) => summarizeDrawdown([
      for (final (i, v) in values.indexed)
        EquityPoint(date: day(i + 1), equity: v),
    ]);
    final d = result([100, 100, 70, 100, 99, 98, 99]);
    expect(d.depth, closeTo(.30, 1e-10));
    expect(d.peak, day(2));
    expect(d.trough, day(3));
    expect(d.recovered, day(4));
    expect(d.longestUnderwater, 3);
    expect(d.stillUnderwater, 3);
    final deeper = result([100, 70, 100, 130, 65]);
    expect(deeper.peak, day(4));
    expect(deeper.trough, day(5));
    expect(deeper.recovered, isNull);
    expect(result([10, 11, 12]).trough, isNull);
  });

  test('서머타임 주말도 금~월은 3일이며 연승은 실현일 순으로 센다', () {
    tzdata.initializeTimeZones();
    final ny = tz.getLocation('America/New_York');
    DateTime day(int d) => tz.TZDateTime(ny, 2026, 3, d);
    TradeRecord trade(int open, int close, double pnl) => TradeRecord(
      entryDate: day(open),
      entryPrice: 20,
      qty: 1,
      exitDate: day(close),
      pnl: pnl,
      tag: 'test',
    );
    final stats = computeStatsFromSeries(
      BacktestSeries(
        equity: [
          EquityPoint(date: day(6), equity: 100),
          EquityPoint(date: day(9), equity: 103),
        ],
        trades: [trade(6, 9, 1), trade(6, 6, -1), trade(9, 9, 3)],
        barsInPosition: 1,
      ),
    );
    expect(stats.spanDays, 3);
    expect(stats.maxConsecutiveWins, 2);
  });

  group('computeBacktestStats', () {
    test('트레이드/행 0건은 안전한 기본값을 반환한다(NaN/예외 없음)', () {
      final stats = computeBacktestStats(const []);
      expect(stats.totalReturnRate, 0);
      expect(stats.cagr, 0);
      expect(stats.sharpe, 0);
      expect(stats.sortino, 0);
      expect(stats.calmar, 0);
      expect(stats.maxDrawdownRate, 0);
      expect(stats.maxDrawdownDays, 0);
      expect(stats.sqn, 0);
      expect(stats.meanProfitPValue, isNull);
      expect(stats.profitFactor, 0);
      expect(stats.winRate, 0);
      expect(stats.tradeCount, 0);
      expect(stats.totalReturnRate.isNaN, isFalse);
    });

    test('단조상승 equity는 드로다운 0, 양의 Sharpe를 낸다', () {
      final rows = _equitySeries([for (var i = 0; i < 30; i++) 100.0 + i * 2]);
      final stats = computeBacktestStats(rows);
      expect(stats.maxDrawdownRate, 0);
      expect(stats.maxDrawdownDays, 0);
      expect(stats.sharpe, greaterThan(0));
      expect(stats.totalReturnRate, greaterThan(0));
    });

    test('100→120→90→110 계열의 최대낙폭은 정확히 25%다', () {
      final rows = _equitySeries([100, 120, 90, 110]);
      final stats = computeBacktestStats(rows);
      expect(stats.maxDrawdownRate, closeTo(0.25, 1e-9));
      // 신고점(120) 이후 90, 110 두 행이 미회복 상태로 이어진다.
      expect(stats.maxDrawdownDays, 2);
    });

    test('SQN은 Van Tharp 공식(mean/std*sqrt(N))과 일치한다', () {
      final rows = [
        _row(date: DateTime(2024, 1, 1), totalAssets: 100, realizedPnl: 10),
        _row(date: DateTime(2024, 1, 2), totalAssets: 105, realizedPnl: -5),
        _row(date: DateTime(2024, 1, 3), totalAssets: 115, realizedPnl: 20),
        _row(date: DateTime(2024, 1, 4), totalAssets: 110, realizedPnl: -8),
      ];
      final stats = computeBacktestStats(rows);
      const pnls = [10.0, -5.0, 20.0, -8.0];
      final mean = pnls.reduce((a, b) => a + b) / pnls.length;
      final variance =
          pnls.map((p) => (p - mean) * (p - mean)).reduce((a, b) => a + b) /
          (pnls.length - 1);
      final std = math.sqrt(variance);
      final expectedSqn = (mean / std) * math.sqrt(pnls.length.toDouble());
      expect(stats.sqn, closeTo(expectedSqn, 1e-9));
      expect(stats.tradeCount, 4);
    });

    test('전승 트레이드는 혼합 결과보다 낮은(더 유의한) p-value를 낸다', () {
      final allWinsRows = [
        for (var i = 0; i < 8; i++)
          _row(
            date: DateTime(2024, 1, 1 + i),
            totalAssets: 100.0 + i,
            realizedPnl: 5 + i * 0.1,
          ),
      ];
      final mixedRows = [
        _row(date: DateTime(2024, 1, 1), totalAssets: 100, realizedPnl: 10),
        _row(date: DateTime(2024, 1, 2), totalAssets: 95, realizedPnl: -20),
        _row(date: DateTime(2024, 1, 3), totalAssets: 100, realizedPnl: 5),
        _row(date: DateTime(2024, 1, 4), totalAssets: 90, realizedPnl: -15),
      ];

      final allWinsStats = computeBacktestStats(allWinsRows);
      final mixedStats = computeBacktestStats(mixedRows);

      expect(allWinsStats.meanProfitPValue, isNotNull);
      expect(mixedStats.meanProfitPValue, isNotNull);
      expect(
        allWinsStats.meanProfitPValue!,
        lessThan(mixedStats.meanProfitPValue!),
      );
    });

    test('트레이드 1건 미만이면 p-value는 null이다', () {
      final rows = [
        _row(date: DateTime(2024, 1, 1), totalAssets: 100, realizedPnl: 10),
      ];
      final stats = computeBacktestStats(rows);
      expect(stats.meanProfitPValue, isNull);
      expect(stats.tradeCount, 1);
    });

    test('연속 승/패 카운트가 정확하다', () {
      final rows = [
        _row(date: DateTime(2024, 1, 1), totalAssets: 100, realizedPnl: 5),
        _row(date: DateTime(2024, 1, 2), totalAssets: 105, realizedPnl: 5),
        _row(date: DateTime(2024, 1, 3), totalAssets: 110, realizedPnl: 5),
        _row(date: DateTime(2024, 1, 4), totalAssets: 100, realizedPnl: -10),
        _row(date: DateTime(2024, 1, 5), totalAssets: 95, realizedPnl: -5),
        _row(date: DateTime(2024, 1, 6), totalAssets: 100, realizedPnl: 3),
      ];
      final stats = computeBacktestStats(rows);
      expect(stats.maxConsecutiveWins, 3);
      expect(stats.maxConsecutiveLosses, 2);
      expect(stats.tradeCount, 6);
      expect(stats.winRate, closeTo(4 / 6, 1e-9));
    });

    test('Sortino 하방편차는 전체 기간 N으로 나눈 표준 정의를 따른다', () {
      // equity 100→110→99→108.9 → 일별수익률 [+0.10, -0.10, +0.10].
      final rows = _equitySeries([100, 110, 99, 108.9]);
      final stats = computeBacktestStats(rows);

      const returns = [0.10, -0.10, 0.10];
      final mean = returns.reduce((a, b) => a + b) / returns.length;
      // 하방편차 = sqrt( Σ min(0, r)² / N ). 목표 미달분(음수)만 제곱, 분모는
      // 전체 N(=3) — 음수만 뽑아 그 개수로 나누지 않는다.
      var sumSq = 0.0;
      for (final r in returns) {
        if (r < 0) sumSq += r * r;
      }
      final downsideDeviation = math.sqrt(sumSq / returns.length);
      final expectedSortino = (mean / downsideDeviation) * math.sqrt(252);

      expect(stats.sortino, closeTo(expectedSortino, 1e-9));
    });

    test('하방 변동이 없으면(전부 목표 이상) Sortino는 0이다', () {
      final rows = _equitySeries([100, 101, 102, 103]);
      final stats = computeBacktestStats(rows);
      expect(stats.sortino, 0);
    });

    test('손실 트레이드가 없으면 profit factor는 +Infinity다', () {
      final rows = [
        _row(date: DateTime(2024, 1, 1), totalAssets: 100, realizedPnl: 5),
        _row(date: DateTime(2024, 1, 2), totalAssets: 105, realizedPnl: 10),
      ];
      final stats = computeBacktestStats(rows);
      expect(stats.profitFactor, double.infinity);
    });
  });
}
