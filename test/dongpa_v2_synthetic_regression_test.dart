import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa_v2/dongpa_v2_engine.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_types.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';

void main() {
  test(
    'synthetic multi-week V2 replay preserves deterministic shadow invariants',
    () {
      final bars = <DongpaV2PriceBar>[];
      var cursor = DateTime(2024, 12, 2);
      var price = 40.0;
      var step = 0;
      while (!cursor.isAfter(DateTime(2025, 4, 30))) {
        final isWeekend =
            cursor.weekday == DateTime.saturday ||
            cursor.weekday == DateTime.sunday;
        if (!isWeekend && !NyseCalendarStore.holidays.contains(cursor)) {
          final wave = ((step % 9) - 4) * 0.65;
          price = (price + wave).clamp(18.0, 75.0);
          bars.add(
            DongpaV2PriceBar(date: cursor, close: (price * 100).round() / 100),
          );
          step++;
        }
        cursor = shiftCivilDate(cursor, 1);
      }

      final rsiBars = <DongpaV2PriceBar>[];
      cursor = DateTime(2024, 1, 2);
      var qqq = 420.0;
      step = 0;
      while (!cursor.isAfter(DateTime(2025, 4, 30))) {
        final isWeekend =
            cursor.weekday == DateTime.saturday ||
            cursor.weekday == DateTime.sunday;
        if (!isWeekend && !NyseCalendarStore.holidays.contains(cursor)) {
          qqq = (qqq + ((step % 7) - 3) * 1.4).clamp(350.0, 560.0);
          rsiBars.add(
            DongpaV2PriceBar(date: cursor, close: (qqq * 100).round() / 100),
          );
          step++;
        }
        cursor = shiftCivilDate(cursor, 1);
      }

      final first = const DongpaV2Engine().build(
        settings: DongpaV2Settings.standardDefault,
        prices: bars,
        rsiPrices: rsiBars,
        asOfDate: DateTime(2025, 4, 30),
      );
      final second = const DongpaV2Engine().build(
        settings: DongpaV2Settings.standardDefault,
        prices: bars,
        rsiPrices: rsiBars,
        asOfDate: DateTime(2025, 4, 30),
      );

      expect(first.rows.isNotEmpty, isTrue);
      expect(first.brokerSubmissionAllowed, isFalse);
      expect(first.shadowOrders.every((o) => !o.executable), isTrue);
      expect(first.rows.last.totalAssets, second.rows.last.totalAssets);
      expect(first.rows.last.cashBalance, second.rows.last.cashBalance);
    },
  );
}
