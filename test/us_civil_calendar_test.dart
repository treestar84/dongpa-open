import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/data/dongpa_v2/dongpa_v2_calendar.dart';
import 'package:trade_bot/domain/dongpa/dongpa_sell_logic.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';

void main() {
  final holidays = NyseCalendarStore.holidays;
  test('strategy and backtest calendars agree on every covered session', () {
    for (
      var date = DateTime.utc(2024, 1, 1);
      date.year <= 2028;
      date = date.add(const Duration(days: 1))
    ) {
      final expected = isTradingDay(date, holidays);
      expect(
        UsEquityBacktestCalendar.isTradingDay(date),
        expected,
        reason: 'backtest $date',
      );
      expect(DongpaV2Calendar.isTradingDay(date), expected, reason: 'V2 $date');
    }
  });

  test('Friday before Saturday New Year stays open in the US calendar', () {
    final date = DateTime(2027, 12, 31);
    expect(DongpaV2Calendar.isTradingDay(date), isTrue);
    expect(DongpaV2Calendar.nextTradingDay(DateTime(2027, 12, 30)), date);
    expect(DongpaV2Calendar.previousTradingDay(DateTime(2028, 1, 3)), date);
    expect(UsEquityBacktestCalendar.isTradingDay(date), isTrue);
    expect(
      UsEquityBacktestCalendar.isTradingDay(DateTime(2026, 11, 26)),
      isFalse,
    );
  });

  test('spring and fall DST weekends preserve trading dates at midnight', () {
    for (final (friday, monday) in [
      (DateTime(2026, 3, 6), DateTime(2026, 3, 9)),
      (DateTime(2026, 10, 30), DateTime(2026, 11, 2)),
    ]) {
      expect(calendarDayDifference(monday, friday), 3);
      expect(shiftCivilDate(friday, 3), monday);
      expect(shiftCivilDate(monday, -3), friday);
      expect(mondayOfWeek(monday), monday);
      expect(nextTradingDay(friday, holidays), monday);
      expect(prevTradingDay(monday, holidays), friday);
      expect(networkdays(friday, monday, holidays), 1);
      expect(calcStopLossDate(friday, 1, holidays), monday);
      expect(DongpaV2Calendar.nextTradingDay(friday), monday);
      expect(DongpaV2Calendar.previousTradingDay(monday), friday);
    }
  });

  test('UTC trading keys remain UTC and holiday sets keep local keys', () {
    expect(
      shiftCivilDate(parseTradingDate('20261031'), 2),
      DateTime.utc(2026, 11, 2),
    );
    expect(
      UsEquityBacktestCalendar.closedWeekdaysBetween(
        DateTime(2026, 1, 1),
        DateTime(2026, 12, 31),
      ),
      holidays.where((day) => day.year == 2026).toSet(),
    );
  });
}
