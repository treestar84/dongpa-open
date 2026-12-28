import 'dart:async';

import '../../domain/config/kis_config.dart';
import '../../domain/market/market_models.dart';

const kisRealtimeApprovalPath = '/oauth2/Approval';
const kisRealtimeTradeTrId = 'HDFSCNT0';
const kisRealtimeAskingPriceTrId = 'HDFSASP0';

abstract interface class MarketRealtimeClient {
  Stream<MarketRealtimeEvent> watchSymbol(MarketSymbol symbol);
  Future<void> dispose();
}

sealed class MarketRealtimeEvent {
  const MarketRealtimeEvent({required this.symbol});

  final MarketSymbol symbol;
}

final class MarketTradeTickEvent extends MarketRealtimeEvent {
  MarketTradeTickEvent({required this.tick}) : super(symbol: tick.symbol);

  final MarketTradeTick tick;
}

final class MarketDepthSnapshotEvent extends MarketRealtimeEvent {
  const MarketDepthSnapshotEvent({required super.symbol, required this.levels});

  final List<MarketDepthLevel> levels;
}

final class MarketRealtimeUnavailableEvent extends MarketRealtimeEvent {
  const MarketRealtimeUnavailableEvent({
    required super.symbol,
    required this.reason,
  });

  final String reason;
}

final class KisRealtimeReadiness {
  const KisRealtimeReadiness._({
    required this.canConnect,
    required this.reason,
  });

  factory KisRealtimeReadiness.fromConfig(KisConfig config) {
    final normalized = config.normalized;
    if (normalized.appkey.isEmpty || normalized.appsecret.isEmpty) {
      return const KisRealtimeReadiness._(
        canConnect: false,
        reason: 'KIS app key/app secret is required for realtime quotes.',
      );
    }
    if (normalized.htsId.isEmpty) {
      return const KisRealtimeReadiness._(
        canConnect: false,
        reason: 'KIS HTS ID is required for realtime WebSocket quotes.',
      );
    }
    return const KisRealtimeReadiness._(canConnect: true, reason: '');
  }

  final bool canConnect;
  final String reason;
}

final class KisRealtimeConnectionConfig {
  const KisRealtimeConnectionConfig({
    required this.appkey,
    required this.appsecret,
    required this.htsId,
    this.approvalKey = '',
  });

  factory KisRealtimeConnectionConfig.fromKisConfig(KisConfig config) {
    final normalized = config.normalized;
    return KisRealtimeConnectionConfig(
      appkey: normalized.appkey,
      appsecret: normalized.appsecret,
      htsId: normalized.htsId,
    );
  }

  final String appkey;
  final String appsecret;
  final String htsId;
  final String approvalKey;
}

final class KisMarketRealtimeClient implements MarketRealtimeClient {
  KisMarketRealtimeClient({required KisConfig config})
    : _readiness = KisRealtimeReadiness.fromConfig(config),
      connectionConfig = KisRealtimeConnectionConfig.fromKisConfig(config);

  final KisRealtimeReadiness _readiness;
  final KisRealtimeConnectionConfig connectionConfig;
  var _disposed = false;

  @override
  Stream<MarketRealtimeEvent> watchSymbol(MarketSymbol symbol) {
    if (_disposed) {
      return Stream.value(
        MarketRealtimeUnavailableEvent(
          symbol: symbol,
          reason: 'Realtime client is disposed.',
        ),
      );
    }
    if (!_readiness.canConnect) {
      return Stream.value(
        MarketRealtimeUnavailableEvent(
          symbol: symbol,
          reason: _readiness.reason,
        ),
      );
    }
    return Stream.value(
      MarketRealtimeUnavailableEvent(
        symbol: symbol,
        reason:
            'KIS realtime WebSocket transport is not connected yet. '
            'Use $kisRealtimeApprovalPath approval, $kisRealtimeTradeTrId trade, '
            'and $kisRealtimeAskingPriceTrId hoga subscriptions.',
      ),
    );
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
  }
}

/// A configured quote feed does not imply an order-book subscription.
final class UnavailableMarketRealtimeClient implements MarketRealtimeClient {
  const UnavailableMarketRealtimeClient();

  @override
  Stream<MarketRealtimeEvent> watchSymbol(MarketSymbol symbol) => Stream.value(
    MarketRealtimeUnavailableEvent(symbol: symbol, reason: '실시간 자료 미지원'),
  );

  @override
  Future<void> dispose() async {}
}

final class FixtureMarketRealtimeClient implements MarketRealtimeClient {
  FixtureMarketRealtimeClient({
    required Map<String, List<MarketTradeTick>> ticksBySymbol,
    required Map<String, List<MarketDepthLevel>> depthBySymbol,
    Set<MarketListing>? listings,
  }) : _ticksBySymbol = ticksBySymbol,
       _depthBySymbol = depthBySymbol,
       _listings = listings == null ? null : Set.unmodifiable(listings);

  final Map<String, List<MarketTradeTick>> _ticksBySymbol;
  final Map<String, List<MarketDepthLevel>> _depthBySymbol;
  final Set<MarketListing>? _listings;
  final List<String> subscribedSymbols = [];
  final List<String> unsubscribedSymbols = [];
  var isDisposed = false;

  @override
  Stream<MarketRealtimeEvent> watchSymbol(MarketSymbol symbol) {
    final normalizedSymbol = symbol.normalizedSymbol;
    if (isDisposed || _listings?.contains(symbol.listing) == false) {
      return Stream.value(
        MarketRealtimeUnavailableEvent(
          symbol: symbol,
          reason: '이 종목의 데모 체결·호가 데이터가 없습니다.',
        ),
      );
    }
    late final StreamController<MarketRealtimeEvent> controller;
    controller = StreamController<MarketRealtimeEvent>(
      onListen: () {
        subscribedSymbols.add(normalizedSymbol);
        final levels =
            _depthBySymbol[normalizedSymbol] ?? const <MarketDepthLevel>[];
        if (levels.isNotEmpty) {
          controller.add(
            MarketDepthSnapshotEvent(symbol: symbol, levels: levels),
          );
        }
        final ticks =
            _ticksBySymbol[normalizedSymbol] ?? const <MarketTradeTick>[];
        if (levels.isEmpty && ticks.isEmpty) {
          controller.add(
            MarketRealtimeUnavailableEvent(
              symbol: symbol,
              reason: '이 종목의 데모 체결·호가 데이터가 없습니다.',
            ),
          );
        }
        for (final tick in ticks) {
          controller.add(MarketTradeTickEvent(tick: tick));
        }
        unawaited(controller.close());
      },
      onCancel: () {
        unsubscribedSymbols.add(normalizedSymbol);
      },
    );
    return controller.stream;
  }

  @override
  Future<void> dispose() async {
    isDisposed = true;
  }
}
