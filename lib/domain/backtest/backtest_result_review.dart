import 'backtest_data_contract.dart';
import 'backtest_series.dart';
import 'backtest_stats.dart';
import 'benchmark.dart';

enum BacktestPathIssue {
  missing,
  sessions,
  range,
  initialCapital,
  value,
  cashFlows,
  performance,
  summary,
}

/// A trading date is a market calendar label, never a device-local instant.
int tradingDayKey(DateTime day) => day.year * 10000 + day.month * 100 + day.day;

bool _sameDay(DateTime a, DateTime b) =>
    a == b && tradingDayKey(a) == tradingDayKey(b);

bool _matchingRate(double calculated, double reported) {
  if (!calculated.isFinite || !reported.isFinite) return false;
  // A benchmark's close prices and its scaled account path may differ by
  // floating-point rounding, but must describe the same return and drawdown.
  return (calculated - reported).abs() <= 1e-10 * (1 + calculated.abs());
}

typedef DayMovement = ({double deposit, double withdrawal});

class BacktestCashStatement {
  const BacktestCashStatement._({
    required this.initial,
    required this.ending,
    required this.deposits,
    required this.withdrawals,
    required this.movements,
  });

  final double initial;
  final double ending;
  final double deposits;
  final double withdrawals;
  final Map<DateTime, DayMovement> movements;

  double get balanceChange => ending - initial;
  double get netDeposit => deposits - withdrawals;
  double get profit => balanceChange - netDeposit;
}

/// One decision for the headline, legend, difference, period explorer and
/// chart. A bad benchmark never invalidates the independently verified account.
class BacktestReview {
  const BacktestReview._(this.strategyIssue, [this.cash, this.benchmarkIssue]);

  final BacktestPathIssue? strategyIssue;
  final BacktestPathIssue? benchmarkIssue;
  final BacktestCashStatement? cash;
  bool get usable => strategyIssue == null;
  bool get comparable => usable && benchmarkIssue == null;

  factory BacktestReview.inspect({
    required BacktestSeries account,
    required BacktestSeries performance,
    required BacktestStats stats,
    required BenchmarkStats benchmark,
    required List<EquityPoint> hold,
    required BacktestDataCoverage? coverage,
    DateTime? simulationEnd,
    required double deposits,
    required double withdrawals,
  }) {
    const badFlow = BacktestReview._(BacktestPathIssue.cashFlows);
    final raw = account.equity;
    final points = performance.equity;
    final issue = _checkPath(points, points) ?? _checkPath(raw, points);
    if (issue != null) return BacktestReview._(issue);
    if (simulationEnd != null &&
        tradingDayKey(simulationEnd) != tradingDayKey(points.last.date)) {
      return const BacktestReview._(BacktestPathIssue.range);
    }
    if (coverage != null &&
        (!coverage.canExecute ||
            coverage.resultBarCount != points.length - 1 ||
            !_sameDay(coverage.baselineDate, points.first.date) ||
            !_sameDay(coverage.effectiveStart, points[1].date) ||
            !_sameDay(coverage.effectiveEnd, points.last.date))) {
      return const BacktestReview._(BacktestPathIssue.range);
    }

    var sumIn = 0.0, sumOut = 0.0;
    final byDate = <DateTime, DayMovement>{};
    for (final flow in account.cashFlows) {
      sumIn += flow.contribution;
      sumOut += flow.withdrawal;
      final prior = byDate[flow.date];
      byDate[flow.date] = (
        deposit: (prior?.deposit ?? 0) + flow.contribution,
        withdrawal: (prior?.withdrawal ?? 0) + flow.withdrawal,
      );
    }
    if (!sumIn.isFinite ||
        !sumOut.isFinite ||
        deposits != sumIn ||
        withdrawals != sumOut) {
      return badFlow;
    }

    final List<EquityPoint> expected;
    try {
      // Reuse the simulator's exact beginning-deposit/end-withdrawal rule.
      // It also rejects baseline flows and movements without a session.
      expected = timeWeightedSeries(account).equity;
    } on StateError {
      return badFlow;
    }
    for (var i = 0; i < points.length; i++) {
      if (expected[i].equity != points[i].equity) {
        return const BacktestReview._(BacktestPathIssue.performance);
      }
    }
    if (!_matchesSummary(
      points,
      stats.totalReturnRate,
      stats.maxDrawdownRate,
    )) {
      return const BacktestReview._(BacktestPathIssue.summary);
    }
    final statement = BacktestCashStatement._(
      initial: raw.first.equity,
      ending: raw.last.equity,
      deposits: sumIn,
      withdrawals: sumOut,
      movements: Map.unmodifiable(byDate),
    );
    if (!statement.profit.isFinite) return badFlow;
    final holdIssue =
        _checkPath(hold, points, strictlyPositive: true) ??
        (_matchesSummary(
              hold,
              benchmark.totalReturnRate,
              benchmark.maxDrawdownRate,
            )
            ? null
            : BacktestPathIssue.summary);
    return BacktestReview._(null, statement, holdIssue);
  }

  static bool _matchesSummary(
    List<EquityPoint> points,
    double rate,
    double depth,
  ) {
    final first = points.first.equity;
    return _matchingRate((points.last.equity - first) / first, rate) &&
        _matchingRate(summarizeDrawdown(points).depth, depth);
  }

  static BacktestPathIssue? _checkPath(
    List<EquityPoint> path,
    List<EquityPoint> reference, {
    bool strictlyPositive = false,
  }) {
    if (path.length < 2 || path.length != reference.length) {
      return BacktestPathIssue.missing;
    }
    final base = path.first.equity;
    if (base <= 0 || !base.isFinite || base != reference.first.equity) {
      return BacktestPathIssue.initialCapital;
    }
    for (var i = 0; i < path.length; i++) {
      final point = path[i];
      if (!_sameDay(point.date, reference[i].date) ||
          (i > 0 &&
              (!point.date.isAfter(path[i - 1].date) ||
                  tradingDayKey(point.date) <=
                      tradingDayKey(path[i - 1].date)))) {
        return BacktestPathIssue.sessions;
      }
      final equity = point.equity;
      if (!equity.isFinite ||
          equity < 0 ||
          strictlyPositive && equity == 0 ||
          !(equity / base * 100).isFinite) {
        return BacktestPathIssue.value;
      }
    }
    return null;
  }
}
