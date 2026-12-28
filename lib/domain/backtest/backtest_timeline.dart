import 'backtest_result_review.dart';
import 'backtest_scenario.dart';
import 'backtest_series.dart';

/// The initial point is a reference only. All indices below refer to actual
/// sessions in [BacktestTimeline.days], including an episode's trough index.
typedef BacktestDay = ({
  DateTime date,
  double balance,
  double indexed,
  DayMovement movement,
  double? dailyReturn,
  double? benchmarkReturn,
  double drawdown,
});

class BacktestPeriod {
  const BacktestPeriod({
    required this.reference,
    required this.firstIndex,
    required this.lastIndex,
    required this.returnRate,
    required this.holdRate,
    required this.depth,
  });
  final EquityPoint reference;
  final int firstIndex, lastIndex;
  final double? returnRate, holdRate;
  final double? depth;

  int get count => lastIndex - firstIndex + 1;
  double? get spread =>
      returnRate == null || holdRate == null ? null : returnRate! - holdRate!;
}

class DrawdownEpisode {
  const DrawdownEpisode({
    required this.peak,
    required this.troughIndex,
    required this.recovered,
    required this.depth,
    required this.belowPeak,
  });

  final DateTime peak;
  final int troughIndex;
  final DateTime? recovered;
  final double depth;
  final int belowPeak;
}

double? _rate(double first, double last) {
  if (first <= 0) return null;
  final value = (last - first) / first;
  return (value * 100).isFinite ? value : null;
}

/// Linear scans over observed trading labels. No inferred weekends, holidays,
/// unobserved months or device-time conversions are inserted.
class BacktestTimeline {
  BacktestTimeline._({
    required this.days,
    required this.months,
    required this.years,
    required this.episodes,
  });

  final List<BacktestDay> days;
  final List<BacktestPeriod> months;
  final List<BacktestPeriod> years;
  final List<DrawdownEpisode> episodes;

  factory BacktestTimeline(BacktestRunResult result) {
    final review = result.review;
    if (!review.usable) {
      throw StateError('일별 성과 경로를 확인할 수 없습니다.');
    }
    final points = result.performanceSeries.equity;
    final hold = review.comparable ? result.benchmarkEquity : null;
    final cash = review.cash!;
    final days = <BacktestDay>[];
    final episodes = <DrawdownEpisode>[];
    var high = points.first;
    var deepest = 0.0, count = 0, low = -1;
    void finish(DateTime? recovery) {
      if (count == 0) return;
      episodes.add(
        DrawdownEpisode(
          peak: high.date,
          troughIndex: low,
          recovered: recovery,
          depth: deepest,
          belowPeak: count,
        ),
      );
      deepest = 0;
      count = 0;
      low = -1;
    }

    for (var i = 1; i < points.length; i++) {
      final point = points[i];
      var drawdown = 0.0;
      if (point.equity >= high.equity) {
        finish(point.date);
        high = point;
      } else {
        count++;
        drawdown = (high.equity - point.equity) / high.equity;
        if (low < 0 || drawdown > deepest) {
          deepest = drawdown;
          low = days.length;
        }
      }
      days.add((
        date: point.date,
        balance: result.series.equity[i].equity,
        indexed: point.equity,
        movement: cash.movements[point.date] ?? (deposit: 0.0, withdrawal: 0.0),
        dailyReturn: _rate(points[i - 1].equity, point.equity),
        benchmarkReturn: hold == null
            ? null
            : _rate(hold[i - 1].equity, hold[i].equity),
        drawdown: drawdown,
      ));
    }
    finish(null);
    return BacktestTimeline._(
      days: List.unmodifiable(days),
      months: _periods(points, hold, yearly: false),
      years: _periods(points, hold, yearly: true),
      episodes: List.unmodifiable(episodes),
    );
  }

  static List<BacktestPeriod> _periods(
    List<EquityPoint> points,
    List<EquityPoint>? hold, {
    required bool yearly,
  }) {
    final groups = <BacktestPeriod>[];
    var first = 1;
    while (first < points.length) {
      final date = points[first].date;
      final reference = points[first - 1];
      var peak = reference.equity;
      var maxDepth = 0.0;
      var next = first;
      while (next < points.length) {
        final current = points[next];
        if (current.date.year != date.year ||
            (!yearly && current.date.month != date.month)) {
          break;
        }
        if (current.equity >= peak) {
          peak = current.equity;
        } else {
          final depth = (peak - current.equity) / peak;
          if (depth > maxDepth) maxDepth = depth;
        }
        next++;
      }
      final last = next - 1;
      groups.add(
        BacktestPeriod(
          reference: reference,
          firstIndex: first - 1,
          lastIndex: last - 1,
          returnRate: _rate(reference.equity, points[last].equity),
          holdRate: hold == null
              ? null
              : _rate(hold[first - 1].equity, hold[last].equity),
          depth: reference.equity > 0 ? maxDepth : null,
        ),
      );
      first = next;
    }
    return List.unmodifiable(groups);
  }

  // On ties the earliest episode is selected, matching summarizeDrawdown.
  int? _largest(num Function(DrawdownEpisode) value) {
    if (episodes.isEmpty) return null;
    var best = 0;
    for (var i = 1; i < episodes.length; i++) {
      if (value(episodes[i]) > value(episodes[best])) best = i;
    }
    return best;
  }

  late final int? deepestIndex = _largest((episode) => episode.depth);
  late final int? longestIndex = _largest((episode) => episode.belowPeak);
  int? get ongoingIndex =>
      episodes.isNotEmpty && episodes.last.recovered == null
      ? episodes.length - 1
      : null;
}
