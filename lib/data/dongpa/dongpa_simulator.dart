import '../../domain/dongpa/dongpa_capital_adjustment.dart';
import '../../domain/backtest/replay_execution.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_execution_exception.dart';
import '../../domain/dongpa/dongpa_types.dart';
import 'dongpa_calc.dart';
import 'dongpa_renewal.dart';
import '../../domain/dongpa/dongpa_sell_logic.dart';

class _Position {
  _Position({
    required this.buyDate,
    required this.buyFillPrice,
    required this.buyQty,
    required this.buyAmount,
    required this.buyCommission,
    required this.sellTargetPrice,
    required this.stopLossDate,
    required this.mode,
    this.sellDate,
    this.sellFillPrice,
    this.sellAmount,
    this.sellCommissionSec,
    this.realizedPnl,
  });

  final DateTime buyDate;
  final double buyFillPrice;
  final int buyQty;
  final double buyAmount;
  final double buyCommission;
  final double sellTargetPrice;
  final DateTime stopLossDate;
  final DongpaMode mode;
  DateTime? sellDate;
  double? sellFillPrice;
  double? sellAmount;
  double? sellCommissionSec;
  double? realizedPnl;
}

/// All V1 research surfaces use the same closed, cash-funded sessions.
/// Keep the live worksheet and its still pending close on their existing path.
List<SimRow> simulateFundedHistory(
  DongpaConfig config,
  List<(DateTime, double)> prices,
  List<WeekMode> weekModes,
  Set<DateTime> holidays,
  DateTime through,
) => simulate(
  config,
  prices,
  weekModes,
  holidays,
  through,
  lastCloseConfirmed: true,
  replayExecution: ReplayExecution(),
);

