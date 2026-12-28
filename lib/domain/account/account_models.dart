class AccountBalance {
  const AccountBalance({
    required this.cashUsd,
    this.cashUsdVerified = true,
    this.usdKrwReferenceRate,
    required this.totalEvalUsd,
    this.reportedStockTotalUsd,
    required this.unrealizedPnlUsd,
    required this.positions,
    this.cashKrw,
    this.totalEvalKrw,
    this.unrealizedPnlKrw,
    this.totalAssetsKrw,
    this.totalAssetsUsd,
    this.rpAmountKrw,
    this.foreignRpAmountKrw,
    this.cmaAmountKrw,
    this.accountTotalAssetsKrw,
    this.rpIncludesPromissoryNotes = false,
    this.notices = const [],
    this.totalPurchaseUsd,
    this.totalPurchaseKrw,
    this.totalDepositUsd,
    this.totalDepositKrw,
    this.unrealizedPnlPct,
  });

  final double cashUsd;

  /// False when the broker did not supply an identifiable USD cash row.
  final bool cashUsdVerified;

  /// The USD row's reference rate for display, never a funding guarantee.
  final double? usdKrwReferenceRate;
  final double totalEvalUsd;

  /// Display evidence only. Never populate this with a total derived from rows.
  /// Preserves broker decimal precision before conversion to a double.
  final String? reportedStockTotalUsd;
  final double unrealizedPnlUsd;
  final List<Position> positions;
  final double? cashKrw;
  final double? totalEvalKrw;
  final double? unrealizedPnlKrw;
  final double? totalAssetsKrw;
  final double? totalAssetsUsd;

  /// Settlement-basis account RP evaluation, separate from spendable USD.
  final double? rpAmountKrw;
  final double? foreignRpAmountKrw;
  final double? cmaAmountKrw;
  final double? accountTotalAssetsKrw;
  final bool rpIncludesPromissoryNotes;
  final List<String> notices;
  final double? totalPurchaseUsd;
  final double? totalPurchaseKrw;
  final double? totalDepositUsd;
  final double? totalDepositKrw;
  final double? unrealizedPnlPct;

  double get totalAssets => totalAssetsUsd ?? cashUsd + totalEvalUsd;
  double get totalPurchase =>
      totalPurchaseUsd ??
      positions.fold<double>(
        0,
        (sum, p) => sum + p.avgPrice * (double.tryParse(p.qty) ?? 0),
      );
  double get totalDeposit => totalDepositUsd ?? cashUsd;

  double? get impliedUsdKrwRate {
    final krw = totalAssetsKrw;
    final usd = totalAssets;
    if (krw == null || usd <= 0) return null;
    final rate = krw / usd;
    return rate.isFinite && rate > 0 ? rate : null;
  }
}

/// Source fields for the holdings display only. An absent field must not
/// inherit a zero or a default market from the operational mapping.
class PositionReport {
  const PositionReport({
    required this.exchange,
    required this.currency,
    required this.qty,
    required this.orderableQty,
    required this.avgPrice,
    required this.evalUsd,
    required this.pnlUsd,
    this.currentPrice,
  });
  final String? exchange, currency, qty, orderableQty;
  final String? avgPrice, evalUsd, pnlUsd, currentPrice;
}

class Position {
  const Position({
    required this.symbol,
    required this.exchange,
    required this.qty,
    required this.avgPrice,
    required this.evalUsd,
    required this.pnlUsd,
    this.name,
    this.currency = 'USD',
    this.currentPrice,
    this.orderableQty,
    this.evalKrw,
    this.pnlKrw,
    this.pnlPctOverride,
    this.report,
  });

  final String symbol;
  final String exchange;
  final String qty;
  final double avgPrice;
  final double evalUsd;
  final double pnlUsd;
  final String? name;
  final String currency;
  final double? currentPrice;
  final String? orderableQty;
  final double? evalKrw;
  final double? pnlKrw;
  final double? pnlPctOverride;
  final PositionReport? report;

