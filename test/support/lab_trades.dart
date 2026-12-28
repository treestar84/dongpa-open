import 'package:trade_bot/domain/backtest/backtest_series.dart';

DateTime march(int day, {int hour = 0}) => DateTime.utc(2026, 3, day, hour);

TradeRecord trade({
  int entry = 2,
  int hour = 0,
  int? exit,
  int? due,
  int qty = 2,
  double price = 40,
  double? soldAt,
  double? pnl,
  int? days,
  String tag = 'SF',
}) => TradeRecord(
  entryDate: march(entry, hour: hour),
  entryPrice: price,
  qty: qty,
  exitDate: exit == null ? null : march(exit),
  exitPrice: soldAt,
  holdingDays: days,
  pnl: pnl,
  scheduledExitDate: due == null ? null : march(due, hour: hour),
  tag: tag,
);

List<TradeRecord> manyTrades(int count) => [
  for (var i = 0; i < count; i++)
    trade(
      entry: 2 + i,
      exit: 3 + i,
      soldAt: 42,
      pnl: 3.98,
      days: 1,
      qty: 10 + i,
      tag: i == 0
          ? 'first SF'
          : i.isEven
          ? 'SF'
          : 'AG',
    ),
];
