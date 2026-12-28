import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../core/logger.dart';
import '../../domain/market/market_models.dart';
import '../../domain/market/market_bars.dart';
import 'kis_client.dart';
import 'kis_endpoints.dart';

abstract interface class KisMarketClient {
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  });
}

final class LiveKisMarketClient implements KisMarketClient {
  const LiveKisMarketClient(this._client);

  final KisClient _client;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  }) {
    return _client.get(path, trId: trId, params: params);
  }
}

abstract interface class MarketRateLimiter {
  Future<void> waitTurn();
  Future<void> backoffFor(Object error);
}

final class FixedIntervalMarketRateLimiter implements MarketRateLimiter {
  FixedIntervalMarketRateLimiter({
    this.interval = const Duration(milliseconds: 250),
    this.rateLimitBackoff = const Duration(seconds: 1),
  });

  final Duration interval;
  final Duration rateLimitBackoff;
  final _clock = Stopwatch()..start();
  Future<void> _tail = Future<void>.value();
  Duration _next = Duration.zero;
  Duration _cooldown = Duration.zero;

  Future<void> _until(Duration Function() deadline) async {
    // A response from another request may extend the cooldown while asleep.
    while (true) {
      final remaining = deadline() - _clock.elapsed;
      if (remaining <= Duration.zero) return;
      await Future<void>.delayed(remaining);
    }
  }

  @override
  Future<void> waitTurn() {
    final slot = _tail.then((_) async {
      await _until(() => _next > _cooldown ? _next : _cooldown);
      _next = _clock.elapsed + interval;
    });
    _tail = slot.catchError((_) {});
    return slot;
  }

  @override
  Future<void> backoffFor(Object error) async {
    if (!_isKisRateLimitError(error)) return;
    final until = _clock.elapsed + rateLimitBackoff;
    if (until > _cooldown) _cooldown = until;
    await _until(() => _cooldown);
  }
}

final class KisMarketRepository {
  KisMarketRepository({
    required KisMarketClient client,
    MarketRateLimiter? rateLimiter,
    DateTime Function()? now,
  }) : _client = client,
       _rateLimiter = rateLimiter ?? FixedIntervalMarketRateLimiter(),
       _now = now ?? DateTime.now;

  final KisMarketClient _client;
  final MarketRateLimiter _rateLimiter;
  final DateTime Function() _now;

  Future<MarketQuote> getQuote(MarketSymbol symbol) async {
    await _rateLimiter.waitTurn();
    try {
      final raw = await _client.get(
        KisEndpoints.currentPrice,
        trId: TrIds.overseasPrice,
        params: {
          'AUTH': '',
          'EXCD': symbol.quoteExchangeCode,
          'SYMB': symbol.normalizedSymbol,
        },
      );
      return _mapQuote(symbol, raw);
    } catch (error) {
      await _rateLimiter.backoffFor(error);
      rethrow;
    }
  }

  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    final rows = <MarketWatchItem>[];
    for (final symbol in symbols) {
      try {
        final quote = await getQuote(symbol);
        rows.add(MarketWatchItem(symbol: symbol, quote: quote));
      } catch (error) {
        rows.add(
          MarketWatchItem(symbol: symbol, quote: _staleQuote(symbol, error)),
        );
      }
    }
    return rows;
  }

  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    return _getChartBarsPage(symbol, interval, endDate: _now());
  }

  Future<List<MarketChartBar>> getDailyChartBars(
    MarketSymbol symbol, {
    required int minimumBars,
    bool allowAlternate = true,
  }) async {
    if (minimumBars <= 0) return const [];
    final bars = <MarketChartBar>[];
    var endDate = _now();
    String? venue;
    for (var page = 0; page < 6 && bars.length < minimumBars; page += 1) {
      final pageBars = await _getChartBarsPage(
        symbol,
        MarketChartInterval.oneDay,
        endDate: endDate,
        fixedExchange: allowAlternate ? venue : symbol.quoteExchangeCode,
      );
      if (pageBars.isEmpty) break;
      // Only continuations have a UTC trading-day boundary. The initial
      // request uses a local calendar date, possibly ahead of UTC.
      if (page > 0 && pageBars.last.time.isAfter(endDate)) {
        throw const FormatException('일봉 범위가 겹칩니다.');
      }
      venue ??= pageBars.first.source!.exchange;
      bars.addAll(pageBars);
      endDate = pageBars.first.time.subtract(const Duration(days: 1));
    }
    return checkedMarketBars(
      bars,
      symbol: symbol,
      interval: MarketChartInterval.oneDay,
      allowAlternate: allowAlternate,
    );
  }

  Future<List<MarketChartBar>> _getChartBarsPage(
    MarketSymbol symbol,
    MarketChartInterval interval, {
    required DateTime endDate,
    String? fixedExchange,
  }) async {
    if (!symbol.hasListing) throw const FormatException('조회 종목이 없습니다.');
    final candidates = fixedExchange == null
        ? _chartExchangeCandidates(symbol)
        : [fixedExchange];
    for (var index = 0; index < candidates.length; index += 1) {
      final exchangeCode = candidates[index];
      await _rateLimiter.waitTurn();
      final Map<String, dynamic> raw;
      try {
        raw = await _getChartBarsRaw(
          symbol,
          interval,
          exchangeCode,
          endDate: endDate,
        );
      } on KisApiError catch (error) {
        if (_isKisRateLimitError(error)) {
          await _rateLimiter.backoffFor(error);
          rethrow;
        }
        if (index == candidates.length - 1) rethrow;
        appLogger.d(
          'KIS dailyprice retry ${symbol.normalizedSymbol} '
          '${interval.label} $exchangeCode',
        );
        continue;
      }
      final bars = _mapChartBars(raw, symbol, interval, exchangeCode);
      appLogger.d(
        'KIS dailyprice bars ${symbol.normalizedSymbol} '
        '${interval.label} $exchangeCode: '
        'raw=${_rawChartRowCount(raw)} mapped=${bars.length}',
      );
      if (bars.isNotEmpty) return bars;
    }
    return const [];
  }

  Future<Map<String, dynamic>> _getChartBarsRaw(
    MarketSymbol symbol,
    MarketChartInterval interval,
    String exchangeCode, {
    required DateTime endDate,
  }) {
    return _client.get(
      KisEndpoints.overseasDailyPrice,
      trId: TrIds.overseasDailyPrice,
      params: {
        'AUTH': '',
        'EXCD': exchangeCode,
        'SYMB': symbol.normalizedSymbol,
        'GUBN': interval.rangePolicy.dailyPriceMode,
        'BYMD': dateCompact(endDate),
        'MODP': '1',
      },
    );
  }

  MarketQuote _mapQuote(MarketSymbol symbol, Map<String, dynamic> raw) {
    final outputRaw = raw['output'];
    final output = outputRaw is Map<String, dynamic>
        ? outputRaw
        : const <String, dynamic>{};
    final reported = _field(output, 'rsym').trim().toUpperCase();
    if (reported.isNotEmpty && reported != symbol.realtimeKey) {
      throw const FormatException('시세 종목·거래소 불일치');
    }
    return MarketQuote.fromKisPriceStrings(
      symbol: symbol,
      price: _field(output, 'last', 'ovrs_nmix_prpr'),
      previousClose: _field(output, 'base'),
      changeRate: _field(output, 'rate'),
      volume: _field(output, 'tvol', 'acml_vol'),
      fetchedAt: _now(),
    );
  }

  MarketQuote _staleQuote(MarketSymbol symbol, Object error) {
    final message = switch (error) {
      KisApiError(:final code, :final message) when code != null =>
        '$code $message',
      KisApiError(:final message) => message,
      _ => error.toString(),
    };
    return MarketQuote(
      symbol: symbol,
      price: 0,
      previousClose: 0,
      change: 0,
      changeRate: 0,
      volume: 0,
      fetchedAt: _now(),
      status: MarketDataStatus.stale,
      message: message,
    );
  }
}

