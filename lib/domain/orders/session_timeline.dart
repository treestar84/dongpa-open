// 일일 운영 체크리스트 도메인 — 거래 세션 시간창 슬롯 판정.
//
// 시간창은 모두 ET(뉴욕 현지시각) 기준이며, 호출측이 이미 ET로 변환한
// [DateTime]을 넘겨준다고 가정한다(기존 lib/core/us_market_hours.dart의
// tz.TZDateTime.from(now.toUtc(), etZone) 변환 재사용 권장).

import 'package:timezone/timezone.dart' as tz;

import '../../core/time.dart';
import '../../core/trading_date.dart';
import '../nyse/nyse_calendar_store.dart';
import 'order_lifecycle.dart';

/// 하루 중 운영 체크포인트 슬롯.
enum SessionSlot { preMarket, postOpenCheck, locDeadline, postClose }

/// 일반 LOC 안내 시각. 개별 거래소·주문 유형의 제출 판정은 주문 게이트가 담당한다.
int locReminderMinute(DateTime day) =>
    closeOrderCutoffMinute(day, method: 'LOC')! - 30;

enum SessionDay { trading, closed, uncovered }

// History validation looks up several dates per saved row. Index the bundled
// calendar once by civil date, without retaining a device-local UTC offset.
final _lastSessionYear = NyseCalendarStore.lastCoveredYear;
final _closedDates = {
  for (final day in NyseCalendarStore.holidays) (day.year, day.month, day.day),
};

SessionDay sessionDay(DateTime date) {
  if (date.year < 2024 || date.year > _lastSessionYear) {
    return SessionDay.uncovered;
  }
  if (date.weekday >= DateTime.saturday ||
      _closedDates.contains((date.year, date.month, date.day))) {
    return SessionDay.closed;
  }
  return SessionDay.trading;
}

/// Never infer a trading day outside the embedded calendar, even when the
/// starting day is covered. Shift date labels, not 24-hour instants across DST.
DateTime? adjacentSessionDay(DateTime date, {bool previous = false}) {
  if (sessionDay(date) == SessionDay.uncovered) return null;
  var day = DateTime(date.year, date.month, date.day);
  do {
    day = shiftCivilDate(day, previous ? -1 : 1);
    switch (sessionDay(day)) {
      case SessionDay.uncovered:
        return null;
      case SessionDay.trading:
        return day;
      case SessionDay.closed:
        continue;
    }
  } while (true);
}

typedef SessionWindow = ({SessionSlot slot, int start, int end});

/// ET minutes since midnight. All windows are half open. These reminders
/// never determine whether a particular order can be sent.
List<SessionWindow> sessionWindows(DateTime date) {
  if (sessionDay(date) != SessionDay.trading) return const [];
  final close = NyseCalendarStore.closeMinute(date);
  final reminder = locReminderMinute(date);
  return [
    (slot: SessionSlot.preMarket, start: 480, end: 570),
    (slot: SessionSlot.postOpenCheck, start: 570, end: 600),
    (slot: SessionSlot.locDeadline, start: reminder, end: reminder + 30),
    (slot: SessionSlot.postClose, start: close + 5, end: close + 120),
  ];
}

SessionSlot? currentSlot(DateTime nowEt) {
  final minute = nowEt.hour * 60 + nowEt.minute;
  for (final window in sessionWindows(nowEt)) {
    if (minute >= window.start && minute < window.end) return window.slot;
  }
  return null;
}

DateTime sessionInstant(DateTime date, int minute) => tz.TZDateTime(
  etZone,
  date.year,
  date.month,
  date.day,
  minute ~/ 60,
  minute % 60,
);

/// One day of checks, or the next covered trading day during a closure.
class SessionSchedule {
  SessionSchedule(this.nowEt)
    : kind = sessionDay(nowEt),
      windows = sessionWindows(nowEt),
      nextDay = adjacentSessionDay(nowEt);
  final DateTime nowEt;
  final SessionDay kind;
  final List<SessionWindow> windows;
  final DateTime? nextDay;
  DateTime? get nextOpen =>
      nextDay == null ? null : sessionInstant(nextDay!, 570);
  SessionSlot? get active => currentSlot(nowEt);

  ({SessionSlot slot, DateTime at})? get nextCheck {
    final minute = nowEt.hour * 60 + nowEt.minute;
    for (final window in windows) {
      if (window.start > minute) {
        return (slot: window.slot, at: sessionInstant(nowEt, window.start));
      }
    }
    final day = nextDay;
    if (day == null) return null;
    final first = sessionWindows(day).first;
    return (slot: first.slot, at: sessionInstant(day, first.start));
  }
}

/// 체크리스트 항목 하나. [done]은 도메인 레이어에서는 항상 false로
/// 초기화되고, 실제 완료 여부 저장/갱신은 상위(persistence/UI) 책임이다.
class SessionChecklistItem {
  const SessionChecklistItem({
    required this.slot,
    required this.id,
    required this.title,
    this.done = false,
  });

  final SessionSlot slot;
  final String id;
  final String title;
  final bool done;

  SessionChecklistItem copyWith({bool? done}) => SessionChecklistItem(
    slot: slot,
    id: id,
    title: title,
    done: done ?? this.done,
  );
}

/// [tradingDate]의 일일 운영 체크리스트를 생성한다. 설계도 §3 모듈 F 표의
/// 항목(잔고/포지션 리프레시, 미체결 취소 확인, 데이터 신선도, 주문 후보
/// 확인, LOC 제출 데드라인, 체결 리컨, 성과 스냅샷)을 슬롯별로 배치한다.
/// 반환값의 항목 순서는 슬롯 시간순(프리마켓→개장후→LOC데드라인→마감후)이다.
List<SessionChecklistItem> buildDailyChecklist(DateTime tradingDate) {
  return const [
    SessionChecklistItem(
      slot: SessionSlot.preMarket,
      id: 'refresh_balance_position',
      title: '잔고/포지션 리프레시',
    ),
    SessionChecklistItem(
      slot: SessionSlot.preMarket,
      id: 'cancel_stale_orders_check',
      title: '전일 미체결 주문 취소 확인',
    ),
    SessionChecklistItem(
      slot: SessionSlot.preMarket,
      id: 'data_freshness_check',
      title: '데이터 신선도 체크',
    ),
    SessionChecklistItem(
      slot: SessionSlot.postOpenCheck,
      id: 'order_candidate_check',
      title: '주문 후보 확인(누락 신호 재체크)',
    ),
    SessionChecklistItem(
      slot: SessionSlot.locDeadline,
      id: 'loc_moc_submit_deadline',
      title: 'LOC/MOC 제출 데드라인',
    ),
    SessionChecklistItem(
      slot: SessionSlot.postClose,
      id: 'fill_reconciliation',
      title: '체결 리컨실리에이션',
    ),
    SessionChecklistItem(
      slot: SessionSlot.postClose,
      id: 'performance_snapshot',
      title: '성과 스냅샷 기록',
    ),
  ];
}