List<SimRow> simulate(
  DongpaConfig config,
  List<(DateTime, double)> prices,
  List<WeekMode> weekModes,
  Set<DateTime> holidays,
  DateTime through, {
  // Backtests with a confirmed final bar can settle its scheduled MOC.
  // Live order planning leaves that session's MOC pending.
  bool lastCloseConfirmed = false,
  // 큰루프 자본 조정(REQ-058, DEC-8). 기본 빈 목록 = 기존 동작과 100% 동일.
  // 각 조정은 발효일 이후 첫 갱신일 경계에서만 capital을 덮어쓰며, 그 이전
  // 구간의 행은 조정이 없을 때와 완전히 같다(골든 테스트로 고정).
  List<DongpaCapitalAdjustment> capitalAdjustments = const [],
  // 집행예외(ADR-0008). 동파 수식의 변경이 아니라 "그날 실제로 집행되지
  // 않았다"는 사실의 반영이다 — buySkipped는 해당일 매수체결(T)을 무효화하고,
  // sellMissed는 해당 포지션의 매도일(X)을 놓친 날 이후로 재계산한다. 기본
  // 빈 목록 = 기존 동작과 100% 동일(골든 테스트로 고정).
  List<DongpaExecutionException> executionExceptions = const [],
  // Offline funded replay only. Null preserves standard simulation parity.
  ReplayExecution? replayExecution,
}) {
  // Settings and ledger dates can be local while imported daily bars use
  // UTC keys. Preserve the trading date, never shift it by the device offset.
  final utcKeys = prices.firstOrNull?.$1.isUtc ?? through.isUtc;
  DateTime priceDay(DateTime date) => date.isUtc == utcKeys
      ? date
      : utcKeys
      ? DateTime.utc(date.year, date.month, date.day)
      : DateTime(date.year, date.month, date.day);
  final start = priceDay(config.startDate);
  final today = priceDay(through);
  final withdrawalStart = config.withdrawalStartDate == null
      ? null
      : priceDay(config.withdrawalStartDate!);
  final modes = [
    for (final week in weekModes)
      (priceDay(week.start), priceDay(week.end), week.mode),
  ];
  final allCloses = prices.where((p) => !p.$1.isAfter(today)).toList();
  final pendingAdjustments = sanitizeCapitalAdjustments(capitalAdjustments);
  var nextAdjustmentIdx = 0;

  final sanitizedExceptions = sanitizeExecutionExceptions(
    executionExceptions,
    today: today,
  );
  final skippedBuyDates = <DateTime>{
    for (final e in sanitizedExceptions)
      if (e.type == DongpaExecutionExceptionType.buySkipped)
        DongpaExecutionException.dayKey(e.date),
  };
  final missedSellDates = <DateTime, Set<DateTime>>{};
  for (final e in sanitizedExceptions) {
    if (e.type != DongpaExecutionExceptionType.sellMissed) continue;
    missedSellDates
        .putIfAbsent(
          DongpaExecutionException.dayKey(e.positionBuyDate!),
          () => <DateTime>{},
        )
        .add(DongpaExecutionException.dayKey(e.date));
  }

  final tradingDays = allCloses.where((p) => !p.$1.isBefore(start)).toList();

  final rows = <SimRow>[];
  replayExecution?.validateDates(tradingDays.map((p) => p.$1));
  final openPositions = <_Position>[];
  var capital = config.initialCapital;
  var cash = config.initialCapital;
  var tradingDayCount = 0;
  var withdrawalRenewalCount = 0;
  final dailyRealizedHistory = <double>[];

  // A season counts entries from zero holdings, independently of renewals.
  // Zero means no entry yet.
  var season = 0;
  var prevHolding = 0;

  for (var i = 0; i < tradingDays.length; i++) {
    final date = tradingDays[i].$1;
    final close = tradingDays[i].$2;
    cash = replayExecution?.openingCash(date, cash) ?? cash;
    final spendableCash = replayExecution?.spendableCash(date, cash) ?? cash;

    final prevClose = i == 0
        ? (prices
              .lastWhere(
                (p) => p.$1.isBefore(date),
                orElse: () => (date, close),
              )
              .$2)
        : tradingDays[i - 1].$2;

    tradingDayCount++;

    final mode =
        modes
            .where((m) => !date.isBefore(m.$1) && !date.isAfter(m.$2))
            .firstOrNull
            ?.$3 ??
        DongpaMode.safe;

    final seedCapital = capital;
    final isRenewed = isRenewalDay(tradingDayCount, config.renewalPeriod);

    // Buy LOC slot gate: concurrent open positions are capped at seedSplit.
    // Because slots are evaluated at the prior close, a position selling today
    // still occupies its slot until the next trading day.
    final activeCount = openPositions
        .where((p) => p.sellDate == null || !p.sellDate!.isBefore(date))
        .length;
    final slotAvailable = activeCount < config.seedSplit;

    final buyOrderPrice = calcBuyOrderPrice(
      prevClose,
      mode,
      config.safeBuyRate,
      config.aggressiveBuyRate,
    );
    // 첫 거래일의 분할 원금에는 소수 부분을 유지한다.
    final seedAmount = i == 0
        ? calcFirstDaySeedAmount(seedCapital, config.seedSplit)
        : calcEffectiveSeedAmount(seedCapital, spendableCash, config.seedSplit);

    // 매수 제외일에 계산상 체결이 있었어도 실집행이 없었으므로 무효화한다
    // — 포지션 미생성·슬롯 미점유·현금 불변. 체결이 원래 없던 날의 기록은
    // 자동 no-op이다(수식 자체는 불변, ADR-0008).
    final buySkippedToday = skippedBuyDates.contains(
      DongpaExecutionException.dayKey(date),
    );
    // Pre-trade affordability uses the LOC limit, not today's unknown close.
    final requestedQty = calcBuyQty(seedAmount, buyOrderPrice);
    final quotedAmount = requestedQty * buyOrderPrice;
    final funded =
        replayExecution == null ||
        quotedAmount + calcCommission(quotedAmount, config.commissionRate) <=
            spendableCash + 0.000001;
    final eligible =
        slotAvailable &&
        !buySkippedToday &&
        !(replayExecution?.blockedBuyDates.contains(date) ?? false);
    final cashBlocked =
        eligible &&
        replayExecution != null &&
        (!funded || (requestedQty <= 0 && buyOrderPrice > 0));
    final buyFillPrice = eligible && funded && requestedQty > 0
        ? calcBuyFill(buyOrderPrice, close)
        : null;

    double? buyFill, buyAmount, buyCommission, sellTarget;
    int? buyQty;
    DateTime? stopLoss;

    // 분할 원금이 주문가에 못 미치면 수량 0인 포지션을 만들어
    // 슬롯을 점유하거나 유령 매도 예약을 만들지 않는다.
    if (buyFillPrice != null) {
      final qty = requestedQty;
      final amount = calcBuyAmount(buyFillPrice, qty);
      final commission = calcCommission(amount, config.commissionRate);
      final target = calcSellTargetPrice(
        buyFillPrice,
        mode,
        config.safeSellRate,
        config.aggressiveSellRate,
      );
      final holdDays = mode == DongpaMode.safe
          ? config.safeHoldDays
          : config.aggressiveHoldDays;
      final stop = calcStopLossDate(date, holdDays, holidays);

      // sellMissed(B, M): 계산상 매도일(X)이 실집행되지 않은 날이면 놓친 날
      // 이후로 재계산한다(ADR-0008). findSellDate 수식 자체는 불변이다.
      final sd = _resolveMissedSellDate(
        findSellDate(
          date,
          stop,
          target,
          allCloses,
          today,
          lastCloseConfirmed: lastCloseConfirmed,
        ),
        missed:
            missedSellDates[DongpaExecutionException.dayKey(date)] ??
            const <DateTime>{},
        stopLossDate: stop,
        sellTargetPrice: target,
        closes: allCloses,
        today: today,
        lastCloseConfirmed: lastCloseConfirmed,
      );

      double? sellFill, sellAmt, sellCommSec, realized;
      if (sd != null) {
        final sp = allCloses
            .firstWhere((p) => p.$1 == sd, orElse: () => (sd, close))
            .$2;
        sellAmt = calcSellAmount(qty, sp);
        sellCommSec = calcSellCommissionSec(
          sellAmt,
          config.commissionRate,
          config.secFeeRate,
        );
        realized = calcRealizedPnl(sellAmt, sellCommSec, amount, commission);
        sellFill = sp;
      }

      openPositions.add(
        _Position(
          buyDate: date,
          buyFillPrice: buyFillPrice,
          buyQty: qty,
          buyAmount: amount,
          buyCommission: commission,
          sellTargetPrice: target,
          stopLossDate: stop,
          mode: mode,
          sellDate: sd,
          sellFillPrice: sellFill,
          sellAmount: sellAmt,
          sellCommissionSec: sellCommSec,
          realizedPnl: realized,
        ),
      );

      cash -= amount + commission;
      buyFill = buyFillPrice;
      buyQty = qty;
      buyAmount = amount;
      buyCommission = commission;
      sellTarget = target;
      stopLoss = stop;
    }

    var todayRealized = 0.0;
    for (final pos in openPositions) {
      if (pos.sellDate == date) {
        if (pos.sellAmount != null && pos.sellCommissionSec != null) {
          cash += pos.sellAmount! - pos.sellCommissionSec!;
        }
        if (pos.realizedPnl != null) todayRealized += pos.realizedPnl!;
      }
    }
    cash = (cash * 100).roundToDouble() / 100;
    dailyRealizedHistory.add(todayRealized);

    double? compoundAmount;
    double? periodRealizedPnl;
    double? withdrawalRateForAudit;
    double? withdrawalAmount;
    double? effectiveProfitCompoundRate;
    double? effectiveLossCompoundRate;
    if (isRenewed) {
      final withdrawalActive =
          withdrawalStart != null && !date.isBefore(withdrawalStart);
      if (withdrawalActive) {
        withdrawalRenewalCount++;
      }
      final maxPeriods = config.withdrawalMaxYears * 25;
      final riseIndicator = calcRiseIndicator(
        withdrawalRenewalCount,
        maxPeriods,
        config.withdrawalExponent,
      );
      final curveWithdrawalRate = calcWithdrawalRate(
        config.withdrawalInitialRate,
        config.withdrawalFinalRate,
        riseIndicator,
      );
      final withdrawalRate = withdrawalActive ? curveWithdrawalRate : 0.0;
      final profitRateCalc = calcProfitCompoundRate(
        config.profitCompoundRate,
        curveWithdrawalRate,
      );
      final lossRateCalc = calcLossCompoundRate(
        config.lossCompoundRate,
        profitRateCalc,
        config.profitCompoundRate,
      );
      final idx = dailyRealizedHistory.length - 1;
      final periodSum = calcPeriodRealizedSum(
        dailyRealizedHistory,
        idx,
        config.renewalPeriod,
      );
      final compound = calcCompoundAmount(
        periodSum,
        profitRateCalc,
        lossRateCalc,
      );
      capital = calcRenewedCapital(capital, compound, 0.0);
      // REQ-058: 발효일이 지난 자본 조정을 이 갱신 경계에서 반영한다. 같은
      // 경계에 여러 건이 밀려 있으면 마지막(최신) 조정이 이긴다.
      while (nextAdjustmentIdx < pendingAdjustments.length &&
          !priceDay(
            pendingAdjustments[nextAdjustmentIdx].effectiveFrom,
          ).isAfter(date)) {
        capital = pendingAdjustments[nextAdjustmentIdx].targetCapital;
        nextAdjustmentIdx++;
      }
      compoundAmount = compound;
      periodRealizedPnl = periodSum;
      withdrawalRateForAudit = withdrawalRate;
      withdrawalAmount = periodSum > 0 ? periodSum * withdrawalRate : 0.0;
      effectiveProfitCompoundRate = profitRateCalc;
      effectiveLossCompoundRate = lossRateCalc;
    }

    final holdingQty = openPositions
        .where(
          (p) =>
              p.sellDate != date &&
              (p.sellDate == null || p.sellDate!.isAfter(date)),
        )
        .fold(0, (sum, p) => sum + p.buyQty);

    // The first transition from zero to positive holdings starts season 1.
    if (holdingQty > 0 && prevHolding == 0) {
      season = season == 0 ? 1 : season + 1;
    }
    prevHolding = holdingQty;
    final effectiveSeason = season == 0 ? 1 : season;

    final evalAmount = calcEvaluationAmount(holdingQty, close);
    final rawTotal = evalAmount + cash;
    final totalAssets = (rawTotal * 100).roundToDouble() / 100;

    final todayPos = openPositions.cast<_Position?>().firstWhere(
      (p) => p!.buyDate == date,
      orElse: () => null,
    );

    rows.add(
      SimRow(
        date: date,
        tradingDay: tradingDayCount,
        season: effectiveSeason,
        mode: mode,
        seedAmount: seedAmount,
        buyOrderPrice: buyOrderPrice,
        closePrice: close,
        cashBlocked: cashBlocked,
        buyFillPrice: buyFill,
        buyQty: buyQty,
        buyAmount: buyAmount,
        buyCommission: buyCommission,
        sellTargetPrice: sellTarget,
        stopLossDate: stopLoss,
        sellDate: todayPos?.sellDate,
        sellFillPrice: todayPos?.sellFillPrice,
        sellAmount: todayPos?.sellAmount,
        sellCommissionSec: todayPos?.sellCommissionSec,
        realizedPnl: todayPos?.realizedPnl,
        holdingQty: holdingQty,
        evaluationAmount: evalAmount,
        cashBalance: cash,
        totalAssets: totalAssets,
        capital: capital,
        isRenewed: isRenewed,
        compoundAmount: compoundAmount,
        periodRealizedPnl: periodRealizedPnl,
        withdrawalRate: withdrawalRateForAudit,
        withdrawalAmount: withdrawalAmount,
        effectiveProfitCompoundRate: effectiveProfitCompoundRate,
        effectiveLossCompoundRate: effectiveLossCompoundRate,
      ),
    );
  }

  return rows;
}

