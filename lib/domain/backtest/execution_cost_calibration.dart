import '../../core/trading_date.dart';
import '../../domain/account/account_models.dart';
import '../../domain/orders/order_lifecycle.dart';

const executionCostCalibrationPolicyVersion = 'execution-cost-p75-v1';

class ExecutionCostObservation {
  const ExecutionCostObservation({
    required this.id,
    required this.brokerScope,
    required this.orderNo,
    required this.symbol,
    required this.side,
    required this.method,
    required this.tradeDate,
    required this.filledQty,
    required this.paperModelFillPrice,
    required this.actualFillPrice,
    required this.adverseCostBps,
    required this.observedAtUtc,
  });

  final String id;
  final String brokerScope;
  final String orderNo;
  final String symbol;
  final String side;
  final String method;
  final DateTime tradeDate;
  final int filledQty;
  final double paperModelFillPrice;
  final double actualFillPrice;
  final double adverseCostBps;
  final DateTime observedAtUtc;

  /// exact orderNo + close-auction paper model 일치 때만 관측을 만든다.
  static ExecutionCostObservation? fromExactMatch({
    required String brokerScope,
    required TrackedOrder tracked,
    required FilledOrder filled,
    required double closePrice,
    required DateTime observedAtUtc,
  }) {
    final method = tracked.method.toUpperCase();
    final orderNo = tracked.orderNo;
    final filledQty = double.tryParse(filled.filledQty);
    if (orderNo == null ||
        orderNo.isEmpty ||
        orderNo != filled.orderNo ||
        tracked.tradingDate != filled.tradingDate ||
        tracked.exchange == null ||
        tracked.exchange!.isEmpty ||
        tracked.exchange!.toUpperCase() != filled.exchange.toUpperCase() ||
        tracked.qty <= 0 ||
        double.tryParse(filled.ordQty) != tracked.qty ||
        tracked.symbol == null ||
        filledQty == null ||
        filledQty != tracked.qty ||
        closePrice <= 0 ||
        !closePrice.isFinite ||
        filled.filledPrice <= 0 ||
        !filled.filledPrice.isFinite ||
        (method != 'LOC' && method != 'MOC') ||
        tracked.symbol!.toUpperCase() != filled.symbol.toUpperCase() ||
        tracked.side.name != filled.side) {
      return null;
    }
    final qualifies =
        method == 'MOC' ||
        (tracked.side == OrderSide.buy
            ? tracked.price >= closePrice
            : tracked.price <= closePrice);
    if (!qualifies) return null;
    final adverse = tracked.side == OrderSide.buy
        ? (filled.filledPrice - closePrice) / closePrice * 10000
        : (closePrice - filled.filledPrice) / closePrice * 10000;
    late final DateTime date;
    try {
      date = parseTradingDate(tracked.tradingDate);
    } on FormatException {
      return null;
    }
    return ExecutionCostObservation(
      id: '$brokerScope:${filled.exchange.toUpperCase()}:$orderNo:${_dateKey(date)}',
      brokerScope: brokerScope,
      orderNo: orderNo,
      symbol: filled.symbol.toUpperCase(),
      side: filled.side,
      method: method,
      tradeDate: date,
      filledQty: tracked.qty,
      paperModelFillPrice: closePrice,
      actualFillPrice: filled.filledPrice,
      adverseCostBps: adverse > 0 ? adverse : 0,
      observedAtUtc: observedAtUtc.toUtc(),
    );
  }
}

class ExecutionCostRecommendation {
  const ExecutionCostRecommendation({
    required this.brokerScope,
    required this.symbol,
    required this.buySamples,
    required this.sellSamples,
    required this.buyP75Bps,
    required this.sellP75Bps,
    required this.recommendedPerSideBps,
    required this.calculatedAtUtc,
  });

  final String brokerScope;
  final String symbol;
  final int buySamples;
  final int sellSamples;
  final double buyP75Bps;
  final double sellP75Bps;
  final double recommendedPerSideBps;
  final DateTime calculatedAtUtc;
}

ExecutionCostRecommendation? recommendExecutionCost({
  required List<ExecutionCostObservation> observations,
  required String brokerScope,
  required String symbol,
  required DateTime nowUtc,
}) {
  final matching = observations
      .where(
        (o) =>
            o.brokerScope == brokerScope &&
            o.symbol.toUpperCase() == symbol.toUpperCase(),
      )
      .toList(growable: false);
  final buys = matching
      .where((o) => o.side == 'buy')
      .map((o) => o.adverseCostBps)
      .toList();
  final sells = matching
      .where((o) => o.side == 'sell')
      .map((o) => o.adverseCostBps)
      .toList();
  if (buys.length < 10 || sells.length < 10) return null;
  final buyP75 = _nearestRank(buys, 0.75);
  final sellP75 = _nearestRank(sells, 0.75);
  final recommendation =
      ((buyP75 > sellP75 ? buyP75 : sellP75) * 10).ceil() / 10;
  return ExecutionCostRecommendation(
    brokerScope: brokerScope,
    symbol: symbol.toUpperCase(),
    buySamples: buys.length,
    sellSamples: sells.length,
    buyP75Bps: buyP75,
    sellP75Bps: sellP75,
    recommendedPerSideBps: recommendation.clamp(0, 1000).toDouble(),
    calculatedAtUtc: nowUtc.toUtc(),
  );
}

double _nearestRank(List<double> values, double quantile) {
  final sorted = values.toList()..sort();
  final index = (sorted.length * quantile).ceil() - 1;
  return sorted[index < 0 ? 0 : index];
}

String _dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
