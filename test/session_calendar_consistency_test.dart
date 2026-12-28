import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as zones;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';
import 'package:trade_bot/domain/orders/session_timeline.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/domain/performance/session_performance.dart';

/// This checks consistency with the bundled calendar, not the accuracy of its
/// source. Build an independent, ordered reference of all its civil dates.
void main() {
  setUpAll(zones.initializeTimeZones);
  final first = DateTime.utc(2024);
  final limit = DateTime.utc(NyseCalendarStore.lastCoveredYear + 1);
  final holidays = NyseCalendarStore.holidays.map(dateDash).toSet();
  final dates = [
    for (
      var day = first;
      day.isBefore(limit);
      day = day.add(const Duration(days: 1))
    )
      day,
  ];
  final trading = dates
      .where(
        (d) => d.weekday <= DateTime.friday && !holidays.contains(dateDash(d)),
      )
      .toList();

  test('모든 내장 날짜에서 휴장 여부와 직전·다음 개장일을 비교한다', () {
    var index = 0;
    for (final day in dates) {
      final label = dateDash(day);
      final before = index > 0 ? trading[index - 1] : null;
      final open = trading.elementAtOrNull(index) == day;
      if (open) index++;
      final next = trading.elementAtOrNull(index);
      final actual = SessionSchedule(sessionInstant(day, 600));
      final previous = adjacentSessionDay(day, previous: true);
      final nextOpen = actual.nextOpen;
      expect(
        actual.kind,
        open ? SessionDay.trading : SessionDay.closed,
        reason: label,
      );
      expect(
        previous == null ? null : dateDash(previous),
        before == null ? null : dateDash(before),
        reason: label,
      );
      expect(
        nextOpen,
        next == null ? null : sessionInstant(next, 570),
        reason: label,
      );
      if (!open) {
        expect(actual.windows, isEmpty, reason: label);
        expect(performanceBasis(actual.nowEt), isNull, reason: label);
        expect(
          actual.nextCheck?.at,
          next == null ? null : sessionInstant(next, 480),
          reason: label,
        );
      }
    }
    expect(index, trading.length);
    for (final day in [first.subtract(const Duration(days: 1)), limit]) {
      final schedule = SessionSchedule(day);
      expect(schedule.kind, SessionDay.uncovered);
      expect(schedule.nextOpen, isNull);
      expect(schedule.nextCheck, isNull);
      expect(performanceBasis(day), isNull);
    }
  });

  test('모든 개장일의 점검 구간과 마감 직전·정각 가격일에 빈틈이나 중복이 없다', () {
    DateTime? previous;
    for (final day in trading) {
      final label = dateDash(day);
      final windows = sessionWindows(day);
      expect(windows.map((w) => w.slot), SessionSlot.values, reason: label);
      var end = 0;
      for (final window in windows) {
        final start = sessionInstant(day, window.start);
        final until = sessionInstant(day, window.end);
        expect(window.start, greaterThanOrEqualTo(end), reason: label);
        expect(until.isAfter(start), isTrue, reason: label);
        expect(currentSlot(start), window.slot, reason: label);
        expect(
          currentSlot(until.subtract(const Duration(microseconds: 1))),
          window.slot,
          reason: label,
        );
        expect(currentSlot(until), isNot(window.slot), reason: label);
        end = window.end;
      }
      final close = sessionInstant(day, NyseCalendarStore.closeMinute(day));
      final before = performanceBasis(
        close.subtract(const Duration(microseconds: 1)),
      );
      expect(
        before,
        previous == null
            ? null
            : (
                date: label,
                priceDate: dateDash(previous),
                phase: PerformancePhase.beforeClose,
              ),
        reason: label,
      );
      expect(performanceBasis(close), (
        date: label,
        priceDate: label,
        phase: PerformancePhase.afterClose,
      ), reason: label);
      previous = day;
    }
  });
}
