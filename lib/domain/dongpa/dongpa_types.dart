import 'dongpa_config.dart';

class PriceBar {
  const PriceBar({required this.date, required this.close});
  final DateTime date;
  final double close;
}

class WeekMode {
  const WeekMode({
    required this.start,
    required this.end,
    required this.mode,
    this.rsi,
    this.previousRsi,
  });

  final DateTime start;
  final DateTime end;
  final DongpaMode mode;
  final double? rsi;
  final double? previousRsi;
}

class SimRow {
  const SimRow({
    required this.date,
    required this.tradingDay,
    required this.season,
    required this.mode,
    required this.seedAmount,
    required this.buyOrderPrice,
    required this.closePrice,
    this.cashBlocked = false,
    this.buyFillPrice,
    this.buyQty,
    this.buyAmount,
    this.buyCommission,
    this.sellTargetPrice,
    this.stopLossDate,
    this.sellDate,
    this.sellFillPrice,
    this.sellAmount,
    this.sellCommissionSec,
    this.realizedPnl,
    required this.holdingQty,
    required this.evaluationAmount,
    required this.cashBalance,
    required this.totalAssets,
    required this.capital,
    required this.isRenewed,
    this.compoundAmount,
    this.periodRealizedPnl,
    this.withdrawalRate,
    this.withdrawalAmount,
    this.effectiveProfitCompoundRate,
    this.effectiveLossCompoundRate,
  });

  final DateTime date;
  final int tradingDay;

  /// Entry-wave counter: increments only when the
  /// holding goes flat (0) and then re-opens (>0). Computed in [simulate].
  final int season;
  final DongpaMode mode;
  final double? seedAmount;
  final double? buyOrderPrice;
  final double closePrice;
  final bool cashBlocked;
  final double? buyFillPrice;
  final int? buyQty;
  final double? buyAmount;
  final double? buyCommission;
  final double? sellTargetPrice;
  final DateTime? stopLossDate;
  final DateTime? sellDate;
  final double? sellFillPrice;
  final double? sellAmount;
  final double? sellCommissionSec;
  final double? realizedPnl;
  final int holdingQty;
  final double evaluationAmount;
  final double cashBalance;
  final double totalAssets;
  final double capital;
  final bool isRenewed;
  final double? compoundAmount;
  final double? periodRealizedPnl;
  final double? withdrawalRate;
  final double? withdrawalAmount;
  final double? effectiveProfitCompoundRate;
  final double? effectiveLossCompoundRate;
}

class DongpaBoardRow {
  const DongpaBoardRow({
    required this.date,
    this.isProjection = false,
    required this.season,
    required this.week,
    required this.tradingDay,
    required this.mode,
    this.seedAmount,
    this.buyOrderPrice,
    this.closePrice,
    this.buyFillPrice,
    this.buyQty,
    this.buyAmount,
    this.buyCommission,
    this.sellTargetPrice,
    this.stopLossDate,
    this.sellDate,
    this.sellFillPrice,
    this.sellAmount,
    this.sellCommissionSec,
    this.daysHeld,
    required this.holdingQty,
    this.currentEvalPnl,
    this.currentEvalPnlRate,
    this.realizedPnl,
    required this.evaluationAmount,
    required this.cashBalance,
    required this.totalAssets,
    required this.capital,
    required this.isRenewed,
    this.compoundAmount,
    this.periodRealizedPnl,
    this.withdrawalRate,
    this.withdrawalAmount,
    this.effectiveProfitCompoundRate,
    this.effectiveLossCompoundRate,
  });

  final String date;

