import '../../core/broker_fields.dart';
import '../orders/order_lifecycle.dart';
import 'account_fill_window.dart';
import 'account_models.dart';

enum OperatingReview {
  incomplete,
  invalidCheckpoint,
  outsideWindow,
  futureCheckpoint,
  unknownFillDate,
  laterFill,
  invalidHoldings,
  invalidPendingQuantity,
  reducedRemaining,
  partialJournal,
}

enum ReceiptStatus {
  invalid,
  ambiguous,
  localOnly,
  brokerOnly,
  conflict,
  partial,
  matched,
}

enum ReceiptConflict { venue, side, quantity, price, remaining }

/// Keep all candidates in an ambiguous group. Choosing a pair by amount
/// would conceal a reused receipt number. Never write these findings back.
class ReceiptEvidence {
  ReceiptEvidence._(
    this.status,
    List<TrackedOrder> local,
    List<PendingOrder> pending, [
    Set<ReceiptConflict> conflicts = const {},
  ]) : local = List.unmodifiable(local),
       pending = List.unmodifiable(pending),
       conflicts = Set.unmodifiable(conflicts);

  final ReceiptStatus status;
  final List<TrackedOrder> local;
  final List<PendingOrder> pending;
  final Set<ReceiptConflict> conflicts;

  bool get identified =>
      status == ReceiptStatus.matched || status == ReceiptStatus.partial;
}

class OperatingEvidence {
  OperatingEvidence({
    required this.window,
    required this.lotQty,
    required this.outsideQty,
    required this.brokerQty,
    required this.laterFillCount,
    required this.unknownDateCount,
    required Set<OperatingReview> review,
    required List<ReceiptEvidence> receipts,
  }) : review = Set.unmodifiable(review),
       receipts = List.unmodifiable(receipts);

  final AccountFillWindow window;
  final int? lotQty, outsideQty, brokerQty;
  final int laterFillCount, unknownDateCount;
  final Set<OperatingReview> review;
  final List<ReceiptEvidence> receipts;
}

typedef _Candidates = ({List<TrackedOrder> local, List<PendingOrder> broker});

/// Count identities before comparing attributes. A group of two on either
/// side is never reduced by matching quantities, directions or prices.
List<ReceiptEvidence> compareOperatingReceipts(
  Iterable<TrackedOrder> submitted,
  Iterable<PendingOrder> pending,
  AccountFillWindow window,
) {
  final groups = <(String, String), _Candidates>{};
  final rows = <ReceiptEvidence>[];
  _Candidates? candidates(String? number, String? date) {
    final day = brokerDate(date);
    if (!hasBrokerIdentifier(number) ||
        day == null ||
        day.isAfter(window.last)) {
      return null;
    }
    return groups.putIfAbsent((number!, date!), () => (local: [], broker: []));
  }

  for (final order in submitted) {
    final group = candidates(order.orderNo, order.recordedTradingDate);
    if (group == null) {
      rows.add(ReceiptEvidence._(ReceiptStatus.invalid, [order], []));
    } else {
      group.local.add(order);
    }
  }
  for (final item in pending) {
    final group = candidates(item.orderNo, item.tradingDate);
    if (group == null) {
      rows.add(ReceiptEvidence._(ReceiptStatus.invalid, [], [item]));
    } else {
      group.broker.add(item);
    }
  }
  for (final group in groups.values) {
    final local = group.local, broker = group.broker;
    if (local.length > 1 || broker.length > 1) {
      rows.add(ReceiptEvidence._(ReceiptStatus.ambiguous, local, broker));
    } else if (local.isEmpty) {
      rows.add(ReceiptEvidence._(ReceiptStatus.brokerOnly, local, broker));
    } else if (broker.isEmpty) {
      rows.add(ReceiptEvidence._(ReceiptStatus.localOnly, local, broker));
    } else {
      final order = local.single, row = broker.single;
      final remaining = exactShares(row.remainingQty);
      final conflicts = <ReceiptConflict>{
        if (!hasBrokerIdentifier(row.exchange) ||
            row.exchange != order.exchange)
          ReceiptConflict.venue,
        if (row.side != order.side.name) ReceiptConflict.side,
        if (exactShares(row.qty) != order.qty) ReceiptConflict.quantity,
        if (!row.price.isFinite ||
            !order.price.isFinite ||
            row.price < 0 ||
            order.price < 0 ||
            ((row.price == 0 || order.price == 0) && order.method != 'MOC') ||
            (row.price - order.price).abs() >= .000001)
          ReceiptConflict.price,
        if (remaining == null || remaining > order.qty)
          ReceiptConflict.remaining,
      };
      final status = conflicts.isNotEmpty
          ? ReceiptStatus.conflict
          : remaining! < order.qty || order.phase == OrderPhase.partiallyFilled
          ? ReceiptStatus.partial
          : ReceiptStatus.matched;
      rows.add(ReceiptEvidence._(status, local, broker, conflicts));
    }
  }
  rows.sort((a, b) {
    final status = a.status.index.compareTo(b.status.index);
    if (status != 0) return status;
    String key(ReceiptEvidence row) =>
        row.local.firstOrNull?.id ?? row.pending.first.orderNo;
    return key(a).compareTo(key(b));
  });
  return rows;
}
