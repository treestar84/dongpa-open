import '../../domain/account/account_models.dart';
import '../../core/trading_date.dart';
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
  final unmatched = [...pending];
  var matched = 0;
  for (final order in submitted) {
    final matches = unmatched
        .where(
          (p) =>
              order.orderNo != null &&
              p.orderNo == order.orderNo &&
              p.tradingDate == order.tradingDate &&
              p.exchange == order.exchange &&
              p.side == order.side.name &&
              _strictQty(p.qty) == order.qty &&
              p.price.isFinite &&
              (p.price - order.price).abs() < 0.000001,
        )
        .toList();
    if (matches.length == 1 &&
        _strictQty(matches.single.remainingQty) != null &&
        _strictQty(matches.single.remainingQty)! > 0 &&
        _strictQty(matches.single.remainingQty)! <= order.qty) {
      matched++;
      unmatched.remove(matches.single);
    }
  }
  final newerFills = snapshot.filledOrders
      .where(
        (f) =>
            f.symbol.trim().toUpperCase() == 'SOXL' &&
            (f.tradingDate == null || f.tradingDate!.compareTo(state.asOf) > 0),
      )
      .toList();
  final basisDate = parseTradingDate(state.asOf);
  final observedDate = DateTime.utc(
    snapshot.fetchedAt.year,
    snapshot.fetchedAt.month,
    snapshot.fetchedAt.day,
  );
  final tooOld = basisDate.isBefore(
    observedDate.subtract(const Duration(days: 29)),
  );
  final review =
      newerFills.isNotEmpty ||
      tooOld ||
      basisDate.isAfter(observedDate) ||
      submitted.any((o) => o.phase == OrderPhase.partiallyFilled);
  final qtys = snapshot.balance.positions
      .where((p) => p.symbol.trim().toUpperCase() == 'SOXL')
      .map((p) => _strictQty(p.qty))
      .toList();
  final accountQty = qtys.fold<int>(0, (sum, qty) => sum + (qty ?? 0));
  final expected = state.holdingQty + state.outsideQty;
  return DongpaAccountReconciliation(
    localHoldingQty: expected,
    accountHoldingQty: accountQty,
    holdingQtyDiff: accountQty - expected,
    localOrderCount: submitted.length,
    accountPendingOrderCount: pending.length,
    matchedOrderCount: matched,
    pendingOrderDiff: pending.length - submitted.length,
    assetDiff: 0,
    assetsCompared: false,
    basisAsOf: state.asOf,
    holdingComparisonAvailable: !review && qtys.every((q) => q != null),
    executionReviewRequired: review || qtys.any((q) => q == null),
  );
}

int? _strictQty(String raw) {
  final n = double.tryParse(raw);
  if (n == null || !n.isFinite || n < 0 || n != n.roundToDouble()) return null;
  return n.toInt();
}
