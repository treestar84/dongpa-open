import '../../core/trading_date.dart';
import '../../domain/dongpa_v2/dongpa_v2_types.dart';

DongpaV2Mode determineDongpaV2Mode(
  double olderRsi,
  double previousRsi,
  DongpaV2Mode previousMode,
) {
  if (olderRsi <= 35 && previousRsi > olderRsi) {
    return DongpaV2Mode.aggressive;
  }
  if (olderRsi >= 40 && olderRsi <= 50 && previousRsi < olderRsi) {
    return DongpaV2Mode.safe;
  }
  if (olderRsi <= 50 && previousRsi > 50) {
    return DongpaV2Mode.aggressive;
  }
  if (olderRsi >= 50 && previousRsi < 50) {
    return DongpaV2Mode.safe;
  }
  if (olderRsi >= 50 && olderRsi <= 60 && previousRsi > olderRsi) {
    return DongpaV2Mode.aggressive;
  }
  if (olderRsi >= 65 && previousRsi < olderRsi) {
    return DongpaV2Mode.safe;
  }
  return previousMode;
}

List<double> dongpaV2SmaRsi14(List<double> closes) {
  const period = 14;
  final result = List<double>.filled(closes.length, double.nan);
  if (closes.length <= period) return result;
  for (var end = period; end < closes.length; end++) {
    var gains = 0.0;
    var losses = 0.0;
    for (var i = end - period; i < end; i++) {
      final change = closes[i + 1] - closes[i];
      if (change > 0) {
        gains += change;
      } else {
        losses += change.abs();
      }
    }
    final averageGain = gains / period;
    final averageLoss = losses / period;
    result[end] = averageLoss == 0
        ? 100
        : 100 - 100 / (1 + averageGain / averageLoss);
  }
  return result;
}

List<(DateTime, DateTime, double)> dongpaV2WeeklyCloses(
  List<DongpaV2PriceBar> prices,
) {
  if (prices.isEmpty) return const [];
  final sorted = prices.toList()..sort((a, b) => a.date.compareTo(b.date));
  final result = <(DateTime, DateTime, double)>[];
  var weekStart = sorted.first.date;
  var weekEnd = sorted.first.date;
  var weekClose = sorted.first.close;
  var weekKey = _weekKey(sorted.first.date);
  for (final bar in sorted.skip(1)) {
    final nextKey = _weekKey(bar.date);
    if (nextKey != weekKey) {
      result.add((weekStart, weekEnd, weekClose));
      weekStart = bar.date;
      weekKey = nextKey;
    }
    weekEnd = bar.date;
    weekClose = bar.close;
  }
  result.add((weekStart, weekEnd, weekClose));
  // A Monday/Tuesday partial week is not a completed weekly signal;
  // require Wednesday-or-later for the current week.
  if (result.isNotEmpty && result.last.$2.weekday < DateTime.wednesday) {
    result.removeLast();
  }
  return result;
}

List<DongpaV2WeekMode> computeDongpaV2WeekModes({
  required List<DongpaV2PriceBar> strategyPrices,
  required List<DongpaV2PriceBar> rsiPrices,
  required DateTime startDate,
  List<(DateTime, DateTime, double)> suppliedWeeklyRsi = const [],
}) {
  final strategyWeeks = dongpaV2WeeklyCloses(strategyPrices);
  final weeklyRsi = _validatedWeeklyRsi(
    suppliedWeeklyRsi.isNotEmpty
        ? suppliedWeeklyRsi
        : _computeWeeklyRsi(rsiPrices),
  );
  if (strategyWeeks.isEmpty || weeklyRsi.isEmpty) return const [];

  final result = <DongpaV2WeekMode>[];
  var previousMode = DongpaV2Mode.aggressive;
  int? lastMatchedRsiIndex;
  for (final (weekStart, weekEnd, _) in strategyWeeks) {
    final index = _closestWeekIndex(weeklyRsi, weekEnd);
    if (index == null) {
      throw StateError(
        'V2 전략 주간 종료일 ${_dateLabel(weekEnd)}에 대응하는 QQQ RSI가 없습니다',
      );
    }
    lastMatchedRsiIndex = index;
    final previousRsi = index >= 1 ? weeklyRsi[index - 1].$3 : 50.0;
    final olderRsi = index >= 2 ? weeklyRsi[index - 2].$3 : 50.0;
    final mode = determineDongpaV2Mode(olderRsi, previousRsi, previousMode);
    previousMode = mode;
    if (!weekEnd.isBefore(startDate)) {
      result.add(
        DongpaV2WeekMode(
          start: weekStart,
          end: weekEnd,
          mode: mode,
          rsi: previousRsi,
          previousRsi: olderRsi,
        ),
      );
    }
  }
  if (lastMatchedRsiIndex != null && lastMatchedRsiIndex >= 1) {
    final lastStrategyEnd = strategyWeeks.last.$2;
    final lastWeekMonday = mondayOfWeek(lastStrategyEnd);
    final nextStart = shiftCivilDate(lastWeekMonday, 7);
    final nextEnd = shiftCivilDate(nextStart, 4);
    final olderRsi = weeklyRsi[lastMatchedRsiIndex - 1].$3;
    final latestRsi = weeklyRsi[lastMatchedRsiIndex].$3;
    final nextMode = determineDongpaV2Mode(olderRsi, latestRsi, previousMode);
    if (!nextEnd.isBefore(startDate)) {
      result.add(
        DongpaV2WeekMode(
          start: nextStart,
          end: nextEnd,
          mode: nextMode,
          rsi: latestRsi,
          previousRsi: olderRsi,
        ),
      );
    }
  }
  return List.unmodifiable(result);
}

