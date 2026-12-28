import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/kis/kis_market_repository.dart';
import '../data/kis/kis_realtime_client.dart';
import '../data/kiwoom/kiwoom_repository.dart';
import '../data/market/market_tape.dart';
import '../domain/market/market_models.dart';
import '../domain/market/market_bars.dart';
import '../domain/market/market_watch.dart';
import 'kis_provider.dart';
import 'kiwoom_provider.dart';

enum MarketSortMode { watchlist, symbol, price, changeRate }

final class MarketDataMode {
  const MarketDataMode({
    required this.isDemo,
    required this.label,
    this.supportsDailyBars = true,
    this.checking = false,
    this.failed = false,
  });

  final bool isDemo;
  final bool supportsDailyBars;
  final bool checking;
  final bool failed;
  final String label;
}

abstract interface class MarketQuoteRepository {
  Future<List<MarketWatchItem>> getWatchQuotes(List<MarketSymbol> symbols);

  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  );

  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol);
}

extension MarketChartChecks on MarketQuoteRepository {
  /// Macro inputs need only one page. They can never use a fallback venue,
  /// so skip those requests before entering the shared rate-limited queue.
  Future<List<MarketChartBar>> getMacroDailyBars(MarketSymbol symbol) async {
    const interval = MarketChartInterval.oneDay;
    final bars = await switch (this) {
      _LiveMarketQuoteRepository live => live._repository.getDailyChartBars(
        symbol,
        minimumBars: 1,
        allowAlternate: false,
      ),
      _ => getChartBars(symbol, interval),
    };
    return verifyBars(bars, symbol, interval);
  }

  List<MarketChartBar> verifyBars(
    List<MarketChartBar> bars,
    MarketSymbol symbol,
    MarketChartInterval interval, {
    bool priceChart = false,
  }) => checkedMarketBars(
    bars,
    symbol: symbol,
    interval: interval,
    requireSource: this is _LiveMarketQuoteRepository,
    allowAlternate: priceChart,
  );
}

const defaultMarketSymbols = [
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
  // Observation universe only; does not enable strategy execution.
  MarketSymbol(symbol: 'RSP', name: 'S&P 500 동일가중 ETF', exchange: 'AMEX'),
  MarketSymbol(symbol: 'IWM', name: '러셀 2000 · 미국 소형주 ETF', exchange: 'AMEX'),
  MarketSymbol(symbol: 'SOXX', name: '반도체 ETF · iShares', exchange: 'NASD'),
  MarketSymbol(symbol: 'AIQ', name: 'AI·빅데이터 ETF · Global X', exchange: 'NASD'),
  MarketSymbol(
    symbol: 'GRID',
    name: '전력망·인프라 ETF · First Trust',
    exchange: 'NASD',
  ),
  MarketSymbol(
    symbol: 'CIBR',
    name: '사이버보안 ETF · First Trust',
    exchange: 'NASD',
  ),
  MarketSymbol(
    symbol: 'URA',
    name: '우라늄·원전 산업 ETF · Global X',
    exchange: 'AMEX',
  ),
  MarketSymbol(symbol: 'SGOV', name: '미국 초단기 국채 ETF · 0–3개월', exchange: 'NYSE'),
  MarketSymbol(symbol: 'IEF', name: '미국 중기 국채 ETF · 7–10년', exchange: 'NASD'),
  MarketSymbol(symbol: 'GLD', name: '금 현물 신탁 · SPDR', exchange: 'AMEX'),
  MarketSymbol(
    symbol: 'CHIP',
    name: '반도체 장비·제조 ETF · REX',
    exchange: 'NASD',
    observationNote:
        '2026-09-23 설정된 신생 ETF입니다. 장기 지표의 이력이 부족할 수 있으며 거래량·스프레드를 함께 확인하세요.',
  ),
  MarketSymbol(symbol: 'ASML', name: '반도체 장비 · 노광 · ASML', exchange: 'NASD'),
  MarketSymbol(
    symbol: 'AMAT',
    name: '반도체 장비 · 소재공학 · Applied Materials',
    exchange: 'NASD',
  ),
  MarketSymbol(
    symbol: 'LRCX',
    name: '반도체 장비 · 식각·증착 · Lam Research',
    exchange: 'NASD',
  ),
  MarketSymbol(symbol: 'KLAC', name: '반도체 장비 · 검사·계측 · KLA', exchange: 'NASD'),
  MarketSymbol(
    symbol: 'QYLD',
    name: '나스닥 100 커버드콜 ETF · Global X',
    exchange: 'NASD',
    observationNote: _coveredCallNote,
  ),
  MarketSymbol(
    symbol: 'XYLD',
    name: 'S&P 500 커버드콜 ETF · Global X',
    exchange: 'AMEX',
    observationNote: _coveredCallNote,
  ),
  MarketSymbol(
    symbol: 'JEPI',
    name: '미국 주식 커버드콜형 인컴 · ELN',
    exchange: 'AMEX',
    observationNote: _elnIncomeNote,
  ),
  MarketSymbol(
    symbol: 'JEPQ',
    name: '나스닥 커버드콜형 인컴 · ELN',
    exchange: 'NASD',
    observationNote: _elnIncomeNote,
  ),
];

