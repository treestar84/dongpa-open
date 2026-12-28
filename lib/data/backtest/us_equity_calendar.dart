import '../../core/trading_date.dart';

/// 백테스트 입력 검증 전용 미국 현물시장 거래일 달력.
///
/// 동파 V1/V2의 전략 달력에는 의존하지 않는다. 백테스트가 가격 누락을
/// 임의의 휴장일로 오인하지 않도록, 데이터 계약 계층에서만 사용한다.
class UsEquityBacktestCalendar {
  const UsEquityBacktestCalendar._();

  static bool isTradingDay(DateTime value) {
    final date = DateTime(value.year, value.month, value.day);
    if (date.weekday == DateTime.saturday || date.weekday == DateTime.sunday) {
      return false;
    }
    return !_closedDates(date.year).contains(date);
  }

  /// Local date labels in ascending order, including weekends. The holiday
  /// set belongs to this iterator, so crossing a year or interleaving two
  /// checks never changes the result of another scan.
  static Iterable<({DateTime date, bool tradingDay})> daysBetween(
    DateTime from,
    DateTime to, {
    bool includeEnd = true,
  }) sync* {
    var cursor = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day);
    int? year;
    late Set<DateTime> closed;
    while (cursor.isBefore(end) || (includeEnd && cursor == end)) {
      if (year != cursor.year) {
        year = cursor.year;
        closed = _closedDates(year);
      }
      yield (
        date: cursor,
        tradingDay:
            cursor.weekday <= DateTime.friday && !closed.contains(cursor),
      );
      cursor = shiftCivilDate(cursor, 1);
    }
  }

  static Set<DateTime> closedWeekdaysBetween(DateTime from, DateTime to) => {
    for (final day in daysBetween(from, to))
      if (!day.tradingDay && day.date.weekday <= DateTime.friday) day.date,
  };

  static Set<DateTime> _closedDates(int year) {
    final result = <DateTime>{
      _newYearsDay(year),
      _nthWeekday(year, 1, DateTime.monday, 3),
      _nthWeekday(year, 2, DateTime.monday, 3),
      _goodFriday(year),
      _lastWeekday(year, 5, DateTime.monday),
      _observed(DateTime(year, 7, 4)),
      _nthWeekday(year, 9, DateTime.monday, 1),
      _nthWeekday(year, 11, DateTime.thursday, 4),
      _observed(DateTime(year, 12, 25)),
    };
    if (year >= 2022) result.add(_observed(DateTime(year, 6, 19)));
    if (year == 2012) {
      result.addAll([DateTime(2012, 10, 29), DateTime(2012, 10, 30)]);
    }
    if (year == 2018) result.add(DateTime(2018, 12, 5));
    if (year == 2025) result.add(DateTime(2025, 1, 9));
    return result.where((date) => date.year == year).toSet();
  }

  /// NYSE는 1월 1일이 토요일이면 전날 금요일을 대체 휴장하지 않는다.
  static DateTime _newYearsDay(int year) {
    final date = DateTime(year, 1, 1);
    return date.weekday == DateTime.sunday ? shiftCivilDate(date, 1) : date;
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