List<(DateTime, DateTime, double)> _validatedWeeklyRsi(
  List<(DateTime, DateTime, double)> values,
) {
  final sorted = values.toList()..sort((a, b) => a.$2.compareTo(b.$2));
  DateTime? previousEnd;
  for (var index = 0; index < sorted.length; index++) {
    final (start, end, rsi) = sorted[index];
    if (!_isDateOnly(start) || !_isDateOnly(end)) {
      throw StateError('V2 weekly RSI[$index] 날짜는 시간대 없는 자정이어야 합니다');
    }
    if (start.isAfter(end)) {
      throw StateError('V2 weekly RSI[$index] 시작일이 종료일보다 늦습니다');
    }
    if (!rsi.isFinite || rsi < 0 || rsi > 100) {
      throw StateError('V2 weekly RSI[$index] 값이 0~100 범위를 벗어났습니다');
    }
    if (previousEnd == end) {
      throw StateError('V2 weekly RSI 종료일이 중복되었습니다: $end');
    }
    if (previousEnd != null && !start.isAfter(previousEnd)) {
      throw StateError('V2 weekly RSI 기간이 겹칩니다: $start ~ $end');
    }
    previousEnd = end;
  }
  return sorted;
}

List<(DateTime, DateTime, double)> _computeWeeklyRsi(
  List<DongpaV2PriceBar> prices,
) {
  final weeks = dongpaV2WeeklyCloses(prices);
  final values = dongpaV2SmaRsi14(weeks.map((e) => e.$3).toList());
  return [
    for (var i = 0; i < weeks.length; i++)
      if (!values[i].isNaN) (weeks[i].$1, weeks[i].$2, values[i]),
  ];
}

int? _closestWeekIndex(
  List<(DateTime, DateTime, double)> weeks,
  DateTime target,
) {
  int? result;
  var best = 5;
  for (var i = 0; i < weeks.length; i++) {
    final difference = calendarDayDifference(weeks[i].$2, target).abs();
    if (difference <= 4 && difference < best) {
      result = i;
      best = difference;
    }
  }
  return result;
}

String _weekKey(DateTime date) {
  final monday = mondayOfWeek(date);
  return '${monday.year}-${monday.month}-${monday.day}';
}

bool _isDateOnly(DateTime value) =>
    !value.isUtc &&
    value.hour == 0 &&
    value.minute == 0 &&
    value.second == 0 &&
    value.millisecond == 0 &&
    value.microsecond == 0;

String _dateLabel(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

DongpaV2Mode dongpaV2ModeAt(List<DongpaV2WeekMode> modes, DateTime date) {
  final monday = mondayOfWeek(date);
  for (final mode in modes) {
    final modeMonday = mondayOfWeek(mode.start);
    if (modeMonday == monday) return mode.mode;
  }
  DongpaV2Mode previous = DongpaV2Mode.aggressive;
  for (final mode in modes) {
    if (mode.end.isAfter(date)) break;
    previous = mode.mode;
  }
  return previous;
}