const _coveredCallNote =
    '콜 매도로 상승 수익이 제한될 수 있습니다. 분배율은 확정 수익률이 아니며, 가격 차트·지표는 분배금 재투자 총수익을 계산하지 않습니다.';
const _elnIncomeNote =
    '액티브 주식·ELN 옵션 인컴으로 ELN 발행사·유동성 위험도 있습니다. 분배율은 확정 수익률이 아니며, 가격 차트·지표는 분배금 재투자 총수익을 계산하지 않습니다.';

// Source replacement must not reset the budget for outstanding calls.
final _marketLimiterProvider = Provider(
  (_) => FixedIntervalMarketRateLimiter(),
);

final marketQuoteRepositoryProvider = Provider<MarketQuoteRepository?>((ref) {
  final kis = ref.watch(kisClientProvider);
  if (kis.isLoading) {
    return const _MarketSourceHold(waiting: true);
  }
  if (kis.hasError) return const _MarketSourceHold(waiting: false);
  final client = kis.requireValue;
  if (client != null) {
    return _LiveMarketQuoteRepository(
      KisMarketRepository(
        client: LiveKisMarketClient(client),
        rateLimiter: ref.watch(_marketLimiterProvider),
      ),
    );
  }
  final kiwoom = ref.watch(kiwoomRepositoryProvider);
  if (kiwoom.isLoading) {
    return const _MarketSourceHold(waiting: true, kiwoom: true);
  }
  if (kiwoom.hasError) {
    return const _MarketSourceHold(waiting: false, kiwoom: true);
  }
  final other = kiwoom.requireValue;
  return other == null ? null : _KiwoomMarketQuoteRepository(other);
});

/// Both sources have to be explicitly unconfigured before we expose demo
/// prices. A pending or failed lookup never falls through to another source.
final class _MarketSourceHold implements MarketQuoteRepository {
  const _MarketSourceHold({required this.waiting, this.kiwoom = false});
  final bool waiting;
  final bool kiwoom;

  Future<List<T>> _blocked<T>() async => throw StateError('시세 연결 확인 실패');
  @override
  Future<List<MarketWatchItem>> getWatchQuotes(List<MarketSymbol> symbols) =>
      _blocked();
  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) => _blocked();
  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) =>
      _blocked();
}

/// Synchronous labels must be able to report "checking". Data reads, including
/// a one-shot .future read with no UI listener, instead await the clients.
/// Watch their futures so replacing either source also retires pending reads.
final resolvedMarketSourceProvider = FutureProvider<MarketQuoteRepository?>((
  ref,
) async {
  if (ref.read(marketQuoteRepositoryProvider) is _MarketSourceHold) {
    try {
      final client = await ref.watch(kisClientProvider.future);
      if (client == null) await ref.watch(kiwoomRepositoryProvider.future);
    } catch (_) {
      throw StateError('시세 연결 확인 실패');
    }
  }
  return ref.watch(marketQuoteRepositoryProvider);
});

