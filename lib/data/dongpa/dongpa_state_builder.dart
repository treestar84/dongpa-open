import '../../core/trading_date.dart';
import '../../core/date_format.dart';
import '../../domain/dongpa/dongpa_capital_adjustment.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_execution_exception.dart';
import '../../domain/dongpa/dongpa_types.dart';
import 'dongpa_calc.dart';
import 'dongpa_mode.dart';
import '../../domain/dongpa/dongpa_sell_logic.dart';
import 'dongpa_simulator.dart';

DateTime _parseDate(String s) {
  final p = s.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

int _findWeekIndex(List<WeekMode> weekModes, DateTime date) {
  for (var i = 0; i < weekModes.length; i++) {
    if (_weekModeCoversDate(weekModes[i], date)) {
      return i + 1;
    }
  }
  return 1;
}

bool _weekModeCoversDate(WeekMode weekMode, DateTime date) {
  if (!date.isBefore(weekMode.start) && !date.isAfter(weekMode.end)) {
    return true;
  }
  return mondayOfWeek(weekMode.start) == mondayOfWeek(date) &&
      date.isAfter(weekMode.end);
}

DongpaState buildDongpaState({
  required DongpaConfig config,
  required DongpaPriceData priceData,
  required Set<DateTime> holidays,
  DateTime? simCutoff,
  required DateTime realToday,
  // 큰루프 자본 조정(REQ-058). 기본 빈 목록 = 기존 동작 100% 동일.
  List<DongpaCapitalAdjustment> capitalAdjustments = const [],
  // 집행예외(ADR-0008). 기본 빈 목록 = 기존 동작 100% 동일.
  List<DongpaExecutionException> executionExceptions = const [],
}) {
  if (priceData.isEmpty) {
    return _emptyState(config, priceData.fetchedAt);
  }

  final prices = priceData.prices.map((e) => (_parseDate(e.$1), e.$2)).toList()
    ..sort((a, b) => a.$1.compareTo(b.$1));

  final weekModes = computeWeekModes(
    priceData.prices,
    priceData.rsiPrices,
    config.startDate,
    weeklyRsiValues: priceData.weeklyRsiValues,
  );

  final lastPriceDate = prices.isEmpty ? realToday : prices.last.$1;
  final simToday = simCutoff ?? lastPriceDate;
  final effectiveRealToday = priceData.referenceToday == null
      ? realToday
      : _parseDate(priceData.referenceToday!);

  final simRows = simulate(
    config,
    prices,
    weekModes,
    holidays,
    simToday,
    capitalAdjustments: capitalAdjustments,
    executionExceptions: executionExceptions,
  );

  final records = simRows.map((r) => _simRowToBoard(r, weekModes)).toList();

  records.addAll(
    _buildPendingRows(
      config: config,
      prices: prices,
      weekModes: weekModes,
      holidays: holidays,
      simToday: simToday,
      realToday: effectiveRealToday,
      simRows: simRows,
    ),
  );

  final priceBars = prices
      .where((p) => !p.$1.isBefore(shiftCivilDate(config.startDate, -1)))
      .map((p) => PriceBar(date: p.$1, close: p.$2))
      .toList();

  _enrichBoardRows(records, priceBars);

  final last = records.isEmpty ? null : records.last;
  final pendingStopLossDate = _calcPendingStopLossDate(last, config, holidays);
  final buyOrderQty = _calcBuyOrderQty(records, config);
  final boardSummary = _buildBoardSummary(
    records,
    priceBars,
    config.initialCapital,
  );
  final mobileSummary = _buildMobileSummary(records, config.initialCapital);
  final totalRealizedPnl = records.fold(
    0.0,
    (s, r) => s + (r.realizedPnl ?? 0.0),
  );
  final orderLines = _buildOrderLines(
    records,
    buyOrderQty,
    pendingStopLossDate,
    holidays,
  );
  final mergedOrderLines = _buildMergedOrderLines(orderLines);
  final mobileView = _buildMobileView(
    records: records,
    mobileSummary: mobileSummary,
    boardSummary: boardSummary,
    orderLines: orderLines,
    totalRealizedPnl: totalRealizedPnl,
    totalAssets: last?.totalAssets ?? config.initialCapital,
    holidays: holidays,
  );

  return DongpaState(
    records: records,
    prices: priceBars,
    currentMode: last?.mode ?? 'SF',
    currentCapital: last?.capital ?? config.initialCapital,
    totalRealizedPnl: totalRealizedPnl,
    holdingQty: last?.holdingQty ?? 0,
    cashBalance: last?.cashBalance ?? config.initialCapital,
    totalAssets: last?.totalAssets ?? config.initialCapital,
    boardSummary: boardSummary,
    mobileSummary: mobileSummary,
    mobileView: mobileView,
    orderLines: orderLines,
    mergedOrderLines: mergedOrderLines,
    weekModes: weekModes,
    buyOrderQty: buyOrderQty,
    pendingStopLossDate: pendingStopLossDate,
    fetchedAt: priceData.fetchedAt,
    lastPriceDate: prices.isEmpty ? null : dateDash(prices.last.$1),
  );
}

DongpaBoardRow _simRowToBoard(SimRow r, List<WeekMode> weekModes) {
  final investWeek = _findWeekIndex(weekModes, r.date);

  return DongpaBoardRow(
    date: dateDash(r.date),
    season: r.season,
    week: investWeek,
    tradingDay: r.tradingDay,
    mode: r.mode == DongpaMode.safe ? 'SF' : 'AG',
    seedAmount: r.seedAmount,
    buyOrderPrice: r.buyOrderPrice,
    closePrice: r.closePrice,
    buyFillPrice: r.buyFillPrice,
    buyQty: r.buyQty,
    buyAmount: r.buyAmount,
    buyCommission: r.buyCommission,
    sellTargetPrice: r.sellTargetPrice,
    stopLossDate: r.stopLossDate != null ? dateDash(r.stopLossDate!) : null,
    sellDate: r.sellDate != null ? dateDash(r.sellDate!) : null,
    sellFillPrice: r.sellFillPrice,
    sellAmount: r.sellAmount,
    sellCommissionSec: r.sellCommissionSec,
    holdingQty: r.holdingQty,
    realizedPnl: r.realizedPnl,
    evaluationAmount: r.evaluationAmount,
    cashBalance: r.cashBalance,
    totalAssets: r.totalAssets,
    capital: r.capital,
    isRenewed: r.isRenewed,
    compoundAmount: r.compoundAmount,
    periodRealizedPnl: r.periodRealizedPnl,
    withdrawalRate: r.withdrawalRate,
    withdrawalAmount: r.withdrawalAmount,
    effectiveProfitCompoundRate: r.effectiveProfitCompoundRate,
    effectiveLossCompoundRate: r.effectiveLossCompoundRate,
  );
}

List<DongpaBoardRow> _buildPendingRows({
  required DongpaConfig config,
  required List<(DateTime, double)> prices,
  required List<WeekMode> weekModes,
  required Set<DateTime> holidays,
  required DateTime simToday,
  required DateTime realToday,
  required List<SimRow> simRows,
}) {
  final rows = <DongpaBoardRow>[];
  var cursor = nextTradingDay(simToday, holidays);
  var pendingOffset = 0;
  var prevClose = prices
      .cast<(DateTime, double)?>()
      .lastWhere((p) => !p!.$1.isAfter(simToday), orElse: () => null)
      ?.$2;

  final lastSim = simRows.isEmpty ? null : simRows.last;

  // Continue the entry-wave season across the sim/pending boundary
  // instead of recomputing it from the renewal period. The projection freezes
  // holdings (no future fills are modeled), so the season only changes if the
  // book re-opens from flat — applied here with the same flat->held rule.
  var pendingSeason = lastSim?.season ?? 1;
  var prevHolding = lastSim?.holdingQty ?? 0;

  while (!cursor.isAfter(realToday)) {
    pendingOffset++;
    if (prevClose != null) {
      final mode =
          weekModes
              .cast<WeekMode?>()
              .firstWhere(
                (wm) => _weekModeCoversDate(wm!, cursor),
                orElse: () => null,
              )
              ?.mode ??
          DongpaMode.safe;

      final buyOrder = calcBuyOrderPrice(
        prevClose,
        mode,
        config.safeBuyRate,
        config.aggressiveBuyRate,
      );
      final investWeek = _findWeekIndex(weekModes, cursor);

      final pendingCapital = lastSim?.capital ?? config.initialCapital;
      final pendingCash = lastSim?.cashBalance ?? config.initialCapital;
      final pendingSeed = calcEffectiveSeedAmount(
        pendingCapital,
        pendingCash,
        config.seedSplit,
      );

      final yahooClose = prices
          .cast<(DateTime, double)?>()
          .firstWhere((p) => p!.$1 == cursor, orElse: () => null)
          ?.$2;

      final tradingDay = (lastSim?.tradingDay ?? 0) + pendingOffset;

      final pendingHolding = lastSim?.holdingQty ?? 0;
      if (pendingHolding > 0 && prevHolding == 0) pendingSeason++;
      prevHolding = pendingHolding;

      rows.add(
        DongpaBoardRow(
          date: dateDash(cursor),
          isProjection: true,
          season: pendingSeason,
          week: investWeek,
          tradingDay: tradingDay,
          mode: mode == DongpaMode.safe ? 'SF' : 'AG',
          seedAmount: pendingSeed,
          buyOrderPrice: buyOrder,
          closePrice: yahooClose,
          holdingQty: lastSim?.holdingQty ?? 0,
          evaluationAmount: lastSim?.evaluationAmount ?? 0.0,
          cashBalance: lastSim?.cashBalance ?? config.initialCapital,
          totalAssets: lastSim?.totalAssets ?? config.initialCapital,
          // Projection assumption: capital is frozen at the last simulated
          // value. Future fills/sells are not modeled, so a renewal boundary
          // (S % renewalPeriod == 0) in this window is intentionally not
          // re-compounded here.
          capital: pendingCapital,
          isRenewed: false,
        ),
      );

      if (yahooClose != null) prevClose = yahooClose;
    }
    cursor = nextTradingDay(cursor, holidays);
  }

  return rows;
}

String? _calcPendingStopLossDate(
  DongpaBoardRow? last,
  DongpaConfig config,
  Set<DateTime> holidays,
) {
  if (last == null || last.buyOrderPrice == null || last.buyFillPrice != null) {
    return null;
  }
  final buyDate = _parseDate(last.date);
  final holdDays = last.mode == 'AG'
      ? config.aggressiveHoldDays
      : config.safeHoldDays;
  return dateDash(calcStopLossDate(buyDate, holdDays, holidays));
}

void _enrichBoardRows(List<DongpaBoardRow> records, List<PriceBar> prices) {
  final latestPrice = prices.isEmpty ? null : prices.last.close;
  final lastPricedDate = prices.isEmpty ? '' : dateDash(prices.last.date);
  final todayDate = records.isEmpty ? '' : records.last.date;

  for (var i = 0; i < records.length; i++) {
    final r = records[i];
    final daysHeld = r.buyFillPrice != null
        ? prices
              .where(
                (p) =>
                    dateDash(p.date).compareTo(r.date) > 0 &&
                    dateDash(p.date).compareTo(lastPricedDate) <= 0,
              )
              .length
        : null;

    final open = r.isOpen(todayDate);
    final evalPnl =
        (latestPrice != null &&
            r.buyFillPrice != null &&
            r.buyQty != null &&
            open)
        ? (latestPrice - r.buyFillPrice!) * r.buyQty!
        : null;
    final evalPnlRate =
        (latestPrice != null &&
            r.buyFillPrice != null &&
            r.buyFillPrice! > 0 &&
            open)
        ? (latestPrice - r.buyFillPrice!) / r.buyFillPrice! * 100
        : null;

    records[i] = r.copyWith(
      daysHeld: daysHeld,
      currentEvalPnl: evalPnl,
      currentEvalPnlRate: evalPnlRate,
    );
  }
}

int? _calcBuyOrderQty(List<DongpaBoardRow> records, DongpaConfig config) {
  if (records.isEmpty) return null;
  final last = records.last;
  final asOfDate = last.date;
  final openCount = records.where((r) => r.isOpen(asOfDate)).length;
  if (openCount >= config.seedSplit) return null;
  if (last.seedAmount == null || last.buyOrderPrice == null) return null;
  final qty = calcBuyQty(last.seedAmount!, last.buyOrderPrice!);
  return qty > 0 ? qty : null;
}

DongpaBoardSummary _buildBoardSummary(
  List<DongpaBoardRow> records,
  List<PriceBar> prices,
  double initialCapital,
) {
  final todayDate = records.isEmpty ? '' : records.last.date;
  final latestPrice = prices.isEmpty ? null : prices.last.close;

  final openPositions = records.where((r) => r.isOpen(todayDate)).toList();
  final pendingCount = openPositions
      .where((r) => (r.stopLossDate ?? '').compareTo(todayDate) > 0)
      .length;
  final todayStopLossCount = openPositions
      .where((r) => r.stopLossDate == todayDate)
      .length;
  final totalHoldQty = openPositions.fold(0, (s, r) => s + (r.buyQty ?? 0));
  final totalBuyAmount = openPositions.fold(
    0.0,
    (s, r) => s + (r.buyFillPrice ?? 0) * (r.buyQty ?? 0),
  );
  final totalEvalAmount = latestPrice != null
      ? totalHoldQty * latestPrice
      : null;
  final totalEvalPnl = totalEvalAmount != null
      ? totalEvalAmount - totalBuyAmount
      : null;
  final totalAssets = records.isEmpty
      ? initialCapital
      : records.last.totalAssets;
  final assetPnlRate = initialCapital > 0
      ? (totalAssets - initialCapital) / initialCapital * 100
      : 0.0;

  return DongpaBoardSummary(
    latestPrice: latestPrice,
    assetPnlRate: assetPnlRate,
    openPositionCount: openPositions.length,
    pendingPositionCount: pendingCount,
    todayStopLossCount: todayStopLossCount,
    totalHoldQty: totalHoldQty,
    totalBuyAmount: totalBuyAmount,
    totalEvalAmount: totalEvalAmount,
    totalEvalPnl: totalEvalPnl,
  );
}

DongpaMobileSummary _buildMobileSummary(
  List<DongpaBoardRow> records,
  double initialCapital,
) {
  final last = records.isEmpty ? null : records.last;
  final todayDate = last?.date ?? '';
  final season = last?.season ?? 1;

  final seasonRecords = records.where((r) => r.season == season).toList();
  final buyCount = seasonRecords.where((r) => r.buyFillPrice != null).length;
  final stopLossCount = seasonRecords
      .where((r) => r.sellDate != null && r.sellDate == r.stopLossDate)
      .length;
  final seasonRealizedPnl = seasonRecords.fold(
    0.0,
    (s, r) => s + (r.realizedPnl ?? 0.0),
  );
  final seasonClosedCost = seasonRecords
      .where((r) => r.sellDate != null && r.realizedPnl != null)
      .fold(0.0, (s, r) => s + (r.buyAmount ?? 0.0) + (r.buyCommission ?? 0.0));
  final openCost = records
      .where((r) => r.isOpen(todayDate))
      .fold(0.0, (s, r) => s + (r.buyAmount ?? 0.0) + (r.buyCommission ?? 0.0));
  final unrealizedPnl = (last?.evaluationAmount ?? 0.0) - openCost;

  return DongpaMobileSummary(
    season: season,
    buyCount: buyCount,
    stopLossCount: stopLossCount,
    seasonRealizedPnl: seasonRealizedPnl,
    seasonRealizedBuyPnlRate: seasonClosedCost > 0
        ? seasonRealizedPnl / seasonClosedCost
        : 0.0,
    seasonRealizedCapitalPnlRate: initialCapital > 0
        ? seasonRealizedPnl / initialCapital
        : 0.0,
    unrealizedPnl: unrealizedPnl,
    unrealizedBuyPnlRate: openCost > 0 ? unrealizedPnl / openCost : 0.0,
    unrealizedCapitalPnlRate: initialCapital > 0
        ? unrealizedPnl / initialCapital
        : 0.0,
  );
}

List<DongpaOrderLine> _buildOrderLines(
  List<DongpaBoardRow> records,
  int? buyOrderQty,
  String? pendingStopLossDate,
  Set<DateTime> holidays,
) {
  if (records.isEmpty) return [];
  final last = records.last;
  final todayDate = last.date;
  final lines = <DongpaOrderLine>[];

  if (last.buyOrderPrice != null && buyOrderQty != null) {
    lines.add(
      DongpaOrderLine(
        orderType: 'BUY_LOC',
        price: last.buyOrderPrice!,
        qty: buyOrderQty,
        sourceDate: last.date,
        stopLossDate: pendingStopLossDate,
      ),
    );
  }

  for (final r in records.where((r) => r.isOpen(todayDate))) {
    if (r.buyQty == null) continue;

    if (r.stopLossDate == todayDate) {
      if (r.buyFillPrice != null) {
        lines.add(
          DongpaOrderLine(
            orderType: 'SELL_MOC',
            price: r.buyFillPrice!,
            qty: r.buyQty!,
            sourceDate: r.date,
            stopLossDate: r.stopLossDate,
          ),
        );
      }
      continue;
    }

    if (r.sellTargetPrice == null || r.stopLossDate == null) continue;
    final stopLoss = _parseDate(r.stopLossDate!);
    final reservationDate = dateDash(prevTradingDay(stopLoss, holidays));
    lines.add(
      DongpaOrderLine(
        orderType: 'SELL_LOC',
        price: r.sellTargetPrice!,
        qty: r.buyQty!,
        sourceDate: r.date,
        reservationDate: reservationDate,
        stopLossDate: r.stopLossDate,
      ),
    );
  }

  return lines;
}

List<DongpaMergedOrderLine> _buildMergedOrderLines(
  List<DongpaOrderLine> lines,
) {
  final merged = <DongpaMergedOrderLine>[];
  for (final line in lines) {
    if (line.orderType == 'SELL_LOC') {
      int? existingIdx;
      for (var i = 0; i < merged.length; i++) {
        if (merged[i].orderType == 'SELL_LOC' &&
            (merged[i].price - line.price).abs() <= 0.01) {
          existingIdx = i;
          break;
        }
      }
      if (existingIdx != null) {
        final existing = merged[existingIdx];
        merged[existingIdx] = DongpaMergedOrderLine(
          orderType: existing.orderType,
          price: existing.price,
          qty: existing.qty + line.qty,
          sourceDates: [...existing.sourceDates, line.sourceDate],
        );
        continue;
      }
    }
    merged.add(
      DongpaMergedOrderLine(
        orderType: line.orderType,
        price: line.price,
        qty: line.qty,
        sourceDates: [line.sourceDate],
      ),
    );
  }

  int rank(String t) => t == 'BUY_LOC'
      ? 0
      : t == 'SELL_LOC'
      ? 1
      : 2;
  merged.sort((a, b) {
    final r = rank(a.orderType).compareTo(rank(b.orderType));
    return r != 0 ? r : a.price.compareTo(b.price);
  });
  return merged;
}

DongpaMobileView _buildMobileView({
  required List<DongpaBoardRow> records,
  required DongpaMobileSummary mobileSummary,
  required DongpaBoardSummary boardSummary,
  required List<DongpaOrderLine> orderLines,
  required double totalRealizedPnl,
  required double totalAssets,
  required Set<DateTime> holidays,
}) {
  final last = records.isEmpty ? null : records.last;
  final asOfDate = last?.date ?? '';
  final prevDate = last != null
      ? dateDash(prevTradingDay(_parseDate(last.date), holidays))
      : '';

  final orderCards = orderLines
      .map(
        (l) => DongpaMobileOrderCard(
          orderType: l.orderType,
          price: l.price,
          qty: l.qty,
          sourceDate: l.sourceDate,
          reservationDate: l.reservationDate,
          stopLossDate: l.stopLossDate,
        ),
      )
      .toList();

  final pendingPositions = records
      .where((r) => r.isOpen(asOfDate) && r.stopLossDate != asOfDate)
      .map(
        (r) => DongpaPendingPosition(
          buyDate: r.date,
          buyPrice: r.buyFillPrice,
          sellTargetPrice: r.sellTargetPrice,
          qty: r.buyQty,
          pnlRate: r.currentEvalPnlRate,
          stopLossDate: r.stopLossDate,
        ),
      )
      .toList();

  final yesterdayFills = <DongpaYesterdayFill>[];
  for (final r in records) {
    if (r.sellDate == prevDate && r.sellFillPrice != null) {
      yesterdayFills.add(
        DongpaYesterdayFill(
          orderType: 'sell',
          fillPrice: r.sellFillPrice,
          qty: r.buyQty,
          tradeDate: prevDate,
        ),
      );
    }
    if (r.date == prevDate && r.buyFillPrice != null) {
      yesterdayFills.add(
        DongpaYesterdayFill(
          orderType: 'buy',
          fillPrice: r.buyFillPrice,
          qty: r.buyQty,
          tradeDate: prevDate,
        ),
      );
    }
  }

  final cumulativeSummary = DongpaCumulativeSummary(
    totalRealizedPnl: totalRealizedPnl,
    unrealizedPnl: mobileSummary.unrealizedPnl,
    totalAssets: totalAssets,
    assetPnlRate: boardSummary.assetPnlRate,
  );

  return DongpaMobileView(
    asOfDate: asOfDate,
    previousTradingDate: prevDate,
    season: mobileSummary.season,
    tradingDay: last?.tradingDay ?? 0,
    holdingQty: last?.holdingQty ?? 0,
    orderCards: orderCards,
    pendingPositions: pendingPositions,
    yesterdayFills: yesterdayFills,
    seasonSummary: mobileSummary,
    cumulativeSummary: cumulativeSummary,
  );
}

DongpaState _emptyState(DongpaConfig config, String? fetchedAt) {
  const emptySummary = DongpaMobileSummary(
    season: 1,
    buyCount: 0,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 0,
    unrealizedBuyPnlRate: 0,
    unrealizedCapitalPnlRate: 0,
  );
  return DongpaState(
    records: const [],
    prices: const [],
    currentMode: 'SF',
    currentCapital: config.initialCapital,
    totalRealizedPnl: 0,
    holdingQty: 0,
    cashBalance: config.initialCapital,
    totalAssets: config.initialCapital,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0,
      openPositionCount: 0,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 0,
      totalBuyAmount: 0,
    ),
    mobileSummary: emptySummary,
    mobileView: DongpaMobileView(
      asOfDate: '',
      previousTradingDate: '',
      season: 1,
      tradingDay: 0,
      holdingQty: 0,
      orderCards: const [],
      pendingPositions: const [],
      yesterdayFills: const [],
      seasonSummary: emptySummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 0,
        totalAssets: config.initialCapital,
        assetPnlRate: 0,
      ),
    ),
    orderLines: const [],
    mergedOrderLines: const [],
    weekModes: const [],
    fetchedAt: fetchedAt,
  );
}
