class NyseCalendarStore {
  /// Current live calendar, NYSE official hours (verified 2026-10-04).
  /// https://www.nyse.com/trade/hours-calendars
  static final earlyCloses = <DateTime>{
    DateTime(2026, 11, 27),
    DateTime(2026, 12, 24),
    DateTime(2027, 11, 26),
    DateTime(2028, 7, 3),
    DateTime(2028, 11, 24),
  };
  static int closeMinute(DateTime date) =>
      earlyCloses.contains(DateTime(date.year, date.month, date.day))
      ? 13 * 60
      : 16 * 60;

  /// Latest calendar year covered by [holidays]. Beyond this year, holiday
  /// detection silently falls back to "every weekday is a trading day" —
  /// callers should surface [isCoverageExpiring] to the operator well before
  /// that happens.
  static int get lastCoveredYear =>
      holidays.map((d) => d.year).reduce((a, b) => a > b ? a : b);

  static DateTime get coverageEndDate => DateTime(lastCoveredYear, 12, 31);

  /// True once [date] is within 90 days of [coverageEndDate], or already
  /// past it.
  static bool isCoverageExpiring(DateTime date) {
    final normalized = DateTime(date.year, date.month, date.day);
    final daysLeft = coverageEndDate.difference(normalized).inDays;
    return daysLeft <= 90;
  }

  static Set<DateTime> get holidays {
    return {
      DateTime(2024, 1, 1),
      DateTime(2024, 1, 15),
      DateTime(2024, 2, 19),
      DateTime(2024, 3, 29),
      DateTime(2024, 5, 27),
      DateTime(2024, 6, 19),
      DateTime(2024, 7, 4),
      DateTime(2024, 9, 2),
      DateTime(2024, 11, 28),
      DateTime(2024, 12, 25),
      DateTime(2025, 1, 1),
      DateTime(2025, 1, 9),
      DateTime(2025, 1, 20),
      DateTime(2025, 2, 17),
      DateTime(2025, 4, 18),
      DateTime(2025, 5, 26),
      DateTime(2025, 6, 19),
      DateTime(2025, 7, 4),
      DateTime(2025, 9, 1),
      DateTime(2025, 11, 27),
      DateTime(2025, 12, 25),
      DateTime(2026, 1, 1),
      DateTime(2026, 1, 19),
      DateTime(2026, 2, 16),
      DateTime(2026, 4, 3),
      DateTime(2026, 5, 25),
      DateTime(2026, 6, 19),
      DateTime(2026, 7, 3),
      DateTime(2026, 9, 7),
      DateTime(2026, 11, 26),
      DateTime(2026, 12, 25),
      DateTime(2027, 1, 1),
      DateTime(2027, 1, 18),
      DateTime(2027, 2, 15),
      DateTime(2027, 3, 26),
      DateTime(2027, 5, 31),
      DateTime(2027, 6, 18), // Juneteenth observed (Jun 19 is Sat)
      DateTime(2027, 7, 5), // Independence Day observed (Jul 4 is Sun)
      DateTime(2027, 9, 6),
      DateTime(2027, 11, 25),
      DateTime(2027, 12, 24), // Christmas observed (Dec 25 is Sat)
      DateTime(2028, 1, 17),
      DateTime(2028, 2, 21),
      DateTime(2028, 4, 14),
      DateTime(2028, 5, 29),
      DateTime(2028, 6, 19),
      DateTime(2028, 7, 4),
      DateTime(2028, 9, 4),
      DateTime(2028, 11, 23),
      DateTime(2028, 12, 25),
    };
  }
}