final marketRealtimeClientProvider = Provider<MarketRealtimeClient>((ref) {
  if (ref.watch(marketQuoteRepositoryProvider) != null) {
    return const UnavailableMarketRealtimeClient();
  }
  return FixtureMarketRealtimeClient(
    listings: {_demoSecurity.listing},
    ticksBySymbol: _demoTicksBySymbol,
    depthBySymbol: {_demoSecurity.normalizedSymbol: _demoDepthLevels},
  );
});

/// Keep the sample label even when a test injects both a quote source and a
/// separate demonstration stream.
final marketRealtimeIsDemoProvider = Provider<bool>((ref) {
  return ref.watch(marketRealtimeClientProvider) is FixtureMarketRealtimeClient;
});

final marketDataModeProvider = Provider<MarketDataMode>((ref) {
  final repository = ref.watch(marketQuoteRepositoryProvider);
  if (repository == null) {
    return const MarketDataMode(
      isDemo: true,
      label: '데모 시세',
      supportsDailyBars: false,
    );
  }
  if (repository is _MarketSourceHold) {
    return MarketDataMode(
      isDemo: false,
      label: repository.waiting ? '연결 확인 중' : '연결 확인 실패',
      checking: repository.waiting,
      failed: !repository.waiting,
      supportsDailyBars: false,
    );
  }
  if (repository is _KiwoomMarketQuoteRepository) {
    return const MarketDataMode(
      isDemo: false,
      label: '키움 시세',
      supportsDailyBars: false,
    );
  }
  return const MarketDataMode(isDemo: false, label: 'KIS 시세');
});

final selectedMarketSymbolProvider = StateProvider<MarketSymbol>(
  (_) => defaultMarketSymbols.first,
);

final marketSortModeProvider = StateProvider<MarketSortMode>(
  (_) => MarketSortMode.watchlist,
);

final selectedMarketChartIntervalProvider = StateProvider<MarketChartInterval>(
  (_) => MarketChartInterval.oneDay,
);

final marketWatchSnapshotProvider = FutureProvider<List<MarketWatchItem>>((
  ref,
) async {
  var retired = false;
  ref.onDispose(() => retired = true);
  final repository = await ref.watch(resolvedMarketSourceProvider.future);
  if (retired) return const [];
  if (repository == null) return List.unmodifiable(_demoWatchItems());
  return List.unmodifiable(
    await repository.getWatchQuotes(defaultMarketSymbols),
  );
});

/// Hide retained values during both refresh and source changes. Never
/// forward server exception text to reusable error widgets.
AsyncValue<T> currentMarketValue<T>(AsyncValue<T> value) {
  if (value.isLoading) return AsyncLoading<T>();
  if (value.hasError) {
    return AsyncError<T>(StateError('시세 조회 실패'), StackTrace.empty);
  }
  return value;
}

final _verifiedWatchProvider = Provider<AsyncValue<List<MarketWatchItem>>>((
  ref,
) {
  final snapshot = currentMarketValue(ref.watch(marketWatchSnapshotProvider));
  final demo = ref.watch(marketDataModeProvider).isDemo;
  return snapshot.whenData((rows) => verifiedMarketRows(rows, demo: demo));
});

final sortedMarketWatchRowsProvider =
    Provider<AsyncValue<List<MarketWatchItem>>>((ref) {
      final snapshot = ref.watch(_verifiedWatchProvider);
      final sortMode = ref.watch(marketSortModeProvider);
      return snapshot.whenData((rows) => _sortRows(rows, sortMode));
    });

final selectedMarketQuoteProvider = Provider<AsyncValue<MarketQuote?>>((ref) {
  final selected = ref.watch(selectedMarketSymbolProvider);
  return ref
      .watch(_verifiedWatchProvider)
      .whenData((rows) => marketRowFor(rows, selected)?.quote);
});

