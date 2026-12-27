import '../../core/trading_date.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_types.dart';

DongpaMode determineMode(double rr, double r, DongpaMode previousMode) {
  if (rr <= 35 && rr < r) return DongpaMode.aggressive;
  if (rr >= 40 && rr < 50 && rr > r) return DongpaMode.safe;
  if (rr <= 50 && r > 50) return DongpaMode.aggressive;
  if (rr >= 50 && r < 50) return DongpaMode.safe;
  if (rr >= 50 && rr < 60 && rr < r) return DongpaMode.aggressive;
  if (rr > 65 && rr > r) return DongpaMode.safe;
  return previousMode;
}

List<double> smaRsi14(List<double> closes) {
  const period = 14;
  final n = closes.length;
  final rsi = List<double>.filled(n, double.nan);
  if (n <= period) return rsi;

  for (var k = period; k < n; k++) {
    var avgGain = 0.0;
    var avgLoss = 0.0;
    for (var i = k - period; i < k; i++) {
      final change = closes[i + 1] - closes[i];
      if (change > 0) {
        avgGain += change;
      } else {
        avgLoss += change.abs();
      }
    }
    avgGain /= period;
    avgLoss /= period;
    if (avgLoss == 0) {
      rsi[k] = 100.0;
    } else {
      rsi[k] = 100.0 - 100.0 / (1.0 + avgGain / avgLoss);
    }
  }
  return rsi;
}

List<(DateTime, DateTime, double)> groupWeeklyCloses(
  List<(DateTime, double)> prices, {
  bool keepPartialWeek = false,
}) {
  if (prices.isEmpty) return [];

  final weeks = <(DateTime, DateTime, double)>[];
  var weekStart = prices.first.$1;
  var weekEnd = prices.first.$1;
  var weekClose = prices.first.$2;
  var curYear = _isoYear(prices.first.$1);
  var curWeek = _isoWeek(prices.first.$1);

  for (final (date, close) in prices.skip(1)) {
    final yw = (_isoYear(date), _isoWeek(date));
    if (yw.$1 != curYear || yw.$2 != curWeek) {
      weeks.add((weekStart, weekEnd, weekClose));
      weekStart = date;
      curYear = yw.$1;
      curWeek = yw.$2;
    }
    weekEnd = date;
    weekClose = close;
  }
  weeks.add((weekStart, weekEnd, weekClose));

  if (!keepPartialWeek && weeks.isNotEmpty) {
    final lastWe = weeks.last.$2;
    if (lastWe.weekday < 3) weeks.removeLast();
  }
  return weeks;
}

int _isoWeek(DateTime d) {
  final dayOfYear = calendarDayDifference(d, DateTime(d.year, 1, 1)) + 1;
  final weekday = d.weekday;
  final w = ((dayOfYear - weekday + 10) / 7).floor();
  if (w < 1) return _isoWeeksInYear(d.year - 1);
  if (w > _isoWeeksInYear(d.year)) return 1;
  return w;
}

int _isoYear(DateTime d) {
  final w = _isoWeek(d);
  if (w >= 52 && d.month == 1) return d.year - 1;
  if (w == 1 && d.month == 12) return d.year + 1;
  return d.year;
}

int _isoWeeksInYear(int year) {
  final p =
      (year +
          (year / 4).floor() -
          (year / 100).floor() +
          (year / 400).floor()) %
      7;
  final p1 =
      ((year - 1) +
          ((year - 1) / 4).floor() -
          ((year - 1) / 100).floor() +
          ((year - 1) / 400).floor()) %
      7;
  return (p == 4 || p1 == 3) ? 53 : 52;
}

int? _findClosestWeekIdx(
  List<(DateTime, DateTime, double)> weeks,
  DateTime targetWe,
) {
  int? bestIdx;
  var bestDiff = 999;
  for (var i = 0; i < weeks.length; i++) {
    final diff = calendarDayDifference(weeks[i].$2, targetWe).abs();
    if (diff < bestDiff && diff <= 4) {
      bestDiff = diff;
      bestIdx = i;
    }
  }
  return bestIdx;
}