/// sellMissed 집행예외 반영(ADR-0008). 계산상 매도일이 missed 집합에 포함되는
/// 동안 놓친 날 이후로 반복 재계산한다 — findSellDate 수식은 수정하지 않고,
/// 그 결과가 "실집행되지 못한 날"일 때만 다음 유효 매도일을 찾는다:
/// - 놓친 날 M 이후 첫 날 중 (날짜 < 손절예정일) && (종가 ≥ 목표가) → 그날
///   종가 매도(LOC 철학 유지 — 목표가 매도는 '오늘'도 체결로 인정).
/// - 없고 손절예정일 > M → 손절예정일 종가 매도(기존 규칙 그대로. findSellDate와
///   동일하게 오늘이 손절일이고 종가가 미확정이면 MOC 대기로 둔다).
/// - 손절예정일 ≤ M(손절일 자체를 놓침) → M 다음 거래일 종가 매도(손절예정일
///   초과 보유 금지 → 최단시일 청산. 그날도 missed면 그 다음 거래일로 반복.
///   마지막 날은 종가가 확정된 검증에서만 청산한다).
/// - 가격 데이터 끝까지 매도일이 없으면 미매도 보유(null) — 기존 의미와 동일.
DateTime? _resolveMissedSellDate(
  DateTime? initialSellDate, {
  required Set<DateTime> missed,
  required DateTime stopLossDate,
  required double sellTargetPrice,
  required List<(DateTime, double)> closes,
  required DateTime today,
  required bool lastCloseConfirmed,
}) {
  if (missed.isEmpty) return initialSellDate;
  var sd = initialSellDate;
  while (sd != null && missed.contains(DongpaExecutionException.dayKey(sd))) {
    final m = sd;
    DateTime? next;
    if (stopLossDate.isAfter(m)) {
      for (final (d, c) in closes) {
        if (d.isAfter(today)) break;
        if (d.isAfter(m) && d.isBefore(stopLossDate) && c >= sellTargetPrice) {
          next = d;
          break;
        }
      }
      if (next == null) {
        for (final (d, _) in closes) {
          if (d.isAfter(today)) break;
          if (d == stopLossDate && (lastCloseConfirmed || d != today)) {
            next = d;
            break;
          }
        }
      }
    } else {
      for (final (d, _) in closes) {
        if (d.isAfter(today)) break;
        if (d.isAfter(m) && (lastCloseConfirmed || d != today)) {
          next = d;
          break;
        }
      }
    }
    sd = next;
  }
  return sd;
}