final selectedMarketChartBarsProvider = FutureProvider<List<MarketChartBar>>((
  ref,
) async {
  final symbol = ref.watch(selectedMarketSymbolProvider);
  final interval = ref.watch(selectedMarketChartIntervalProvider);
  var retired = false;
  ref.onDispose(() => retired = true);
  final repository = await ref.watch(resolvedMarketSourceProvider.future);
  if (retired || repository == null) return const [];
  final bars = await repository.getChartBars(symbol, interval);
  final sorted = repository.verifyBars(
    bars,
    symbol,
    interval,
    priceChart: true,
  );
  return List.unmodifiable(_visibleChartBars(sorted, interval));
});

final selectedMarketDetailSnapshotProvider =
    FutureProvider<MarketDetailSnapshot>((ref) async {
      final symbol = ref.watch(selectedMarketSymbolProvider);
      // The pre-resolution header is never evidence of the actual source.
      final (source, rows, chartBars) = await (
        ref.watch(resolvedMarketSourceProvider.future),
        ref.watch(marketWatchSnapshotProvider.future),
        ref.watch(selectedMarketChartBarsProvider.future),
      ).wait;
      final row = marketRowFor(
        verifiedMarketRows(rows, demo: source == null),
        symbol,
      );
      if (row != null) {
        return MarketDetailSnapshot(
          symbol: row.symbol,
          quote: row.quote,
          chartBars: chartBars,
          fetchedAt: row.quote.fetchedAt,
          status: row.quote.status,
          message: row.quote.direction == MarketPriceDirection.unavailable
              ? '시세 확인 불가'
              : null,
        );
      }
      return MarketDetailSnapshot(
        symbol: symbol,
        quote: null,
        chartBars: chartBars,
        fetchedAt: DateTime.now().toUtc(),
        status: MarketDataStatus.unavailable,
        message: 'selected symbol is not in the current watchlist snapshot',
      );
    });

/// All refresh entry points share the same finite work. Long-lived streams
/// are restarted, not awaited. Older requests cannot clear a newer flight.
final marketRefreshProvider = Provider<Future<void> Function()>((ref) {
  Future<void>? running;
  // The resolution future identifies the same source before and after a
  // successful connection. A placeholder repository only exists while waiting.
  (Future<MarketQuoteRepository?>, MarketListing, MarketChartInterval)
  target() => (
    ref.read(resolvedMarketSourceProvider.future),
    ref.read(selectedMarketSymbolProvider).listing,
    ref.read(selectedMarketChartIntervalProvider),
  );
  late var scope = target();

  Future<void> refresh() async {
    final source = ref.read(marketQuoteRepositoryProvider);
    if (source is _MarketSourceHold && !source.waiting) {
      if (source.kiwoom) {
        if (ref.exists(kiwoomConfigProvider)) {
          ref.invalidate(kiwoomConfigProvider);
        }
        if (ref.exists(kiwoomClientProvider)) {
          ref.invalidate(kiwoomClientProvider);
        }
        ref.invalidate(kiwoomRepositoryProvider);
      } else {
        if (ref.exists(kisConfigProvider)) ref.invalidate(kisConfigProvider);
        ref.invalidate(kisClientProvider);
      }
      ref.invalidate(resolvedMarketSourceProvider);
    }
    // Invalidating an uninitialized StreamProvider can itself open a
    // subscription. The UI consumes the accumulated tape only.
    if (ref.exists(selectedMarketRealtimeEventsProvider)) {
      ref.invalidate(selectedMarketRealtimeEventsProvider);
    }
    if (ref.exists(selectedMarketRealtimeTapeProvider)) {
      ref.invalidate(selectedMarketRealtimeTapeProvider);
    }
    // A source reload can already have started either read. Join it rather
    // than issuing a second request for the same unfinished response.
    final quotes =
        ref.exists(marketWatchSnapshotProvider) &&
            ref.read(marketWatchSnapshotProvider).isLoading
        ? ref.read(marketWatchSnapshotProvider.future)
        : ref.refresh(marketWatchSnapshotProvider.future);
    final chart =
        ref.exists(selectedMarketChartBarsProvider) &&
            ref.read(selectedMarketChartBarsProvider).isLoading
        ? ref.read(selectedMarketChartBarsProvider.future)
        : ref.refresh(selectedMarketChartBarsProvider.future);
    try {
      await (quotes, chart).wait;
    } catch (_) {
      // Each data provider retains its own error for the relevant retry UI.
    }
  }

  return () {
    final current = running;
    if (current != null && scope == target()) return current;
    final request = refresh();
    scope = target();
    running = request;
    request.whenComplete(() {
      if (identical(request, running)) running = null;
    });
    return request;
  };
});

