import '../../core/error.dart';
import '../../core/time.dart';
import '../nyse/nyse_calendar_store.dart';
import '../dongpa/dongpa_sell_logic.dart';

/// Next session that has not closed, using ET civil dates, never the phone's
/// timezone. An approval is still only a foreground execution permit.
DateTime nextUsOrderSession(DateTime instant) {
  final et = toEt(instant);
  var day = DateTime(et.year, et.month, et.day);
  if (day.year < 2024 || day.year > NyseCalendarStore.lastCoveredYear) {
    throw const BusinessError('거래소 달력 지원 범위를 벗어났습니다.');
  }
  if (!isTradingDay(day, NyseCalendarStore.holidays) ||
      et.hour * 60 + et.minute >= NyseCalendarStore.closeMinute(day)) {
    day = nextTradingDay(day, NyseCalendarStore.holidays);
  }
  if (day.year > NyseCalendarStore.lastCoveredYear) {
    throw const BusinessError('다음 거래일 달력이 없습니다. 달력을 갱신하세요.');
  }
  return day;
}
