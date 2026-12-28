import 'package:decimal/decimal.dart';

import 'market_models.dart';

enum DepthIssue { missing, oneSide, invalidLevel, crossed }

/// All-or-nothing validation of the latest snapshot. Levels are numbered
/// from the inside out. Orders at the same price belong to a single level.
final class MarketDepthBook {
  const MarketDepthBook._(this.asks, this.bids, this.issue);
  const MarketDepthBook._blocked(DepthIssue issue)
    : this._(const [], const [], issue);

  final List<MarketDepthLevel> asks;
  final List<MarketDepthLevel> bids;
  final DepthIssue? issue;

  factory MarketDepthBook.inspect(List<MarketDepthLevel> levels) {
    if (levels.isEmpty) {
      return const MarketDepthBook._blocked(DepthIssue.missing);
    }
    final asks = <MarketDepthLevel>[];
    final bids = <MarketDepthLevel>[];
    for (final item in levels) {
      if (item.level < 1 ||
          !item.price.isFinite ||
          item.price <= 0 ||
          item.quantity <= 0) {
        return const MarketDepthBook._blocked(DepthIssue.invalidLevel);
      }
      (item.side == MarketDepthSide.ask ? asks : bids).add(item);
    }
    if (asks.isEmpty || bids.isEmpty) {
      return const MarketDepthBook._blocked(DepthIssue.oneSide);
    }
    for (final side in [asks, bids]) {
      side.sort((a, b) => a.level.compareTo(b.level));
      for (final (index, level) in side.indexed) {
        if (level.level != index + 1) {
          return const MarketDepthBook._blocked(DepthIssue.invalidLevel);
        }
        if (index == 0) continue;
        final inside = side[index - 1].price;
        if (level.side == MarketDepthSide.ask
            ? level.price <= inside
            : level.price >= inside) {
          return const MarketDepthBook._blocked(DepthIssue.invalidLevel);
        }
      }
    }
    if (bids.first.price > asks.first.price) {
      return const MarketDepthBook._blocked(DepthIssue.crossed);
    }
    return MarketDepthBook._(
      List.unmodifiable(asks),
      List.unmodifiable(bids),
      null,
    );
  }

  Decimal? get spread => issue == null
      ? Decimal.parse(asks.first.price.toString()) -
            Decimal.parse(bids.first.price.toString())
      : null;
  BigInt? _total(List<MarketDepthLevel> side) => issue == null
      ? side.fold<BigInt>(
          BigInt.zero,
          (n, item) => n + BigInt.from(item.quantity),
        )
      : null;
  BigInt? get askQuantity => _total(asks);
  BigInt? get bidQuantity => _total(bids);
}
