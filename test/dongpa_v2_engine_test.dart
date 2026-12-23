import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa_v2/dongpa_v2_engine.dart';
import 'package:trade_bot/data/dongpa_v2/dongpa_v2_mode.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_types.dart';

void main() {
  group('Dongpa V2 boundaries', () {
    test('60 and 65 RSI boundaries follow the V2 mode rules', () {
      expect(
        determineDongpaV2Mode(60, 61, DongpaV2Mode.safe),
        DongpaV2Mode.aggressive,
      );
      expect(
        determineDongpaV2Mode(65, 64, DongpaV2Mode.aggressive),
        DongpaV2Mode.safe,
      );
      expect(
        determineDongpaV2Mode(50, 49, DongpaV2Mode.aggressive),
        DongpaV2Mode.safe,
      );
    });

    test('latest two RSI values predict the next calendar week mode', () {
      final modes = computeDongpaV2WeekModes(
        strategyPrices: _bars([
          ('2024-12-30', 100),
          ('2024-12-31', 100),
          ('2025-01-02', 100),
          ('2025-01-03', 100),
        ]),
        rsiPrices: const [],
        startDate: DateTime(2025, 1, 6),
        suppliedWeeklyRsi: [
          (DateTime(2024, 12, 23), DateTime(2024, 12, 27), 66),
          (DateTime(2024, 12, 30), DateTime(2025, 1, 3), 64),
        ],
      );

      final nextWeek = modes.singleWhere(
        (mode) => mode.start == DateTime(2025, 1, 6),
      );
      expect(nextWeek.end, DateTime(2025, 1, 10));
      expect(nextWeek.previousRsi, 66);
      expect(nextWeek.rsi, 64);
      expect(nextWeek.mode, DongpaV2Mode.safe);
    });

    test('a missing weekly RSI match fails instead of assuming RSI 50', () {
      expect(
        () => computeDongpaV2WeekModes(
          strategyPrices: _bars([
            ('2025-01-06', 100),
            ('2025-01-07', 100),
            ('2025-01-08', 100),
          ]),
          rsiPrices: const [],
          startDate: DateTime(2025, 1, 6),
          suppliedWeeklyRsi: [
            (DateTime(2024, 12, 16), DateTime(2024, 12, 20), 55),
            (DateTime(2024, 12, 23), DateTime(2024, 12, 27), 56),
          ],
        ),
        throwsStateError,
      );
    });

    test('the engine refuses to replay without any RSI source', () {
      expect(
        () => const DongpaV2Engine().build(
          settings: _settings(startDate: DateTime(2025, 1, 1)),
          prices: _bars([('2024-12-31', 100), ('2025-01-02', 101)]),
          rsiPrices: const [],
          asOfDate: DateTime(2025, 1, 2),
        ),
        throwsStateError,
      );
    });

    test('a daily price on a US market holiday is rejected', () {
      expect(
        () => const DongpaV2Engine().build(
          settings: _settings(startDate: DateTime(2025, 1, 1)),
          prices: _bars([('2024-12-31', 100), ('2025-01-01', 101)]),
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsi,
          asOfDate: DateTime(2025, 1, 1),
        ),
        throwsStateError,
      );
    });

    test('missing previous close fails instead of inventing a fill price', () {
      expect(
        () => const DongpaV2Engine().build(
          settings: _settings(startDate: DateTime(2025, 1, 2)),
          prices: _bars([('2025-01-02', 100), ('2025-01-03', 101)]),
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsi,
          asOfDate: DateTime(2025, 1, 3),
        ),
        throwsStateError,
      );
    });

    test('a missing internal SOXL trading day fails replay', () {
      expect(
        () => const DongpaV2Engine().build(
          settings: _settings(startDate: DateTime(2025, 1, 2)),
          prices: _bars([
            ('2024-12-31', 100),
            ('2025-01-02', 100),
            ('2025-01-06', 101),
          ]),
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsi,
          asOfDate: DateTime(2025, 1, 6),
        ),
        throwsStateError,
      );
    });

    test(
      'production trigger uses the same floored target as the LOC order',
      () {
        final prices = _bars([
          ('2025-01-24', 100.00),
          ('2025-01-27', 100.00),
          ('2025-01-28', 100.19),
          ('2025-01-29', 100.20),
          ('2025-01-30', 100.21),
        ]);
        final floorState = const DongpaV2Engine().build(
          settings: _settings(
            startDate: DateTime(2025, 1, 27),
            sellRate: 0.00205,
            sellTargetPolicy: DongpaV2SellTargetPolicy.floorToCent,
          ),
          prices: prices,
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsi,
          asOfDate: DateTime(2025, 1, 30),
        );
        final rawState = const DongpaV2Engine().build(
          settings: _settings(
            startDate: DateTime(2025, 1, 27),
            sellRate: 0.00205,
            sellTargetPolicy: DongpaV2SellTargetPolicy.rawUnflooredTrigger,
          ),
          prices: prices,
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsi,
          asOfDate: DateTime(2025, 1, 30),
        );

        expect(floorState.positions.first.sellTargetPrice.toString(), '100.2');
        expect(floorState.positions.first.sellDate, DateTime(2025, 1, 29));
        expect(rawState.positions.first.sellDate, DateTime(2025, 1, 30));
        expect(floorState.brokerSubmissionAllowed, isFalse);
        expect(
          floorState.shadowOrders.every((order) => !order.executable),
          isTrue,
        );
      },
    );

    test('a position selling today still occupies the pre-buy horse slot', () {
      final state = const DongpaV2Engine().build(
        settings: _settings(maxHorses: 1, holdDays: 1),
        prices: _bars([
          ('2024-12-31', 100),
          ('2025-01-02', 100),
          ('2025-01-03', 90),
          ('2025-01-06', 90),
        ]),
        rsiPrices: const [],
        suppliedWeeklyRsi: _weeklyRsi,
        asOfDate: DateTime(2025, 1, 6),
      );

      expect(state.rows[1].preBuyHorseCount, 1);
      expect(state.rows[1].buyStatus, DongpaV2BuyStatus.waitingForSlot);
      expect(state.rows[1].postSellHorseCount, 0);
      expect(state.rows[2].preBuyHorseCount, 0);
    });

    test('season preserves the one-row liquidation lag', () {
      final state = const DongpaV2Engine().build(
        settings: _settings(maxHorses: 1, holdDays: 1),
        prices: _bars([
          ('2024-12-31', 100),
          ('2025-01-02', 100),
          ('2025-01-03', 90),
          ('2025-01-06', 100),
          ('2025-01-07', 90),
        ]),
        rsiPrices: const [],
        suppliedWeeklyRsi: _weeklyRsi,
        asOfDate: DateTime(2025, 1, 7),
      );

      expect(state.rows[1].holdingQty, 0);
      expect(state.rows[2].buyStatus, DongpaV2BuyStatus.unfilled);
      expect(state.rows[2].holdingQty, 0);
      expect(state.rows[2].season, 2);
      expect(state.rows[3].buyStatus, DongpaV2BuyStatus.filled);
      expect(state.rows[3].holdingQty, greaterThan(0));
      expect(state.rows[3].season, 2);
    });

    test('sell fees use the configuration effective on the sell date', () {
      final settings = DongpaV2Settings(
        startDate: DateTime(2025, 1, 2),
        initialCapital: 10000,
        periods: [
          _period(
            effectiveDate: DateTime(2025, 1, 1),
            maxHorses: 1,
            holdDays: 1,
            aggressiveSellRate: 1,
          ),
          _period(
            effectiveDate: DateTime(2025, 1, 3),
            maxHorses: 1,
            holdDays: 1,
            aggressiveSellRate: 1,
            commissionRate: 0.1,
            secFeeRate: 0.1,
          ),
        ],
      );
      final state = const DongpaV2Engine().build(
        settings: settings,
        prices: _bars([
          ('2024-12-31', 100),
          ('2025-01-02', 100),
          ('2025-01-03', 100),
        ]),
        rsiPrices: const [],
        suppliedWeeklyRsi: _weeklyRsi,
        asOfDate: DateTime(2025, 1, 3),
      );

      final sold = state.positions.first;
      expect(sold.sellDate, DateTime(2025, 1, 3));
      expect(sold.sellAmount.toString(), '9500');
      expect(sold.sellFees.toString(), '1900');
      expect(sold.realizedPnl.toString(), '-1900');
    });

    test(
      'monthly withdrawal fills every row and includes manual withdrawal',
      () {
        final settings = DongpaV2Settings(
          startDate: DateTime(2025, 1, 1),
          initialCapital: 10000,
          periods: [_period(maxHorses: 1, holdDays: 1)],
          adjustments: [
            DongpaV2CashAdjustment(
              id: 'manual-1',
              date: DateTime(2025, 1, 21),
              type: DongpaV2AdjustmentType.manualWithdrawal,
              amount: 10,
              createdAt: DateTime.utc(2025, 1, 1),
            ),
          ],
        );
        final state = const DongpaV2Engine().build(
          settings: settings,
          prices: _bars([
            ('2024-12-31', 100),
            ('2025-01-02', 100),
            ('2025-01-03', 110),
            ('2025-01-06', 110),
            ('2025-01-07', 110),
            ('2025-01-08', 110),
            ('2025-01-10', 110),
            ('2025-01-13', 110),
            ('2025-01-14', 110),
            ('2025-01-15', 110),
            ('2025-01-16', 110),
            ('2025-01-17', 110),
            ('2025-01-21', 110),
          ]),
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsi,
          asOfDate: DateTime(2025, 1, 21),
        );

        final payment = state.rows.firstWhere(
          (row) => row.date == DateTime(2025, 1, 17),
        );
        final manual = state.rows.last;
        expect(payment.monthlyWithdrawal, isNot(Decimal.zero));
        expect(manual.monthlyWithdrawal, Decimal.zero);
        expect(manual.manualWithdrawal.toString(), '10');
        expect(manual.totalWithdrawal.toString(), '10');
      },
    );

    test('a withdrawal larger than available cash is rejected', () {
      final settings = DongpaV2Settings(
        startDate: DateTime(2025, 1, 2),
        initialCapital: 10000,
        periods: [_period()],
        adjustments: [
          DongpaV2CashAdjustment(
            id: 'too-large',
            date: DateTime(2025, 1, 2),
            type: DongpaV2AdjustmentType.manualWithdrawal,
            amount: 10001,
            createdAt: DateTime.utc(2025, 1, 1),
          ),
        ],
      );

      expect(
        () => const DongpaV2Engine().build(
          settings: settings,
          prices: _bars([('2024-12-31', 100), ('2025-01-02', 100)]),
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsiJan2,
          asOfDate: DateTime(2025, 1, 2),
        ),
        throwsStateError,
      );
    });

    test('same-day seed increase expands the same-day per-horse budget', () {
      final settings = DongpaV2Settings(
        startDate: DateTime(2025, 1, 2),
        initialCapital: 1000,
        periods: [
          DongpaV2ConfigPeriod(
            effectiveDate: DateTime(2025, 1, 1),
            maxHorses: 1,
            profitCompoundRate: 0.75,
            lossCompoundRate: 0.3,
            monthlyWithdrawalRate: 0,
            monthlyWithdrawalDay: 20,
            commissionRate: 0,
            secFeeRate: 0,
            renewalPeriod: 10,
            aggressiveBuyRate: 0,
            aggressiveSellRate: 0.1,
            aggressiveHoldDays: 30,
            safeBuyRate: 0,
            safeSellRate: 0.1,
            safeHoldDays: 30,
          ),
        ],
        adjustments: [
          DongpaV2CashAdjustment(
            id: 'deposit-1',
            date: DateTime(2025, 1, 2),
            type: DongpaV2AdjustmentType.seedIncrease,
            amount: 1000,
            createdAt: DateTime.utc(2025, 1, 1),
          ),
        ],
      );
      final state = const DongpaV2Engine().build(
        settings: settings,
        prices: _bars([('2024-12-31', 10), ('2025-01-02', 10)]),
        rsiPrices: const [],
        suppliedWeeklyRsi: _weeklyRsiJan2,
        asOfDate: DateTime(2025, 1, 2),
      );

      expect(state.latest!.seedAmount.toString(), '2000');
      expect(state.latest!.capital.toString(), '2000');
      expect(state.latest!.buyPosition!.qty, 200);
      expect(state.latest!.cashBalance, Decimal.zero);
    });

    test(
      'user flow: fill, commissions, SEC fee, compounding and withdrawal reconcile',
      () {
        final settings = DongpaV2Settings(
          startDate: DateTime(2025, 1, 2),
          initialCapital: 1000,
          periods: [
            DongpaV2ConfigPeriod(
              effectiveDate: DateTime(2025, 1, 1),
              maxHorses: 1,
              profitCompoundRate: 0.5,
              lossCompoundRate: 0.3,
              monthlyWithdrawalRate: 0.1,
              monthlyWithdrawalDay: 3,
              commissionRate: 0.01,
              secFeeRate: 0.001,
              renewalPeriod: 2,
              aggressiveBuyRate: 0,
              aggressiveSellRate: 0.1,
              aggressiveHoldDays: 30,
              safeBuyRate: 0,
              safeSellRate: 0.1,
              safeHoldDays: 30,
            ),
          ],
        );
        final state = const DongpaV2Engine().build(
          settings: settings,
          prices: _bars([
            ('2024-12-31', 10),
            ('2025-01-02', 10),
            ('2025-01-03', 11),
          ]),
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsi,
          asOfDate: DateTime(2025, 1, 3),
        );

        final position = state.positions.single;
        final latest = state.latest!;
        expect(position.qty, 99);
        expect(position.buyAmount.toString(), '990');
        expect(position.buyCommission.toString(), '9.9');
        expect(position.sellAmount.toString(), '1089');
        expect(position.sellFees.toString(), '11.979');
        expect(position.realizedPnl.toString(), '77.121');
        expect(latest.dailyRealizedPnl.toString(), '77.121');
        expect(latest.periodRealizedPnl.toString(), '77.121');
        expect(latest.compoundAmount.toString(), '38.5605');
        expect(latest.capital.toString(), '1038.5605');
        expect(latest.monthlyWithdrawal.toString(), '7.7121');
        expect(latest.cashBalance.toString(), '1069.4089');
        expect(latest.totalAssets.toString(), '1069.4089');
        expect(latest.returnRate, closeTo(0.0694089, 1e-12));
      },
    );

    test(
      'user flow: too little cash stays unfilled without going negative',
      () {
        final settings = DongpaV2Settings(
          startDate: DateTime(2025, 1, 2),
          initialCapital: 1,
          periods: [
            DongpaV2ConfigPeriod(
              effectiveDate: DateTime(2025, 1, 1),
              maxHorses: 1,
              profitCompoundRate: 0.75,
              lossCompoundRate: 0.3,
              monthlyWithdrawalRate: 0,
              monthlyWithdrawalDay: 20,
              commissionRate: 0.01,
              secFeeRate: 0.001,
              renewalPeriod: 10,
              aggressiveBuyRate: 0,
              aggressiveSellRate: 0.1,
              aggressiveHoldDays: 30,
              safeBuyRate: 0,
              safeSellRate: 0.1,
              safeHoldDays: 30,
            ),
          ],
        );
        final state = const DongpaV2Engine().build(
          settings: settings,
          prices: _bars([('2024-12-31', 100), ('2025-01-02', 100)]),
          rsiPrices: const [],
          suppliedWeeklyRsi: _weeklyRsiJan2,
          asOfDate: DateTime(2025, 1, 2),
        );

        expect(state.latest!.buyStatus, DongpaV2BuyStatus.insufficientCash);
        expect(state.positions, isEmpty);
        expect(state.latest!.cashBalance.toString(), '1');
        expect(state.latest!.totalAssets.toString(), '1');
      },
    );

    test('matured shadow sell is MOC and references the buy fill price', () {
      final state = const DongpaV2Engine().build(
        settings: _settings(maxHorses: 1, holdDays: 1),
        prices: _bars([('2024-12-31', 100), ('2025-01-02', 100)]),
        rsiPrices: const [],
        suppliedWeeklyRsi: _weeklyRsiJan2,
        asOfDate: DateTime(2025, 1, 2),
      );

      final sell = state.shadowOrders.singleWhere(
        (order) => order.side == 'sell',
      );
      expect(sell.orderType, 'MOC');
      expect(sell.orderDate, DateTime(2025, 1, 3));
      expect(sell.price, state.positions.single.buyFillPrice);
      expect(sell.executable, isFalse);
    });
  });
}

