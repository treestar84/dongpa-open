import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/us_order_session.dart';
import 'package:trade_bot/providers/today_approval_provider.dart';

void main() {
  tzdata.initializeTimeZones();
  test('실전 주문 마감은 한국의 다음 날짜와 서머타임·조기 폐장을 함께 반영한다', () {
    for (final (month, day, et, korea) in [
      (3, 6, '15:50', '3/7 05:50'),
      (3, 9, '15:50', '3/10 04:50'),
      (11, 27, '12:50', '11/28 02:50'),
    ]) {
      final session = tz.TZDateTime(etZone, 2026, month, day, 10);
      expect(todayCloseLabel(session), '접수 마감 $et ET · 한국 $korea');
    }
    expect(todayCloseLabel(tz.TZDateTime(etZone, 2026, 11, 26)), isNull);
    expect(todayCloseLabel(tz.TZDateTime(etZone, 2026, 11, 28)), isNull);
  });

  test('Korean mornings select tonight, weekends and US holidays advance', () {
    for (final row in [
      (2026, 10, 13, DateTime(2026, 10, 13)),
      (2026, 3, 9, DateTime(2026, 3, 9)),
      (2026, 3, 6, DateTime(2026, 3, 6)),
      (2026, 10, 11, DateTime(2026, 10, 12)),
      (2026, 11, 26, DateTime(2026, 11, 27)),
    ]) {
      expect(
        nextUsOrderSession(
          tz.TZDateTime(
            tz.getLocation('Asia/Seoul'),
            row.$1,
            row.$2,
            row.$3,
            9,
          ),
        ),
        row.$4,
      );
    }
    expect(
      nextUsOrderSession(tz.TZDateTime(etZone, 2026, 11, 27, 12, 59)),
      DateTime(2026, 11, 27),
    );
    expect(
      nextUsOrderSession(tz.TZDateTime(etZone, 2026, 11, 27, 13)),
      DateTime(2026, 11, 30),
    );
    expect(
      () => nextUsOrderSession(DateTime.utc(2029, 1, 2)),
      throwsA(anything),
    );
  });
  test(
    'KIS exchange/action limits are enforced separately at exact boundaries',
    () {
      for (final method in ['LOC', 'MOC']) {
        for (final exchange in ['NASD', 'NYSE', 'AMEX']) {
          for (final action in CloseOrderAction.values) {
            final minute =
                exchange == 'NASD' && action == CloseOrderAction.submit
                ? 55
                : 50;
            bool check(DateTime now) => canSubmitLocMoc(
              nowEt: now,
              tradingDate: DateTime(2026, 10, 13),
              method: method,
              broker: BrokerId.kis,
              exchange: exchange,
              action: action,
            );
            final exact = tz.TZDateTime(etZone, 2026, 10, 13, 15, minute);
            expect(check(exact), isTrue, reason: '$exchange/$method/$action');
            expect(check(exact.add(const Duration(microseconds: 1))), isFalse);
          }
        }
      }
      expect(
        canSubmitLocMoc(
          nowEt: tz.TZDateTime(etZone, 2026, 11, 27, 12, 51),
          tradingDate: DateTime(2026, 11, 27),
          method: 'LOC',
          broker: BrokerId.kis,
          exchange: 'AMEX',
        ),
        isFalse,
      );
      expect(
        canSubmitLocMoc(
          nowEt: tz.TZDateTime(etZone, 2026, 11, 27, 12, 55),
          tradingDate: DateTime(2026, 11, 27),
          method: 'LOC',
          broker: BrokerId.kis,
          exchange: 'NASD',
        ),
        isTrue,
      );
    },
  );
}
