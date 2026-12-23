import '../market/market_models.dart';

final class RelativeStrengthPoint {
  const RelativeStrengthPoint({
    required this.date,
    required this.ratio,
    required this.line,
  });

  final DateTime date;
  final double ratio;
  final double line;
}

final class RelativeStrengthSeries {
  const RelativeStrengthSeries(this.points);

  final List<RelativeStrengthPoint> points;

  RelativeStrengthPoint get latest => points.last;
}

final class MansfieldRelativeStrengthPoint {
  const MansfieldRelativeStrengthPoint({
    required this.date,
    required this.rsLine,
    required this.average,
    required this.value,
  });

  final DateTime date;
  final double rsLine;
  final double? average;
  final double? value;
}

final class MansfieldRelativeStrengthSeries {
  const MansfieldRelativeStrengthSeries(this.points);

  final List<MansfieldRelativeStrengthPoint> points;

  MansfieldRelativeStrengthPoint get latest => points.last;
}

RelativeStrengthSeries relativeStrengthSeries({
  required List<MarketChartBar> bars,
  required List<MarketChartBar> benchmarkBars,
}) {
  final sortedBars = [...bars]
    ..sort((left, right) => left.time.compareTo(right.time));
  final sortedBenchmark = [...benchmarkBars]
    ..sort((left, right) => left.time.compareTo(right.time));
  final benchmarkByTime = {
    for (final bar in sortedBenchmark) bar.time.toUtc(): bar,
  };

  final ratios = <({DateTime date, double ratio})>[];
  for (final bar in sortedBars) {
    final benchmark = benchmarkByTime[bar.time.toUtc()];
    if (benchmark == null || benchmark.close == 0) continue;
    ratios.add((date: bar.time, ratio: bar.close / benchmark.close));
  }
  if (ratios.isEmpty) return const RelativeStrengthSeries([]);

  final base = ratios.first.ratio;
  return RelativeStrengthSeries([
    for (final point in ratios)
      RelativeStrengthPoint(
        date: point.date,
        ratio: point.ratio,
        line: base == 0 ? 0 : (point.ratio / base) * 100,
      ),
  ]);
}

RelativeStrengthSeries weeklyRelativeStrengthSeries({
  required List<MarketChartBar> bars,
  required List<MarketChartBar> benchmarkBars,
}) {
  final targetWeeks = weeklyCloseBars(bars);
  final benchmarkByWeek = {
    for (final bar in weeklyCloseBars(benchmarkBars)) _weekKey(bar.time): bar,
  };
  final ratios = <({DateTime date, double ratio})>[];
  for (final bar in targetWeeks) {
    final benchmark = benchmarkByWeek[_weekKey(bar.time)];
    if (benchmark == null || benchmark.close == 0) continue;
    ratios.add((date: bar.time, ratio: bar.close / benchmark.close));
  }
  if (ratios.isEmpty) return const RelativeStrengthSeries([]);

  final base = ratios.first.ratio;
  return RelativeStrengthSeries([
    for (final point in ratios)
      RelativeStrengthPoint(
        date: point.date,
        ratio: point.ratio,
        line: base == 0 ? 0 : (point.ratio / base) * 100,
      ),
  ]);
}

List<MarketChartBar> weeklyCloseBars(List<MarketChartBar> bars) {
  final sortedBars = [...bars]
    ..sort((left, right) => left.time.compareTo(right.time));
  final weeks = <String, List<MarketChartBar>>{};
  for (final bar in sortedBars) {
    weeks.update(
      _weekKey(bar.time),
      (items) => [...items, bar],
      ifAbsent: () => [bar],
    );
  }
  return [
    for (final week in weeks.values)
      MarketChartBar(
        time: week.last.time,
        open: week.first.open,
        high: week.map((bar) => bar.high).reduce(_maxDouble),
        low: week.map((bar) => bar.low).reduce(_minDouble),
        close: week.last.close,
        volume: week.fold<int>(0, (sum, bar) => sum + bar.volume),
      ),
  ];
}

MansfieldRelativeStrengthSeries mansfieldRelativeStrengthSeries(
  RelativeStrengthSeries relativeStrength, {
  required int period,
}) {
  return MansfieldRelativeStrengthSeries([
    for (var index = 0; index < relativeStrength.points.length; index += 1)
      _mansfieldPoint(relativeStrength.points, index, period),
  ]);
}

MansfieldRelativeStrengthPoint _mansfieldPoint(
  List<RelativeStrengthPoint> points,
  int index,
  int period,
) {
  final point = points[index];
  if (index + 1 < period) {
    return MansfieldRelativeStrengthPoint(
      date: point.date,
      rsLine: point.line,
      average: null,
      value: null,
    );
  }
  final window = points.sublist(index + 1 - period, index + 1);
  final average =
      window.map((item) => item.line).reduce((left, right) => left + right) /
      window.length;
  final value = average == 0 ? 0.0 : ((point.line / average) - 1) * 100;
  return MansfieldRelativeStrengthPoint(
    date: point.date,
    rsLine: point.line,
    average: average,
    value: value,
  );
}

String _weekKey(DateTime date) {
  final utc = DateTime.utc(date.year, date.month, date.day);
  final monday = utc.subtract(Duration(days: utc.weekday - DateTime.monday));
  return '${monday.year}-${monday.month}-${monday.day}';
}

double _maxDouble(double left, double right) => left > right ? left : right;

double _minDouble(double left, double right) => left < right ? left : right;
