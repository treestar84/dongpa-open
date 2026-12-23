import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/breakout/breakout_calc.dart';

void main() {
  group('wilderAtrCloseOnly (close-only Wilder ATR)', () {
    test('seeds at period with simple mean, then Wilder-smooths — hand check', () {
      final closes = [10.0, 11.0, 13.0, 12.0, 16.0, 15.0];
      // TR = |Δclose|: [_, 1, 2, 1, 4, 1]
      final atr = wilderAtrCloseOnly(closes, 3);

      // Warmup indices < period are 0.
      expect(atr[0], 0.0);
      expect(atr[1], 0.0);
      expect(atr[2], 0.0);
      // Seed = mean(TR[1..3]) = (1+2+1)/3 = 1.3333...
      expect(atr[3], closeTo(1.3333333, 1e-6));
      // (1.3333*2 + 4)/3 = 2.2222...
      expect(atr[4], closeTo(2.2222222, 1e-6));
      // (2.2222*2 + 1)/3 = 1.8148...
      expect(atr[5], closeTo(1.8148148, 1e-6));
    });

    test('uses absolute close change, sign-independent', () {
      final up = wilderAtrCloseOnly([100.0, 102.0, 104.0, 106.0], 2);
      final down = wilderAtrCloseOnly([100.0, 98.0, 96.0, 94.0], 2);
      expect(up[3], closeTo(down[3], 1e-9));
    });

    test('returns all zeros when series too short to seed', () {
      expect(wilderAtrCloseOnly([10.0, 11.0], 3), [0.0, 0.0]);
      expect(wilderAtrCloseOnly([], 3), <double>[]);
    });
  });

  group('donchian channel (close-only, excludes today bar)', () {
    final closes = [10.0, 11.0, 13.0, 12.0, 16.0, 15.0];

    test('high = max of prior window closes', () {
      // index 4, window 3 -> max(closes[1..3]) = max(11,13,12) = 13
      expect(donchianHigh(closes, 4, 3), 13.0);
      // index 5, window 3 -> max(closes[2..4]) = max(13,12,16) = 16
      expect(donchianHigh(closes, 5, 3), 16.0);
    });

    test('low = min of prior window closes', () {
      // index 4, window 3 -> min(11,13,12) = 11
      expect(donchianLow(closes, 4, 3), 11.0);
      // index 5, window 2 -> min(closes[3..4]) = min(12,16) = 12
      expect(donchianLow(closes, 5, 2), 12.0);
    });

    test('window clamps at series start', () {
      // index 1, window 5 -> only closes[0] available
      expect(donchianHigh(closes, 1, 5), 10.0);
      expect(donchianLow(closes, 1, 5), 10.0);
    });
  });

  group('calcUnitQty (turtle volatility sizing)', () {
    test('floor(capital*risk / (mult*N)) — hand check', () {
      // 13000*0.01 / (2*2.0) = 130/4 = 32.5 -> 32
      expect(calcUnitQty(13000, 0.01, 2.0, 2.0), 32);
      // 100000*0.01 / (2*4.0) = 1000/8 = 125
      expect(calcUnitQty(100000, 0.01, 2.0, 4.0), 125);
    });

    test('zero on non-positive N, capital, or multiple', () {
      expect(calcUnitQty(13000, 0.01, 2.0, 0.0), 0);
      expect(calcUnitQty(0, 0.01, 2.0, 2.0), 0);
      expect(calcUnitQty(13000, 0.01, 0.0, 2.0), 0);
    });
  });

  group('clampQtyToCash', () {
    test('leaves qty unchanged when affordable', () {
      expect(clampQtyToCash(32, 100.0, 0.0007, 13000), 32);
    });

    test('reduces to max affordable including commission', () {
      // floor(1000 / (100 * 1.0007)) = floor(9.993) = 9
      expect(clampQtyToCash(32, 100.0, 0.0007, 1000), 9);
    });

    test('zero when cash or qty non-positive', () {
      expect(clampQtyToCash(0, 100.0, 0.0, 1000), 0);
      expect(clampQtyToCash(10, 100.0, 0.0, 0), 0);
    });
  });

  group('calcStopPrice (2N stop)', () {
    test('lastFill - mult*N, rounded 2dp', () {
      expect(calcStopPrice(100.0, 2.0, 2.5), 95.0);
      expect(calcStopPrice(112.0, 2.0, 4.0), 104.0);
    });
  });

  group('round2dp parity with dongpa', () {
    test('half-up, symmetric on sign', () {
      expect(round2dp(1.006), 1.01);
      expect(round2dp(-1.006), -1.01);
      expect(round2dp(2.994), 2.99);
    });
  });

  group('fee/pnl reuse dongpa rounding convention', () {
    test('realized pnl = round2dp(sell - sellFees - buy - buyComm)', () {
      final buyAmount = breakoutBuyAmount(112.0, 125); // 14000
      final buyComm = breakoutCommission(buyAmount, 0.0007); // 9.8
      final sellAmount = breakoutSellAmount(125, 118.0); // 14750
      final sellFees = breakoutSellCommissionSec(sellAmount, 0.0007, 0.0);
      final pnl = breakoutRealizedPnl(sellAmount, sellFees, buyAmount, buyComm);
      // 14750 - 10.325 - 14000 - 9.8 = 729.875 -> dongpa round2dp (float
      // half-up) yields 729.87, matching the shared rounding convention.
      expect(pnl, closeTo(729.87, 1e-9));
    });
  });
}