final selectedMarketRealtimeEventsProvider =
    StreamProvider<MarketRealtimeEvent>((ref) {
      final symbol = ref.watch(selectedMarketSymbolProvider);
      final client = ref.watch(marketRealtimeClientProvider);
      return client.watchSymbol(symbol);
    });

final selectedMarketRealtimeTapeProvider = StreamProvider<MarketTapeFrame>((
  ref,
) {
  final symbol = ref.watch(selectedMarketSymbolProvider);
  // A reconnect to the same symbol can use the same realtime adapter.
  // The underlying price source is a separate reset boundary.
  ref.watch(marketQuoteRepositoryProvider);
  final client = ref.watch(marketRealtimeClientProvider);
  return watchMarketTape(client, symbol);
});

final class _LiveMarketQuoteRepository implements MarketQuoteRepository {
  const _LiveMarketQuoteRepository(this._repository);

  final KisMarketRepository _repository;

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(List<MarketSymbol> symbols) {
    return _repository.getWatchQuotes(symbols);
  }

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) {
    return _repository.getChartBars(symbol, interval);
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) {
    return _repository.getDailyChartBars(
      symbol,
      minimumBars: 320,
      allowAlternate: false,
    );
  }
}

final class _KiwoomMarketQuoteRepository implements MarketQuoteRepository {
  const _KiwoomMarketQuoteRepository(this._repository);

  final KiwoomRepository _repository;

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    final rows = <MarketWatchItem>[];
    for (final symbol in symbols) {
      try {
        final cp = await _repository.getCurrentPrice(
          symbol: symbol.normalizedSymbol,
          exchange: symbol.normalizedExchange,
        );
        if (cp.symbol.trim().toUpperCase() != symbol.normalizedSymbol) {
          throw const FormatException('시세 종목 불일치');
        }
        rows.add(
          MarketWatchItem(
            symbol: symbol,
            quote: MarketQuote(
              symbol: symbol,
              price: cp.price,
              previousClose: cp.previousClose,
              change: cp.price - cp.previousClose,
              changeRate: cp.changeRate,
              volume: 0,
              volumeReported: false,
              fetchedAt: DateTime.now().toUtc(),
              status: MarketDataStatus.fresh,
            ),
          ),
        );
      } catch (_) {
        rows.add(
          MarketWatchItem(
            symbol: symbol,
            quote: MarketQuote(
              symbol: symbol,
              price: 0,
              previousClose: 0,
              change: 0,
              changeRate: 0,
              volume: 0,
              volumeReported: false,
              fetchedAt: DateTime.now().toUtc(),
              status: MarketDataStatus.unavailable,
              message: '키움 시세 조회 실패',
            ),
          ),
        );
      }
    }
    return rows;
  }

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    return const [];
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(
    MarketSymbol symbol,
  ) async {
    return const [];
  }
}