  /// Generated beyond the simulation cutoff, even if a price has arrived.
  /// Projected balances are frozen and must never count as observations.
  final bool isProjection;
  final int season;
  final int week;
  final int tradingDay;
  final String mode;
  final double? seedAmount;
  final double? buyOrderPrice;
  final double? closePrice;
  final double? buyFillPrice;
  final int? buyQty;
  final double? buyAmount;
  final double? buyCommission;
  final double? sellTargetPrice;
  final String? stopLossDate;
  final String? sellDate;
  final double? sellFillPrice;
  final double? sellAmount;
  final double? sellCommissionSec;
  final int? daysHeld;
  final int holdingQty;
  final double? currentEvalPnl;
  final double? currentEvalPnlRate;
  final double? realizedPnl;
  final double evaluationAmount;
  final double cashBalance;
  final double totalAssets;
  final double capital;
  final bool isRenewed;
  final double? compoundAmount;
  final double? periodRealizedPnl;
  final double? withdrawalRate;
  final double? withdrawalAmount;
  final double? effectiveProfitCompoundRate;
  final double? effectiveLossCompoundRate;

  bool isOpen(String asOfDate) =>
      buyFillPrice != null &&
      (sellDate == null || sellDate!.compareTo(asOfDate) > 0);

  DongpaBoardRow copyWith({
    double? currentEvalPnl,
    double? currentEvalPnlRate,
    int? daysHeld,
  }) => DongpaBoardRow(
    date: date,
    isProjection: isProjection,
    season: season,
    week: week,
    tradingDay: tradingDay,
    mode: mode,
    seedAmount: seedAmount,
    buyOrderPrice: buyOrderPrice,
    closePrice: closePrice,
    buyFillPrice: buyFillPrice,
    buyQty: buyQty,
    buyAmount: buyAmount,
    buyCommission: buyCommission,
    sellTargetPrice: sellTargetPrice,
    stopLossDate: stopLossDate,
    sellDate: sellDate,
    sellFillPrice: sellFillPrice,
    sellAmount: sellAmount,
    sellCommissionSec: sellCommissionSec,
    daysHeld: daysHeld ?? this.daysHeld,
    holdingQty: holdingQty,
    currentEvalPnl: currentEvalPnl ?? this.currentEvalPnl,
    currentEvalPnlRate: currentEvalPnlRate ?? this.currentEvalPnlRate,
    realizedPnl: realizedPnl,
    evaluationAmount: evaluationAmount,
    cashBalance: cashBalance,
    totalAssets: totalAssets,
    capital: capital,
    isRenewed: isRenewed,
    compoundAmount: compoundAmount,
    periodRealizedPnl: periodRealizedPnl,
    withdrawalRate: withdrawalRate,
    withdrawalAmount: withdrawalAmount,
    effectiveProfitCompoundRate: effectiveProfitCompoundRate,
    effectiveLossCompoundRate: effectiveLossCompoundRate,
  );
}

/// A strategy may keep the entry price to explain a stop. It must never
/// become a limit, projected proceeds or the submission price for a MOC.
mixin DongpaOrderPricing {
  String get orderType;
  double get price;
  bool get isMarketOnClose => orderType.endsWith('MOC');
  String get brokerPrice => isMarketOnClose ? '0' : price.toStringAsFixed(2);
}

class DongpaOrderLine with DongpaOrderPricing {
  const DongpaOrderLine({
    required this.orderType,
    required this.price,
    required this.qty,
    required this.sourceDate,
    this.reservationDate,
    this.stopLossDate,
  });

  @override
  final String orderType;
  @override
  final double price;
  final int qty;
  final String sourceDate;
  final String? reservationDate;
  final String? stopLossDate;
}

class DongpaMergedOrderLine with DongpaOrderPricing {
  const DongpaMergedOrderLine({
    required this.orderType,
    required this.price,
    required this.qty,
    required this.sourceDates,
  });

  @override
  final String orderType;
  @override
  final double price;
  final int qty;
  final List<String> sourceDates;
}

class DongpaMobileOrderCard with DongpaOrderPricing {
  const DongpaMobileOrderCard({
    required this.orderType,
    required this.price,
    required this.qty,
    required this.sourceDate,
    this.reservationDate,
    this.stopLossDate,
  });

  @override
  final String orderType;
  @override
  final double price;
  final int qty;
  final String sourceDate;
  final String? reservationDate;
  final String? stopLossDate;
}

class DongpaPendingPosition {
  const DongpaPendingPosition({
    required this.buyDate,
    this.buyPrice,
    this.sellTargetPrice,
    this.qty,
    this.pnlRate,
    this.stopLossDate,
  });

