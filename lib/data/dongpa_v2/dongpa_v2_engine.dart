import 'dart:math' as math;

import 'package:decimal/decimal.dart';

import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../domain/dongpa_v2/dongpa_v2_types.dart';
import 'dongpa_v2_calendar.dart';
import 'dongpa_v2_mode.dart';

class DongpaV2Engine {
  const DongpaV2Engine();

  DongpaV2State build({
    required DongpaV2Settings settings,
    required List<DongpaV2PriceBar> prices,
    required List<DongpaV2PriceBar> rsiPrices,
    required DateTime asOfDate,
    List<(DateTime, DateTime, double)> suppliedWeeklyRsi = const [],
  }) {
    final settingErrors = settings.validate();
    if (settingErrors.isNotEmpty) {
      throw StateError('V2 설정 오류: ${settingErrors.join('; ')}');
    }
    final asOf = _dateOnly(asOfDate);
    final sortedPrices = _normalizePrices(prices, name: 'SOXL');
    final sortedRsiPrices = _normalizePrices(rsiPrices, name: 'QQQ');
    final available = sortedPrices
        .where((bar) => !bar.date.isAfter(asOf))
        .toList(growable: false);
    final tradingBars = available
        .where((bar) => !bar.date.isBefore(settings.startDate))
        .toList(growable: false);
    if (tradingBars.isEmpty) {
      return DongpaV2State(
        rows: const [],
        positions: const [],
        weekModes: const [],
        shadowOrders: const [],
        monthlySummaries: const [],
        seasonSummaries: const [],
        asOfDate: null,
      );
    }
    if (sortedRsiPrices.isEmpty && suppliedWeeklyRsi.isEmpty) {
      throw StateError('V2 RSI 데이터가 없어 주간 모드를 계산할 수 없습니다');
    }
    _validateStrategyPriceContinuity(
      available,
      tradingBars.first.date,
      tradingBars.last.date,
    );
    final initialPreviousClose = _requiredPreviousClose(
      available,
      tradingBars.first.date,
    );
    _validateAdjustmentsHaveTradingRows(settings, tradingBars, asOf);

    final weekModes = computeDongpaV2WeekModes(
      strategyPrices: available,
      rsiPrices: sortedRsiPrices
          .where((bar) => !bar.date.isAfter(asOf))
          .toList(growable: false),
      startDate: settings.startDate,
      suppliedWeeklyRsi: suppliedWeeklyRsi
          .where((entry) => !entry.$2.isAfter(asOf))
          .toList(growable: false),
    );
    if (weekModes.isEmpty) {
      throw StateError('V2 RSI 데이터가 부족하여 주간 모드를 계산할 수 없습니다');
    }
    final paymentDates = _monthlyPaymentDates(tradingBars, settings);
    final seedAdjustments = _adjustmentsByDate(
      settings,
      DongpaV2AdjustmentType.seedIncrease,
    );
    final manualWithdrawals = _adjustmentsByDate(
      settings,
      DongpaV2AdjustmentType.manualWithdrawal,
    );

    final rows = <DongpaV2DailyRow>[];
    final positions = <DongpaV2Position>[];
    final dailyRealized = <Decimal>[];
    var capital = _decimal(settings.initialCapital);
    var cash = capital;
    var cumulativeRealized = Decimal.zero;
    var cumulativeSeedIncrease = Decimal.zero;
    // Uses the cumulative-realized snapshot at the previous
    // positive monthly withdrawal as its baseline (not the sum of withdrawals).
    var previousWithdrawalRealizedBaseline = Decimal.zero;
    var peakAssets = capital;
    var maxDrawdown = 0.0;
    var season = 1;
    var previousHolding = 0;
    var twoRowsAgoHolding = 0;

    for (var index = 0; index < tradingBars.length; index++) {
      final bar = tradingBars[index];
      final date = bar.date;
      final close = _decimal(bar.close);
      final config = settings.effectiveAt(date);
      final mode = dongpaV2ModeAt(weekModes, date);
      final buyRate = mode == DongpaV2Mode.aggressive
          ? config.aggressiveBuyRate
          : config.safeBuyRate;
      final sellRate = mode == DongpaV2Mode.aggressive
          ? config.aggressiveSellRate
          : config.safeSellRate;
      final holdDays = mode == DongpaV2Mode.aggressive
          ? config.aggressiveHoldDays
          : config.safeHoldDays;
      final previousClose = index == 0
          ? initialPreviousClose
          : _decimal(tradingBars[index - 1].close);
      final seedIncrease = seedAdjustments[date] ?? Decimal.zero;
      final manualWithdrawal = manualWithdrawals[date] ?? Decimal.zero;
      cumulativeSeedIncrease += seedIncrease;
      capital += seedIncrease;
      cash += seedIncrease;
      final seedAmount = (capital ~/ Decimal.fromInt(config.maxHorses))
          .toDecimal();
      final buyOrderPrice = (previousClose * (Decimal.one + _decimal(buyRate)))
          .floor(scale: 2);

      final preBuyHorseCount = positions
          .where((position) => position.occupiesSlotBefore(date))
          .length;
      final slotAvailable = preBuyHorseCount < config.maxHorses;
      final orderWithCommission =
          buyOrderPrice * (Decimal.one + _decimal(config.commissionRate));
      final spendable = seedAmount < cash ? seedAmount : cash;
      final quantity = orderWithCommission <= Decimal.zero
          ? 0
          : (spendable ~/ orderWithCommission).toInt();

      DongpaV2BuyStatus buyStatus;
      DongpaV2Position? boughtPosition;
      if (!slotAvailable) {
        buyStatus = DongpaV2BuyStatus.waitingForSlot;
      } else if (close > buyOrderPrice) {
        buyStatus = DongpaV2BuyStatus.unfilled;
      } else if (quantity <= 0) {
        buyStatus = DongpaV2BuyStatus.insufficientCash;
      } else {
        buyStatus = DongpaV2BuyStatus.filled;
        final buyAmount = close * Decimal.fromInt(quantity);
        final buyCommission = buyAmount * _decimal(config.commissionRate);
        final rawSellTarget = close * (Decimal.one + _decimal(sellRate));
        final sellTarget = rawSellTarget.floor(scale: 2);
        final sellTrigger =
            settings.sellTargetPolicy ==
                DongpaV2SellTargetPolicy.rawUnflooredTrigger
            ? rawSellTarget
            : sellTarget;
        final stopLossDate = _stopLossDate(tradingBars, index, holdDays);
        final sell = _findSell(
          settings: settings,
          bars: tradingBars,
          buyIndex: index,
          stopLossDate: stopLossDate,
          target: sellTrigger,
          qty: quantity,
          buyAmount: buyAmount,
          buyCommission: buyCommission,
        );
        boughtPosition = DongpaV2Position(
          buyDate: date,
          mode: mode,
          buyFillPrice: close,
          qty: quantity,
          buyAmount: buyAmount,
          buyCommission: buyCommission,
          sellTargetPrice: sellTarget,
          stopLossDate: stopLossDate,
          sellDate: sell.date,
          sellFillPrice: sell.fill,
          sellAmount: sell.amount,
          sellFees: sell.fees,
          realizedPnl: sell.realized,
        );
        positions.add(boughtPosition);
        cash -= buyAmount + buyCommission;
      }

      var todayRealized = Decimal.zero;
      for (final position in positions) {
        if (position.sellDate == date) {
          cash +=
              (position.sellAmount ?? Decimal.zero) -
              (position.sellFees ?? Decimal.zero);
          todayRealized += position.realizedPnl ?? Decimal.zero;
        }
      }
      dailyRealized.add(todayRealized);
      cumulativeRealized += todayRealized;

      final tradingDay = index + 1;
      final isRenewalDay = tradingDay % config.renewalPeriod == 0;
      Decimal? periodRealizedPnl;
      Decimal? compoundAmount;
      if (isRenewalDay) {
        final begin = math.max(0, dailyRealized.length - config.renewalPeriod);
        final periodSum = dailyRealized
            .skip(begin)
            .fold(Decimal.zero, (sum, value) => sum + value);
        periodRealizedPnl = periodSum;
        final compoundRate = periodSum > Decimal.zero
            ? config.profitCompoundRate
            : config.lossCompoundRate;
        compoundAmount = periodSum * _decimal(compoundRate);
      }
      capital += compoundAmount ?? Decimal.zero;

      var monthlyWithdrawal = Decimal.zero;
      if (paymentDates[_monthKey(date)] == date) {
        final withdrawableProfit =
            cumulativeRealized - previousWithdrawalRealizedBaseline;
        if (withdrawableProfit > Decimal.zero) {
          monthlyWithdrawal =
              withdrawableProfit * _decimal(config.monthlyWithdrawalRate);
          if (monthlyWithdrawal > Decimal.zero) {
            previousWithdrawalRealizedBaseline = cumulativeRealized;
          }
        }
      }
      final totalWithdrawal = monthlyWithdrawal + manualWithdrawal;
      if (totalWithdrawal > cash) {
        throw StateError(
          'V2 출금액이 가용 현금을 초과합니다: '
          '${_dateLabel(date)} 출금=$totalWithdrawal 현금=$cash',
        );
      }
      cash -= totalWithdrawal;

      final postSellOpen = positions
          .where((position) => position.isOpenAfter(date))
          .toList(growable: false);
      final postSellHorseCount = postSellOpen.length;
      final holdingQty = postSellOpen.fold(0, (sum, p) => sum + p.qty);
      // V2 advances the season one row after holdings first become zero,
      // including a second flat row before re-entry.
      if (twoRowsAgoHolding > 0 && previousHolding == 0) season++;
      twoRowsAgoHolding = previousHolding;
      previousHolding = holdingQty;

      final evaluationAmount = close * Decimal.fromInt(holdingQty);
      final totalAssets = cash + evaluationAmount;
      if (totalAssets > peakAssets) peakAssets = totalAssets;
      final drawdown = peakAssets == Decimal.zero
          ? 0.0
          : (totalAssets / peakAssets).toDouble() - 1;
      if (drawdown < maxDrawdown) maxDrawdown = drawdown;
      final investedCapital =
          _decimal(settings.initialCapital) + cumulativeSeedIncrease;
      final returnRate = investedCapital == Decimal.zero
          ? 0.0
          : (totalAssets / investedCapital).toDouble() - 1;

      rows.add(
        DongpaV2DailyRow(
          date: date,
          tradingDay: tradingDay,
          season: season,
          mode: mode,
          closePrice: close,
          seedAmount: seedAmount,
          buyOrderPrice: buyOrderPrice,
          buyStatus: buyStatus,
          buyPosition: boughtPosition,
          preBuyHorseCount: preBuyHorseCount,
          postSellHorseCount: postSellHorseCount,
          holdingQty: holdingQty,
          dailyRealizedPnl: todayRealized,
          cumulativeRealizedPnl: cumulativeRealized,
          seedIncrease: seedIncrease,
          monthlyWithdrawal: monthlyWithdrawal,
          manualWithdrawal: manualWithdrawal,
          totalWithdrawal: totalWithdrawal,
          capital: capital,
          cashBalance: cash,
          evaluationAmount: evaluationAmount,
          totalAssets: totalAssets,
          cumulativeSeedIncrease: cumulativeSeedIncrease,
          returnRate: returnRate,
          peakAssets: peakAssets,
          drawdown: drawdown,
          maxDrawdown: maxDrawdown,
          isRenewalDay: isRenewalDay,
          periodRealizedPnl: periodRealizedPnl,
          compoundAmount: compoundAmount,
        ),
      );
    }

    final shadowOrders = _buildShadowOrders(
      settings: settings,
      rows: rows,
      positions: positions,
      weekModes: weekModes,
    );
    return DongpaV2State(
      rows: List.unmodifiable(rows),
      positions: List.unmodifiable(positions),
      weekModes: weekModes,
      shadowOrders: List.unmodifiable(shadowOrders),
      monthlySummaries: _buildMonthlySummaries(rows),
      seasonSummaries: _buildSeasonSummaries(rows, positions),
      asOfDate: rows.last.date,
    );
  }
}

