import 'package:trade_bot/domain/backtest/backtest_data_contract.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/backtest/benchmark.dart';

EquityPoint point(int day, num amount, {int hour = 0}) => EquityPoint(
  date: DateTime.utc(2026, 3, day, hour),
  equity: amount.toDouble(),
);

BacktestSeries path(
  List<EquityPoint> points, {
  List<BacktestCashFlow> flows = const [],
  List<TradeRecord> trades = const [],
}) => BacktestSeries(
  equity: points,
  trades: trades,
  barsInPosition: 0,
  cashFlows: flows,
);

BacktestRunResult resultOf(
  BacktestSeries raw, {
  BacktestSeries? performance,
  BacktestDataCoverage? coverage,
  DateTime? simulationEnd,
  List<EquityPoint>? benchmark,
  BacktestStats? stats,
  BenchmarkStats? summary,
  double contributions = 0,
  double withdrawals = 0,
}) {
  final series = performance ?? raw;
  final held = benchmark ?? series.equity;
  return BacktestRunResult(
    scenario: BacktestScenario(
      strategy: BacktestStrategy.dongpa,
      startDate: DateTime.utc(2026, 3, 2),
    ),
    series: raw,
    coverage: coverage,
    simulationEnd: simulationEnd,
    performanceSeries: series,
    stats: stats ?? computeStatsFromSeries(series),
    benchmark:
        summary ?? computeBuyHold([for (final p in held) (p.date, p.equity)]),
    benchmarkEquity: held,
    monteCarlo: null,
    elapsed: Duration.zero,
    cumulativeContributions: contributions,
    cumulativeWithdrawals: withdrawals,
  );
}