List<MarketWatchItem> _sortRows(
  List<MarketWatchItem> rows,
  MarketSortMode sortMode,
) {
  if (sortMode == MarketSortMode.watchlist) return rows;
  final indexed = rows.indexed.toList();
  indexed.sort((a, b) {
    final lhs = a.$2;
    final rhs = b.$2;
    final left = lhs.quote.direction != MarketPriceDirection.unavailable;
    final right = rhs.quote.direction != MarketPriceDirection.unavailable;
    final int result;
    if (sortMode == MarketSortMode.symbol) {
      result = lhs.symbol.normalizedSymbol.compareTo(
        rhs.symbol.normalizedSymbol,
      );
    } else if (!left || !right) {
      result = left == right
          ? 0
          : left
          ? -1
          : 1;
    } else if (sortMode == MarketSortMode.price) {
      result = rhs.quote.price.compareTo(lhs.quote.price);
    } else {
      result = rhs.quote.changeRate.compareTo(lhs.quote.changeRate);
    }
    return result == 0 ? a.$1.compareTo(b.$1) : result;
  });
  return List.unmodifiable(indexed.map((row) => row.$2));
}

List<MarketChartBar> _visibleChartBars(
  List<MarketChartBar> sorted,
  MarketChartInterval interval,
) {
  if (sorted.isEmpty) return const [];
  if (interval != MarketChartInterval.oneMonth) return sorted;

  final policy = interval.rangePolicy;
  final latest = marketTradingDay(sorted.last.time);
  final cutoff = latest.subtract(policy.lookback);
  final recent = sorted
      .where((bar) => !marketTradingDay(bar.time).isBefore(cutoff))
      .toList(growable: false);

  if (recent.length >= policy.minimumBars ||
      sorted.length <= policy.minimumBars) {
    return recent.isEmpty ? sorted : recent;
  }
  return sorted.sublist(sorted.length - policy.minimumBars);
}

List<MarketWatchItem> _demoWatchItems() {
  final fetchedAt = DateTime.utc(2026, 6, 3, 13, 30);
  return [
    for (final symbol in defaultMarketSymbols)
      _demoWatchItem(symbol, fetchedAt),
  ];
}

const _demoPrices = {
  'SOXL': (44.2, 42.1, 4.99, 1200000),
  'QQQ': (430.5, 435.0, -1.03, 880000),
  'TQQQ': (64.0, 64.0, 0.0, 770000),
  'SPY': (530.0, 529.0, 0.19, 650000),
  'AAPL': (190.25, 188.0, 1.2, 1500000),
};

MarketWatchItem _demoWatchItem(MarketSymbol symbol, DateTime fetchedAt) {
  final price = _demoPrices[symbol.normalizedSymbol];
  return MarketWatchItem(
    symbol: symbol,
    quote: MarketQuote(
      symbol: symbol,
      price: price?.$1 ?? 0,
      previousClose: price?.$2 ?? 0,
      change: price == null ? 0 : price.$1 - price.$2,
      changeRate: price?.$3 ?? 0,
      volume: price?.$4 ?? 0,
      fetchedAt: fetchedAt,
      status: price == null
          ? MarketDataStatus.unavailable
          : MarketDataStatus.demo,
      message: price == null ? 'KIS 연결(또는 키움 연결) 후 시세를 확인하세요.' : null,
    ),
  );
}

const _demoDepthLevels = [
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

// Only SOXL has a matching depth and tick example. Other demo prices
// intentionally have no order book or tape.
final _demoSecurity = defaultMarketSymbols.singleWhere(
  (symbol) =>
      symbol.normalizedSymbol == 'SOXL' && symbol.quoteExchangeCode == 'AMS',
);
final _demoTicksBySymbol = {
  _demoSecurity.normalizedSymbol: [
    MarketTradeTick(
      symbol: _demoSecurity,
      time: DateTime.utc(2026, 6, 3, 13, 30, 1),
      price: 44.2,
      quantity: 100,
      direction: MarketPriceDirection.up,
    ),
    MarketTradeTick(
      symbol: _demoSecurity,
      time: DateTime.utc(2026, 6, 3, 13, 30, 2),
      price: 44.1,
      quantity: 80,
      direction: MarketPriceDirection.down,
    ),
  ],
};
