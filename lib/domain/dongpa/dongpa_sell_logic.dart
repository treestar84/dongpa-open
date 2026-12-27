import '../../core/trading_date.dart';

bool isTradingDay(DateTime date, Set<DateTime> holidays) {
  final w = date.weekday;
  if (w == 6 || w == 7) return false;
  final d = DateTime(date.year, date.month, date.day);
  return !holidays.contains(d);
}

DateTime workday(DateTime start, int n, Set<DateTime> holidays) {
  var current = start;
  var remaining = n;
  while (remaining > 0) {
    current = shiftCivilDate(current, 1);
    if (isTradingDay(current, holidays)) remaining--;
  }
  return current;
}

DateTime nextTradingDay(DateTime from, Set<DateTime> holidays) {
  var d = shiftCivilDate(from, 1);
  while (!isTradingDay(d, holidays)) {
    d = shiftCivilDate(d, 1);
  }
  return d;
}

DateTime prevTradingDay(DateTime from, Set<DateTime> holidays) {
  var d = shiftCivilDate(from, -1);
  while (!isTradingDay(d, holidays)) {
    d = shiftCivilDate(d, -1);
  }
  return d;
}

int networkdays(DateTime start, DateTime end, Set<DateTime> holidays) {
  if (end.isBefore(start)) return 0;
  var count = 0;
  var current = shiftCivilDate(start, 1);
  while (!current.isAfter(end)) {
    if (isTradingDay(current, holidays)) count++;
    current = shiftCivilDate(current, 1);
  }
  return count;
}

DateTime calcStopLossDate(
  DateTime buyDate,
  int holdDays,
  Set<DateTime> holidays,
) {
  return workday(buyDate, holdDays, holidays);
}

DateTime? findSellDate(
  DateTime buyDate,
  DateTime stopLossDate,
  double sellTargetPrice,
  List<(DateTime, double)> closes,
  DateTime today, {
  bool lastCloseConfirmed = false,
}) {
  for (final (date, close) in closes) {
    if (date.isAfter(today)) break;
    if (date.isAfter(buyDate) &&
        date.isBefore(stopLossDate) &&
        close >= sellTargetPrice) {
      return date;
    }
  }
  for (final (date, _) in closes) {
    if (date.isAfter(today)) break;
    if (date == stopLossDate && (lastCloseConfirmed || date != today)) {
      return stopLossDate;
    }
  }
  return null;
}