List<WeekMode> computeWeekModes(
  List<(String, double)> allPrices,
  List<(String, double)> rsiPrices,
  DateTime startDate, {
  List<(String, String, double)> weeklyRsiValues = const [],
  DateTime? through,
}) {
  DateTime parseDate(String s) {
    final p = s.split('-');
    return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
  }

  if (weeklyRsiValues.isNotEmpty) {
    final weeklyRsi =
        weeklyRsiValues
            .map((e) => (parseDate(e.$1), parseDate(e.$2), e.$3))
            .toList()
          ..sort((a, b) => a.$2.compareTo(b.$2));
    final result = <WeekMode>[];
    var prevMode = DongpaMode.safe;
    for (var i = 0; i < weeklyRsi.length; i++) {
      final (ws, we, rsi) = weeklyRsi[i];
      if (through != null && ws.isAfter(through)) break;
      final partial = through != null && we.isAfter(through);
      final r = i >= 1 ? weeklyRsi[i - 1].$3 : 50.0;
      final rr = i >= 2 ? weeklyRsi[i - 2].$3 : 50.0;
      final mode = determineMode(rr, r, prevMode);
      prevMode = mode;
      if (!we.isBefore(startDate)) {
        result.add(
          WeekMode(
            start: ws,
            end: partial ? through : we,
            mode: mode,
            rsi: partial ? null : rsi,
            previousRsi: r,
          ),
        );
      }
      if (partial) break;
    }
    return result;
  }

  // The active week's mode uses only prior closes. Keep its Mon/Tue
  // interval for a historical run, but never look past the last input bar.
  List<(DateTime, DateTime, double)> weekly(List<(String, double)> rows) {
    final sorted =
        rows
            .map((e) => (parseDate(e.$1), e.$2))
            .where((e) => through == null || !e.$1.isAfter(through))
            .toList()
          ..sort((a, b) => a.$1.compareTo(b.$1));
    return groupWeeklyCloses(sorted, keepPartialWeek: through != null);
  }

  final weeklySoxl = weekly(allPrices);
  final weeklyQqq = weekly(rsiPrices);

  if (weeklySoxl.isEmpty || weeklyQqq.isEmpty) return [];
  if (through == null && (weeklySoxl.length < 2 || weeklyQqq.length < 2)) {
    return [];
  }

  final qqqCloses = weeklyQqq.map((e) => e.$3).toList();
  final rsiValues = smaRsi14(qqqCloses);

  final validQqqWeeks = <(DateTime, DateTime, double)>[];
  for (var i = 0; i < weeklyQqq.length; i++) {
    if (i < rsiValues.length && !rsiValues[i].isNaN) {
      validQqqWeeks.add((weeklyQqq[i].$1, weeklyQqq[i].$2, rsiValues[i]));
    }
  }

  final result = <WeekMode>[];
  var prevMode = DongpaMode.safe;

  for (final (ws, we, _) in weeklySoxl) {
    final idx = _findClosestWeekIdx(validQqqWeeks, we);
    double r = 50.0, rr = 50.0;
    if (idx != null) {
      r = idx >= 1 ? validQqqWeeks[idx - 1].$3 : 50.0;
      rr = idx >= 2 ? validQqqWeeks[idx - 2].$3 : 50.0;
    }
    final mode = determineMode(rr, r, prevMode);
    prevMode = mode;
    if (!we.isBefore(startDate)) {
      result.add(
        WeekMode(start: ws, end: we, mode: mode, rsi: r, previousRsi: rr),
      );
    }
  }

  if (through == null && validQqqWeeks.length >= 2) {
    final len = validQqqWeeks.length;
    final lastWe = validQqqWeeks[len - 1].$2;
    final r = validQqqWeeks[len - 1].$3;
    final rr = validQqqWeeks[len - 2].$3;
    final nextMode = determineMode(rr, r, prevMode);
    final nextWs = shiftCivilDate(lastWe, 3);
    final nextWe = shiftCivilDate(lastWe, 7);
    if (!nextWe.isBefore(startDate)) {
      if (result.isNotEmpty && !result.last.end.isBefore(nextWs)) {
        result[result.length - 1] = WeekMode(
          start: result.last.start,
          end: result.last.end,
          mode: nextMode,
          rsi: r,
          previousRsi: rr,
        );
      } else {
        result.add(
          WeekMode(
            start: nextWs,
            end: nextWe,
            mode: nextMode,
            rsi: r,
            previousRsi: rr,
          ),
        );
      }
    }
  }

  return result;
}
