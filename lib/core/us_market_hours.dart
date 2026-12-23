import 'package:timezone/timezone.dart' as tz;

import '../domain/dongpa/dongpa_sell_logic.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import 'time.dart';

enum UsEquityOrderSession {
  closed,
  preMarket,
  regular,
  afterHours;

  bool get isRegular => this == UsEquityOrderSession.regular;

  String get label {
    return switch (this) {
      UsEquityOrderSession.closed => '미장 정규 주문 가능 시간이 아닙니다',
      UsEquityOrderSession.preMarket => '미장 프리마켓',
      UsEquityOrderSession.regular => '미장 정규장',
      UsEquityOrderSession.afterHours => '미장 애프터마켓',
    };
  }
}

UsEquityOrderSession usEquityOrderSession(
  DateTime now, {
  Set<DateTime>? holidays,
}) {
  final et = tz.TZDateTime.from(now.toUtc(), etZone);
  if (isUsEquityMarketClosedDate(now, holidays: holidays)) {
    return UsEquityOrderSession.closed;
  }
  final minuteOfDay = et.hour * 60 + et.minute;
  if (minuteOfDay >= 4 * 60 && minuteOfDay < 9 * 60 + 30) {
    return UsEquityOrderSession.preMarket;
  }
  final close = NyseCalendarStore.closeMinute(et);
  if (minuteOfDay >= 9 * 60 + 30 && minuteOfDay < close) {
    return UsEquityOrderSession.regular;
  }
  if (minuteOfDay >= close && minuteOfDay < 20 * 60) {
    return UsEquityOrderSession.afterHours;
  }
  return UsEquityOrderSession.closed;
}

bool isUsEquityMarketClosedDate(DateTime now, {Set<DateTime>? holidays}) {
  final et = tz.TZDateTime.from(now.toUtc(), etZone);
  final etDate = DateTime(et.year, et.month, et.day);
  return !isTradingDay(etDate, holidays ?? NyseCalendarStore.holidays);
}
