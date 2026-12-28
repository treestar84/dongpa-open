import 'dart:async';
import 'dart:collection';

import '../../domain/market/market_models.dart';
import '../kis/kis_realtime_client.dart';

/// A read-only snapshot of one uninterrupted subscription. The identity is
/// deliberately independent of ticker and time; a reconnect can deliver its
/// first trade before Flutter has rendered the disconnect.
final class MarketTapeFrame extends UnmodifiableListView<MarketRealtimeEvent> {
  MarketTapeFrame._(this.listing, this.connection, this.received, super.events);

  static const capacity = 200;
  final MarketListing listing;
  final Object connection;
  final int received;
  bool get disconnected =>
      isNotEmpty && first is MarketRealtimeUnavailableEvent;

  Iterable<MarketTradeTick> get newest =>
      reversed.whereType<MarketTradeTickEvent>().map((e) => e.tick);
}

final class _Window {
  _Window(this.symbol);
  final MarketSymbol symbol;
  final _trades = ListQueue<MarketTradeTickEvent>(MarketTapeFrame.capacity);
  MarketDepthSnapshotEvent? _book;
  Object _connection = Object();
  int _received = 0;

  MarketTapeFrame snapshot() => MarketTapeFrame._(
    symbol.listing,
    _connection,
    _received,
    [?_book, ..._trades],
  );

  MarketTapeFrame disconnect() {
    _book = null;
    _trades.clear();
    _received = 0;
    _connection = Object();
    return MarketTapeFrame._(symbol.listing, _connection, 0, [
      MarketRealtimeUnavailableEvent(symbol: symbol, reason: '연결 중단'),
    ]);
  }

  MarketTapeFrame? accept(MarketRealtimeEvent event) {
    if (event.symbol.listing != symbol.listing) return null;
    switch (event) {
      case MarketRealtimeUnavailableEvent():
        return disconnect();
      case MarketDepthSnapshotEvent(:final levels):
        // A malformed update also supersedes the preceding book.
        _book = MarketDepthSnapshotEvent(
          symbol: symbol,
          levels: List.unmodifiable(levels),
        );
      case MarketTradeTickEvent(:final tick):
        final year = tick.time.toUtc().year;
        if (!tick.price.isFinite ||
            tick.price <= 0 ||
            tick.quantity <= 0 ||
            year < 1 ||
            year > 9999) {
          return null;
        }
        if (_trades.length == MarketTapeFrame.capacity) _trades.removeFirst();
        _trades.addLast(event);
        _received++;
    }
    return snapshot();
  }
}

/// A stream error clears prior observations even when the input continues.
/// The transformer passes cancellation through to the underlying subscription.
Stream<MarketTapeFrame> watchMarketTape(
  MarketRealtimeClient client,
  MarketSymbol symbol,
) async* {
  final window = _Window(symbol);
  if (!symbol.hasListing) {
    yield window.disconnect();
    return;
  }
  try {
    final stream = client.watchSymbol(symbol);
    yield window.snapshot();
    yield* stream.transform(
      StreamTransformer<MarketRealtimeEvent, MarketTapeFrame>.fromHandlers(
        handleData: (event, sink) {
          final frame = window.accept(event);
          if (frame != null) sink.add(frame);
        },
        handleError: (_, _, sink) => sink.add(window.disconnect()),
        handleDone: (sink) {
          if (client is! FixtureMarketRealtimeClient) {
            sink.add(window.disconnect());
          }
          sink.close();
        },
      ),
    );
  } catch (_) {
    yield window.disconnect();
  }
}
