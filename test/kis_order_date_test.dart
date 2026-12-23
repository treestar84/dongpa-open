import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/data/kis/dto/ccnl_dto.dart';
import 'package:trade_bot/data/kis/dto/nccs_dto.dart';

void main() {
  test(
    'an exchange timestamp labelled as device time uses the platform time zone',
    () {
      tzdata.initializeTimeZones();
      final previous = tz.local;
      addTearDown(() => tz.setLocalLocation(previous));
      final instant = DateTime.utc(2026, 11, 13, 20, 36);
      final location = tz.getLocation(
        instant.toLocal().timeZoneOffset.inHours == 9
            ? 'America/New_York'
            : 'Asia/Seoul',
      );
      tz.setLocalLocation(location);
      final exchangeTime = tz.TZDateTime.from(
        instant,
        tz.getLocation('America/New_York'),
      );
      expect(localMinuteStamp(exchangeTime), localMinuteStamp(instant));
      expect(
        deviceLocalTime(exchangeTime).timeZoneOffset,
        instant.toLocal().timeZoneOffset,
      );
    },
  );

  test('KIS local order date is preserved independently of domestic date', () {
    final row = <String, dynamic>{
      'ord_dt': '20261002',
      'dmst_ord_dt': '20261003',
    };
    expect(KisCcnlOutput.fromJson(row).ordDt, '20261002');
    expect(KisNccsOutput.fromJson(row).ordDt, '20261002');
    expect(KisCcnlOutput.fromJson({}).ordDt, isNull);
    expect(KisNccsOutput.fromJson({}).ordDt, isNull);
  });
}
