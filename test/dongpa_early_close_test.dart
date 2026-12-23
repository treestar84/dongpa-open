import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

void main() {
  tzdata.initializeTimeZones();
  test('2026 early close uses ET 13:00 and exact LOC/MOC cutoffs', () {
    final day = DateTime(2026, 11, 27);
    expect(
      canSubmitLocMoc(
        nowEt: tz.TZDateTime(etZone, 2026, 11, 27, 12, 50),
        tradingDate: day,
        method: 'MOC',
      ),
      isTrue,
    );
    expect(
      canSubmitLocMoc(
        nowEt: tz.TZDateTime(etZone, 2026, 11, 27, 12, 50, 1),
        tradingDate: day,
        method: 'MOC',
      ),
      isFalse,
    );
    expect(
      canSubmitLocMoc(
        nowEt: tz.TZDateTime(etZone, 2026, 11, 27, 12, 55),
        tradingDate: day,
        method: 'LOC',
      ),
      isTrue,
    );
    expect(
      canSubmitLocMoc(
        nowEt: tz.TZDateTime(etZone, 2026, 11, 27, 15, 40),
        tradingDate: day,
        method: 'LOC',
      ),
      isFalse,
    );
    expect(
      lastCompletedOperatingDay(tz.TZDateTime(etZone, 2026, 11, 27, 12, 59)),
      DateTime(2026, 11, 25),
    );
    expect(
      lastCompletedOperatingDay(tz.TZDateTime(etZone, 2026, 11, 27, 13)),
      day,
    );
  });
  test('regular session remains 16 ET on both sides of DST', () {
    for (final date in [DateTime(2026, 3, 6), DateTime(2026, 3, 9)]) {
      expect(
        canSubmitLocMoc(
          nowEt: tz.TZDateTime(etZone, date.year, date.month, date.day, 15, 55),
          tradingDate: date,
          method: 'LOC',
        ),
        isTrue,
      );
      expect(
        canSubmitLocMoc(
          nowEt: tz.TZDateTime(
            etZone,
            date.year,
            date.month,
            date.day,
            15,
            55,
            1,
          ),
          tradingDate: date,
          method: 'LOC',
        ),
        isFalse,
      );
      expect(
        lastCompletedOperatingDay(
          tz.TZDateTime(etZone, date.year, date.month, date.day, 16),
        ),
        date,
      );
    }
  });
}