DongpaV2Settings _settings({
  DateTime? startDate,
  int maxHorses = 7,
  int holdDays = 30,
  double sellRate = 0.025,
  DongpaV2SellTargetPolicy sellTargetPolicy =
      DongpaV2SellTargetPolicy.floorToCent,
}) => DongpaV2Settings(
  startDate: startDate ?? DateTime(2025, 1, 1),
  initialCapital: 10000,
  periods: [
    _period(
      maxHorses: maxHorses,
      holdDays: holdDays,
      aggressiveSellRate: sellRate,
    ),
  ],
  sellTargetPolicy: sellTargetPolicy,
);

DongpaV2ConfigPeriod _period({
  DateTime? effectiveDate,
  int maxHorses = 7,
  int holdDays = 30,
  double aggressiveSellRate = 0.025,
  double commissionRate = 0,
  double secFeeRate = 0,
}) => DongpaV2ConfigPeriod(
  effectiveDate: effectiveDate ?? DateTime(2025, 1, 1),
  maxHorses: maxHorses,
  profitCompoundRate: 0.75,
  lossCompoundRate: 0.3,
  monthlyWithdrawalRate: 0.05,
  monthlyWithdrawalDay: 20,
  commissionRate: commissionRate,
  secFeeRate: secFeeRate,
  renewalPeriod: 10,
  aggressiveBuyRate: 0.05,
  aggressiveSellRate: aggressiveSellRate,
  aggressiveHoldDays: holdDays,
  safeBuyRate: 0.03,
  safeSellRate: 0.002,
  safeHoldDays: holdDays,
);

