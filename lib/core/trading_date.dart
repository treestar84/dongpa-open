/// Strict YYYYMMDD parsing. DateTime.parse alone normalizes invalid days.
DateTime parseTradingDate(String value) {
  if (!RegExp(r'^\d{8}$').hasMatch(value)) {
    throw const FormatException('거래일은 YYYYMMDD 형식이어야 합니다.');
  }
  final year = int.parse(value.substring(0, 4));
  final month = int.parse(value.substring(4, 6));
  final day = int.parse(value.substring(6, 8));
  final date = DateTime.utc(year, month, day);
  if (year < 2000 ||
      date.year != year ||
      date.month != month ||
      date.day != day) {
    throw const FormatException('유효하지 않은 거래일입니다.');
  }
  return date;
}

/// Shifts a date label at midnight. A local civil day can span 23 or 25 hours.
/// Keep the input's UTC/local representation for date-keyed maps.
DateTime shiftCivilDate(DateTime date, int days) => date.isUtc
    ? DateTime.utc(date.year, date.month, date.day + days)
    : DateTime(date.year, date.month, date.day + days);

int calendarDayDifference(DateTime later, DateTime earlier) => DateTime.utc(
  later.year,
  later.month,
  later.day,
).difference(DateTime.utc(earlier.year, earlier.month, earlier.day)).inDays;

DateTime mondayOfWeek(DateTime date) =>
    shiftCivilDate(date, DateTime.monday - date.weekday);
