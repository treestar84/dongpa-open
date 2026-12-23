import 'package:trade_bot/domain/market/market_models.dart';

final marketFixtureFetchedAt = DateTime.utc(2026, 6, 3, 13, 30);

const marketFixtureSymbols = [
  MarketSymbol(
    symbol: 'SOXL',
    name: 'Direxion Daily Semiconductor Bull 3X',
    exchange: 'AMEX',
  ),
  MarketSymbol(symbol: 'QQQ', name: 'Invesco QQQ Trust', exchange: 'NASD'),
  MarketSymbol(
    symbol: 'TQQQ',
    name: 'ProShares UltraPro QQQ',
    exchange: 'NASD',
  ),
  MarketSymbol(symbol: 'SPY', name: 'SPDR S&P 500 ETF', exchange: 'AMEX'),
  MarketSymbol(symbol: 'AAPL', name: 'Apple Inc.', exchange: 'NASD'),
];

List<MarketWatchItem> marketFixtureWatchItems() => [
  MarketWatchItem(
    symbol: marketFixtureSymbols[0],
    quote: MarketQuote(
      symbol: marketFixtureSymbols[0],
      price: 44.2,
      previousClose: 42.1,
      change: 2.1,
      changeRate: 4.99,
      volume: 1200000,
      fetchedAt: marketFixtureFetchedAt,
      status: MarketDataStatus.fresh,
    ),
  ),
  MarketWatchItem(
    symbol: marketFixtureSymbols[1],
    quote: MarketQuote(
      symbol: marketFixtureSymbols[1],
      price: 430.5,
      previousClose: 435,
      change: -4.5,
      changeRate: -1.03,
      volume: 880000,
      fetchedAt: marketFixtureFetchedAt,
      status: MarketDataStatus.fresh,
    ),
  ),
  MarketWatchItem(
    symbol: marketFixtureSymbols[2],
    quote: MarketQuote(
      symbol: marketFixtureSymbols[2],
      price: 64,
      previousClose: 64,
      change: 0,
      changeRate: 0,
      volume: 770000,
      fetchedAt: marketFixtureFetchedAt,
      status: MarketDataStatus.fresh,
    ),
  ),
  MarketWatchItem(
    symbol: marketFixtureSymbols[3],
    quote: MarketQuote(
      symbol: marketFixtureSymbols[3],
      price: 530,
      previousClose: 529,
      change: 1,
      changeRate: 0.19,
      volume: 650000,
      fetchedAt: marketFixtureFetchedAt,
      status: MarketDataStatus.stale,
      message: 'KIS refresh delayed',
    ),
  ),
  MarketWatchItem(
    symbol: marketFixtureSymbols[4],
    quote: MarketQuote(
      symbol: marketFixtureSymbols[4],
      price: 190.25,
      previousClose: 188,
      change: 2.25,
      changeRate: 1.2,
      volume: 1500000,
      fetchedAt: marketFixtureFetchedAt,
      status: MarketDataStatus.demo,
    ),
  ),
];

const marketFixtureDepth = [
  MarketDepthLevel(
    side: MarketDepthSide.ask,
    level: 1,
    price: 44.3,
    quantity: 1200,
  ),
  MarketDepthLevel(
    side: MarketDepthSide.ask,
    level: 2,
    price: 44.4,
    quantity: 900,
  ),
  MarketDepthLevel(
    side: MarketDepthSide.bid,
    level: 1,
    price: 44.2,
    quantity: 1800,
  ),
  MarketDepthLevel(
    side: MarketDepthSide.bid,
    level: 2,
    price: 44.1,
    quantity: 1300,
  ),
];

final marketFixtureTicks = [
  MarketTradeTick(
    symbol: marketFixtureSymbols[0],
    time: DateTime.utc(2026, 6, 3, 13, 30, 1),
    price: 44.2,
    quantity: 100,
    direction: MarketPriceDirection.up,
  ),
  MarketTradeTick(
    symbol: marketFixtureSymbols[0],
    time: DateTime.utc(2026, 6, 3, 13, 30, 2),
    price: 44.1,
    quantity: 80,
    direction: MarketPriceDirection.down,
  ),
];

final marketFixtureChartBars = [
  ..._historicalFixtureChartBars(),
  MarketChartBar(
    time: DateTime.utc(2026, 6, 1),
    open: 41.0,
    high: 42.4,
    low: 40.7,
    close: 41.8,
    volume: 900000,
  ),
  MarketChartBar(
    time: DateTime.utc(2026, 6, 2),
    open: 41.8,
    high: 43.2,
    low: 41.4,
    close: 42.9,
    volume: 980000,
  ),
  MarketChartBar(
    time: DateTime.utc(2026, 6, 3),
    open: 42.9,
    high: 44.0,
    low: 42.1,
    close: 43.6,
    volume: 1200000,
  ),
  MarketChartBar(
    time: DateTime.utc(2026, 6, 4),
    open: 43.6,
    high: 44.4,
    low: 42.8,
    close: 43.2,
    volume: 1020000,
  ),
  MarketChartBar(
    time: DateTime.utc(2026, 6, 5),
    open: 43.2,
    high: 45.3,
    low: 43.0,
    close: 45.1,
    volume: 1360000,
  ),
  MarketChartBar(
    time: DateTime.utc(2026, 6, 8),
    open: 45.1,
    high: 45.8,
    low: 44.2,
    close: 44.6,
    volume: 1120000,
  ),
  MarketChartBar(
    time: DateTime.utc(2026, 6, 9),
    open: 44.6,
    high: 46.1,
    low: 44.1,
    close: 45.7,
    volume: 1480000,
  ),
];

final marketFixtureChartBarsByInterval = {
  MarketChartInterval.oneDay: marketFixtureChartBars,
  MarketChartInterval.oneWeek: _rangeFixtureChartBars(
    count: 26,
    start: DateTime.utc(2025, 12, 8),
    dayStep: 7,
  ),
  MarketChartInterval.oneMonth: _rangeFixtureChartBars(
    count: 24,
    start: DateTime.utc(2026, 5, 7),
    dayStep: 1,
  ),
  MarketChartInterval.oneYear: _rangeFixtureChartBars(
    count: 130,
    start: DateTime.utc(2015, 8),
    dayStep: 30,
  ),
};

List<MarketChartBar> _historicalFixtureChartBars() {
  return [
    for (var index = 0; index < 60; index++)
      MarketChartBar(
        time: DateTime.utc(2026, 3, 23).add(Duration(days: index)),
        open: 32.0 + index * 0.15,
        high: 32.7 + index * 0.15,
        low: 31.6 + index * 0.15,
        close: 32.3 + index * 0.15,
        volume: 620000 + index * 9000,
      ),
  ];
}

List<MarketChartBar> _rangeFixtureChartBars({
  required int count,
  required DateTime start,
  required int dayStep,
}) {
  return [
    for (var index = 0; index < count; index++)
      MarketChartBar(
        time: start.add(Duration(days: index * dayStep)),
        open: 38 + index * 0.22,
        high: 39.1 + index * 0.22,
        low: 37.4 + index * 0.22,
        close: 38.5 + index * 0.22,
        volume: 720000 + index * 11000,
      ),
  ];
}
