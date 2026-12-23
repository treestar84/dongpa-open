import '../../core/trading_date.dart';
import 'dongpa_sell_logic.dart';

/// Snapshot of price-feed and calendar freshness, surfaced to the operator
/// so a stale price or an expiring holiday calendar doesn't silently
/// produce an incorrect order price.
class DongpaDataHealth {
  const DongpaDataHealth({
    required this.lastPriceDate,
    required this.expectedLastTradingDay,
    required this.isPriceStale,
    required this.staleDays,
    required this.missingDates,
    required this.calendarExpiring,
    required this.calendarCoverageEnd,
  });

  final DateTime? lastPriceDate;
  final DateTime expectedLastTradingDay;
  final bool isPriceStale;
  final int staleDays;
  final List<DateTime> missingDates;
  final bool calendarExpiring;
  final DateTime calendarCoverageEnd;
}

/// Pure computation over an already-parsed, ascending price date series.
DongpaDataHealth computeDongpaDataHealth({
  required List<DateTime> priceDates,
  required Set<DateTime> holidays,
  required DateTime operatingToday,
  required bool calendarExpiring,
  required DateTime calendarCoverageEnd,
  int missingDatesWindow = 60,
}) {
  final expectedLastTradingDay = prevTradingDay(operatingToday, holidays);
  final lastPriceDate = priceDates.isEmpty ? null : priceDates.last;

  final isPriceStale =
      lastPriceDate == null || lastPriceDate.isBefore(expectedLastTradingDay);
  final staleDays = lastPriceDate == null
      ? 0
      : networkdays(lastPriceDate, expectedLastTradingDay, holidays);

  final priceDateSet = priceDates.toSet();
  final missingDates = <DateTime>[];
  var cursor = expectedLastTradingDay;
  var tradingDaysSeen = 0;
  while (tradingDaysSeen < missingDatesWindow) {
    if (isTradingDay(cursor, holidays)) {
      tradingDaysSeen++;
      if (!priceDateSet.contains(cursor)) missingDates.add(cursor);
    }
    cursor = shiftCivilDate(cursor, -1);
  }
  missingDates.sort();

  return DongpaDataHealth(
    lastPriceDate: lastPriceDate,
    expectedLastTradingDay: expectedLastTradingDay,
    isPriceStale: isPriceStale,
    staleDays: staleDays,
    missingDates: missingDates,
    calendarExpiring: calendarExpiring,
    calendarCoverageEnd: calendarCoverageEnd,
  );
}
