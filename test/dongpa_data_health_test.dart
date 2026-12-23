import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_data_health.dart';

void main() {
  group('NyseCalendarStore coverage guard', () {
    test('lastCoveredYear matches the max holiday year', () {
      expect(NyseCalendarStore.lastCoveredYear, 2028);
      expect(NyseCalendarStore.coverageEndDate, DateTime(2028, 12, 31));
    });

    test('isCoverageExpiring is false well before the coverage end', () {
      expect(NyseCalendarStore.isCoverageExpiring(DateTime(2027, 1, 1)), false);
    });

    test('isCoverageExpiring is true within 90 days of coverage end', () {
      expect(NyseCalendarStore.isCoverageExpiring(DateTime(2028, 10, 10)), true);
    });

    test('isCoverageExpiring is true once coverage has already lapsed', () {
      expect(NyseCalendarStore.isCoverageExpiring(DateTime(2029, 1, 15)), true);
    });
  });

  group('computeDongpaDataHealth', () {
    final holidays = NyseCalendarStore.holidays;

    test('fresh data (through the prior trading day) is not stale', () {
      // 2026-06-03 (Wed) is a trading day; the prior trading day is
      // 2026-06-02 (Tue).
      final priceDates = [DateTime(2026, 6, 1), DateTime(2026, 6, 2)];
      final health = computeDongpaDataHealth(
        priceDates: priceDates,
        holidays: holidays,
        operatingToday: DateTime(2026, 6, 3),
        calendarExpiring: false,
        calendarCoverageEnd: NyseCalendarStore.coverageEndDate,
        missingDatesWindow: 1,
      );

      expect(health.expectedLastTradingDay, DateTime(2026, 6, 2));
      expect(health.lastPriceDate, DateTime(2026, 6, 2));
      expect(health.isPriceStale, false);
      expect(health.staleDays, 0);
      expect(health.missingDates, isEmpty);
    });

    test('a price feed lagging several trading days is flagged stale', () {
      final priceDates = [DateTime(2026, 6, 1)];
      final health = computeDongpaDataHealth(
        priceDates: priceDates,
        holidays: holidays,
        operatingToday: DateTime(2026, 6, 5), // Friday
        calendarExpiring: false,
        calendarCoverageEnd: NyseCalendarStore.coverageEndDate,
        missingDatesWindow: 1,
      );

      // Expected last trading day is 2026-06-04 (Thu); last price is
      // 2026-06-01 (Mon) -> 3 trading days behind.
      expect(health.expectedLastTradingDay, DateTime(2026, 6, 4));
      expect(health.isPriceStale, true);
      expect(health.staleDays, 3);
    });

    test('no price data at all is stale with zero staleDays', () {
      final health = computeDongpaDataHealth(
        priceDates: const [],
        holidays: holidays,
        operatingToday: DateTime(2026, 6, 3),
        calendarExpiring: false,
        calendarCoverageEnd: NyseCalendarStore.coverageEndDate,
        missingDatesWindow: 1,
      );

      expect(health.lastPriceDate, isNull);
      expect(health.isPriceStale, true);
      expect(health.staleDays, 0);
    });

    test('missing trading days inside the lookback window are reported', () {
      // Build a run of trading days ending 2026-06-02, skipping 2026-05-28.
      final priceDates = <DateTime>[];
      var cursor = DateTime(2026, 4, 1);
      while (!cursor.isAfter(DateTime(2026, 6, 2))) {
        if (cursor.weekday < 6 &&
            !holidays.contains(DateTime(cursor.year, cursor.month, cursor.day)) &&
            cursor != DateTime(2026, 5, 28)) {
          priceDates.add(cursor);
        }
        cursor = cursor.add(const Duration(days: 1));
      }

      final health = computeDongpaDataHealth(
        priceDates: priceDates,
        holidays: holidays,
        operatingToday: DateTime(2026, 6, 3),
        calendarExpiring: false,
        calendarCoverageEnd: NyseCalendarStore.coverageEndDate,
        missingDatesWindow: 60,
      );

      expect(health.missingDates, contains(DateTime(2026, 5, 28)));
    });

    test('calendarExpiring/coverageEnd pass through unchanged', () {
      final health = computeDongpaDataHealth(
        priceDates: [DateTime(2026, 6, 2)],
        holidays: holidays,
        operatingToday: DateTime(2026, 6, 3),
        calendarExpiring: true,
        calendarCoverageEnd: DateTime(2028, 12, 31),
        missingDatesWindow: 1,
      );

      expect(health.calendarExpiring, true);
      expect(health.calendarCoverageEnd, DateTime(2028, 12, 31));
    });
  });
}
