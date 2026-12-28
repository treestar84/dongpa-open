import '../../domain/account/account_models.dart';
import '../../core/broker_fields.dart';
import '../../domain/account/account_evidence.dart';
import '../../domain/account/account_fill_window.dart';
import '../../domain/account/operating_evidence.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import '../../domain/orders/order_lifecycle.dart';

class DongpaAccountReconciliation {
  const DongpaAccountReconciliation({
    required this.localHoldingQty,
    required this.accountHoldingQty,
    required this.holdingQtyDiff,
    required this.localOrderCount,
    required this.accountPendingOrderCount,
    required this.matchedOrderCount,
    required this.pendingOrderDiff,
    required this.assetDiff,
    this.holdingComparisonAvailable = true,
    this.executionReviewRequired = false,
    this.assetsCompared = true,
    this.basisAsOf,
    this.evidence,
  });

  final int localHoldingQty;
  final int accountHoldingQty;
  final int holdingQtyDiff;
  final int localOrderCount;
  final int accountPendingOrderCount;
  final int matchedOrderCount;
  final int pendingOrderDiff;
  final double assetDiff;
  final bool holdingComparisonAvailable;
  final bool executionReviewRequired;
  final bool assetsCompared;
  final String? basisAsOf;
  final OperatingEvidence? evidence;

  bool get holdingQtyMatched =>
      holdingComparisonAvailable && holdingQtyDiff == 0;

  bool get pendingOrdersMatched =>
      pendingOrderDiff == 0 && matchedOrderCount == localOrderCount;

  bool get assetsMatched => assetDiff.abs() < 0.01;

  bool get hasMismatch =>
      executionReviewRequired ||
      (holdingComparisonAvailable && !holdingQtyMatched) ||
      !pendingOrdersMatched ||
      (assetsCompared && !assetsMatched);
}

/// Simulation comparison only. Do not use this as a real-account order gate.
DongpaAccountReconciliation reconcileDongpaAccount({
  required DongpaState state,
  required AccountSnapshot snapshot,
}) {
  final soxlPosition = _findSoxlPosition(snapshot.balance.positions);
  final accountQty = _parseQty(soxlPosition?.qty) ?? 0;
  final localSoxlOrders = state.orderLines
      .where((line) => line.qty > 0)
      .toList(growable: false);
  final accountSoxlPending = snapshot.pendingOrders
      .where((order) => order.symbol.toUpperCase() == 'SOXL')
      .toList(growable: false);
  final matchedOrders = _countMatchedOrders(
    localSoxlOrders,
    accountSoxlPending,
  );

  return DongpaAccountReconciliation(
    localHoldingQty: state.holdingQty,
    accountHoldingQty: accountQty,
    holdingQtyDiff: accountQty - state.holdingQty,
    localOrderCount: localSoxlOrders.length,
    accountPendingOrderCount: accountSoxlPending.length,
    matchedOrderCount: matchedOrders,
    pendingOrderDiff: accountSoxlPending.length - localSoxlOrders.length,
    assetDiff: snapshot.balance.totalAssets - state.totalAssets,
  );
}

Position? _findSoxlPosition(List<Position> positions) {
  for (final position in positions) {
    if (position.symbol.toUpperCase() == 'SOXL') return position;
  }
  return null;
}

int? _parseQty(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  return double.tryParse(raw)?.round();
}

int _countMatchedOrders(
  List<DongpaOrderLine> localOrders,
  List<PendingOrder> pendingOrders,
) {
  final pending = [...pendingOrders];
  var count = 0;
  for (final line in localOrders) {
    final matchIndex = pending.indexWhere(
      (order) =>
          order.side == _orderSide(line.orderType) &&
          (order.price - line.price).abs() < 0.01 &&
          _parseQty(order.remainingQty) == line.qty,
    );
    if (matchIndex >= 0) {
      count += 1;
      pending.removeAt(matchIndex);
    }
  }
  return count;
}

