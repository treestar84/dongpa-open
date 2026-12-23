import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:trade_bot/core/us_market_hours.dart';

void main() {
  setUpAll(tz.initializeTimeZones);

  group('usEquityOrderSession', () {
    test('ends the regular session at 13:00 ET on an early close', () {
      expect(
        usEquityOrderSession(DateTime.utc(2026, 11, 27, 17, 59)),
        UsEquityOrderSession.regular,
      );
      expect(
        usEquityOrderSession(DateTime.utc(2026, 11, 27, 18)),
        UsEquityOrderSession.afterHours,
      );
    });
    test('uses New York daylight saving time for Korean evening open', () {
      final session = usEquityOrderSession(DateTime.utc(2026, 6, 9, 13, 30));

      expect(session, UsEquityOrderSession.regular);
    });

    test('uses New York standard time for Korean late night open', () {
      final session = usEquityOrderSession(DateTime.utc(2026, 12, 1, 14, 30));

      expect(session, UsEquityOrderSession.regular);
    });

    test('detects US premarket separately from regular trading', () {
      final session = usEquityOrderSession(DateTime.utc(2026, 6, 9, 10));

      expect(session, UsEquityOrderSession.preMarket);
      expect(session.isRegular, isFalse);
    });

    test(
      'labels the extended session during US premarket for Korean evening LOC',
      () {
        final session = usEquityOrderSession(DateTime.utc(2026, 6, 9, 11));

        expect(session, UsEquityOrderSession.preMarket);
      },
    );

    test(
      'labels the extended session during US after-hours for Korean morning LOC',
      () {
        final session = usEquityOrderSession(DateTime.utc(2026, 6, 18, 23));

        expect(session, UsEquityOrderSession.afterHours);
      },
    );

    test('closes approval on NYSE holidays', () {
      final session = usEquityOrderSession(DateTime.utc(2026, 7, 3, 14, 0));

      expect(session, UsEquityOrderSession.closed);
    });

    test('blocks approval on NYSE holidays before intraday session', () {
      final session = usEquityOrderSession(DateTime.utc(2026, 6, 19, 11));

      expect(session, UsEquityOrderSession.closed);

      expect(isUsEquityMarketClosedDate(DateTime.utc(2026, 6, 19, 11)), isTrue);
    });
  });
}
