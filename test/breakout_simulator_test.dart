import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/breakout/breakout_simulator.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';

/// Small channel/ATR params keep synthetic series short and hand-checkable.
/// entryChannelDays=3, atrPeriod=3 -> firstTradable = max(3,3)+1 = 4.
BreakoutConfig _cfg({
  double capital = 100000,
  double commission = 0.0,
}) => BreakoutConfig(
  startDate: DateTime(2026, 1, 1),
  initialCapital: capital,
  entryChannelDays: 3,
  exitChannelDays: 2,
  atrPeriod: 3,
  riskPerTradeRate: 0.01,
  stopLossAtrMultiple: 2.0,
  maxUnits: 4,
  pyramidSpacingAtrMultiple: 0.5,
  commissionRate: commission,
  secFeeRate: 0.0,
);

List<(DateTime, double)> _series(List<double> closes) => [
  for (var i = 0; i < closes.length; i++)
    (DateTime(2026, 1, 1).add(Duration(days: i)), closes[i]),
];

/// Trend-up -> breakout -> pyramid x3 -> crash -> 2N stop.
/// Zigzag base (100/102) fixes N=2 until the breakout bar, where TR jumps.
const _mainCloses = [
  100.0, 102.0, 100.0, 102.0, 100.0, 102.0, // 0..5 warmup/zigzag, N=2
  110.0, // 6  breakout signal (N becomes 4)
  112.0, // 7  entry fill, stop 104
  115.0, // 8  pyramid signal
  117.0, // 9  2nd unit fill, stop 109
  120.0, // 10 pyramid signal
  122.0, // 11 3rd unit fill, stop 114
  130.0, // 12 pyramid signal
  131.0, // 13 4th unit fill, stop 123 (maxUnits reached)
  132.0, // 14 no 5th unit (cap)
  120.0, // 15 stop signal (<=123; channel also, stop wins)
  118.0, // 16 stop-loss exit fill
];

