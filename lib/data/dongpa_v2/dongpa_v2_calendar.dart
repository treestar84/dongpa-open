import '../../core/trading_date.dart';

class DongpaV2Calendar {
  const DongpaV2Calendar._();

  static bool isTradingDay(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    if (day.weekday == DateTime.saturday || day.weekday == DateTime.sunday) {
      return false;
    }
    return !_closedDates(day.year).contains(day);
  }

  static DateTime nextTradingDay(DateTime date) {
    var cursor = DateTime(date.year, date.month, date.day + 1);
    while (!isTradingDay(cursor)) {
      cursor = shiftCivilDate(cursor, 1);
    }
    return cursor;
  }

  static DateTime previousTradingDay(DateTime date) {
    var cursor = DateTime(date.year, date.month, date.day - 1);
    while (!isTradingDay(cursor)) {
      cursor = shiftCivilDate(cursor, -1);
    }
    return cursor;
  }

  static DateTime addTradingDays(DateTime date, int count) {
    if (count < 0) throw ArgumentError.value(count, 'count');
    var cursor = DateTime(date.year, date.month, date.day);
    for (var i = 0; i < count; i++) {
      cursor = nextTradingDay(cursor);
    }
    return cursor;
  }

  static Set<DateTime> _closedDates(int year) {
    final dates = <DateTime>{
      // NYSE does not observe a Saturday New Year on the preceding Friday.
      if (DateTime(year, 1, 1).weekday != DateTime.saturday)
        _observed(DateTime(year, 1, 1)),
      _nthWeekday(year, 1, DateTime.monday, 3),
      _nthWeekday(year, 2, DateTime.monday, 3),
      _goodFriday(year),
      _lastWeekday(year, 5, DateTime.monday),
      _observed(DateTime(year, 7, 4)),
      _nthWeekday(year, 9, DateTime.monday, 1),
      _nthWeekday(year, 11, DateTime.thursday, 4),
      _observed(DateTime(year, 12, 25)),
    };
    if (year >= 2022) dates.add(_observed(DateTime(year, 6, 19)));
    // Full-session exceptional NYSE closures within the QQQ history window.
    if (year == 2012) {
      dates.addAll([DateTime(2012, 10, 29), DateTime(2012, 10, 30)]);
    }
    if (year == 2018) dates.add(DateTime(2018, 12, 5));
    // National day of mourning for former President Jimmy Carter.
    if (year == 2025) dates.add(DateTime(2025, 1, 9));
    return dates.where((date) => date.year == year).toSet();
  }

  static DateTime _observed(DateTime date) => switch (date.weekday) {
    DateTime.saturday => shiftCivilDate(date, -1),
    DateTime.sunday => shiftCivilDate(date, 1),
    _ => date,
  };

  static DateTime _nthWeekday(int year, int month, int weekday, int nth) {
    var date = DateTime(year, month, 1);
    while (date.weekday != weekday) {
      date = shiftCivilDate(date, 1);
    }
    return shiftCivilDate(date, 7 * (nth - 1));
  }

  static DateTime _lastWeekday(int year, int month, int weekday) {
    var date = DateTime(year, month + 1, 0);
    while (date.weekday != weekday) {
      date = shiftCivilDate(date, -1);
    }
    return date;
  }

  static DateTime _goodFriday(int year) =>
      shiftCivilDate(_easterSunday(year), -2);

  static DateTime _easterSunday(int year) {
    final a = year % 19;
    final b = year ~/ 100;
    final c = year % 100;
    final d = b ~/ 4;
    final e = b % 4;
    final f = (b + 8) ~/ 25;
    final g = (b - f + 1) ~/ 3;
    final h = (19 * a + b - d - g + 15) % 30;
    final i = c ~/ 4;
    final k = c % 4;
    final l = (32 + 2 * e + 2 * i - h - k) % 7;
    final m = (a + 11 * h + 22 * l) ~/ 451;
    final month = (h + l - 7 * m + 114) ~/ 31;
    final day = (h + l - 7 * m + 114) % 31 + 1;
    return DateTime(year, month, day);
  }
}
