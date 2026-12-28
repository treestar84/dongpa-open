import '../../core/broker_fields.dart';
import '../account/account_models.dart';
import 'order_lifecycle.dart';

/// The broker cancel API carries no trading date. A date is still required
/// evidence, but it cannot disambiguate two possible transmission targets.
typedef CancellationTarget = (String, String, String);

String _candidate(String? value) => (value ?? '').trim().toUpperCase();
CancellationTarget cancellationTarget(PendingOrder order) => (
  _candidate(order.exchange),
  _candidate(order.symbol),
  _candidate(order.orderNo),
);

bool validPendingFields(PendingOrder order, {bool mockWithoutDate = false}) {
  final qty = exactShares(order.qty);
  final remaining = exactShares(order.remainingQty);
  return hasBrokerIdentifier(order.orderNo) &&
      hasBrokerIdentifier(order.exchange) &&
      hasBrokerIdentifier(order.symbol) &&
      (order.side == 'buy' || order.side == 'sell') &&
      (brokerDate(order.tradingDate) != null ||
          (mockWithoutDate && order.tradingDate == null)) &&
      (order.orderTime.isEmpty || brokerClockLabel(order.orderTime) != null) &&
      qty != null &&
      remaining != null &&
      remaining <= qty &&
      order.price.isFinite &&
      order.price >= 0;
}

/// Normalized strings are only used to *reject* potential collisions. A
/// candidate must then match the original, including its unmodified strings.
PendingOrder? uniquePending(
  Iterable<PendingOrder> source,
  PendingOrder original, {
  bool mockWithoutDate = false,
}) {
  if (!validPendingFields(original, mockWithoutDate: mockWithoutDate)) {
    return null;
  }
  PendingOrder? found;
  final target = cancellationTarget(original);
  for (final row in source) {
    final key = cancellationTarget(row);
    if (!hasBrokerIdentifier(row.orderNo) &&
        (key.$1 == target.$1 || !hasBrokerIdentifier(row.exchange)) &&
        (key.$2 == target.$2 || !hasBrokerIdentifier(row.symbol))) {
      return null;
    }
    if (key.$3 != target.$3) continue;
    if (!hasBrokerIdentifier(row.symbol) ||
        !hasBrokerIdentifier(row.exchange) ||
        (brokerDate(row.tradingDate) == null &&
            !(mockWithoutDate && row.tradingDate == null))) {
      return null;
    }
    if (key != target) continue;
    if (found != null) return null;
    found = row;
  }
  if (found == null ||
      !validPendingFields(found, mockWithoutDate: mockWithoutDate) ||
      found.orderNo != original.orderNo ||
      found.symbol != original.symbol ||
      found.exchange != original.exchange ||
      found.side != original.side ||
      (found.tradingDate != original.tradingDate &&
          !(mockWithoutDate && found.tradingDate == null)) ||
      exactShares(found.qty) != exactShares(original.qty) ||
      found.price != original.price ||
      exactShares(found.remainingQty)! > exactShares(original.remainingQty)!) {
    return null;
  }
  return found;
}

/// An untracked order is only allowed in the existing explicitly confirmed
/// strategy flow. The account screen always needs a unique open owner.
({bool safe, TrackedOrder? owner}) pendingOwnership(
  Iterable<TrackedOrder> orders,
  PendingOrder target,
) {
  const blocked = (safe: false, owner: null);
  final key = cancellationTarget(target);
  TrackedOrder? match;
  for (final order in orders) {
    if (order.phase != OrderPhase.submitted &&
        order.phase != OrderPhase.partiallyFilled) {
      continue;
    }
    if (_candidate(order.orderNo) != key.$3) continue;
    if (!hasBrokerIdentifier(order.exchange) ||
        !hasBrokerIdentifier(order.symbol) ||
        brokerDate(order.recordedTradingDate) == null) {
      return blocked;
    }
    if (_candidate(order.exchange) != key.$1 ||
        _candidate(order.symbol) != key.$2) {
      continue;
    }
    if (match != null) return blocked;
    match = order;
  }
  if (match == null) return (safe: true, owner: null);
  if (match.orderNo != target.orderNo ||
      match.exchange != target.exchange ||
      match.symbol != target.symbol ||
      match.recordedTradingDate != target.tradingDate ||
      match.side.name != target.side ||
      match.qty != exactShares(target.qty) ||
      match.price != target.price ||
      (match.price == 0 && match.method != 'MOC')) {
    return blocked;
  }
  return (safe: true, owner: match);
}
