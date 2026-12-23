// 일일 운영 체크리스트 도메인 — 거래 세션 시간창 슬롯 판정.
//
// 시간창은 모두 ET(뉴욕 현지시각) 기준이며, 호출측이 이미 ET로 변환한
// [DateTime]을 넘겨준다고 가정한다(기존 lib/core/us_market_hours.dart의
// tz.TZDateTime.from(now.toUtc(), etZone) 변환 재사용 권장).

import '../nyse/nyse_calendar_store.dart';
import 'order_lifecycle.dart';

/// 하루 중 운영 체크포인트 슬롯.
enum SessionSlot { preMarket, postOpenCheck, locDeadline, postClose }

/// 일반 LOC 안내 시각. 개별 거래소·주문 유형의 제출 판정은 주문 게이트가 담당한다.
int locReminderMinute(DateTime day) =>
    closeOrderCutoffMinute(day, method: 'LOC')! - 30;

/// [nowEt]이 속한 시각의 활성 슬롯. 슬롯 시간창 밖이거나 [tradingDate]가
/// (nowEt과 동일한 날짜로 취급) 휴장일/주말이면 null.
SessionSlot? currentSlot(DateTime nowEt) {
  final tradingDate = DateTime(nowEt.year, nowEt.month, nowEt.day);
  if (tradingDate.year < 2024 ||
      tradingDate.year > NyseCalendarStore.lastCoveredYear ||
      NyseCalendarStore.holidays.contains(tradingDate) ||
      tradingDate.weekday == DateTime.saturday ||
      tradingDate.weekday == DateTime.sunday) {
    return null;
  }

  final minuteOfDay = nowEt.hour * 60 + nowEt.minute;
  final close = NyseCalendarStore.closeMinute(tradingDate);
  final reminder = locReminderMinute(tradingDate);
  final windows = {
    SessionSlot.preMarket: (480, 570),
    SessionSlot.postOpenCheck: (570, 600),
    SessionSlot.locDeadline: (reminder, reminder + 30),
    SessionSlot.postClose: (close + 5, close + 120),
  };
  for (final entry in windows.entries) {
    final (startMinute, endMinute) = entry.value;
    if (minuteOfDay >= startMinute && minuteOfDay < endMinute) {
      return entry.key;
    }
  }
  return null;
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