void _validateStrategyPriceContinuity(
  List<DongpaV2PriceBar> bars,
  DateTime firstTradingDate,
  DateTime lastTradingDate,
) {
  final observed = bars.map((bar) => bar.date).toSet();
  var cursor = DongpaV2Calendar.previousTradingDay(firstTradingDate);
  while (!cursor.isAfter(lastTradingDate)) {
    if (!observed.contains(cursor)) {
      throw StateError('V2 SOXL 가격에 필수 거래일이 누락되었습니다: ${_dateLabel(cursor)}');
    }
    cursor = DongpaV2Calendar.nextTradingDay(cursor);
  }
}

List<DongpaV2PriceBar> _normalizePrices(
  List<DongpaV2PriceBar> prices, {
  required String name,
}) {
  final sorted = [for (final bar in prices) bar]
    ..sort((a, b) => a.date.compareTo(b.date));
  DateTime? previous;
  for (final bar in sorted) {
    if (!_isDateOnly(bar.date)) {
      throw StateError('$name 가격 날짜는 시간대 없는 자정이어야 합니다: ${bar.date}');
    }
    if (!DongpaV2Calendar.isTradingDay(bar.date)) {
      throw StateError('$name 가격에 미국 증시 휴장일이 포함되어 있습니다: ${bar.date}');
    }
    if (!bar.close.isFinite || bar.close <= 0) {
      throw StateError('$name 가격이 잘못되었습니다: ${bar.date}=${bar.close}');
    }
    if (previous == bar.date) {
      throw StateError('$name 가격 날짜가 중복되었습니다: ${bar.date}');
    }
    previous = bar.date;
  }
  return sorted;
}