List<DongpaV2PriceBar> _bars(List<(String, double)> values) => [
  for (final value in values)
    DongpaV2PriceBar(date: DateTime.parse(value.$1), close: value.$2),
];

final _weeklyRsi = <(DateTime, DateTime, double)>[
  (DateTime(2024, 12, 7), DateTime(2024, 12, 13), 55),
  (DateTime(2024, 12, 14), DateTime(2024, 12, 20), 56),
  (DateTime(2024, 12, 21), DateTime(2024, 12, 27), 57),
  (DateTime(2024, 12, 28), DateTime(2025, 1, 3), 58),
  (DateTime(2025, 1, 4), DateTime(2025, 1, 10), 59),
  (DateTime(2025, 1, 11), DateTime(2025, 1, 17), 60),
  (DateTime(2025, 1, 18), DateTime(2025, 1, 24), 61),
  (DateTime(2025, 1, 25), DateTime(2025, 1, 30), 62),
];

final _weeklyRsiJan2 = <(DateTime, DateTime, double)>[
  (DateTime(2024, 12, 7), DateTime(2024, 12, 13), 55),
  (DateTime(2024, 12, 14), DateTime(2024, 12, 20), 56),
  (DateTime(2024, 12, 21), DateTime(2024, 12, 27), 57),
  (DateTime(2024, 12, 28), DateTime(2025, 1, 2), 58),
];
