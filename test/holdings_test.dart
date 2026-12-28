import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/account/holdings.dart';

Position stock({
  String ticker = 'SOXL',
  String? name,
  String venue = 'AMEX',
  String qty = '5',
  String? available,
  String currency = 'USD',
  double? price,
  double average = 18,
  double value = 100,
  double profit = -10,
  PositionReport? report,
}) => Position(
  name: name,
  symbol: ticker,
  exchange: venue,
  currency: currency,
  qty: qty,
  orderableQty: available,
  avgPrice: average,
  currentPrice: price,
  evalUsd: value,
  pnlUsd: profit,
  report: report,
);

Holdings holdings(
  List<Position> positions, {
  String? total = '100',
  double? mapped,
  bool current = true,
}) => Holdings(
  AccountBalance(
    totalEvalUsd:
        mapped ?? double.tryParse(total?.replaceAll(',', '') ?? '') ?? 100,
    reportedStockTotalUsd: total,
    cashUsd: 12000,
    rpAmountKrw: 2000000,
    totalAssetsUsd: 67900,
    unrealizedPnlUsd: 0,
    positions: positions,
  ),
  current: current,
);

PositionReport raw(
  String? evaluation, {
  String? pnl = '-10',
  String? venue = 'AMEX',
  String? currency = 'USD',
}) => PositionReport(
  exchange: venue,
  currency: currency,
  qty: '5',
  orderableQty: null,
  avgPrice: '18',
  evalUsd: evaluation,
  pnlUsd: pnl,
);