  final String buyDate;
  final double? buyPrice;
  final double? sellTargetPrice;
  final int? qty;
  final double? pnlRate;
  final String? stopLossDate;
}

class DongpaYesterdayFill {
  const DongpaYesterdayFill({
    required this.orderType,
    this.fillPrice,
    this.qty,
    required this.tradeDate,
  });

  final String orderType;
  final double? fillPrice;
  final int? qty;
  final String tradeDate;
}

class DongpaMobileSummary {
  const DongpaMobileSummary({
    required this.season,
    required this.buyCount,
    required this.stopLossCount,
    required this.seasonRealizedPnl,
    required this.seasonRealizedBuyPnlRate,
    required this.seasonRealizedCapitalPnlRate,
    required this.unrealizedPnl,
    required this.unrealizedBuyPnlRate,
    required this.unrealizedCapitalPnlRate,
  });

  final int season;
  final int buyCount;
  final int stopLossCount;
  final double seasonRealizedPnl;
  final double seasonRealizedBuyPnlRate;
  final double seasonRealizedCapitalPnlRate;
  final double unrealizedPnl;
  final double unrealizedBuyPnlRate;
  final double unrealizedCapitalPnlRate;
}

class DongpaCumulativeSummary {
  const DongpaCumulativeSummary({
    required this.totalRealizedPnl,
    required this.unrealizedPnl,
    required this.totalAssets,
    required this.assetPnlRate,
  });

  final double totalRealizedPnl;
  final double unrealizedPnl;
  final double totalAssets;
  final double assetPnlRate;
}

class DongpaMobileView {
  const DongpaMobileView({
    required this.asOfDate,
    required this.previousTradingDate,
    required this.season,
    required this.tradingDay,
    required this.holdingQty,
    required this.orderCards,
    required this.pendingPositions,
    required this.yesterdayFills,
    required this.seasonSummary,
    required this.cumulativeSummary,
  });

  final String asOfDate;
  final String previousTradingDate;
  final int season;
  final int tradingDay;
  final int holdingQty;
  final List<DongpaMobileOrderCard> orderCards;
  final List<DongpaPendingPosition> pendingPositions;
  final List<DongpaYesterdayFill> yesterdayFills;
  final DongpaMobileSummary seasonSummary;
  final DongpaCumulativeSummary cumulativeSummary;
}

class DongpaBoardSummary {
  const DongpaBoardSummary({
    this.latestPrice,
    required this.assetPnlRate,
    required this.openPositionCount,
    required this.pendingPositionCount,
    required this.todayStopLossCount,
    required this.totalHoldQty,
    required this.totalBuyAmount,
    this.totalEvalAmount,
    this.totalEvalPnl,
  });

  final double? latestPrice;
  final double assetPnlRate;
  final int openPositionCount;
  final int pendingPositionCount;
  final int todayStopLossCount;
  final int totalHoldQty;
  final double totalBuyAmount;
  final double? totalEvalAmount;
  final double? totalEvalPnl;
}

class DongpaState {
  const DongpaState({
    required this.records,
    required this.prices,
    required this.currentMode,
    required this.currentCapital,
    required this.totalRealizedPnl,
    required this.holdingQty,
    required this.cashBalance,
    required this.totalAssets,
    required this.boardSummary,
    required this.mobileSummary,
    required this.mobileView,
    required this.orderLines,
    required this.mergedOrderLines,
    required this.weekModes,
    this.buyOrderQty,
    this.pendingStopLossDate,
    this.fetchedAt,
    this.lastPriceDate,
  });

  final List<DongpaBoardRow> records;
  final List<PriceBar> prices;
  final String currentMode;
  final double currentCapital;
  final double totalRealizedPnl;
  final int holdingQty;
  final double cashBalance;
  final double totalAssets;
  final DongpaBoardSummary boardSummary;
  final DongpaMobileSummary mobileSummary;
  final DongpaMobileView mobileView;
  final List<DongpaOrderLine> orderLines;
  final List<DongpaMergedOrderLine> mergedOrderLines;
  final List<WeekMode> weekModes;
  final int? buyOrderQty;
  final String? pendingStopLossDate;
  final String? fetchedAt;
  final String? lastPriceDate;
}

