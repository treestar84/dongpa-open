import '../../core/broker_fields.dart';
import '../../core/date_format.dart';
import '../../core/record_search.dart';
import 'account_fill_window.dart';
import 'account_models.dart';

enum OrderHistoryKind { pending, fills }

enum OrderRowIssue {
  identity,
  side,
  date,
  time,
  original,
  quantity,
  price,
  duplicate,
  reused,
}

typedef _Fields = ({
  String symbol,
  String exchange,
  String orderNo,
  String side,
  String? date,
  String time,
  String original,
  String amount,
  double price,
  PendingOrder? pending,
});

String _normalized(String value) => value.trim().toUpperCase();
String? _identifier(String value) => hasBrokerIdentifier(value) ? value : null;

/// A broker row, not a reconstructed execution. Invalid fields stay absent.
class OrderHistoryRow {
  OrderHistoryRow._({
    required this.index,
    required this.pending,
    required this.symbol,
    required this.exchange,
    required this.orderNo,
    required this.side,
    required this.date,
    required this.time,
    required this.original,
    required this.amount,
    required this.price,
    required this.issues,
  });
  final int index;
  final PendingOrder? pending;
  final String? symbol, exchange, orderNo, side, date, time;
  final int? original, amount;
  final double? price;
  final Set<OrderRowIssue> issues;

  bool matches(RecordSearch terms) => terms.matches([
    symbol,
    exchange,
    orderNo,
    date,
    if (date != null) displayTradingDate(date),
  ]);
}

class OrderHistory {
  OrderHistory.pending(List<PendingOrder> orders, DateTime observedAt)
    : this._(OrderHistoryKind.pending, observedAt, [
        for (final o in orders)
          (
            symbol: o.symbol,
            exchange: o.exchange,
            orderNo: o.orderNo,
            side: o.side,
            date: o.tradingDate,
            time: o.orderTime,
            original: o.qty,
            amount: o.remainingQty,
            price: o.price,
            pending: o,
          ),
      ]);

  OrderHistory.fills(List<FilledOrder> orders, DateTime observedAt)
    : this._(OrderHistoryKind.fills, observedAt, [
        for (final o in orders)
          (
            symbol: o.symbol,
            exchange: o.exchange,
            orderNo: o.orderNo,
            side: o.side,
            date: o.tradingDate,
            time: o.orderTime,
            original: o.ordQty,
            amount: o.filledQty,
            price: o.filledPrice,
            pending: null,
          ),
      ]);

  OrderHistory._(this.kind, DateTime observedAt, List<_Fields> source) {
    if (source.isEmpty) {
      rows = const [];
      return;
    }
    final dates = AccountFillWindow.at(observedAt);
    final byDay = <(String?, String), int>{};
    final byTarget = <(String, String, String), int>{};
    final uncertain = <String>{};
    // Count in the full, unfiltered response. A different side, quantity,
    // venue or page cannot make a duplicated receipt unique.
    for (final o in source) {
      final no = _normalized(o.orderNo);
      final day = brokerDate(o.date);
      if (day == null ||
          day.isAfter(dates.last) ||
          !hasBrokerIdentifier(o.orderNo)) {
        uncertain.add(no);
      }
      byDay.update((o.date, no), (n) => n + 1, ifAbsent: () => 1);
      final target = (_normalized(o.exchange), _normalized(o.symbol), no);
      byTarget.update(target, (n) => n + 1, ifAbsent: () => 1);
    }
    rows = List.unmodifiable(
      source.indexed.map((entry) {
        final (index, o) = entry;
        final no = _normalized(o.orderNo);
        final number = _identifier(o.orderNo);
        final symbol = _identifier(o.symbol),
            exchange = _identifier(o.exchange);
        final day = brokerDate(o.date);
        final date =
            day != null &&
                !day.isAfter(dates.last) &&
                (kind == OrderHistoryKind.pending || dates.includes(day))
            ? o.date
            : null;
        final time = brokerClockLabel(o.time);
        final original = exactShares(o.original), n = exactShares(o.amount);
        final amount = n != null && original != null && n <= original
            ? n
            : null;
        final side = o.side == 'buy' || o.side == 'sell' ? o.side : null;
        final price = o.price.isFinite && o.price > 0 ? o.price : null;
        final duplicate =
            byDay[(o.date, no)]! > 1 ||
            (number != null && date != null && uncertain.contains(no));
        final target = (_normalized(o.exchange), _normalized(o.symbol), no);
        return OrderHistoryRow._(
          index: index,
          pending: o.pending,
          symbol: symbol,
          exchange: exchange,
          orderNo: number,
          side: side,
          date: date,
          time: time,
          original: original,
          amount: amount,
          price: price,
          issues: Set.unmodifiable({
            if (symbol == null || exchange == null || number == null)
              OrderRowIssue.identity,
            if (side == null) OrderRowIssue.side,
            if (date == null) OrderRowIssue.date,
            if (time == null) OrderRowIssue.time,
            if (original == null) OrderRowIssue.original,
            if (amount == null) OrderRowIssue.quantity,
            if (price == null) OrderRowIssue.price,
            if (duplicate)
              OrderRowIssue.duplicate
            else if (kind == OrderHistoryKind.pending && byTarget[target]! > 1)
              OrderRowIssue.reused,
          }),
        );
      }),
    );
  }

  final OrderHistoryKind kind;
  late final List<OrderHistoryRow> rows;

  List<OrderHistoryRow> select({
    String query = '',
    String? side,
    bool issuesOnly = false,
  }) {
    final terms = RecordSearch(query);
    return rows
        .where(
          (r) =>
              (side == null || r.side == side) &&
              (!issuesOnly || r.issues.isNotEmpty) &&
              r.matches(terms),
        )
        .toList(growable: false);
  }

  /// Sum quantities only within one verified instrument and side, with no
  /// inferred netting or calculation from a partial or historical snapshot.
  static int? total(List<OrderHistoryRow> selected, {required bool current}) {
    if (!current || selected.isEmpty) return null;
    final first = selected.first;
    if (selected.any(
      (r) =>
          r.issues.isNotEmpty ||
          r.side != first.side ||
          r.symbol != first.symbol ||
          r.exchange != first.exchange ||
          (r.pending == null) != (first.pending == null),
    )) {
      return null;
    }
    return sumShares(selected.map((r) => r.amount));
  }
}
