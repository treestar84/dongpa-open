import 'market_models.dart';

/// Bars are labeled by trading date. Changing time zones must not move them
/// to the preceding calendar day.
DateTime marketTradingDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

/// Validate a complete response before cropping a chart or computing a signal.
/// Prices from a fallback venue are only eligible for a labeled price chart.
/// Local in-memory data can be entirely untagged. Live adapters must attach
/// metadata to every bar, and tagged/untagged data can never be mixed.
List<MarketChartBar> checkedMarketBars(
  List<MarketChartBar> input, {
  required MarketSymbol symbol,
  required MarketChartInterval interval,
  bool allowAlternate = false,
  bool requireSource = true,
}) {
  if (input.isEmpty) return const [];
  const issue = FormatException('차트 자료를 확인할 수 없습니다.');
  if (!symbol.hasListing) throw issue;
  final origin = input.first.source;
  if (origin == null) {
    if (requireSource) throw issue;
  } else {
    if (origin.requested != symbol.listing ||
        origin.interval != interval ||
        origin.exchange.isEmpty ||
        (origin.exchange != symbol.quoteExchangeCode &&
            (!allowAlternate ||
                !const {'NAS', 'AMS', 'NYS'}.contains(origin.exchange)))) {
      throw issue;
    }
  }
  final days = <DateTime>{};
  for (final bar in input) {
    final t = bar.time;
    if (bar.source != origin ||
        t.year < 1900 ||
        t.year > 9999 ||
        !days.add(marketTradingDay(t)) ||
        !bar.open.isFinite ||
        !bar.close.isFinite ||
        !bar.low.isFinite ||
        !bar.high.isFinite ||
        bar.low <= 0 ||
        bar.low > bar.open ||
        bar.low > bar.close ||
        bar.high < bar.open ||
        bar.high < bar.close ||
        bar.volume < 0) {
      throw issue;
    }
  }
  final sorted = [...input]
    ..sort(
      (a, b) => marketTradingDay(a.time).compareTo(marketTradingDay(b.time)),
    );
  return List.unmodifiable(sorted);
}