void _validateAdjustmentsHaveTradingRows(
  DongpaV2Settings settings,
  List<DongpaV2PriceBar> tradingBars,
  DateTime asOf,
) {
  final dates = tradingBars.map((bar) => bar.date).toSet();
  for (final adjustment in settings.adjustments) {
    if (!adjustment.date.isAfter(asOf) && !dates.contains(adjustment.date)) {
      throw StateError(
        'V2 현금 조정일은 SOXL 거래일이어야 합니다: '
        '${adjustment.id} (${adjustment.date.toIso8601String().substring(0, 10)})',
      );
    }
  }
}

Map<DateTime, Decimal> _adjustmentsByDate(
  DongpaV2Settings settings,
  DongpaV2AdjustmentType type,
) {
  final result = <DateTime, Decimal>{};
  for (final adjustment in settings.adjustments.where((a) => a.type == type)) {
    result.update(
      adjustment.date,
      (value) => value + _decimal(adjustment.amount),
      ifAbsent: () => _decimal(adjustment.amount),
    );
  }
  return result;
}

Map<String, DateTime> _monthlyPaymentDates(
  List<DongpaV2PriceBar> bars,
  DongpaV2Settings settings,
) {
  final grouped = <String, List<DateTime>>{};
  for (final bar in bars) {
    grouped.putIfAbsent(_monthKey(bar.date), () => []).add(bar.date);
  }
  final result = <String, DateTime>{};
  for (final entry in grouped.entries) {
    final monthBars = entry.value..sort();
    final last = monthBars.last;
    final candidates = <DateTime>[];
    for (final date in monthBars) {
      final config = settings.effectiveAt(date);
      final target = DateTime(
        date.year,
        date.month,
        config.monthlyWithdrawalDay,
      );
      // Do not pay from a partially observed month before its target date.
      if (last.isBefore(target)) continue;
      final paymentDate = monthBars.lastWhere(
        (candidate) => !candidate.isAfter(target),
        orElse: () => DateTime(0),
      );
      if (paymentDate == date && !candidates.contains(date)) {
        candidates.add(date);
      }
    }
    if (candidates.length > 1) {
      throw StateError(
        '${entry.key} 월 정기출금일 설정 변경으로 지급일이 중복됩니다: '
        '${candidates.map((date) => date.toIso8601String().substring(0, 10)).join(', ')}',
      );
    }
    if (candidates.isNotEmpty) result[entry.key] = candidates.single;
  }
  return result;
}

