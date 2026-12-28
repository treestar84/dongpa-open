import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/ledger_review.dart';
import 'support/review_ledger.dart';

void main() {
  test(
    'a known close beyond the cutoff is still a projection after enrichment',
    () {
      final state = reviewSimulation(cutoff: DateTime(2026, 5, 29));
      final review = LedgerReview(state.records);
      final projected = state.records.singleWhere(
        (row) => row.date == '2026-06-01',
      );
      expect(projected.closePrice, 101);
      expect(projected.isProjection, isTrue);
      expect(projected.copyWith(daysHeld: 1).isProjection, isTrue);
      expect(review.last?.date, '2026-05-29');
      expect(review.months.first.label, '2026-05');
      expect(review.projectionCount, 2);
      expect(review.entries.last.kind, LedgerKind.projection);
      expect(review.closed.length, greaterThan(0));
      expect(review.costs.problems, isEmpty);
      expect(review.costs.count, review.closed.length);
    },
  );

  test(
    'June exit belongs to June and its entry season, balance follows the last observation',
    () {
      final ledger = LedgerReview([
        reviewRow('2026-05-20', sold: '2026-06-20', net: 38, assets: 9800),
        reviewRow('2026-06-01', sold: '2026-06-20', net: 0, assets: 11113.63),
        reviewRow('2026-06-02', sold: '2026-06-20', net: -1, season: 2),
        reviewRow('2026-06-30', assets: 11300, bought: false, season: 2),
        reviewRow('2026-07-01', assets: 0, bought: false, projection: true),
      ]);
      expect(ledger.months.map((m) => m.label), ['2026-06', '2026-05']);
      final june = ledger.months.first;
      expect(june.end?.totalAssets, 11300);
      expect(june.end?.date, '2026-06-30');
      expect(june.total.toString(), '37');
      expect([june.wins, june.flats, june.losses], [1, 1, 1]);
      expect(june.entries.length, 3);
      expect(ledger.months.last.entries, isEmpty);
      expect(ledger.seasons.last.total.toString(), '38');
      expect(ledger.seasons.last.end?.date, '2026-06-01');
      expect(ledger.seasons.first.total.toString(), '-1');
    },
  );

  test(
    'invalid exits are visible but never treated as open positions or assigned to the entry month',
    () {
      final ledger = LedgerReview([
        reviewRow('2026-04-01', net: 2),
        reviewRow('2026-04-02', sold: '2026-04-01', net: 1),
        reviewRow('2026-04-03', sold: '2026-04-31', net: 3),
        reviewRow('2026-04-04', sold: '2026-05-01', net: 4),
        reviewRow('2026-04-05', sold: '2026-04-06', net: double.nan),
        reviewRow('2026-04-06', bought: false),
      ]);
      expect(ledger.closed, isEmpty);
      expect(ledger.costs.problems.length, 5);
      expect(ledger.months.single.entries, isEmpty);
      expect(ledger.entries.where((e) => e.kind == LedgerKind.open), isEmpty);
    },
  );

  test('calendar dates and order must be unambiguous before comparison', () {
    for (final date in ['2026-03-01', '2026-03-02', '2026-02-29', 'invalid']) {
      final ledger = LedgerReview([reviewRow('2026-03-02'), reviewRow(date)]);
      expect(ledger.seriesIssue, isNotNull);
      expect(ledger.observations, isEmpty);
      expect(ledger.last, isNull);
    }
    expect(LedgerReview([]).months, isEmpty);
    for (final bad in [double.nan, double.infinity, 0.0, -1.0]) {
      final ledger = LedgerReview([reviewRow('2026-03-02', assets: bad)]);
      expect(ledger.seriesIssue, isNotNull);
      expect(ledger.observations, isEmpty);
      expect(ledger.months.single.end, isNull);
    }
  });
  test(
    'per-lot rounding follows the engine, independently of missing inputs and cancelling differences',
    () {
      final ledger = LedgerReview([
        reviewRow('2026-01-02', sold: '2026-01-13', net: 38.01),
        reviewRow('2026-01-05', sold: '2026-01-13', net: 37.99),
        reviewRow(
          '2026-01-06',
          sold: '2026-01-13',
          net: 0.13,
          buyPrice: 1,
          sellPrice: 1.125,
          soldAmount: 22.5,
          sellFee: 0,
          buyFee: 2.375,
        ),
        reviewRow(
          '2026-01-07',
          sold: '2026-01-13',
          net: -0.13,
          buyPrice: 1,
          sellPrice: 1,
          soldAmount: 20,
          sellFee: 0,
          buyFee: 0.125,
        ),
        reviewRow('2026-01-08', sold: '2026-01-13', net: 38, buyFee: null),
        reviewRow('2026-01-09', sold: '2026-01-13', net: 38, soldAmount: 842),
        reviewRow(
          '2026-01-10',
          sold: '2026-01-13',
          net: 38,
          sellFee: double.infinity,
        ),
        reviewRow('2026-01-12'),
        reviewRow('2026-01-13', bought: false),
      ]);
      final costs = ledger.costs;
      expect(costs.count, 4);
      expect(costs.problems.length, 5);
      expect(costs.mismatches, 2);
      expect(costs.gross.toString(), '82.5');
      expect(costs.buyFees.toString(), '4.1');
      expect(costs.sellFees.toString(), '2.4');
      expect(costs.recalculated.toString(), '76');
      expect(costs.adjustment.toString(), '0');
      expect(costs.difference.toString(), '0');
      expect(ledger.closed.length, 7);
    },
  );

  test(
    'calendar windows use observations, earliest equal lows and first full recovery',
    () {
      final review = LedgerReview([
        reviewRow('2026-02-07', assets: 300),
        reviewRow('2026-02-08', assets: 100),
        reviewRow('2026-02-12', assets: 80),
        reviewRow('2026-02-13', assets: 90),
        reviewRow('2026-02-17', assets: 80),
        reviewRow('2026-02-20', assets: 100),
        reviewRow('2026-03-09', assets: 110),
      ]);
      final month = review.window(30);
      expect(month.rows.length, 6);
      expect(month.peak?.date, '2026-02-08');
      expect(month.trough?.date, '2026-02-12');
      expect(month.recovery?.date, '2026-02-20');
      expect(month.drawdown, closeTo(-.2, .000001));
      final quarter = review.window(90);
      expect(quarter.rows.length, 7);
      expect(quarter.recovery, isNull);
      expect(quarter.peak?.date, '2026-02-07');
      expect(review.window(1).drawdown, 0);
      expect(review.window(1).trough, isNull);
      expect(review.window(18).drawdown, 0);
      expect(LedgerReview([]).window(null).rows, isEmpty);
    },
  );
}