class DongpaReplayConfigSnapshot {
  const DongpaReplayConfigSnapshot({
    required this.name,
    required this.initialCapital,
    required this.seedSplit,
    required this.safeBuyRate,
    required this.safeSellRate,
    required this.aggressiveBuyRate,
    required this.aggressiveSellRate,
  });

  factory DongpaReplayConfigSnapshot.fromConfig(
    String name,
    DongpaConfig config,
  ) {
    return DongpaReplayConfigSnapshot(
      name: name,
      initialCapital: config.initialCapital,
      seedSplit: config.seedSplit,
      safeBuyRate: config.safeBuyRate,
      safeSellRate: config.safeSellRate,
      aggressiveBuyRate: config.aggressiveBuyRate,
      aggressiveSellRate: config.aggressiveSellRate,
    );
  }

  final String name;
  final double initialCapital;
  final int seedSplit;
  final double safeBuyRate;
  final double safeSellRate;
  final double aggressiveBuyRate;
  final double aggressiveSellRate;

  DongpaReplayConfigSnapshot copyWith({
    String? name,
    double? initialCapital,
    int? seedSplit,
    double? safeBuyRate,
    double? safeSellRate,
    double? aggressiveBuyRate,
    double? aggressiveSellRate,
  }) {
    return DongpaReplayConfigSnapshot(
      name: name ?? this.name,
      initialCapital: initialCapital ?? this.initialCapital,
      seedSplit: seedSplit ?? this.seedSplit,
      safeBuyRate: safeBuyRate ?? this.safeBuyRate,
      safeSellRate: safeSellRate ?? this.safeSellRate,
      aggressiveBuyRate: aggressiveBuyRate ?? this.aggressiveBuyRate,
      aggressiveSellRate: aggressiveSellRate ?? this.aggressiveSellRate,
    );
  }

