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
      expect(holdings(pieces(0.2099), total: '0.3').issue, isNull);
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
