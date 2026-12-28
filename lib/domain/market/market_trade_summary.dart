import 'package:decimal/decimal.dart';

import 'market_models.dart';

/// Summaries refer to the filtered retained trades, never the whole session.
final class MarketTradeSummary {
  const MarketTradeSummary._(this.trades, this.quantity, this.notional);
  final List<MarketTradeTick> trades;
  final BigInt quantity;
  final Decimal notional;

  factory MarketTradeSummary.of(
    Iterable<MarketTradeTick> newestFirst, {
    MarketPriceDirection? direction,
    int minimumQuantity = 1,
  }) {
    final selected = <MarketTradeTick>[];
    var quantity = BigInt.zero;
    var notional = Decimal.zero;
    for (final trade in newestFirst) {
      if (direction != null && trade.direction != direction) continue;
      if (trade.quantity < minimumQuantity ||
          trade.quantity <= 0 ||
          !trade.price.isFinite ||
          trade.price <= 0) {
        continue;
      }
      selected.add(trade);
      quantity += BigInt.from(trade.quantity);
      notional +=
          Decimal.parse(trade.price.toString()) *
          Decimal.fromInt(trade.quantity);
    }
    return MarketTradeSummary._(
      List.unmodifiable(selected),
      quantity,
      notional,
    );
  }
}