  String get label =>
      '$name · \$${initialCapital.toStringAsFixed(0)} · $seedSplit분할 · SF ${safeBuyRate.toStringAsFixed(2)}/${safeSellRate.toStringAsFixed(2)} · AG ${aggressiveBuyRate.toStringAsFixed(2)}/${aggressiveSellRate.toStringAsFixed(2)}';
}

class DongpaReplayResult {
  const DongpaReplayResult({
    required this.snapshot,
    required this.startDate,
    required this.endDate,
    required this.rowCount,
    required this.finalAssets,
    required this.realizedPnl,
    required this.unrealizedPnl,
    required this.worstAssetPnlRate,
    required this.generatedOrderCount,
    required this.stopLossCount,
    required this.isBounded,
  });

  final DongpaReplayConfigSnapshot snapshot;
  final String startDate;
  final String endDate;
  final int rowCount;
  final double finalAssets;
  final double realizedPnl;
  final double unrealizedPnl;
  final double worstAssetPnlRate;
  final int generatedOrderCount;
  final int stopLossCount;
  final bool isBounded;
}

class DongpaReplayComparison {
  const DongpaReplayComparison({
    required this.current,
    required this.candidate,
  });

  final DongpaReplayResult current;
  final DongpaReplayResult candidate;

  double get finalAssetsDelta => candidate.finalAssets - current.finalAssets;
  double get realizedPnlDelta => candidate.realizedPnl - current.realizedPnl;
  double get unrealizedPnlDelta =>
      candidate.unrealizedPnl - current.unrealizedPnl;
  double get worstAssetPnlRateDelta =>
      candidate.worstAssetPnlRate - current.worstAssetPnlRate;
  int get generatedOrderCountDelta =>
      candidate.generatedOrderCount - current.generatedOrderCount;
  int get stopLossCountDelta => candidate.stopLossCount - current.stopLossCount;
}

