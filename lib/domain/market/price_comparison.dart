import 'market_models.dart';

/// Percent changes from a shared starting date, not a total return, a ratio
/// of ratios, or an input to any strategy.
typedef ReturnPoint = ({DateTime date, double primary, double benchmark});
typedef _SharedClose = ({DateTime date, double primary, double benchmark});

final class PriceComparison {
  PriceComparison._(this._common, this._omitted, this.hasDifferentEndDates);

  final List<_SharedClose> _common;
  final Set<DateTime> _omitted;
  final bool hasDifferentEndDates;
  int get observations => _common.length;
  DateTime? get lastDate => _common.lastOrNull?.date;

  factory PriceComparison.align(
    List<MarketChartBar> primary,
    List<MarketChartBar> benchmark,
  ) {
    // MarketChartBar.time for a daily bar is the exchange's YYYY-MM-DD.
    // Converting UTC midnight to ET a second time would move it back a day.
    Map<DateTime, double?> byDay(List<MarketChartBar> bars) {
      final result = <DateTime, double?>{};
      for (final bar in bars) {
        final d = bar.time;
        final day = DateTime.utc(d.year, d.month, d.day);
        final price = bar.close;
        // Exclude conflicting observations instead of guessing which won.
        if (!price.isFinite ||
            price <= 0 ||
            (result.containsKey(day) && result[day] != price)) {
          result[day] = null;
        } else {
          result[day] = price;
        }
      }
      return result;
    }

    final a = byDay(primary), b = byDay(benchmark);
    final dates = {...a.keys, ...b.keys}.toList()..sort();
    final common = <_SharedClose>[];
    final omitted = <DateTime>{};
    for (final date in dates) {
      final p = a[date], q = b[date];
      if (p == null || q == null) {
        omitted.add(date);
        continue;
      }
      common.add((date: date, primary: p, benchmark: q));
    }
    return PriceComparison._(
      common,
      omitted,
      common.isNotEmpty && common.last.date != dates.last,
    );
  }

  int omittedSince(DateTime start) =>
      _omitted.where((day) => !day.isBefore(start)).length;

  /// N changes require exactly N + 1 common observations. Never shorten a
  /// window without its label changing or forward-fill a missing close.
  List<ReturnPoint> window(int intervals) {
    if (intervals < 1 || _common.length <= intervals) return const [];
    final start = _common.length - intervals - 1;
    final base = _common[start];
    final result = <ReturnPoint>[];
    for (final close in _common.skip(start)) {
      final a = (close.primary / base.primary - 1) * 100;
      final b = (close.benchmark / base.benchmark - 1) * 100;
      if (!a.isFinite || !b.isFinite || !(a - b).isFinite) return const [];
      result.add((date: close.date, primary: a, benchmark: b));
    }
    return List.unmodifiable(result);
  }
}
