import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_state_builder.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

/// End-to-end deterministic calculation test for the live market data path.
///
/// A deterministic price history exercises JSON decoding, weekly RSI,
/// simultaneous slots, and the next trading day's order calculations.
void main() {
  test('synthetic snapshot reproduces concurrent-slot order lines', () {
    final raw = File(
      'test/fixtures/dongpa_live/synthetic_snapshot.json',
    ).readAsStringSync();
    final priceData = DongpaPriceData.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );

    final state = buildDongpaState(
      config: DongpaConfig.defaultConfig,
      priceData: priceData,
      holidays: NyseCalendarStore.holidays,
      realToday: DateTime(2026, 6, 2),
    );

    expect(priceData.sourceVersion, 'synthetic-v1');
    expect(priceData.prices.length, 83);
    expect(priceData.rsiPrices.length, 251);
    expect(state.holdingQty, 60);
    expect(state.records.last.date, '2026-06-02');
    expect(state.records.last.mode, 'AG');
    expect(state.boardSummary.latestPrice, 101.0);
    expect(state.currentCapital, 10714.96);
    expect(state.records.last.buyOrderPrice, 106.05);
    // A fifth of the simulated capital funds twenty units at the limit.
    expect(
      state.orderLines.map(
        (line) => (line.orderType, line.sourceDate, line.price, line.qty),
      ),
      [
        ('BUY_LOC', '2026-06-02', 106.05, 20),
        ('SELL_LOC', '2026-05-28', 101.48, 20),
        ('SELL_LOC', '2026-05-29', 102.50, 20),
        ('SELL_LOC', '2026-06-01', 103.53, 20),
      ],
    );
  });

  test(
    'pending order keeps current week aggressive mode when latest price is midweek',
    () {
      const priceData = DongpaPriceData(
        prices: [
          ('2026-05-28', 250),
          ('2026-05-29', 260),
          ('2026-06-01', 270),
          ('2026-06-02', 275),
          ('2026-06-03', 280.54),
        ],
        rsiPrices: [('2026-06-03', 500)],
        symbolPrices: {},
        weeklyRsiValues: [
          ('2026-05-18', '2026-05-22', 45),
          ('2026-05-25', '2026-05-29', 55),
          ('2026-06-01', '2026-06-03', 60),
        ],
        simCutoff: '2026-06-03',
      );

      final state = buildDongpaState(
        config: DongpaConfig.defaultConfig.copyWith(seedSplit: 7),
        priceData: priceData,
        holidays: NyseCalendarStore.holidays,
        simCutoff: DateTime(2026, 6, 3),
        realToday: DateTime(2026, 6, 4),
      );

      final today = state.records.last;

      expect(today.date, '2026-06-04');
      expect(today.mode, 'AG');
      expect(today.buyOrderPrice, 294.56);
    },
  );
}
