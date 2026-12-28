import 'market_models.dart';

/// Normalize once for every UI consuming a snapshot. Conflicting aliases
/// represent one ambiguous listing, never two prices to choose between.
List<MarketWatchItem> verifiedMarketRows(
  List<MarketWatchItem> rows, {
  required bool demo,
}) {
  final byKey = <MarketListing, MarketWatchItem>{};
  for (final row in rows) {
    final key = row.symbol.listing;
    final first = byKey[key];
    final q = row.quote;
    final expected = demo ? MarketDataStatus.demo : MarketDataStatus.fresh;
    if (first == null &&
        row.symbol.hasListing &&
        key == q.symbol.listing &&
        q.status == expected &&
        q.direction != MarketPriceDirection.unavailable &&
        (q.price - q.previousClose).sign == q.change.sign &&
        q.fetchedAt.toUtc().year >= 1 &&
        q.fetchedAt.toUtc().year <= 9999) {
      byKey[key] = row;
      continue;
    }
    final symbol = first?.symbol ?? row.symbol;
    byKey[key] = MarketWatchItem(
      symbol: symbol,
      quote: MarketQuote(
        symbol: symbol,
        price: 0,
        previousClose: 0,
        change: 0,
        changeRate: 0,
        volume: 0,
        volumeReported: false,
        fetchedAt: q.fetchedAt,
        status: MarketDataStatus.unavailable,
        message: first != null ? '종목·거래소 중복' : '시세 확인 불가',
      ),
    );
  }
  return List.unmodifiable(byKey.values);
}

MarketWatchItem? marketRowFor(
  List<MarketWatchItem> rows,
  MarketSymbol selected,
) {
  if (!selected.hasListing) return null;
  for (final row in rows) {
    if (row.symbol.listing == selected.listing) return row;
  }
  return null;
}