String _orderSide(String orderType) =>
    orderType.startsWith('BUY') ? 'buy' : 'sell';

/// Receipt identities, not price/quantity lookalikes, are the pending basis.
/// Holdings after the confirmed date are shown as needing a close/review:
/// a partial/external fill cannot silently rewrite strategy lots.
DongpaAccountReconciliation reconcileDongpaOperatingAccount({
  required DongpaOperatingState state,
  required AccountSnapshot snapshot,
  required List<TrackedOrder> trackedOrders,
}) {
  final pending = snapshot.pendingOrders
      .where((o) => o.symbol.trim().toUpperCase() == 'SOXL')
      .toList();
  final submitted = trackedOrders
      .where(
        (o) =>
            o.symbol?.trim().toUpperCase() == 'SOXL' &&
            {
              OrderPhase.submitted,
              OrderPhase.partiallyFilled,
            }.contains(o.phase),
      )
      .toList();
  final window = AccountFillWindow.at(snapshot.fetchedAt);
  final groups = compareOperatingReceipts(submitted, pending, window);
  final basis = brokerDate(state.asOf);
  var unknownDates = 0, newer = 0;
  for (final fill in snapshot.filledOrders) {
    if (fill.symbol.trim().toUpperCase() != 'SOXL') continue;
    final date = brokerDate(fill.tradingDate);
    if (date == null || date.isAfter(window.last)) {
      unknownDates++;
    } else if (basis != null && date.isAfter(basis)) {
      newer++;
    }
  }

  final lots = sumShares(
    state.lots.map((lot) => lot.qty <= 0 ? null : lot.qty),
  );
  final outside = sumShares([state.outsideQty]);
  final expected = sumShares([lots, outside]);
  final account = sumShares(
    snapshot.balance.positions
        .where((p) => p.symbol.trim().toUpperCase() == 'SOXL')
        .map((p) => exactShares(p.qty, allowZero: true)),
  );
  final quantityReviews = <OperatingReview>{};
  for (final order in pending) {
    final original = exactShares(order.qty);
    final remaining = exactShares(order.remainingQty);
    if (remaining == null || original == null || remaining > original) {
      quantityReviews.add(OperatingReview.invalidPendingQuantity);
    } else if (remaining < original) {
      quantityReviews.add(OperatingReview.reducedRemaining);
    }
  }
  final review = <OperatingReview>{
    if (snapshot.environment != 'real' || !isCompleteAccountSnapshot(snapshot))
      OperatingReview.incomplete,
    if (basis == null)
      OperatingReview.invalidCheckpoint
    else if (basis.isAfter(window.last))
      OperatingReview.futureCheckpoint
    else if (!window.includes(basis))
      OperatingReview.outsideWindow,
    if (unknownDates > 0) OperatingReview.unknownFillDate,
    if (newer > 0) OperatingReview.laterFill,
    if (account == null || expected == null) OperatingReview.invalidHoldings,
    ...quantityReviews,
    if (submitted.any((o) => o.phase == OrderPhase.partiallyFilled))
      OperatingReview.partialJournal,
  };
  return DongpaAccountReconciliation(
    localHoldingQty: expected ?? 0,
    accountHoldingQty: account ?? 0,
    holdingQtyDiff: account == null || expected == null
        ? 0
        : account - expected,
    localOrderCount: submitted.length,
    accountPendingOrderCount: pending.length,
    matchedOrderCount: groups.where((group) => group.identified).length,
    pendingOrderDiff: pending.length - submitted.length,
    assetDiff: 0,
    assetsCompared: false,
    basisAsOf: basis == null ? null : state.asOf,
    holdingComparisonAvailable: review.isEmpty,
    executionReviewRequired: review.isNotEmpty,
    evidence: OperatingEvidence(
      window: window,
      lotQty: lots,
      outsideQty: outside,
      brokerQty: account,
      laterFillCount: newer,
      unknownDateCount: unknownDates,
      review: review,
      receipts: groups,
    ),
  );
}