List<MarketChartBar> _mapChartBars(
  Map<String, dynamic> raw,
  MarketSymbol symbol,
  MarketChartInterval interval,
  String exchange,
) {
  const error = FormatException('차트 응답 형식을 확인할 수 없습니다.');
  final rows = raw['output2'];
  if (rows is! List) throw error;
  final origin = (
    requested: symbol.listing,
    exchange: exchange,
    interval: interval,
  );
  final bars = <MarketChartBar>[];
  void checkSymbol(Map<String, dynamic> value) {
    final reported = _field(value, 'rsym').trim().toUpperCase();
    if (reported.isNotEmpty &&
        reported != 'D$exchange${symbol.normalizedSymbol}') {
      throw error;
    }
  }

  if (raw['output1'] case final Map<String, dynamic> header) {
    checkSymbol(header);
  }
  for (final row in rows) {
    if (row is! Map<String, dynamic>) throw error;
    checkSymbol(row);
    final time = _parseYmd(_field(row, 'xymd', 'date'));
    final open = double.tryParse(_field(row, 'open', 'ovrs_nmix_oprc'));
    final high = double.tryParse(_field(row, 'high', 'ovrs_nmix_hgpr'));
    final low = double.tryParse(_field(row, 'low', 'ovrs_nmix_lwpr'));
    final close = double.tryParse(_field(row, 'clos', 'ovrs_nmix_prpr'));
    final volume = parseMarketVolume(_field(row, 'tvol', 'acml_vol'));
    if (time == null ||
        open == null ||
        high == null ||
        low == null ||
        close == null ||
        volume == null) {
      throw error;
    }
    bars.add(
      MarketChartBar(
        time: time,
        open: open,
        high: high,
        low: low,
        close: close,
        volume: volume,
        source: origin,
      ),
    );
  }
  return checkedMarketBars(
    bars,
    symbol: symbol,
    interval: interval,
    allowAlternate: true,
  );
}

int _rawChartRowCount(Map<String, dynamic> raw) {
  final output = raw['output2'];
  return output is List ? output.length : 0;
}

List<String> _chartExchangeCandidates(MarketSymbol symbol) {
  const supported = ['AMS', 'NYS', 'NAS'];
  final primary = symbol.quoteExchangeCode;
  final candidates = <String>[primary];
  for (final exchangeCode in supported) {
    if (exchangeCode != primary) candidates.add(exchangeCode);
  }
  return candidates;
}

DateTime? _parseYmd(String value) {
  if (!RegExp(r'^[0-9]{8}$').hasMatch(value)) return null;
  final year = int.tryParse(value.substring(0, 4));
  final month = int.tryParse(value.substring(4, 6));
  final day = int.tryParse(value.substring(6, 8));
  if (year == null || month == null || day == null) return null;
  final result = DateTime.utc(year, month, day);
  if (year < 1900 ||
      result.year != year ||
      result.month != month ||
      result.day != day) {
    return null;
  }
  return result;
}

String _field(Map<String, dynamic> output, String key, [String? fallbackKey]) {
  final value =
      output[key] ?? (fallbackKey == null ? null : output[fallbackKey]);
  return value?.toString() ?? '';
}

bool _isKisRateLimitError(Object error) {
  return switch (error) {
    KisApiError(:final code, :final message) =>
      code == 'EGW00201' || message.contains('EGW00201'),
    _ => error.toString().contains('EGW00201'),
  };
}