Decimal _requiredPreviousClose(
  List<DongpaV2PriceBar> available,
  DateTime date,
) {
  for (final bar in available.reversed) {
    if (bar.date.isBefore(date)) return _decimal(bar.close);
  }
  throw StateError(
    'V2 첫 거래일 ${date.toIso8601String().substring(0, 10)}의 '
    '매수주문가 계산에 필요한 직전 SOXL 종가가 없습니다',
  );
}

DateTime _stopLossDate(
  List<DongpaV2PriceBar> bars,
  int buyIndex,
  int holdDays,
) {
  final targetIndex = buyIndex + holdDays;
  if (targetIndex < bars.length) return bars[targetIndex].date;
  return DongpaV2Calendar.addTradingDays(bars[buyIndex].date, holdDays);
}

({
  DateTime? date,
  Decimal? fill,
  Decimal? amount,
  Decimal? fees,
  Decimal? realized,
})
_findSell({
  required DongpaV2Settings settings,
  required List<DongpaV2PriceBar> bars,
  required int buyIndex,
  required DateTime stopLossDate,
  required Decimal target,
  required int qty,
  required Decimal buyAmount,
  required Decimal buyCommission,
}) {
  for (var index = buyIndex + 1; index < bars.length; index++) {
    final bar = bars[index];
    final close = _decimal(bar.close);
    if (close >= target || !bar.date.isBefore(stopLossDate)) {
      final amount = close * Decimal.fromInt(qty);
      final sellConfig = settings.effectiveAt(bar.date);
      final fees =
          amount * _decimal(sellConfig.commissionRate + sellConfig.secFeeRate);
      return (
        date: bar.date,
        fill: close,
        amount: amount,
        fees: fees,
        realized: amount - fees - buyAmount - buyCommission,
      );
    }
  }
  return (date: null, fill: null, amount: null, fees: null, realized: null);
}