void main() {
  group('warmup and entry edge-trigger', () {
    test('no signal before firstTradable bar', () {
      final rows = simulateBreakout(
        _cfg(),
        _series(_mainCloses),
        _series(_mainCloses).last.$1,
      );
      for (var i = 0; i < 4; i++) {
        expect(rows[i].signal, BreakoutSignal.none, reason: 'warmup idx $i');
        expect(rows[i].holdingQty, 0);
      }
    });

    test('entry fires once on the breakout bar, not on equal close', () {
      final rows = simulateBreakout(
        _cfg(),
        _series(_mainCloses),
        _series(_mainCloses).last.$1,
      );
      // idx5 close 102 == channelHigh 102 -> equal is NOT a breakout.
      expect(rows[5].signal, BreakoutSignal.none);
      // idx6 close 110 > channelHigh 102, yesterday not a breakout -> entry.
      expect(rows[6].signal, BreakoutSignal.entry);
      expect(rows[6].n, closeTo(4.0, 1e-9));
    });

    test('consecutive breakouts while flat only enter once (edge-trigger)', () {
      // Tiny capital -> entry order clamps to qty 0, position stays flat, so
      // two consecutive above-channel closes are both candidates.
      final closes = [
        100.0, 100.0, 100.0, 100.0, 100.0, // 0..4
        110.0, // 5 breakout (edge) -> entry signal
        111.0, // 6 still above channel, but yesterday was a breakout -> none
      ];
      final rows = simulateBreakout(
        _cfg(capital: 10),
        _series(closes),
        _series(closes).last.$1,
      );
      expect(rows[5].signal, BreakoutSignal.entry);
      expect(rows[6].holdingQty, 0, reason: 'unaffordable order did not fill');
      expect(
        rows[6].signal,
        BreakoutSignal.none,
        reason: 'edge-trigger suppresses second consecutive breakout',
      );
    });
  });

  group('next-bar MOC fill', () {
    test('entry fills the day AFTER the signal, at that next-day close', () {
      final series = _series(_mainCloses);
      final rows = simulateBreakout(_cfg(), series, series.last.$1);

      // Signal on idx6, fill on idx7.
      expect(rows[6].signal, BreakoutSignal.entry);
      expect(rows[6].holdingQty, 0, reason: 'no same-day fill');
      expect(rows[6].fillQty, isNull);

      expect(rows[7].fillReason, BreakoutSignal.entry);
      expect(rows[7].fillPrice, 112.0, reason: 'filled at idx7 close, not idx6');
      expect(rows[7].fillQty, 125); // 100000*0.01/(2*4) = 125
      expect(rows[7].holdingQty, 125);
      expect(rows[7].unitCount, 1);
      expect(rows[7].stopPrice, 104.0); // 112 - 2*4
    });
  });

  group('pyramiding', () {
    late List<BreakoutSimRow> rows;
    setUp(() {
      final series = _series(_mainCloses);
      rows = simulateBreakout(_cfg(), series, series.last.$1);
    });

    test('adds units at 0.5N spacing with batched 2N stop update', () {
      // Fills at idx7/9/11/13; stop = lastFill - 2N (N=4 fixed) each time.
      expect(rows[7].unitCount, 1);
      expect(rows[7].stopPrice, 104.0); // 112-8

      expect(rows[9].fillReason, BreakoutSignal.pyramid);
      expect(rows[9].unitCount, 2);
      expect(rows[9].stopPrice, 109.0); // 117-8

      expect(rows[11].unitCount, 3);
      expect(rows[11].stopPrice, 114.0); // 122-8

      expect(rows[13].unitCount, 4);
      expect(rows[13].stopPrice, 123.0); // 131-8
    });

    test('holding grows monotonically across pyramided fills', () {
      expect(rows[9].holdingQty, greaterThan(rows[7].holdingQty));
      expect(rows[11].holdingQty, greaterThan(rows[9].holdingQty));
      expect(rows[13].holdingQty, greaterThan(rows[11].holdingQty));
    });

    test('respects maxUnits cap — no 5th unit', () {
      expect(rows[13].unitCount, 4);
      // idx13/idx14 must not emit further pyramid signals.
      expect(rows[13].signal, BreakoutSignal.none);
      expect(rows[14].signal, BreakoutSignal.none);
      expect(rows[14].unitCount, 4);
    });
  });

  group('exits', () {
    test('2N stop fires and stop beats channel on the same day', () {
      final series = _series(_mainCloses);
      final rows = simulateBreakout(_cfg(), series, series.last.$1);

      // idx15 close 120 <= stop 123 AND < 2-day channel low (131) -> stop wins.
      expect(rows[15].signal, BreakoutSignal.stopLoss);
      // Exit fills next day (idx16) at that close.
      expect(rows[16].fillReason, BreakoutSignal.stopLoss);
      expect(rows[16].fillPrice, 118.0);
      expect(rows[16].holdingQty, 0);
      expect(rows[16].unitCount, 0);
      expect(rows[16].realizedPnl, isNotNull);
      expect(rows[16].tradeCount, 1);
    });

    test('channel exit fires when price leaves channel without hitting stop', () {
      // Enter at idx7 (stop 104), then dip below 2-day channel low but above stop.
      final closes = [
        100.0, 102.0, 100.0, 102.0, 100.0, 102.0, // 0..5 zigzag, N=2
        110.0, // 6 breakout, N=4
        112.0, // 7 entry fill, stop 104
        108.0, // 8 close < channelLow(min(110,112)=110) but > stop 104 -> channel exit
        107.0, // 9 exit fill
      ];
      final series = _series(closes);
      final rows = simulateBreakout(_cfg(), series, series.last.$1);

      expect(rows[7].fillReason, BreakoutSignal.entry);
      expect(rows[8].signal, BreakoutSignal.exitChannel);
      expect(rows[9].fillReason, BreakoutSignal.exitChannel);
      expect(rows[9].fillPrice, 107.0);
      expect(rows[9].holdingQty, 0);

      final state = buildBreakoutState(_cfg(), series, series.last.$1);
      expect(state.stopLossCount, 0, reason: 'channel exit is not a stop-loss');
      expect(state.tradeCount, 1);
    });
  });

  group('invariants', () {
    test('cash + evaluation == totalAssets every row', () {
      final series = _series(_mainCloses);
      final rows = simulateBreakout(_cfg(commission: 0.0007), series, series.last.$1);
      for (final r in rows) {
        expect(
          r.cashBalance + r.evaluationAmount,
          closeTo(r.totalAssets, 0.01),
          reason: '${r.date}',
        );
      }
    });

    test('flat-at-end assets reconcile to capital + realized (no fees)', () {
      final series = _series(_mainCloses);
      final rows = simulateBreakout(_cfg(), series, series.last.$1);
      final last = rows.last;
      expect(last.holdingQty, 0);
      expect(
        last.totalAssets,
        closeTo(100000 + (last.realizedPnl ?? 0), 0.01),
      );
    });

    test('deterministic — two runs are identical', () {
      final series = _series(_mainCloses);
      final a = simulateBreakout(_cfg(commission: 0.0007), series, series.last.$1);
      final b = simulateBreakout(_cfg(commission: 0.0007), series, series.last.$1);
      expect(a.length, b.length);
      for (var i = 0; i < a.length; i++) {
        expect(a[i].close, b[i].close);
        expect(a[i].signal, b[i].signal);
        expect(a[i].holdingQty, b[i].holdingQty);
        expect(a[i].stopPrice, b[i].stopPrice);
        expect(a[i].cashBalance, b[i].cashBalance);
        expect(a[i].totalAssets, b[i].totalAssets);
      }
    });
  });

  group('no lookahead', () {
    test('truncated replay matches full replay on the overlap', () {
      final full = _series(_mainCloses);
      final fullRows = simulateBreakout(_cfg(commission: 0.0007), full, full.last.$1);

      // Cut off after idx11 (mid-pyramid) and replay only that prefix.
      const cut = 11;
      final truncated = full.sublist(0, cut + 1);
      final truncRows = simulateBreakout(
        _cfg(commission: 0.0007),
        truncated,
        truncated.last.$1,
      );

      expect(truncRows.length, cut + 1);
      for (var i = 0; i <= cut; i++) {
        expect(truncRows[i].date, fullRows[i].date);
        expect(truncRows[i].close, fullRows[i].close);
        expect(truncRows[i].n, closeTo(fullRows[i].n, 1e-9));
        expect(truncRows[i].signal, fullRows[i].signal);
        expect(truncRows[i].holdingQty, fullRows[i].holdingQty);
        expect(truncRows[i].unitCount, fullRows[i].unitCount);
        expect(truncRows[i].stopPrice, fullRows[i].stopPrice);
        expect(truncRows[i].cashBalance, closeTo(fullRows[i].cashBalance, 1e-9));
        expect(truncRows[i].totalAssets, closeTo(fullRows[i].totalAssets, 1e-9));
      }
    });
  });

  group('buildBreakoutState pending order lines', () {
    test('surfaces the today-signal as a next-day MOC order', () {
      // End the series exactly on a breakout signal bar (idx6).
      final series = _series(_mainCloses.sublist(0, 7));
      final state = buildBreakoutState(_cfg(), series, series.last.$1);

      expect(state.orderLines, hasLength(1));
      final line = state.orderLines.single;
      expect(line.orderType, 'MOC 매수');
      expect(line.qty, 125);
      expect(line.reason, contains('돌파'));
      expect(line.sourceDate, '2026-01-07'); // idx6 date
      expect(state.holdingQty, 0, reason: 'order still pending, not filled');
    });

    test('no order line when the last bar has no signal', () {
      final series = _series(_mainCloses.sublist(0, 6)); // ends on zigzag, flat
      final state = buildBreakoutState(_cfg(), series, series.last.$1);
      expect(state.orderLines, isEmpty);
    });

    test('pyramid preview sizes with fixed position N, matching real fill', () {
      // End exactly on the pyramid signal bar (idx8, close 115). Position holds
      // 1 unit from idx7; positionN is fixed at the entry-bar N (=4), which
      // differs from today's ATR. The preview MUST size with positionN — the
      // same N the real next-day fill uses — not a stop-derived approximation.
      final series = _series(_mainCloses.sublist(0, 9));
      final state = buildBreakoutState(_cfg(), series, series.last.$1);

      final last = state.rows.last;
      expect(last.signal, BreakoutSignal.pyramid);
      expect(last.positionN, closeTo(4.0, 1e-9));
      // 프리뷰가 오늘 N이나 스톱 역산값을 쓰면 이 관계가 깨진다.
      expect(last.n, isNot(closeTo(4.0, 1e-9)));

      expect(state.orderLines, hasLength(1));
      final line = state.orderLines.single;
      expect(line.orderType, 'MOC 매수');
      expect(line.reason, contains('피라미딩'));
      // calcUnitQty(totalAssets=100375, 0.01, 2.0, N=4) = floor(1003.75/8) = 125.
      // (스톱 역산 N=5.5를 쓰면 91주로 어긋난다.)
      expect(line.qty, 125);
    });
  });

  group('BreakoutConfig JSON round-trip', () {
    test('toJson→fromJson은 모든 값을 보존한다', () {
      final cfg = _cfg().copyWith(
        entryChannelDays: 25,
        maxUnits: 5,
        useDualSystem: true,
      );
      final restored = BreakoutConfig.fromJson(cfg.toJson());
      expect(restored.toJson(), cfg.toJson());
    });

    test('정수 필드가 double로 저장돼 있어도 int로 복원된다', () {
      // JSON은 정수를 double(20.0)로 흘려보낼 수 있다. `as int?` 캐스트는 이때
      // 런타임 에러를 냈지만 `(x as num?)?.toInt()`는 안전하게 절삭 복원한다.
      final json = {
        'start_date': '2026-01-02',
        'initial_capital': 10000.0,
        'entry_channel_days': 20.0,
        'exit_channel_days': 10.0,
        'long_entry_channel_days': 55.0,
        'long_exit_channel_days': 20.0,
        'atr_period': 20.0,
        'max_units': 4.0,
      };
      final cfg = BreakoutConfig.fromJson(json);
      expect(cfg.entryChannelDays, 20);
      expect(cfg.exitChannelDays, 10);
      expect(cfg.longEntryChannelDays, 55);
      expect(cfg.longExitChannelDays, 20);
      expect(cfg.atrPeriod, 20);
      expect(cfg.maxUnits, 4);
    });
  });
}