  double get pnlPct {
    final fromKis = pnlPctOverride;
    if (fromKis != null && fromKis.isFinite) return fromKis;
    final qtyValue = double.tryParse(qty) ?? 0;
    return avgPrice > 0 && qtyValue > 0
        ? (pnlUsd / (avgPrice * qtyValue)) * 100
        : 0;
  }
}

class PendingOrder {
  const PendingOrder({
    required this.orderNo,
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.qty,
    required this.remainingQty,
    required this.price,
    required this.orderTime,
    this.tradingDate,
  });

  final String orderNo;
  final String symbol;
  final String exchange;
  final String side; // 'buy' | 'sell'
  final String qty;
  final String remainingQty;
  final double price;
  final String orderTime;

  /// Broker-reported local order date (YYYYMMDD); missing is not inferred.
  final String? tradingDate;
}

class FilledOrder {
  const FilledOrder({
    required this.orderNo,
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.ordQty,
    required this.filledQty,
    required this.filledPrice,
    required this.orderTime,
    this.tradingDate,
  });

  final String orderNo;
  final String symbol;
  final String exchange;
  final String side;
  final String ordQty;
  final String filledQty;
  final double filledPrice;
  final String orderTime;

  /// Broker-reported local order date (YYYYMMDD); missing is not inferred.
  final String? tradingDate;
}

enum AccountQueryPart { balance, pending, fills }

class AccountSnapshot {
  const AccountSnapshot({
    required this.environment,
    required this.fetchedAt,
    required this.balance,
    required this.pendingOrders,
    required this.filledOrders,
    this.errors = const [],
    this.verifiedParts,
    this.scopeKey,
    this.sourceToken,
    this.displayUsdKrwRate,
  });

  /// In-memory provenance only. The source token identifies the repository
  /// instance without retaining the client, account number or credentials.
  final String? scopeKey;
  final Object? sourceToken;
  final double? displayUsdKrwRate;

  AccountSnapshot forScope(
    String key, {
    Object? sourceToken,
    double? displayUsdKrwRate,
  }) => AccountSnapshot(
    environment: environment,
    fetchedAt: fetchedAt,
    balance: balance,
    pendingOrders: pendingOrders,
    filledOrders: filledOrders,
    verifiedParts: verifiedParts,
    errors: errors,
    scopeKey: key,
    sourceToken: sourceToken,
    displayUsdKrwRate: displayUsdKrwRate,
  );

  final String environment;
  final DateTime fetchedAt;
  final AccountBalance balance;
  final List<PendingOrder> pendingOrders;
  final List<FilledOrder> filledOrders;
  final List<String> errors;
  final Set<AccountQueryPart>? verifiedParts;

  /// Snapshots without per-query evidence can establish an empty list only
  /// when the entire refresh succeeded.
  bool hasPart(AccountQueryPart part) =>
      verifiedParts?.contains(part) ?? errors.isEmpty;
}

class CurrentPrice {
  const CurrentPrice({
    required this.symbol,
    required this.price,
    required this.previousClose,
    required this.changeRate,
  });

  final String symbol;
  final double price;
  final double previousClose;
  final double changeRate;
}

class OrderableAmount {
  const OrderableAmount({
    required this.currency,
    required this.orderableAmountUsd,
    required this.maxOrderableQty,
    required this.exchangeRate,
  });

  final String currency;
  final double orderableAmountUsd;
  final int maxOrderableQty;
  final double exchangeRate;
}

class OrderSubmitResult {
  const OrderSubmitResult({required this.orderNo, required this.orderTime});

  final String orderNo;
  final String orderTime;
}

class CancelResult {
  const CancelResult({
    required this.cancelOrderNo,
    required this.originalOrderNo,
  });

  final String cancelOrderNo;
  final String originalOrderNo;
}
