import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/orders/session_timeline.dart';

void main() {
  test('조기 폐장일 LOC 점검과 장후 슬롯을 앞당긴다', () {
    expect(
      currentSlot(DateTime(2026, 11, 27, 12, 25)),
      SessionSlot.locDeadline,
    );
    expect(currentSlot(DateTime(2026, 11, 27, 13, 5)), SessionSlot.postClose);
    expect(currentSlot(DateTime(2026, 11, 27, 15, 25)), isNull);
  });

  group('currentSlot 시간창 경계', () {
    test('프리마켓 시작(08:00)은 preMarket', () {
      expect(currentSlot(DateTime(2026, 7, 14, 8, 0)), SessionSlot.preMarket);
    });

    test('프리마켓 종료 직전(09:29)은 preMarket', () {
      expect(currentSlot(DateTime(2026, 7, 14, 9, 29)), SessionSlot.preMarket);
    });

    test('프리마켓 종료(09:30)는 postOpenCheck로 넘어간다', () {
      expect(
        currentSlot(DateTime(2026, 7, 14, 9, 30)),
        SessionSlot.postOpenCheck,
      );
    });

    test('개장 후 점검 종료(10:00)는 슬롯 밖(null)', () {
      expect(currentSlot(DateTime(2026, 7, 14, 10, 0)), isNull);
    });

    test('LOC 데드라인 시작(15:25)은 locDeadline', () {
      expect(
        currentSlot(DateTime(2026, 7, 14, 15, 25)),
        SessionSlot.locDeadline,
      );
    });

    test('LOC 데드라인 종료 직전(15:54)은 locDeadline', () {
      expect(
        currentSlot(DateTime(2026, 7, 14, 15, 54)),
        SessionSlot.locDeadline,
      );
    });

    test('LOC 데드라인 종료(15:55)는 슬롯 밖(null)', () {
      expect(currentSlot(DateTime(2026, 7, 14, 15, 55)), isNull);
    });

    test('마감 후 시작(16:05)은 postClose', () {
      expect(currentSlot(DateTime(2026, 7, 14, 16, 5)), SessionSlot.postClose);
    });

    test('마감 후 종료 직전(17:59)은 postClose', () {
      expect(currentSlot(DateTime(2026, 7, 14, 17, 59)), SessionSlot.postClose);
    });

    test('마감 후 종료(18:00)는 슬롯 밖(null)', () {
      expect(currentSlot(DateTime(2026, 7, 14, 18, 0)), isNull);
    });
  });

  group('휴장일/주말은 항상 null', () {
    test('NYSE 휴장일(2026-07-03)은 시각과 무관하게 null', () {
      expect(currentSlot(DateTime(2026, 7, 3, 9, 0)), isNull);
    });

    test('주말(토요일)은 null', () {
      expect(currentSlot(DateTime(2026, 7, 18, 9, 0)), isNull); // 2026-07-18 토
    });
  });

  group('buildDailyChecklist 구성', () {
    final items = buildDailyChecklist(DateTime(2026, 7, 14));

    test('설계도 §3 모듈 F 표의 7개 항목이 모두 존재한다', () {
      expect(items, hasLength(7));
      expect(
        items.map((e) => e.id),
        containsAll([
          'refresh_balance_position',
          'cancel_stale_orders_check',
          'data_freshness_check',
          'order_candidate_check',
          'loc_moc_submit_deadline',
          'fill_reconciliation',
          'performance_snapshot',
        ]),
      );
    });

    test('모든 항목은 초기 상태가 미완료(done=false)다', () {
      expect(items.every((e) => !e.done), isTrue);
    });

    test('슬롯 배치가 설계도와 일치한다', () {
      final bySlot = <SessionSlot, List<String>>{};
      for (final item in items) {
        bySlot.putIfAbsent(item.slot, () => []).add(item.id);
      }
      expect(bySlot[SessionSlot.preMarket], hasLength(3));
      expect(bySlot[SessionSlot.postOpenCheck], hasLength(1));
      expect(bySlot[SessionSlot.locDeadline], hasLength(1));
      expect(bySlot[SessionSlot.postClose], hasLength(2));
    });

    test('copyWith로 완료 상태를 변경할 수 있다', () {
      final done = items.first.copyWith(done: true);
      expect(done.done, isTrue);
      expect(done.id, items.first.id);
    });
  });
}