void main() {
  test('quote and order exchange aliases collapse only for display checks', () {
    for (final (alias, market) in [
      ('NAS', 'NASD'),
      ('Nasdaq', 'NASD'),
      (' NYS ', 'NYSE'),
      ('AMS', 'AMEX'),
      ('ase', 'AMEX'),
    ]) {
      final row = stock(venue: alias, value: 50);
      final list = holdings([row, stock(venue: market, value: 50)]);
      expect(list.issue, AllocationIssue.duplicate);
      expect(list.rows.first.exchange, market);
      expect(row.exchange, alias);
      expect(list.select(alias, HoldingSort.symbol), contains(list.rows.first));
      expect(list.select(market, HoldingSort.symbol), hasLength(2));
    }
  });
  test(
    'no positions, expired and partial observations cannot certify weights',
    () {
      expect(holdings([]).issue, AllocationIssue.empty);
      final old = holdings([stock()], current: false);
      expect(old.issue, AllocationIssue.stale);
      expect(old.share(old.rows.first), isNull);
      expect(old.largest, isNull);
    },
  );
  test(
    'stock denominator excludes cash, RP and account totals, including during search',
    () {
      final view = holdings([
        stock(value: 40, name: '첫 번째 주식', available: '0', qty: '005.00'),
        stock(venue: 'NYSE', value: 60, available: '5.0'),
      ]);
      expect(view.issue, isNull);
      expect(view.largest!.exchange, 'NYSE');
      expect(view.rows.first.orderable, 0);
      expect(view.rows.last.orderable, 5);
      final result = view.select('  첫  ameX soXl ', HoldingSort.profit);
      expect(view.share(result.single), 0.4);
      expect(view.share(view.largest!), 0.6);
      expect(view.select('missing', HoldingSort.broker), isEmpty);
      expect(view.share(holdings([stock()]).rows.first), isNull);
      expect(view.rows.first.profitPercent, closeTo(-11.1111, 0.001));
    },
  );
  test(
    'sort is stable, uses signed PNL and puts unavailable values after losses',
    () {
      final view = holdings([
        stock(ticker: 'C', value: 45, profit: -20),
        stock(ticker: 'B', value: 10, profit: 2),
        stock(ticker: 'A', value: 45, profit: -3),
        stock(ticker: 'D', value: 500, currency: 'CAD', profit: 40),
        stock(ticker: ' ', value: double.nan, profit: double.infinity),
      ]);
      List<int> indices(HoldingSort sort) =>
          view.select('', sort).map((r) => r.index).toList();
      expect(indices(HoldingSort.profit), [1, 2, 0, 3, 4]);
      expect(indices(HoldingSort.valuation), [0, 2, 1, 3, 4]);
      expect(indices(HoldingSort.symbol), [2, 1, 0, 3, 4]);
      expect(indices(HoldingSort.broker), [0, 1, 2, 3, 4]);
      expect(
        holdings(
          view.rows.take(3).map((r) => r.position).toList(),
        ).largest!.index,
        0,
      );
    },
  );
  test('only a positive, explicit, matching stock total is accepted', () {
    for (final text in [
      null,
      '',
      '0',
      '-100',
      'NaN',
      '1e2',
      '1,00',
      'Infinity',
      '0x64',
      '100' * 22,
    ]) {
      expect(
        holdings([stock()], total: text).issue,
        AllocationIssue.total,
        reason: text,
      );
    }
    expect(holdings([stock()], mapped: 99).issue, AllocationIssue.total);
    expect(holdings([stock(value: 1000)], total: '1,000.00').issue, isNull);
    expect(
      holdings([stock(value: 0)], total: '0.001').issue,
      AllocationIssue.mismatch,
    );
  });
  test(
    'strict cent boundary uses decimal source precision even where doubles collapse',
    () {
      List<Position> pieces(double other) => [
        stock(value: 0.1),
        stock(ticker: 'B', value: other),
      ];
      expect(holdings(pieces(0.2), total: '0.3').issue, isNull);
      expect(
        holdings(pieces(0.21), total: '0.3').issue,
        AllocationIssue.mismatch,
      );
      expect(
        holdings(pieces(0.19), total: '0.3').issue,
        AllocationIssue.mismatch,
      );
      expect(
        holdings(pieces(0.2099), total: '0.3').issue,
        AllocationIssue.relativeMismatch,
      );
      expect(holdings([stock(value: 100.001)]).issue, AllocationIssue.mismatch);
      final position = stock(value: 1e15, report: raw('1000000000000000.00'));
      expect(
        holdings([position], total: '1000000000000000.01').issue,
        AllocationIssue.mismatch,
      );
      expect(holdings([position], total: '1000000000000000.009').issue, isNull);
      expect(
        holdings([position], total: '999999999999999.999').issue,
        AllocationIssue.mismatch,
      );
    },
  );
  test('tiny balances use both exact amounts and the display precision', () {
    Holdings book(double first, double second, String total) => holdings([
      stock(value: first),
      stock(ticker: 'B', value: second),
    ], total: total);
    for (final view in [
      book(0.002, 0.002, '0.004'),
      book(0.0025, 0.0025, '0.004999'),
      book(0.002499, 0.0025, '0.005'),
    ]) {
      expect(view.issue, AllocationIssue.tooSmall);
      expect(view.share(view.rows.first), isNull);
    }
    final floor = book(0.0025, 0.0025, '0.005');
    expect(floor.issue, isNull);
    expect(floor.share(floor.rows.first), 0.5);
    for (final view in [
      book(0.009, 0.009, '0.01'),
      book(0.01, 0.001, '0.02'),
      book(5, 5.005, '10'),
      book(5, 4.995, '10'),
    ]) {
      expect(view.issue, AllocationIssue.relativeMismatch);
      expect(view.largest, isNull);
      expect(view.share(view.rows.first), isNull);
    }
    for (final b in [4.995001, 5.004999]) {
      final view = book(5, b, '10');
      expect(view.issue, isNull);
      expect(view.differsFromReported, isTrue);
      final filtered = view.select('SOXL', HoldingSort.valuation);
      expect(view.share(filtered.single), closeTo(5 / (5 + b), 1e-12));
    }
  });
  test(
    'decimal weights match an independent integer grid before display rounding',
    () {
      var observations = 0;
      var certified = 0;
      var withinCent = 0;
      var pastThreshold = 0;
      var atThreshold = 0;
      for (final cents in [
        1,
        2,
        3,
        10,
        20,
        50,
        100,
        200,
        500,
        1000,
        1500,
        1999,
        2000,
        2001,
        10000,
        100000,
        1000000,
      ]) {
        final reported = cents * 100;
        for (var delta = -109; delta <= 109; delta++) {
          final amount = reported + delta;
          if (amount <= 0) continue;
          observations++;
          final a = amount ~/ 2;
          final b = amount - a;
          final view = holdings([
            stock(value: a / 10000),
            stock(ticker: 'B', value: b / 10000),
          ], total: (cents / 100).toString());
          final original = b <= reported && delta.abs() < 100;
          // Use integer ten-thousandths of a dollar throughout. Even one
          // binary rounding error can move a boundary case to the wrong side.
          if (original) {
            withinCent++;
            if (delta.abs() * 2000 > reported) pastThreshold++;
            if (delta.abs() * 2000 == reported) atThreshold++;
          }
          final eligible =
              original && amount >= 50 && delta.abs() * 2000 < reported;
          expect(
            view.issue == null,
            eligible,
            reason: 'reported=$reported, delta=$delta',
          );
          if (!eligible) {
            expect(view.share(view.rows.first), isNull);
            continue;
          }
          certified++;
          final weights = view.rows.map((row) => view.share(row)!).toList();
          expect(weights.first, closeTo(a / amount, 1e-12));
          expect(weights.last, closeTo(b / amount, 1e-12));
          expect(weights.first + weights.last, closeTo(1, 1e-12));
          expect(view.differsFromReported, delta != 0);
        }
      }
      expect(observations, 3713);
      expect(withinCent, 3383);
      expect(pastThreshold, 1842);
      expect(atThreshold, 12);
      expect(certified, 1529);
    },
  );
  test('zero, missing and malformed quantities or currency are distinct', () {
    for (final text in [
      '0.01',
      '-1',
      '+2',
      '1e0',
      ' 5',
      '6',
      '9007199254740992',
      '0xF',
      '',
    ]) {
      expect(
        holdings([stock(available: text)]).issue,
        AllocationIssue.quantity,
        reason: text,
      );
    }
    for (final text in ['0', '-1', '+5', '1.2', '9007199254740992', '0xF']) {
      expect(
        holdings([stock(qty: text)]).issue,
        AllocationIssue.quantity,
        reason: text,
      );
    }
    final valid = holdings([stock()]);
    expect(valid.issue, isNull);
    expect(valid.rows.single.hasOrderable, isFalse);
    expect(valid.share(valid.rows.single), 1);
    expect(holdings([stock(currency: 'KRW')]).issue, AllocationIssue.currency);
    expect(
      holdings([stock(report: raw('100', currency: null))]).issue,
      AllocationIssue.currency,
    );
    expect(
      holdings([stock(report: raw('100', venue: null))]).issue,
      AllocationIssue.identity,
    );
    expect(holdings([stock(venue: '  ')]).issue, AllocationIssue.identity);
    expect(holdings([stock(ticker: '0')]).issue, AllocationIssue.identity);
    expect(
      holdings([
        stock(value: 50),
        stock(value: 50, ticker: 'soXL ', venue: 'Amex '),
      ]).issue,
      AllocationIssue.duplicate,
    );
  });
  test(
    'missing money, bad formats and nonfinite prices suppress the entire allocation',
    () {
      for (final position in [
        stock(average: -0.01),
        stock(price: double.infinity),
        stock(value: -1),
        stock(value: double.nan),
        stock(profit: double.infinity),
        stock(report: raw(null)),
        stock(report: raw('100', pnl: null)),
        stock(report: raw('1,00')),
        stock(report: raw('1e2')),
        stock(report: raw('99')),
        stock(report: raw('100', pnl: '1')),
      ]) {
        final invalid = holdings([position]);
        expect(invalid.issue, AllocationIssue.amount);
        expect(invalid.share(invalid.rows.single), isNull);
      }
      expect(holdings([stock(average: 0)]).rows.single.profitPercent, isNull);
      expect(holdings([stock(report: raw('+100.00'))]).issue, isNull);
    },
  );
}
