enum MarketDataStatus { fresh, stale, unavailable, demo }

enum MarketPriceDirection { up, down, flat, unavailable }

enum MarketDepthSide { ask, bid }

enum MarketChartInterval {
  oneDay,
  oneWeek,
  oneMonth,
  oneYear;

  String get label {
    return switch (this) {
      MarketChartInterval.oneDay => '1D',
      MarketChartInterval.oneWeek => '1W',
      MarketChartInterval.oneMonth => '1M',
      MarketChartInterval.oneYear => '1Y',
    };
  }

  MarketChartRangePolicy get rangePolicy {
    return switch (this) {
      MarketChartInterval.oneDay => const MarketChartRangePolicy(
        label: '1D',
        dailyPriceMode: '0',
        lookback: Duration(days: 90),
        minimumBars: 60,
      ),
      MarketChartInterval.oneWeek => const MarketChartRangePolicy(
        label: '1W',
        dailyPriceMode: '1',
        lookback: Duration(days: 180),
        minimumBars: 26,
      ),
      MarketChartInterval.oneMonth => const MarketChartRangePolicy(
        label: '1M',
        dailyPriceMode: '0',
        lookback: Duration(days: 31),
        minimumBars: 20,
      ),
      MarketChartInterval.oneYear => const MarketChartRangePolicy(
        label: '1Y',
        dailyPriceMode: '2',
        lookback: Duration(days: 370),
        minimumBars: 120,
      ),
    };
  }
}

final class MarketChartRangePolicy {
  const MarketChartRangePolicy({
    required this.label,
    required this.dailyPriceMode,
    required this.lookback,
    required this.minimumBars,
  });

  final String label;
  final String dailyPriceMode;
  final Duration lookback;
  final int minimumBars;
}

final class MarketSymbol {
  const MarketSymbol({
    required this.symbol,
    required this.name,
    required this.exchange,
    this.observationNote,
  });

  final String symbol;
  final String name;
  final String exchange;

  /// Reading context only; never used for price, return or order calculations.
  final String? observationNote;

  String get normalizedSymbol => symbol.trim().toUpperCase();
  String get normalizedExchange => exchange.trim().toUpperCase();

  String get quoteExchangeCode {
    return switch (normalizedExchange) {
      'NASDAQ' || 'NASD' || 'NAS' => 'NAS',
      'NYSE' || 'NYS' => 'NYS',
      'AMEX' || 'AMS' => 'AMS',
      _ => normalizedExchange,
    };
  }

  String get realtimeKey => 'D$quoteExchangeCode$normalizedSymbol';
}

final class MarketSearchResult {
  const MarketSearchResult({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.productTypeCode,
    required this.dataStatus,
    this.message,
  });

  final String symbol;
  final String name;
  final String exchange;
  final String productTypeCode;
  final MarketDataStatus dataStatus;
  final String? message;

  MarketSymbol toMarketSymbol() {
    return MarketSymbol(
      symbol: symbol.trim().toUpperCase(),
      name: name.trim(),
      exchange: exchange.trim().toUpperCase(),
    );
  }
}

final class MarketQuote {
  const MarketQuote({
    required this.symbol,
    required this.price,
    required this.previousClose,
    required this.change,
    required this.changeRate,
    required this.volume,
    required this.fetchedAt,
    required this.status,
    this.message,
  });

  factory MarketQuote.fromKisPriceStrings({
    required MarketSymbol symbol,
    required String price,
    required String previousClose,
    required String changeRate,
    required String volume,
    required DateTime fetchedAt,
  }) {
    final parsedPrice = _parseDecimal(price);
    final parsedPreviousClose = _parseDecimal(previousClose);
    final parsedChangeRate = _parseDecimal(changeRate);
    final parsedVolume = _parseInteger(volume);
    final hasInvalidRequiredValue =
        parsedPrice == null ||
        parsedPrice <= 0 ||
        parsedPreviousClose == null ||
        parsedPreviousClose <= 0 ||
        parsedChangeRate == null;
    final effectivePrice = parsedPrice ?? 0;
    final effectivePreviousClose = parsedPreviousClose ?? 0;

    return MarketQuote(
      symbol: symbol,
      price: effectivePrice,
      previousClose: effectivePreviousClose,
      change: effectivePrice - effectivePreviousClose,
      changeRate: parsedChangeRate ?? 0,
      volume: parsedVolume ?? 0,
      fetchedAt: fetchedAt,
      status: hasInvalidRequiredValue
          ? MarketDataStatus.unavailable
          : MarketDataStatus.fresh,
      message: hasInvalidRequiredValue ? 'invalid KIS numeric field' : null,
    );
  }

  final MarketSymbol symbol;
  final double price;
  final double previousClose;
  final double change;
  final double changeRate;
  final int volume;
  final DateTime fetchedAt;
  final MarketDataStatus status;
  final String? message;

  MarketPriceDirection get direction {
    if ((status != MarketDataStatus.fresh && status != MarketDataStatus.demo) ||
        !price.isFinite ||
        price <= 0 ||
        !previousClose.isFinite ||
        previousClose <= 0 ||
        !change.isFinite ||
        !changeRate.isFinite ||
        change * changeRate < 0) {
      return MarketPriceDirection.unavailable;
    }
    if (change > 0 || changeRate > 0) {
      return MarketPriceDirection.up;
    }
    if (change < 0 || changeRate < 0) {
      return MarketPriceDirection.down;
    }
    return MarketPriceDirection.flat;
  }
}

final class MarketWatchItem {
  const MarketWatchItem({required this.symbol, required this.quote});

  final MarketSymbol symbol;
  final MarketQuote quote;
}

final class MarketDepthLevel {
  const MarketDepthLevel({
    required this.side,
    required this.level,
    required this.price,
    required this.quantity,
  });

  final MarketDepthSide side;
  final int level;
  final double price;
  final int quantity;
}

final class MarketTradeTick {
  const MarketTradeTick({
    required this.symbol,
    required this.time,
    required this.price,
    required this.quantity,
    required this.direction,
  });

  final MarketSymbol symbol;
  final DateTime time;
  final double price;
  final int quantity;
  final MarketPriceDirection direction;

  MarketTradeTick copyForSymbol(MarketSymbol nextSymbol) {
    return MarketTradeTick(
      symbol: nextSymbol,
      time: time,
      price: price,
      quantity: quantity,
      direction: direction,
    );
  }
}

final class MarketChartBar {
  const MarketChartBar({
    required this.time,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
  });

  final DateTime time;
  final double open;
  final double high;
  final double low;
  final double close;
  final int volume;
}

final class MarketDetailSnapshot {
  const MarketDetailSnapshot({
    required this.symbol,
    required this.quote,
    required this.chartBars,
    required this.fetchedAt,
    required this.status,
    this.message,
  });

  factory MarketDetailSnapshot.unavailable({
    required MarketSymbol symbol,
    required String message,
    required DateTime fetchedAt,
  }) {
    return MarketDetailSnapshot(
      symbol: symbol,
      quote: null,
      chartBars: const [],
      fetchedAt: fetchedAt,
      status: MarketDataStatus.unavailable,
      message: message,
    );
  }

  final MarketSymbol symbol;
  final MarketQuote? quote;
  final List<MarketChartBar> chartBars;
  final DateTime fetchedAt;
  final MarketDataStatus status;
  final String? message;
}

double? _parseDecimal(String value) {
  final parsed = double.tryParse(value.replaceAll(',', '').trim());
  return parsed != null && parsed.isFinite ? parsed : null;
}

int? _parseInteger(String value) {
  return int.tryParse(value.replaceAll(',', '').trim());
}