List<DongpaV2ShadowOrder> _buildShadowOrders({
  required DongpaV2Settings settings,
  required List<DongpaV2DailyRow> rows,
  required List<DongpaV2Position> positions,
  required List<DongpaV2WeekMode> weekModes,
}) {
  if (rows.isEmpty) return const [];
  final latest = rows.last;
  final orderDate = DongpaV2Calendar.nextTradingDay(latest.date);
  final config = settings.effectiveAt(orderDate);
  final mode = dongpaV2ModeAt(weekModes, orderDate);
  final buyRate = mode == DongpaV2Mode.aggressive
      ? config.aggressiveBuyRate
      : config.safeBuyRate;
  final buyPrice = (latest.closePrice * (Decimal.one + _decimal(buyRate)))
      .floor(scale: 2);
  final openPositions = positions
      .where((position) => position.isOpenAfter(latest.date))
      .toList(growable: false);
  final orders = <DongpaV2ShadowOrder>[];
  if (openPositions.length < config.maxHorses) {
    final seed = (latest.capital ~/ Decimal.fromInt(config.maxHorses))
        .toDecimal();
    final spendable = seed < latest.cashBalance ? seed : latest.cashBalance;
    final denominator =
        buyPrice * (Decimal.one + _decimal(config.commissionRate));
    final qty = denominator > Decimal.zero
        ? (spendable ~/ denominator).toInt()
        : 0;
    if (qty > 0) {
      orders.add(
        DongpaV2ShadowOrder(
          side: 'buy',
          orderType: 'LOC',
          price: buyPrice,
          qty: qty,
          sourceDate: latest.date,
          orderDate: orderDate,
        ),
      );
    }
  }
  for (final position in openPositions) {
    final matured = !orderDate.isBefore(position.stopLossDate);
    orders.add(
      DongpaV2ShadowOrder(
        side: 'sell',
        orderType: matured ? 'MOC' : 'LOC',
        // MOC has no limit price. Keep the V1 convention and expose the buy
        // fill only as a reference value; LOC uses the actual target price.
        price: matured ? position.buyFillPrice : position.sellTargetPrice,
        qty: position.qty,
        sourceDate: position.buyDate,
        orderDate: orderDate,
        expirationDate: matured
            ? null
            : DongpaV2Calendar.previousTradingDay(position.stopLossDate),
      ),
    );
  }
  return orders;
}

List<DongpaV2MonthlySummary> _buildMonthlySummaries(
  List<DongpaV2DailyRow> rows,
) {
  final grouped = <String, List<DongpaV2DailyRow>>{};
  for (final row in rows) {
    grouped.putIfAbsent(_monthKey(row.date), () => []).add(row);
  }
  return List.unmodifiable([
    for (final group in grouped.values)
      DongpaV2MonthlySummary(
        year: group.first.date.year,
        month: group.first.date.month,
        realizedPnl: group.fold(
          Decimal.zero,
          (sum, row) => sum + row.dailyRealizedPnl,
        ),
        withdrawal: group.fold(
          Decimal.zero,
          (sum, row) => sum + row.totalWithdrawal,
        ),
        endingAssets: group.last.totalAssets,
      ),
  ]);
}

List<DongpaV2SeasonSummary> _buildSeasonSummaries(
  List<DongpaV2DailyRow> rows,
  List<DongpaV2Position> positions,
) {
  final seasonByBuyDate = {for (final row in rows) row.date: row.season};
  final grouped = <int, List<DongpaV2DailyRow>>{};
  for (final row in rows) {
    grouped.putIfAbsent(row.season, () => []).add(row);
  }
  return List.unmodifiable([
    for (final entry in grouped.entries)
      DongpaV2SeasonSummary(
        season: entry.key,
        startDate: entry.value.first.date,
        endDate: entry.value.last.date,
        realizedPnl: entry.value.fold(
          Decimal.zero,
          (sum, row) => sum + row.dailyRealizedPnl,
        ),
        buyCount: entry.value.where((row) => row.buyPosition != null).length,
        forcedSellCount: positions.where((position) {
          return seasonByBuyDate[position.buyDate] == entry.key &&
              position.sellDate == position.stopLossDate &&
              position.sellFillPrice != null &&
              position.sellFillPrice! < position.sellTargetPrice;
        }).length,
      ),
  ]);
}

Decimal _decimal(double value) => Decimal.parse(value.toString());

DateTime _dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

bool _isDateOnly(DateTime value) =>
    !value.isUtc &&
    value.hour == 0 &&
    value.minute == 0 &&
    value.second == 0 &&
    value.millisecond == 0 &&
    value.microsecond == 0;

String _monthKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

String _dateLabel(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
