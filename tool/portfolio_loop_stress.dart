import 'dart:math' as math;
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'portfolio_loop_replay.dart';

/// Hypothetical paths, not forecasts. No future dividend is invented.
List<LoopBar> extendLoopStress(List<LoopBar> observed, String scenario) {
  if (!['up', 'whipsaw', 'crash'].contains(scenario)) {
    throw ArgumentError(scenario);
  }
  final last = observed.last;
  final dates = <DateTime>[];
  for (
    var d = shiftCivilDate(last.date, 1);
    !d.isAfter(DateTime(2026, 12, 31));
    d = shiftCivilDate(d, 1)
  ) {
    if (UsEquityBacktestCalendar.isTradingDay(d)) dates.add(d);
  }
  return [
    ...observed,
    for (var i = 0; i < dates.length; i++)
      LoopBar(
        dates[i],
        cents(
          last.soxl *
              switch (scenario) {
                'up' => math.pow(1.35, (i + 1) / dates.length).toDouble(),
                'crash' =>
                  .65 * math.pow(.55 / .65, i / (dates.length - 1)).toDouble(),
                _ => 1 + .12 * math.sin((i + 1) * math.pi / 4),
              },
        ),
        cents(
          last.qqq *
              switch (scenario) {
                'up' => math.pow(1.10, (i + 1) / dates.length).toDouble(),
                'crash' =>
                  .9 * math.pow(.85 / .9, i / (dates.length - 1)).toDouble(),
                _ => 1 + .04 * math.sin((i + 1) * math.pi / 4),
              },
        ),
        last.sgov,
      ),
  ];
}

Map<String, dynamic> buyHoldSoxl(
  List<LoopBar> bars,
  List<LoopDistribution> distributions,
  LoopScenario c,
) {
  final rows = <Map<String, dynamic>>[];
  final period = bars
      .where((b) => !b.date.isBefore(c.start) && !b.date.isAfter(c.end))
      .toList();
  final qty = (c.capital / (period.first.soxl * (1 + c.commission))).floor();
  final fee = cents(qty * period.first.soxl * c.commission);
  var cash = cents(c.capital - qty * period.first.soxl - fee);
  var receivable = 0.0, peak = c.capital, maxDd = 0.0, income = 0.0;
  final payable = <DateTime, double>{};
  for (final b in period) {
    for (final d in distributions.where(
      (d) =>
          d.symbol == 'SOXL' && d.exDate == b.date && d.exDate.isAfter(c.start),
    )) {
      final amount = cents(qty * d.amount);
      receivable += amount;
      income += amount;
      payable.update(d.payDate, (v) => v + amount, ifAbsent: () => amount);
    }
    for (final date in payable.keys.where((d) => !d.isAfter(b.date)).toList()) {
      final amount = payable.remove(date)!;
      cash += amount;
      receivable -= amount;
    }
    final equity = cents(cash + qty * b.soxl + receivable);
    peak = math.max(peak, equity);
    final dd = 1 - equity / peak;
    maxDd = math.max(maxDd, dd);
    rows.add({
      'date': b.date.toIso8601String().substring(0, 10),
      'equity': equity,
      'drawdown': dd,
      'cash': cash,
      'receivable': receivable,
      'soxlQty': qty,
    });
  }
  final end = rows.last['equity'] as double;
  return {
    'summary': {
      'finalEquity': end,
      'profitUsd': cents(end - c.capital),
      'return': end / c.capital - 1,
      'maxDrawdown': maxDd,
      'feesUsd': fee,
      'grossIncomeUsd': income,
      'markToMarket': true,
    },
    'rows': rows,
  };
}
