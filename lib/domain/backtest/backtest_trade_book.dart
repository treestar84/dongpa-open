import '../../core/date_format.dart';
import '../../core/record_search.dart';
import '../../core/trading_date.dart';
import 'backtest_result_review.dart';
import 'backtest_series.dart';

enum TradeStatus { closed, holding, due, unverified }

enum TradeFilter { all, closed, open, due, unverified }

enum TradeOrder { newest, oldest, highest, lowest }

enum TradeIssue {
  end,
  range,
  dates,
  quantity,
  price,
  incomplete,
  proceeds,
  duration,
}

/// The stable index identifies the input record, even if several fills have
/// exactly the same fields. A missing exit is never a zero-dollar settlement.
class ReviewedTrade {
  const ReviewedTrade._(this.index, this.trade, this.status, [this.issue]);

  final int index;
  final TradeRecord trade;
  final TradeStatus status;
  final TradeIssue? issue;
  bool get isOpen => status == TradeStatus.holding || status == TradeStatus.due;
  double? get realized => status == TradeStatus.closed ? trade.pnl : null;
  int? get holdingDays => status == TradeStatus.closed
      ? calendarDayDifference(trade.exitDate!, trade.entryDate)
      : null;

  factory ReviewedTrade._check(
    int index,
    TradeRecord trade,
    int? start,
    int? end,
  ) {
    ReviewedTrade bad(TradeIssue reason) =>
        ReviewedTrade._(index, trade, TradeStatus.unverified, reason);
    if (end == null || start != null && start > end) return bad(TradeIssue.end);
    final entry = tradingDayKey(trade.entryDate);
    if (entry > end || start != null && entry < start) {
      return bad(TradeIssue.range);
    }
    if (trade.qty <= 0) return bad(TradeIssue.quantity);
    if (!trade.entryPrice.isFinite || trade.entryPrice <= 0) {
      return bad(TradeIssue.price);
    }
    final due = trade.scheduledExitDate;
    if (due != null && tradingDayKey(due) < entry) return bad(TradeIssue.dates);
    final exit = trade.exitDate, price = trade.exitPrice, pnl = trade.pnl;
    if (exit == null) {
      if (price != null || pnl != null || trade.holdingDays != null) {
        return bad(TradeIssue.incomplete);
      }
      return ReviewedTrade._(
        index,
        trade,
        due != null && tradingDayKey(due) <= end
            ? TradeStatus.due
            : TradeStatus.holding,
      );
    }
    final day = tradingDayKey(exit);
    if (day < entry) return bad(TradeIssue.dates);
    if (day > end) return bad(TradeIssue.range);
    if (price == null || pnl == null) return bad(TradeIssue.incomplete);
    if (!price.isFinite || price <= 0) return bad(TradeIssue.price);
    if (!pnl.isFinite) return bad(TradeIssue.proceeds);
    if (trade.holdingDays != null &&
        trade.holdingDays != calendarDayDifference(exit, trade.entryDate)) {
      return bad(TradeIssue.duration);
    }
    return ReviewedTrade._(index, trade, TradeStatus.closed);
  }

  bool _matches(TradeFilter filter, RecordSearch search) {
    final active = switch (filter) {
      TradeFilter.all => true,
      TradeFilter.closed => status == TradeStatus.closed,
      TradeFilter.open => isOpen,
      TradeFilter.due => status == TradeStatus.due,
      TradeFilter.unverified => issue != null,
    };
    if (!active || search.isEmpty) return active;
    return search.matches([
      trade.tag,
      '${trade.qty}주',
      for (final date in [
        trade.entryDate,
        trade.exitDate,
        trade.scheduledExitDate,
      ])
        if (date != null) ...[dateDash(date), dateCompact(date)],
    ]);
  }
}

class BacktestTradeBook {
  BacktestTradeBook(
    List<TradeRecord> trades, {
    DateTime? start,
    required this.end,
  }) {
    final first = start == null ? null : tradingDayKey(start);
    final last = end == null ? null : tradingDayKey(end!);
    final checked = <ReviewedTrade>[];
    var closed = 0, due = 0, invalid = 0;
    for (final (i, trade) in trades.indexed) {
      final row = ReviewedTrade._check(i, trade, first, last);
      checked.add(row);
      switch (row.status) {
        case TradeStatus.closed:
          closed++;
        case TradeStatus.due:
          due++;
        case TradeStatus.unverified:
          invalid++;
        case TradeStatus.holding:
          break;
      }
    }
    rows = List.unmodifiable(checked);
    closedCount = closed;
    dueCount = due;
    unverifiedCount = invalid;
  }

  final DateTime? end;
  late final List<ReviewedTrade> rows;
  late final int closedCount, dueCount, unverifiedCount;
  int get openCount => rows.length - closedCount - unverifiedCount;
  bool matchesSummary(int count) =>
      unverifiedCount == 0 && count == closedCount;

  TradeSelection query({
    String search = '',
    TradeFilter filter = TradeFilter.all,
    TradeOrder order = TradeOrder.newest,
  }) {
    final terms = RecordSearch(search);
    final chosen = <ReviewedTrade>[];
    var closed = 0, uncertain = 0;
    var sum = 0.0, compensation = 0.0;
    for (final row in rows) {
      if (!row._matches(filter, terms)) continue;
      chosen.add(row);
      if (row.issue != null) uncertain++;
      final pnl = row.realized;
      if (pnl == null) continue;
      closed++;
      // Sum the matching *original* sequence with Neumaier compensation so
      // changing the presentation order cannot change the displayed amount.
      final total = sum + pnl;
      compensation += sum.abs() >= pnl.abs()
          ? (sum - total) + pnl
          : (pnl - total) + sum;
      sum = total;
    }
    chosen.sort((a, b) {
      final int diff;
      if (order == TradeOrder.newest || order == TradeOrder.oldest) {
        final day = tradingDayKey(
          a.trade.entryDate,
        ).compareTo(tradingDayKey(b.trade.entryDate));
        diff = order == TradeOrder.newest ? -day : day;
      } else {
        final x = a.realized, y = b.realized;
        if (x == null || y == null) {
          diff = x == y
              ? 0
              : x == null
              ? 1
              : -1;
        } else {
          diff = order == TradeOrder.highest ? y.compareTo(x) : x.compareTo(y);
        }
      }
      return diff != 0 ? diff : a.index.compareTo(b.index);
    });
    final realized = sum + compensation;
    return TradeSelection._(
      List.unmodifiable(chosen),
      closed,
      uncertain,
      closed > 0 && uncertain == 0 && realized.isFinite ? realized : null,
    );
  }
}

class TradeSelection {
  const TradeSelection._(
    this.rows,
    this.closedCount,
    this.unverifiedCount,
    this.realized,
  );
  static const pageSize = 20;
  final List<ReviewedTrade> rows;
  final int closedCount, unverifiedCount;
  final double? realized;
  int get openCount => rows.length - closedCount - unverifiedCount;
  int get pageCount => (rows.length + pageSize - 1) ~/ pageSize;
  Iterable<ReviewedTrade> page(int index) =>
      rows.skip(index * pageSize).take(pageSize);
}
