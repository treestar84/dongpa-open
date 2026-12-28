import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_timeline.dart';
import 'support/lab_results.dart';

void main() {
  BacktestTimeline timeline(List<EquityPoint> pts, {List<EquityPoint>? hold}) =>
      BacktestTimeline(resultOf(path(pts), benchmark: hold));

  test('includes the first session loss, excludes the reference session', () {
    final data = timeline(
      [point(0, 100), point(2, 90), point(31, 95)],
      hold: [point(0, 100), point(2, 99), point(31, 102)],
    );
    final period = data.months.single;
    expect(data.days.length, 2);
    expect(period.reference.date, point(0, 100).date);
    expect((period.firstIndex, period.lastIndex, period.count), (0, 1, 2));
    expect(period.returnRate, -.05);
    expect(period.depth, .10);
    expect(period.holdRate, .02);
    expect(period.spread, closeTo(-.07, 1e-15));
    expect(data.days.first.dailyReturn, -.1);
    expect(data.days.first.benchmarkReturn, -.01);
    expect(data.days.last.drawdown, .05);
  });

  test(
    'period high starts at preceding close, daily depth uses all-time high',
    () {
      final data = timeline([
        point(-1, 120),
        point(0, 100),
        point(2, 105),
        point(3, 94.5),
      ]);
      expect(data.months.last.reference.equity, 100);
      expect(data.months.last.depth, .10);
      expect(data.months.last.returnRate, -.055);
      expect(data.days.last.drawdown, .2125);
      expect(data.years.single.depth, .2125);
      expect(data.episodes.single.depth, .2125);
      expect(data.episodes.single.belowPeak, 3);
    },
  );

  test('exchange date labels, leap day, year end, DST and empty months', () {
    final days = [
      DateTime.utc(2023, 12, 28),
      DateTime.utc(2023, 12, 29, 23),
      DateTime.utc(2024, 2, 29, 23),
      DateTime.utc(2024, 3, 8, 23),
      DateTime.utc(2024, 3, 11, 23),
      DateTime.utc(2024, 11, 4),
    ];
    final data = timeline([
      for (final (i, d) in days.indexed)
        EquityPoint(date: d, equity: 100.0 + i),
    ]);
    expect(data.months.map((p) => p.count), [1, 1, 2, 1]);
    expect(data.years.map((p) => p.count), [1, 4]);
    expect(data.days.map((d) => d.date), days.skip(1));
    expect(data.months[1].reference.date, days[1]);
    expect(data.years[1].reference.date, days[1]);
    expect(data.months[2].reference.date, days[2]);
    expect(data.episodes, isEmpty);
    expect(data.deepestIndex, isNull);
    expect(data.longestIndex, isNull);
    expect(data.ongoingIndex, isNull);
  });

  test(
    'exact recovery, tied highs and troughs, distinct deepest, longest and current',
    () {
      final data = timeline([
        point(0, 100),
        point(2, 50),
        point(3, 50),
        point(4, 100),
        point(5, 100),
        point(6, 90),
        point(7, 80),
        point(8, 90),
        point(9, 105),
        point(10, 75),
      ]);
      expect(data.episodes.length, 3);
      expect(data.deepestIndex, 0);
      expect(data.longestIndex, 1);
      expect(data.ongoingIndex, 2);
      final a = data.episodes.first,
          b = data.episodes[1],
          c = data.episodes.last;
      expect(
        (a.peak, a.troughIndex, a.recovered, a.belowPeak),
        (point(0, 100).date, 0, point(4, 100).date, 2),
      );
      expect(
        (b.peak, b.troughIndex, b.recovered, b.belowPeak),
        (point(5, 100).date, 5, point(9, 100).date, 3),
      );
      expect(
        (c.peak, c.troughIndex, c.recovered, c.belowPeak),
        (point(9, 100).date, 8, null, 1),
      );
      final tie = timeline([
        point(0, 100),
        point(2, 90),
        point(3, 100),
        point(4, 90),
      ]);
      expect(tie.deepestIndex, 0);
      expect(tie.longestIndex, 0);
      expect(tie.ongoingIndex, 1);
    },
  );

  test(
    'single session, missing benchmark and total loss have explicit availability',
    () {
      final data = timeline([point(0, 100), point(2, 0)], hold: []);
      expect(data.months.single.count, 1);
      expect(data.months.single.returnRate, -1);
      expect(data.months.single.depth, 1);
      expect(data.months.single.holdRate, isNull);
      expect(data.months.single.spread, isNull);
      expect(data.days.single.benchmarkReturn, isNull);
      final flat = timeline([point(0, 100), point(2, 0), point(33, 0)]);
      expect(flat.days.last.dailyReturn, isNull);
      expect(flat.months.last.returnRate, isNull);
      expect(flat.months.last.depth, isNull);
      expect(flat.days.last.drawdown, 1);
      expect(flat.episodes.single.belowPeak, 2);
      expect(() => timeline([point(2, 100), point(2, 90)]), throwsStateError);
    },
  );

  test('reports raw movements and cash, chains only normalized returns', () {
    final pts = [point(0, 100), point(2, 200), point(3, 180), point(33, 198)];
    final raw = path(
      pts,
      flows: [
        BacktestCashFlow(date: pts[1].date, contribution: 45),
        BacktestCashFlow(date: pts[1].date, contribution: 55),
        BacktestCashFlow(date: pts[2].date, withdrawal: 20),
      ],
    );
    final data = BacktestTimeline(
      resultOf(
        raw,
        performance: timeWeightedSeries(raw),
        contributions: 100,
        withdrawals: 20,
      ),
    );
    expect(data.days[0].movement, (deposit: 100.0, withdrawal: 0.0));
    expect(data.days[1].movement, (deposit: 0.0, withdrawal: 20.0));
    expect(data.days.map((d) => d.balance), [200, 180, 198]);
    expect(data.days[1].indexed, 100);
    expect(data.days.first.dailyReturn, 0);
    expect(data.months.first.depth, 0);
    expect(data.months.first.returnRate, 0);
    expect(data.months.last.returnRate, closeTo(.1, 1e-12));
    expect(data.episodes, isEmpty);
  });

  test(
    'reconstructs linked return and agrees with engine over 100 varied histories',
    () {
      final random = Random(1228);
      for (var run = 0; run < 100; run++) {
        final pts = [point(0, 100)];
        final n = run == 99 ? 16000 : random.nextInt(800) + 1;
        for (var i = 1; i <= n; i++) {
          pts.add(point(i * 2, 1 + random.nextInt(200)));
        }
        final data = timeline(pts);
        for (final groups in [data.months, data.years]) {
          var linked = 1.0;
          var next = 0;
          for (final group in groups) {
            expect(group.firstIndex, next);
            expect(group.reference, same(pts[next]));
            linked *= 1 + group.returnRate!;
            next = group.lastIndex + 1;
          }
          expect(next, n);
          expect(linked, closeTo(pts.last.equity / 100, 1e-10));
        }
        final check = summarizeDrawdown(pts);
        final worst = data.deepestIndex, longest = data.longestIndex;
        expect(worst == null ? 0 : data.episodes[worst].depth, check.depth);
        expect(
          longest == null ? 0 : data.episodes[longest].belowPeak,
          check.longestUnderwater,
        );
        expect(
          data.ongoingIndex == null ? 0 : data.episodes.last.belowPeak,
          check.stillUnderwater,
        );
        if (worst != null) {
          final episode = data.episodes[worst];
          expect(episode.peak, check.peak);
          expect(data.days[episode.troughIndex].date, check.trough);
          expect(episode.recovered, check.recovered);
        }
      }
    },
  );
}
