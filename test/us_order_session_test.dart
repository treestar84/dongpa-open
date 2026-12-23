import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/us_order_session.dart';

void main() {
  tzdata.initializeTimeZones();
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
