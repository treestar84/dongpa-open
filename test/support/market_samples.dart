import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

const nas = MarketSymbol(
  symbol: 'EX',
  name: 'Example · 미국 기술',
  exchange: 'NASD',
);
const ams = MarketSymbol(
  symbol: 'EX',
  name: 'Example · 미국 전력',
  exchange: 'AMEX',
);
final stamp = DateTime.utc(2026, 6, 3, 13, 30);

MarketWatchItem exampleRow(
  MarketSymbol symbol,
  double price, {
  MarketSymbol? quoted,
  double previous = 100,
  double? change,
  double? rate,
  int volume = 1200,
  DateTime? at,
  MarketDataStatus status = MarketDataStatus.fresh,
  String? message,
}) => MarketWatchItem(
  symbol: symbol,
  quote: MarketQuote(
    symbol: quoted ?? symbol,
    price: price,
    previousClose: previous,
    change: change ?? price - previous,
    changeRate: rate ?? (price - previous) / previous * 100,
    volume: volume,
    fetchedAt: at ?? stamp,
    status: status,
    message: message,
  ),
);

MarketChartBar sampleBar(
  int day, {
  double open = 100,
  double high = 108,
  double low = 93,
  double close = 103,
  int volume = 500,
}) => MarketChartBar(
  time: DateTime.utc(2025, 1, day),
  open: open,
  high: high,
  low: low,
  close: close,
  volume: volume,
);

MarketTradeTickEvent exampleTick(
  int quantity, {
  MarketSymbol symbol = nas,
  double price = 44.2,
  MarketPriceDirection direction = MarketPriceDirection.up,
  DateTime? time,
}) => MarketTradeTickEvent(
  tick: MarketTradeTick(
    symbol: symbol,
    time: time ?? stamp,
    price: price,
    quantity: quantity,
    direction: direction,
  ),
);

class SampleQuotes implements MarketQuoteRepository {
  SampleQuotes(this.rows, {this.bars = const []});
  List<MarketWatchItem> rows;
  List<MarketChartBar> bars;
  Future<List<MarketWatchItem>> Function()? watch;
  Future<List<MarketChartBar>> Function(MarketSymbol, MarketChartInterval)?
  chart;
  int watchCount = 0, chartCount = 0, indicatorCount = 0;
  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    watchCount++;
    return watch?.call() ?? rows;
  }

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    chartCount++;
    return chart?.call(symbol, interval) ?? bars;
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(
    MarketSymbol symbol,
  ) async {
    indicatorCount++;
    return bars;
  }
}

class TapeFeed implements MarketRealtimeClient {
  TapeFeed({this.offline = false});
  final bool offline;
  final stream = StreamController<MarketRealtimeEvent>.broadcast();
  final subscriptions = <MarketSymbol>[];
  @override
  Stream<MarketRealtimeEvent> watchSymbol(MarketSymbol symbol) {
    subscriptions.add(symbol);
    if (offline) {
      return Stream.value(
        MarketRealtimeUnavailableEvent(symbol: symbol, reason: 'offline'),
      );
    }
    return stream.stream;
  }

  @override
  Future<void> dispose() => stream.close();
}

Widget marketHost({
  required SampleQuotes quotes,
  required TapeFeed feed,
  MarketSection section = MarketSection.watch,
  MarketSymbol symbol = nas,
  Set<IndicatorFamily> applied = const {},
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: [
    marketQuoteRepositoryProvider.overrideWithValue(quotes),
    marketRealtimeClientProvider.overrideWithValue(feed),
    selectedMarketSymbolProvider.overrideWith((_) => symbol),
    marketSectionProvider.overrideWith((_) => section),
    appliedChartIndicatorsProvider.overrideWith((_) => applied),
    ...overrides,
  ],
  child: MaterialApp(
    theme: AppTheme.dark,
    home: const Scaffold(body: MarketTab()),
  ),
);

const ask = MarketDepthLevel(
  side: MarketDepthSide.ask,
  level: 1,
  price: 44.3,
  quantity: 180,
);
const bid = MarketDepthLevel(
  side: MarketDepthSide.bid,
  level: 1,
  price: 44.2,
  quantity: 240,
);
const levelOne = MarketDepthSnapshotEvent(symbol: nas, levels: [ask, bid]);
