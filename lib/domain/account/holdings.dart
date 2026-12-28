import 'package:decimal/decimal.dart';

import '../../core/broker_fields.dart';
import '../../core/record_search.dart';
import 'account_models.dart';

enum HoldingSort { broker, symbol, valuation, profit }

enum AllocationIssue {
  stale,
  empty,
  total,
  identity,
  duplicate,
  currency,
  quantity,
  amount,
  mismatch,
  tooSmall,
  relativeMismatch,
}

final _amount = RegExp(
  r'^[+-]?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?$',
);
final _cent = Decimal.parse('0.01');
final _halfCent = Decimal.parse('0.005');
// Half of the displayed 0.1 percentage point, expressed without division.
final _relativeLimitFactor = Decimal.fromInt(2000);

/// Compare the decimal supplied by the broker, not rounded sums of doubles.
/// Cross-check with the typed balance so that the displayed and summed amounts
/// cannot refer to two different fields.
Decimal? _decimal(String? text, double? mapped) {
  if (mapped == null || !mapped.isFinite || text == null || text.length > 64) {
    return null;
  }
  final value = text.trim();
  if (!_amount.hasMatch(value)) return null;
  final digits = value.replaceAll(',', '');
  if (double.tryParse(digits) != mapped) return null;
  return Decimal.tryParse(
    digits.startsWith('+') ? digits.substring(1) : digits,
  );
}

String? _identifier(String? raw) {
  final value = raw?.trim().toUpperCase();
  if (!hasBrokerIdentifier(value) ||
      const {'-', 'N/A', 'NULL', 'UNKNOWN'}.contains(value)) {
    return null;
  }
  return value;
}

// Quote and order responses may use different names for one US exchange.
// Use the canonical name for display and deduplication only.
String? _market(String? raw) => switch (_identifier(raw)) {
  'NAS' || 'NASDAQ' => 'NASD',
  'NYS' => 'NYSE',
  'AMS' || 'ASE' => 'AMEX',
  final name => name,
};

class Holding {
  Holding._(this.index, this.position, PositionReport report)
    : symbol = _identifier(position.symbol),
      exchange = _market(report.exchange),
      currency = _identifier(report.currency),
      shares = exactShares(report.qty),
      orderable = exactShares(report.orderableQty, allowZero: true),
      hasOrderable = report.orderableQty != null,
      average = _nonNegative(report.avgPrice, position.avgPrice),
      current = _nonNegative(report.currentPrice, position.currentPrice),
      hasCurrent = report.currentPrice != null,
      valuation = _nonNegative(report.evalUsd, position.evalUsd),
      profit = _decimal(report.pnlUsd, position.pnlUsd);

  factory Holding._from(int index, Position p) => Holding._(
    index,
    p,
    p.report ??
        PositionReport(
          currency: p.currency,
          exchange: p.exchange,
          qty: p.qty,
          orderableQty: p.orderableQty,
          avgPrice: p.avgPrice.toString(),
          evalUsd: p.evalUsd.toString(),
          pnlUsd: p.pnlUsd.toString(),
          currentPrice: p.currentPrice?.toString(),
        ),
  );

  static Decimal? _nonNegative(String? text, double? value) {
    final number = _decimal(text, value);
    return number != null && number >= Decimal.zero ? number : null;
  }

  final int index;
  final Position position;
  final String? symbol, exchange, currency;
  final int? shares, orderable;
  final bool hasOrderable, hasCurrent;
  final Decimal? average, current, valuation, profit;

  bool get usd => currency == 'USD';
  bool get validQuantity =>
      shares != null &&
      (!hasOrderable || orderable != null && orderable! <= shares!);
  bool get validAmounts =>
      average != null &&
      valuation != null &&
      profit != null &&
      (!hasCurrent || current != null);

  double? get profitPercent {
    if (profit == null ||
        shares == null ||
        average == null ||
        average == Decimal.zero) {
      return null;
    }
    final value = position.pnlPct;
    return value.isFinite ? value : null;
  }
}

/// Allocation evidence always describes the whole broker statement. Searching,
/// sorting and pagination are applied only after the proof is complete.
class Holdings {
  Holdings(AccountBalance balance, {required bool current})
    : total = _decimal(balance.reportedStockTotalUsd, balance.totalEvalUsd),
      rows = List.unmodifiable([
        for (final (i, p) in balance.positions.indexed) Holding._from(i, p),
      ]) {
    issue = _check(current);
    if (issue == null) {
      largest = rows.reduce((a, b) => a.valuation! >= b.valuation! ? a : b);
    } else {
      largest = null;
    }
  }

  final Decimal? total;
  final List<Holding> rows;
  late final AllocationIssue? issue;
  late final Holding? largest;
  late final Decimal _verifiedSum;

  bool get differsFromReported => issue == null && _verifiedSum != total;

  AllocationIssue? _check(bool current) {
    if (!current) return AllocationIssue.stale;
    if (rows.isEmpty) return AllocationIssue.empty;
    final denominator = total;
    if (denominator == null || denominator <= Decimal.zero) {
      return AllocationIssue.total;
    }
    final seen = <(String, String)>{};
    var sum = Decimal.zero;
    for (final row in rows) {
      if (row.exchange == null || row.symbol == null) {
        return AllocationIssue.identity;
      }
      if (!seen.add((row.exchange!, row.symbol!))) {
        return AllocationIssue.duplicate;
      }
      if (!row.usd) return AllocationIssue.currency;
      if (!row.validQuantity) return AllocationIssue.quantity;
      if (!row.validAmounts) return AllocationIssue.amount;
      if (row.valuation! > denominator) return AllocationIssue.mismatch;
      sum += row.valuation!;
    }
    final gap = (sum - denominator).abs();
    if (sum <= Decimal.zero || gap >= _cent) {
      return AllocationIssue.mismatch;
    }
    if (sum < _halfCent || denominator < _halfCent) {
      return AllocationIssue.tooSmall;
    }
    if (gap * _relativeLimitFactor >= denominator) {
      return AllocationIssue.relativeMismatch;
    }
    // The supplied total is independent evidence. Only the full, reconciled
    // sum is a denominator that makes all unrounded fractions add up to one.
    _verifiedSum = sum;
    return null;
  }

  double? share(Holding row) {
    if (issue != null ||
        row.index >= rows.length ||
        !identical(rows[row.index], row)) {
      return null;
    }
    return (row.valuation! / _verifiedSum).toDouble();
  }

  List<Holding> select(String query, HoldingSort sort) {
    final search = RecordSearch(query);
    final visible = rows
        .where(
          (r) => search.matches([
            r.symbol,
            r.exchange,
            r.position.report?.exchange ?? r.position.exchange,
            r.position.name,
          ]),
        )
        .toList();
    if (sort != HoldingSort.broker) {
      visible.sort((a, b) {
        final result = switch (sort) {
          HoldingSort.symbol => _compare(a.symbol, b.symbol),
          HoldingSort.valuation => _compare(
            a.usd ? a.valuation : null,
            b.usd ? b.valuation : null,
            descending: true,
          ),
          HoldingSort.profit => _compare(
            a.usd ? a.profit : null,
            b.usd ? b.profit : null,
            descending: true,
          ),
          HoldingSort.broker => 0,
        };
        return result == 0 ? a.index.compareTo(b.index) : result;
      });
    }
    return visible;
  }

  static int _compare<T extends Comparable<T>>(
    T? a,
    T? b, {
    bool descending = false,
  }) {
    if (a == null) return b == null ? 0 : 1;
    if (b == null) return -1;
    return descending ? b.compareTo(a) : a.compareTo(b);
  }
}
