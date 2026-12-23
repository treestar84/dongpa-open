import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

TrackedOrder _order({OrderPhase phase = OrderPhase.draft, double price = 100}) {
  return TrackedOrder(
    id: 'o1',
    phase: phase,
    method: 'LOC',
    side: OrderSide.buy,
    qty: 10,
    price: price,
    createdAt: DateTime(2026, 7, 14, 9, 0),
  );
}

void main() {
  group('allowedTransitions 전수 검증', () {
    test('허용 전이는 모두 성공한다', () {
      for (final entry in allowedTransitions.entries) {
        for (final to in entry.value) {
          final order = _order(phase: entry.key);
          final result = order.transition(to, DateTime(2026, 7, 14, 10, 0));
          expect(result.phase, to);
        }
      }
    });

    test('종결 상태(filled/cancelled/rejected/expired)는 전이가 없다', () {
      const terminal = [
        OrderPhase.filled,
        OrderPhase.cancelled,
        OrderPhase.rejected,
        OrderPhase.expired,
      ];
      for (final phase in terminal) {
        expect(allowedTransitions[phase], isEmpty);
      }
    });

    test('대표 불법 전이는 StateError를 던진다', () {
      final draft = _order(phase: OrderPhase.draft);
      expect(
        () => draft.transition(OrderPhase.filled, DateTime(2026, 7, 14)),
        throwsStateError,
      );

      final filled = _order(phase: OrderPhase.filled);
      expect(
        () => filled.transition(OrderPhase.submitted, DateTime(2026, 7, 14)),
        throwsStateError,
      );

      final validated = _order(phase: OrderPhase.validated);
      expect(
        () => validated.transition(
          OrderPhase.partiallyFilled,
          DateTime(2026, 7, 14),
        ),
        throwsStateError,
      );
    });
  });

  group('history 축적', () {
    test('연속 전이마다 history에 기록이 쌓이고 원본은 불변이다', () {
      final draft = _order();
      final validated = draft.transition(
        OrderPhase.validated,
        DateTime(2026, 7, 14, 9, 0),
        note: '검증 완료',
      );
      final submitted = validated.transition(
        OrderPhase.submitted,
        DateTime(2026, 7, 14, 9, 5),
      );

      expect(draft.history, isEmpty);
      expect(validated.history, hasLength(1));
      expect(validated.history.single.from, OrderPhase.draft);
      expect(validated.history.single.to, OrderPhase.validated);
      expect(validated.history.single.note, '검증 완료');

      expect(submitted.history, hasLength(2));
      expect(submitted.history[1].from, OrderPhase.validated);
      expect(submitted.history[1].to, OrderPhase.submitted);
    });
  });

  group('LOC/MOC TIF 컷오프', () {
    final tradingDate = DateTime(2026, 7, 14); // 화요일, 휴장일 아님

    test('MOC 기본 컷오프 15:50 ET — 15:49는 허용, 15:51은 거부', () {
      expect(
        canSubmitLocMoc(
          nowEt: DateTime(2026, 7, 14, 15, 49),
          tradingDate: tradingDate,
        ),
        isTrue,
      );
      expect(
        canSubmitLocMoc(
          nowEt: DateTime(2026, 7, 14, 15, 51),
          tradingDate: tradingDate,
        ),
        isFalse,
      );
    });

    test('LOC 컷오프 15:55 ET — MOC보다 늦다(15:54는 허용, MOC는 이미 거부)', () {
      final nowEt = DateTime(2026, 7, 14, 15, 54);
      expect(
        canSubmitLocMoc(nowEt: nowEt, tradingDate: tradingDate, method: 'LOC'),
        isTrue,
      );
      expect(
        canSubmitLocMoc(nowEt: nowEt, tradingDate: tradingDate, method: 'MOC'),
        isFalse,
      );
      expect(
        canSubmitLocMoc(
          nowEt: DateTime(2026, 7, 14, 15, 56),
          tradingDate: tradingDate,
          method: 'LOC',
        ),
        isFalse,
      );
    });

    test('cutoffBeforeClose를 명시하면 method보다 우선한다', () {
      final nowEt = DateTime(2026, 7, 14, 15, 54);
      expect(
        canSubmitLocMoc(
          nowEt: nowEt,
          tradingDate: tradingDate,
          method: 'MOC',
          cutoffBeforeClose: const Duration(minutes: 3),
        ),
        isTrue,
      );
    });

    test('휴장일이면 시각과 무관하게 제출 거부', () {
      final holiday = DateTime(2026, 7, 3); // NYSE 휴장(독립기념일 대체)
      final nowEt = DateTime(2026, 7, 3, 10, 0);
      expect(canSubmitLocMoc(nowEt: nowEt, tradingDate: holiday), isFalse);
    });

    test('머신 로컬이 ET가 아니어도 ET 벽시계로 판정한다 (TZDateTime)', () {
      // nowEt는 ET 벽시계 TZDateTime. 인스턴트 비교를 쓰면 머신 로컬 타임존에
      // 따라 판정이 흔들리지만, 벽시계 분 단위 비교는 타임존 무관 결정론적이다.
      tzdata.initializeTimeZones();
      final et = tz.getLocation('America/New_York');
      // 15:45 ET LOC — 컷오프(15:55) 이전이라 허용.
      expect(
        canSubmitLocMoc(
          nowEt: tz.TZDateTime(et, 2026, 7, 14, 15, 45),
          tradingDate: tradingDate,
          method: 'LOC',
        ),
        isTrue,
      );
      // 15:56 ET LOC — 컷오프(15:55) 이후라 거부.
      expect(
        canSubmitLocMoc(
          nowEt: tz.TZDateTime(et, 2026, 7, 14, 15, 56),
          tradingDate: tradingDate,
          method: 'LOC',
        ),
        isFalse,
      );
    });
  });

  group('RepriceProposal', () {
    test('매수 LOC 리젝: 지정가 100, 기준가 96 -> 델타 4의 50% 축소 = 98', () {
      final rejected = _order(phase: OrderPhase.rejected, price: 100);
      final proposal = proposeReprice(rejected, referencePrice: 96);

      expect(proposal, isNotNull);
      expect(proposal!.originalPrice, 100);
      expect(proposal.referencePrice, 96);
      expect(proposal.proposedPrice, 98);
    });

    test('rejected 상태가 아니면 null을 반환한다', () {
      final submitted = _order(phase: OrderPhase.submitted, price: 100);
      expect(proposeReprice(submitted, referencePrice: 96), isNull);
    });
  });
}
