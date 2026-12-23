// ADR-0008: 동파 집행예외 도메인 타입 — sanitize(fail-closed)·결정적 id·JSON
// 왕복을 고정한다. 손상 레코드는 0/기본값으로 숨기지 않고 제외되어야 한다.
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/dongpa/dongpa_execution_exception.dart';

DongpaExecutionException _buySkipped(
  DateTime date, {
  String? id,
  String reason = 'self_trade_guard',
}) => DongpaExecutionException(
  id: id ?? DongpaExecutionException.buySkippedId('dongpa_soxl', date),
  type: DongpaExecutionExceptionType.buySkipped,
  date: date,
  reason: reason,
);

DongpaExecutionException _sellMissed(
  DateTime buyDate,
  DateTime missedDate, {
  DateTime? positionBuyDate,
  bool omitPositionBuyDate = false,
}) => DongpaExecutionException(
  id: DongpaExecutionException.sellMissedId('dongpa_soxl', buyDate, missedDate),
  type: DongpaExecutionExceptionType.sellMissed,
  date: missedDate,
  positionBuyDate: omitPositionBuyDate ? null : (positionBuyDate ?? buyDate),
  reason: 'manual',
);

void main() {
  group('결정적 id 관례', () {
    test('buyskip-<strategyId>-<date> / sellmiss-<strategyId>-<buyDate>-<missedDate>', () {
      expect(
        DongpaExecutionException.buySkippedId('dongpa_soxl', DateTime(2026, 8, 5)),
        'buyskip-dongpa_soxl-2026-08-05',
      );
      expect(
        DongpaExecutionException.sellMissedId(
          'dongpa_soxl',
          DateTime(2026, 7, 1),
          DateTime(2026, 8, 5),
        ),
        'sellmiss-dongpa_soxl-2026-07-01-2026-08-05',
      );
    });
  });

  group('JSON 왕복', () {
    test('buySkipped 왕복 시 전 필드 보존', () {
      final original = _buySkipped(DateTime(2026, 8, 4));
      final restored = DongpaExecutionException.fromJson(original.toJson());
      expect(restored, isNotNull);
      expect(restored!.id, original.id);
      expect(restored.type, DongpaExecutionExceptionType.buySkipped);
      expect(restored.date, DateTime(2026, 8, 4));
      expect(restored.positionBuyDate, isNull);
      expect(restored.reason, 'self_trade_guard');
      expect(restored.strategyId, 'dongpa_soxl');
    });

    test('sellMissed 왕복 시 positionBuyDate 보존', () {
      final original = _sellMissed(DateTime(2026, 7, 1), DateTime(2026, 8, 4));
      final restored = DongpaExecutionException.fromJson(original.toJson());
      expect(restored, isNotNull);
      expect(restored!.type, DongpaExecutionExceptionType.sellMissed);
      expect(restored.positionBuyDate, DateTime(2026, 7, 1));
      expect(restored.date, DateTime(2026, 8, 4));
    });

    test('손상 JSON은 null 반환(fail-closed) — 기본값으로 숨기지 않는다', () {
      // id 없음
      expect(
        DongpaExecutionException.fromJson({
          'type': 'buySkipped',
          'date': '2026-08-04',
        }),
        isNull,
      );
      // 알 수 없는 type
      expect(
        DongpaExecutionException.fromJson({
          'id': 'x',
          'type': 'sellForced',
          'date': '2026-08-04',
        }),
        isNull,
      );
      // 파싱 불가 날짜
      expect(
        DongpaExecutionException.fromJson({
          'id': 'x',
          'type': 'buySkipped',
          'date': 'not-a-date',
        }),
        isNull,
      );
      // 파싱 불가 positionBuyDate
      expect(
        DongpaExecutionException.fromJson({
          'id': 'x',
          'type': 'sellMissed',
          'date': '2026-08-04',
          'position_buy_date': 'garbage',
        }),
        isNull,
      );
    });
  });

  group('sanitizeExecutionExceptions', () {
    test('id 중복은 첫 기록이 이긴다', () {
      final first = _buySkipped(DateTime(2026, 8, 3), id: 'dup');
      final second = DongpaExecutionException(
        id: 'dup',
        type: DongpaExecutionExceptionType.buySkipped,
        date: DateTime(2026, 8, 4),
        reason: 'manual',
      );
      final result = sanitizeExecutionExceptions([first, second]);
      expect(result, hasLength(1));
      expect(result.single.date, DateTime(2026, 8, 3));
      expect(result.single.reason, 'self_trade_guard');
    });

    test('손상값 제외 — 빈 id, positionBuyDate 없는 sellMissed, sentinel 날짜', () {
      final result = sanitizeExecutionExceptions([
        _buySkipped(DateTime(2026, 8, 3), id: ''),
        _sellMissed(
          DateTime(2026, 7, 1),
          DateTime(2026, 8, 3),
          omitPositionBuyDate: true,
        ),
        _buySkipped(DateTime.fromMillisecondsSinceEpoch(0)),
        _buySkipped(DateTime(2026, 8, 4)),
      ]);
      expect(result, hasLength(1));
      expect(result.single.date, DateTime(2026, 8, 4));
    });

    test('날짜 오름차순 정렬', () {
      final result = sanitizeExecutionExceptions([
        _buySkipped(DateTime(2026, 8, 4)),
        _buySkipped(DateTime(2026, 8, 1)),
        _buySkipped(DateTime(2026, 8, 3)),
      ]);
      expect(result.map((e) => e.date).toList(), [
        DateTime(2026, 8, 1),
        DateTime(2026, 8, 3),
        DateTime(2026, 8, 4),
      ]);
    });

    test('미래 날짜 제외 — 단 오늘 기록은 허용', () {
      final today = DateTime(2026, 8, 5);
      final result = sanitizeExecutionExceptions([
        _buySkipped(DateTime(2026, 8, 4)),
        _buySkipped(DateTime(2026, 8, 5)),
        _buySkipped(DateTime(2026, 8, 6)),
      ], today: today);
      expect(result.map((e) => e.date).toList(), [
        DateTime(2026, 8, 4),
        DateTime(2026, 8, 5),
      ]);
    });

    test('today 미지정이면 미래 필터를 적용하지 않는다', () {
      final result = sanitizeExecutionExceptions([
        _buySkipped(DateTime(2099, 1, 1)),
      ]);
      expect(result, hasLength(1));
    });
  });
}