DongpaReplayResult buildDongpaReplayResult({
  required List<DongpaBoardRow> records,
  required DongpaReplayConfigSnapshot snapshot,
  int maxRows = 250,
}) {
  if (records.isEmpty) {
    return DongpaReplayResult(
      snapshot: snapshot,
      startDate: '-',
      endDate: '-',
      rowCount: 0,
      finalAssets: 0,
      realizedPnl: 0,
      unrealizedPnl: 0,
      worstAssetPnlRate: 0,
      generatedOrderCount: 0,
      stopLossCount: 0,
      isBounded: true,
    );
  }
  final boundedRecords = records.length > maxRows
      ? records.sublist(records.length - maxRows)
      : records;
  final first = boundedRecords.first;
  final last = boundedRecords.last;
  final realizedPnl = boundedRecords.fold(
    0.0,
    (sum, row) => sum + (row.realizedPnl ?? 0),
  );
  final openCost = boundedRecords.fold(
    0.0,
    (sum, row) => sum + (row.sellDate == null ? row.buyAmount ?? 0 : 0),
  );
  final unrealizedPnl = last.evaluationAmount - openCost;
  final worstAssetPnlRate = boundedRecords.fold<double>(0, (worst, row) {
    if (snapshot.initialCapital <= 0) return worst;
    final rate =
        (row.totalAssets - snapshot.initialCapital) / snapshot.initialCapital;
    return rate < worst ? rate : worst;
  });
  final generatedOrderCount = boundedRecords
      .where((row) => row.buyOrderPrice != null || row.sellTargetPrice != null)
      .length;
  final stopLossCount = boundedRecords
      .where(
        (row) => row.stopLossDate != null || row.sellDate == row.stopLossDate,
      )
      .length;

  return DongpaReplayResult(
    snapshot: snapshot,
    startDate: first.date,
    endDate: last.date,
    rowCount: boundedRecords.length,
    finalAssets: last.totalAssets,
    realizedPnl: realizedPnl,
    unrealizedPnl: unrealizedPnl,
    worstAssetPnlRate: worstAssetPnlRate,
    generatedOrderCount: generatedOrderCount,
    stopLossCount: stopLossCount,
    isBounded: records.length <= maxRows,
  );
}