class DongpaPriceData {
  const DongpaPriceData({
    required this.prices,
    required this.rsiPrices,
    required this.symbolPrices,
    this.fetchedAt,
    this.simCutoff,
    this.sourceVersion,
    this.referenceToday,
    this.weeklyRsiValues = const [],
  });

  final List<(String, double)> prices;
  final List<(String, double)> rsiPrices;
  final Map<String, List<(String, double)>> symbolPrices;
  final String? fetchedAt;
  final String? simCutoff;
  final String? sourceVersion;
  final String? referenceToday;
  final List<(String, String, double)> weeklyRsiValues;

  DongpaPriceData copyWith({
    List<(String, double)>? prices,
    List<(String, double)>? rsiPrices,
    Map<String, List<(String, double)>>? symbolPrices,
    String? fetchedAt,
    String? simCutoff,
    String? sourceVersion,
    String? referenceToday,
    List<(String, String, double)>? weeklyRsiValues,
    bool clearSimCutoff = false,
  }) => DongpaPriceData(
    prices: prices ?? this.prices,
    rsiPrices: rsiPrices ?? this.rsiPrices,
    symbolPrices: symbolPrices ?? this.symbolPrices,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    simCutoff: clearSimCutoff ? null : simCutoff ?? this.simCutoff,
    sourceVersion: sourceVersion ?? this.sourceVersion,
    referenceToday: referenceToday ?? this.referenceToday,
    weeklyRsiValues: weeklyRsiValues ?? this.weeklyRsiValues,
  );

  factory DongpaPriceData.fromJson(Map<String, dynamic> j) {
    List<(String, double)> parsePairs(dynamic raw) {
      if (raw == null) return [];
      return (raw as List)
          .map((e) => ((e as List)[0] as String, (e[1] as num).toDouble()))
          .toList();
    }

    Map<String, List<(String, double)>> parseSymbolMap(dynamic raw) {
      if (raw == null) return {};
      return (raw as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, parsePairs(v)),
      );
    }

    List<(String, String, double)> parseWeeklyRsi(dynamic raw) {
      if (raw == null) return [];
      return (raw as List)
          .map(
            (e) => (
              (e as List)[0] as String,
              e[1] as String,
              (e[2] as num).toDouble(),
            ),
          )
          .toList();
    }

    return DongpaPriceData(
      prices: parsePairs(j['prices']),
      rsiPrices: parsePairs(j['rsi_prices']),
      symbolPrices: parseSymbolMap(j['symbol_prices']),
      fetchedAt: j['fetched_at'] as String?,
      simCutoff: j['sim_cutoff'] as String?,
      sourceVersion: j['source_version'] as String?,
      referenceToday: j['reference_today'] as String?,
      weeklyRsiValues: parseWeeklyRsi(j['weekly_rsi_values']),
    );
  }

  Map<String, dynamic> toJson() => {
    'prices': prices.map((e) => [e.$1, e.$2]).toList(),
    'rsi_prices': rsiPrices.map((e) => [e.$1, e.$2]).toList(),
    'symbol_prices': symbolPrices.map(
      (k, v) => MapEntry(k, v.map((e) => [e.$1, e.$2]).toList()),
    ),
    'fetched_at': fetchedAt,
    'sim_cutoff': simCutoff,
    'source_version': sourceVersion,
    'reference_today': referenceToday,
    'weekly_rsi_values': weeklyRsiValues
        .map((e) => [e.$1, e.$2, e.$3])
        .toList(),
  };

  bool get isEmpty => prices.isEmpty || rsiPrices.isEmpty;

  bool get isStale {
    if (fetchedAt == null) return true;
    try {
      final fetched = DateTime.parse(fetchedAt!);
      return DateTime.now().toUtc().difference(fetched).inHours >= 20;
    } catch (_) {
      return true;
    }
  }
}
