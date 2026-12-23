// Report-only funded portfolio replay. No providers, storage, or broker access.
import 'dart:math' as math;
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/data/bondsgov/bond_sgov_calc.dart';
import 'package:trade_bot/data/breakout/breakout_simulator.dart';
import 'package:trade_bot/data/dongpa/dongpa_mode.dart';
import 'package:trade_bot/data/dongpa/dongpa_simulator.dart';
import 'package:trade_bot/domain/backtest/replay_execution.dart';
import 'package:trade_bot/domain/bigloop/allocation_policy.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/domain/bigloop/performance_stats.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_capital_adjustment.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

double cents(double v) => (v * 100).roundToDouble() / 100;
const dongpaId = 'dongpa_soxl', breakoutId = 'breakout_soxl';

class LoopBar {
  const LoopBar(this.date, this.soxl, this.qqq, this.sgov);
  final DateTime date;
  final double soxl, qqq, sgov;
}

class LoopDistribution {
  const LoopDistribution(this.symbol, this.exDate, this.payDate, this.amount);
  final String symbol;
  final DateTime exDate, payDate;
  final double amount;
}

class LoopScenario {
  LoopScenario({
    required this.start,
    required this.end,
    this.capital = 13000,
    this.dial = 40,
    this.commission = 0.0007,
    this.sellPriority = true,
    this.withholding = 0,
    this.extraSettlementDays = 0,
    this.approvalMissDates = const {},
    this.buyPauseDates = const {},
    this.dialChanges = const {},
    this.fixedWeights,
  });
  final DateTime start, end;
  final double capital, commission, withholding;
  final int dial, extraSettlementDays;
  final bool sellPriority;
  final Set<DateTime> approvalMissDates, buyPauseDates;
  final Map<DateTime, int> dialChanges;
  // Optional fixed sleeve weights for apples-to-apples strategy ablation.
  final Map<String, double>? fixedWeights;
}

class LoopReport {
  LoopReport(this.rows, this.events, this.summary);
  final List<Map<String, dynamic>> rows, events;
  final Map<String, dynamic> summary;
  Map<String, dynamic> toJson() => {
    'summary': summary,
    'rows': rows,
    'events': events,
  };
}

class _PendingCash {
  _PendingCash(this.owner, this.amount, this.available);
  final String owner;
  final double amount;
  final DateTime available;
}

class _Income {
  _Income(this.symbol, this.amount, this.payDate);
  final String symbol;
  final double amount;
  final DateTime payDate;
}

/// Conservative settlement calendar: exchange holidays plus US bank-only days.
/// No assumption that a broker permits unsettled proceeds to be spent.
DateTime settlementDate(DateTime date, int extraDays) {
  var cursor = date;
  for (var n = 0; n <= extraDays; n++) {
    do {
      cursor = shiftCivilDate(cursor, 1);
    } while (!UsEquityBacktestCalendar.isTradingDay(cursor) ||
        (cursor.month == 10 &&
            cursor.weekday == DateTime.monday &&
            cursor.day >= 8 &&
            cursor.day <= 14) ||
        (cursor.month == 11 &&
            (cursor.day == 11 ||
                (cursor.day == 10 && cursor.weekday == DateTime.friday) ||
                (cursor.day == 12 && cursor.weekday == DateTime.monday))));
  }
  return cursor;
}

void validateLoopInput(
  List<LoopBar> bars,
  List<LoopDistribution> distributions,
  LoopScenario c,
) {
  if (bars.isEmpty ||
      c.end.isBefore(c.start) ||
      !c.capital.isFinite ||
      c.capital <= 0 ||
      !c.commission.isFinite ||
      c.commission < 0 ||
      c.commission >= 1 ||
      !c.withholding.isFinite ||
      c.withholding < 0 ||
      c.withholding > 1 ||
      c.extraSettlementDays < 0 ||
      c.dial < 0 ||
      c.dial > 100) {
    throw ArgumentError('Invalid portfolio scenario');
  }
  final dates = <DateTime>{};
  DateTime? previous;
  for (final b in bars) {
    if (b.date != ReplayExecution.day(b.date) ||
        !dates.add(b.date) ||
        previous != null && !b.date.isAfter(previous) ||
        !UsEquityBacktestCalendar.isTradingDay(b.date) ||
        [b.soxl, b.qqq, b.sgov].any((p) => !p.isFinite || p <= 0)) {
      throw ArgumentError(
        'Invalid, duplicate or unordered market bar ${b.date}',
      );
    }
    previous = b.date;
  }
  for (var d = bars.first.date; !d.isAfter(c.end); d = shiftCivilDate(d, 1)) {
    if (UsEquityBacktestCalendar.isTradingDay(d) && !dates.contains(d)) {
      throw ArgumentError('Missing exchange session ${dateDash(d)}');
    }
  }
  if (!dates.contains(c.start) ||
      !dates.contains(c.end) ||
      bars.where((b) => b.date.isBefore(c.start)).length < 100) {
    throw ArgumentError(
      'Start/end coverage or 100-session indicator warmup missing',
    );
  }
  final ids = <String>{};
  for (final d in distributions) {
    if (!['SOXL', 'SGOV'].contains(d.symbol) ||
        !d.amount.isFinite ||
        d.amount <= 0 ||
        d.payDate.isBefore(d.exDate) ||
        !ids.add('${d.symbol}:${dateDash(d.exDate)}') ||
        d.exDate != ReplayExecution.day(d.exDate) ||
        d.payDate != ReplayExecution.day(d.payDate) ||
        (!d.exDate.isBefore(c.start) &&
            !d.exDate.isAfter(c.end) &&
            !dates.contains(d.exDate))) {
      throw ArgumentError('Invalid/duplicate distribution');
    }
  }
  for (final d in {
    ...c.approvalMissDates,
    ...c.buyPauseDates,
    ...c.dialChanges.keys,
  }) {
    if (!dates.contains(d) || d.isBefore(c.start) || d.isAfter(c.end)) {
      throw ArgumentError('Unconsumed decision date $d');
    }
  }
  if (c.dialChanges.values.any((v) => v < 0 || v > 100)) {
    throw ArgumentError('Invalid user dial');
  }
  final weights = c.fixedWeights;
  if (weights != null &&
      (weights.keys.any(
            (k) => ![dongpaId, breakoutId, bondStrategyId].contains(k),
          ) ||
          weights.values.any((v) => !v.isFinite || v < 0) ||
          (weights.values.fold<double>(0, (s, v) => s + v) - 1).abs() > 1e-9)) {
    throw ArgumentError('Fixed weights must sum to one');
  }
}

LoopReport replayPortfolio(
  List<LoopBar> input,
  List<LoopDistribution> distributions,
  LoopScenario c,
) {
  validateLoopInput(input, distributions, c);
  final bars = input.where((b) => !b.date.isAfter(c.end)).toList();
  final sessions = bars.where((b) => !b.date.isBefore(c.start)).toList();
  final holidays = UsEquityBacktestCalendar.closedWeekdaysBetween(
    bars.first.date,
    shiftCivilDate(c.end, 90),
  );
  final flowsD = <DateTime, double>{}, flowsB = <DateTime, double>{};
  final reservesD = <DateTime, double>{}, reservesB = <DateTime, double>{};
  final blockedD = <DateTime>{}, blockedB = <DateTime>{};
  final modes = <WeekMode>[];
  final adjustments = <DongpaCapitalAdjustment>[];
  final pending = <_PendingCash>[];
  final income = <_Income>[];
  final returnsD = <double>[], returnsB = <double>[];
  final events = <Map<String, dynamic>>[], rows = <Map<String, dynamic>>[];
  var gate = DrawdownGateState.initial(c.capital);
  var targets = <String, double>{
    dongpaId: 0,
    breakoutId: 0,
    bondStrategyId: c.capital,
  };
  var reserve = c.capital, dCash = 0.0, bCash = 0.0;
  var dQty = 0, bQty = 0, bondQty = 0;
  var dInitial = 0.0, bInitial = 0.0;
  var dial = c.dial;
  List<SimRow> dRows = [];
  BreakoutSimRow? bPrevious;
  var totalFees = 0.0, totalIncome = 0.0, totalTax = 0.0;
  var turnover = 0.0, maxError = 0.0, peak = c.capital, maxDd = 0.0;
  var previousEquity = c.capital;
  var previousGate = gate.level;
  var maxGap = 0.0;
  var suppressed = 0, approvals = 0, fills = 0;
  double locked(String owner, DateTime date) => pending
      .where((p) => p.owner == owner && p.available.isAfter(date))
      .fold(0.0, (sum, p) => sum + p.amount);
  void event(DateTime date, String type, Map<String, dynamic> details) =>
      events.add({'date': dateDash(date), 'type': type, ...details});

  for (var i = 0; i < sessions.length; i++) {
    final bar = sessions[i], date = bar.date;
    final prevBar = bars.lastWhere((b) => b.date.isBefore(date));
    final prevDQty = dQty, prevBQty = bQty, prevBondQty = bondQty;
    final previousD = cents(dCash + dQty * prevBar.soxl);
    final previousB = cents(bCash + bQty * prevBar.soxl);
    pending.removeWhere((p) => !p.available.isAfter(date));
    for (final payment
        in income.where((p) => !p.payDate.isAfter(date)).toList()) {
      reserve += payment.amount;
      income.remove(payment);
      event(date, 'dividend_paid', {
        'symbol': payment.symbol,
        'usd': payment.amount,
      });
    }
    var earned = 0.0;
    for (final distribution in distributions.where((d) => d.exDate == date)) {
      final qty = distribution.symbol == 'SOXL' ? dQty + bQty : bondQty;
      final gross = cents(qty * distribution.amount);
      final tax = cents(gross * c.withholding);
      final net = gross - tax;
      earned += net;
      totalIncome += gross;
      totalTax += tax;
      if (distribution.payDate == date) {
        reserve += net;
      } else {
        income.add(_Income(distribution.symbol, net, distribution.payDate));
      }
      event(date, 'dividend_entitlement', {
        'symbol': distribution.symbol,
        'previousQty': qty,
        'grossUsd': gross,
        'taxUsd': tax,
        'payDate': dateDash(distribution.payDate),
      });
    }
    dial = c.dialChanges[date] ?? dial;
    final gateChanged = gate.level != previousGate;
    previousGate = gate.level;
    final review =
        i == 0 ||
        isBondSgovRebalanceDay(date, holidays) ||
        c.dialChanges.containsKey(date) ||
        gateChanged;
    final current = {
      dongpaId: previousD,
      breakoutId: previousB,
      bondStrategyId:
          reserve +
          bondQty * prevBar.sgov +
          income.fold<double>(0, (sum, p) => sum + p.amount),
    };
    if (review) {
      final plan = computeAllocationPlan(
        dial: dial,
        riskBudgets: const [
          RiskBudget(strategyId: dongpaId, budget: 0.7),
          RiskBudget(strategyId: breakoutId, budget: 0.3),
        ],
        sigmaByStrategy: {
          dongpaId: computeRealizedSigma(
            dailyReturns: returnsD,
            seedSigma: 0.5,
          ),
          breakoutId: computeRealizedSigma(
            dailyReturns: returnsB,
            seedSigma: 0.6,
          ),
        },
        totalCapital: previousEquity,
        drawdownFactor: gate.level.factor,
        currentNotionalByStrategy: current,
        runModeByStrategy: const {
          dongpaId: 'operating',
          breakoutId: 'operating',
        },
        asOf: prevBar.date,
        planIdSeed: 'offline-${dateDash(date)}',
      )!;
      final approve = !c.approvalMissDates.contains(date);
      event(date, approve ? 'plan_approved' : 'plan_unapproved', {
        'dial': dial,
        'asOf': dateDash(prevBar.date),
        'gate': gate.level.name,
        'plan': plan.toJson(),
        'fixedWeights': c.fixedWeights,
      });
      if (approve) {
        approvals++;
        final proposed = {
          for (final id in [dongpaId, breakoutId, bondStrategyId])
            id: c.fixedWeights != null
                ? previousEquity * (c.fixedWeights![id] ?? 0)
                : plan.allocations
                      .firstWhere((a) => a.strategyId == id)
                      .targetNotional,
        };
        // The plan's band holds the entire existing allocation, preventing
        // a one-sided move whose weights/cash no longer sum to total equity.
        if (i > 0 &&
            c.fixedWeights == null &&
            !c.dialChanges.containsKey(date) &&
            !gateChanged &&
            plan.allocations.every((a) => a.withinBand)) {
          event(date, 'within_band', {});
        } else {
          targets = proposed;
          if (targets[dongpaId]! > 0) {
            adjustments.add(
              DongpaCapitalAdjustment(
                id: 'offline-${dateDash(date)}',
                effectiveFrom: date,
                targetCapital: targets[dongpaId]!,
              ),
            );
          }
        }
      }
    }

    // Fund from settled, liquid cash only. Held securities are never conjured
    // into money. Funding shortages are shared pro rata, rounded down to cents.
    var dFlow = 0.0, bFlow = 0.0;
    if (i == 0) {
      dInitial = cents(targets[dongpaId]!);
      bInitial = cents(targets[breakoutId]!);
      dCash = dInitial;
      bCash = bInitial;
      reserve -= dInitial + bInitial;
    } else {
      final takeD = cents(
        math.min(
          math.max(0.0, previousD - targets[dongpaId]!),
          math.max(0.0, dCash - locked(dongpaId, date)),
        ),
      );
      final takeB = cents(
        math.min(
          math.max(0.0, previousB - targets[breakoutId]!),
          math.max(0.0, bCash - locked(breakoutId, date)),
        ),
      );
      dFlow -= takeD;
      bFlow -= takeB;
      reserve += takeD + takeB;
      final needD = math.max(0.0, targets[dongpaId]! - (previousD + dFlow));
      final needB = math.max(0.0, targets[breakoutId]! - (previousB + bFlow));
      final available = math.max(0.0, reserve - locked(bondStrategyId, date));
      final ratio = needD + needB > 0
          ? math.min(1.0, available / (needD + needB))
          : 0.0;
      final giveD = (needD * ratio * 100).floorToDouble() / 100;
      final giveB = (needB * ratio * 100).floorToDouble() / 100;
      dFlow += giveD;
      bFlow += giveB;
      reserve -= giveD + giveB;
      flowsD[date] = dFlow;
      flowsB[date] = bFlow;
      dCash += dFlow;
      bCash += bFlow;
      if (dFlow.abs() + bFlow.abs() > 0.005) {
        event(date, 'cash_transfer', {
          'dongpaUsd': dFlow,
          'breakoutUsd': bFlow,
          'reserveUsd': -dFlow - bFlow,
        });
      }
    }
    reservesD[date] = locked(dongpaId, date);
    reservesB[date] = locked(breakoutId, date);

    // Today's placeholder closes make the mode strictly knowable before open.
    // The engine consumes only prior completed QQQ weeks for today's mode.
    final before = bars.where((b) => b.date.isBefore(date)).toList();
    final dayModes = computeWeekModes(
      [
        ...before.map((b) => (dateDash(b.date), b.soxl)),
        (dateDash(date), prevBar.soxl),
      ],
      [
        ...before.map((b) => (dateDash(b.date), b.qqq)),
        (dateDash(date), prevBar.qqq),
      ],
      c.start,
    );
    final matches = dayModes.where(
      (m) => !date.isBefore(m.start) && !date.isAfter(m.end),
    );
    if (matches.length != 1) {
      throw StateError('Missing/ambiguous pre-open mode $date');
    }
    modes.add(WeekMode(start: date, end: date, mode: matches.single.mode));
    final openD = dRows
        .where((r) => (r.buyQty ?? 0) > 0 && r.sellDate == null)
        .toList();
    final bSignal = bPrevious?.signal ?? BreakoutSignal.none;
    final bBuy =
        bSignal == BreakoutSignal.entry || bSignal == BreakoutSignal.pyramid;
    final bSell =
        bSignal == BreakoutSignal.stopLoss ||
        bSignal == BreakoutSignal.exitChannel;
    final intents = <CoordinatorLine>[
      // Unit-size direction probes: coordinator supplies conflict resolution;
      // each sleeve separately enforces funded quantities and commissions.
      if (openD.length < DongpaConfig.defaultConfig.seedSplit &&
          targets[dongpaId]! > 0)
        CoordinatorLine(
          strategyId: dongpaId,
          symbol: 'SOXL',
          side: CoordinatorSide.buy,
          price: prevBar.soxl,
          qty: 1,
          method: 'LOC',
          sourceRef: 'buy',
        ),
      for (final p in openD)
        CoordinatorLine(
          strategyId: dongpaId,
          symbol: 'SOXL',
          side: CoordinatorSide.sell,
          price: p.sellTargetPrice!,
          qty: p.buyQty!,
          method: 'LOC',
          sourceRef: dateDash(p.date),
        ),
      if (bBuy)
        CoordinatorLine(
          strategyId: breakoutId,
          symbol: 'SOXL',
          side: CoordinatorSide.buy,
          price: prevBar.soxl,
          qty: 1,
          method: 'MOC',
          sourceRef: 'pending-buy',
        ),
      if (bSell && bQty > 0)
        CoordinatorLine(
          strategyId: breakoutId,
          symbol: 'SOXL',
          side: CoordinatorSide.sell,
          price: prevBar.soxl,
          qty: bQty,
          method: 'MOC',
          sourceRef: 'pending-sell',
        ),
    ];
    if (c.sellPriority) {
      final coordination = coordinateOrderLines(
        lines: intents,
        availableCashUsd: null,
      );
      for (final line in coordination.suppressedLines) {
        for (final id in line.line.strategyIds.toSet()) {
          (id == dongpaId ? blockedD : blockedB).add(date);
          suppressed++;
          event(date, 'opposite_side_buy_blocked', {
            'strategy': id,
            'reason': line.reason,
          });
        }
      }
    }
    for (final id in [dongpaId, breakoutId]) {
      final equity = id == dongpaId
          ? dCash + dQty * prevBar.soxl
          : bCash + bQty * prevBar.soxl;
      if (c.buyPauseDates.contains(date) ||
          targets[id]! <= 0 ||
          equity > targets[id]! + previousEquity * allocationBandThreshold) {
        (id == dongpaId ? blockedD : blockedB).add(date);
        event(date, 'buy_paused', {
          'strategy': id,
          'reason': c.buyPauseDates.contains(date)
              ? 'user_or_unverified_state'
              : 'allocation_reduction',
        });
      }
    }
    final prices = bars
        .where((b) => !b.date.isAfter(date))
        .map((b) => (b.date, b.soxl))
        .toList();
    dRows = simulate(
      DongpaConfig.defaultConfig.copyWith(
        startDate: c.start,
        initialCapital: dInitial,
        commissionRate: c.commission,
      ),
      prices,
      modes,
      holidays,
      // V1's `today` means an unfinished live day: MOC is pending on that
      // date. Our input prefix contains confirmed closes only, so advance the
      // clock one date WITHOUT adding a future price. Otherwise yesterday's
      // stop sale appears retroactively and corrupts funded cash accounting.
      shiftCivilDate(date, 1),
      capitalAdjustments: adjustments,
      replayExecution: ReplayExecution(
        cashMovements: flowsD,
        blockedBuyDates: blockedD,
        reservedCash: reservesD,
      ),
    );
    final bRows = simulateBreakout(
      BreakoutConfig.defaultConfig.copyWith(
        startDate: c.start,
        initialCapital: bInitial,
        commissionRate: c.commission,
      ),
      prices,
      date,
      replayExecution: ReplayExecution(
        cashMovements: flowsB,
        blockedBuyDates: blockedB,
        reservedCash: reservesB,
      ),
    );
    final d = dRows.last, b = bRows.last;
    var fees = d.buyCommission ?? 0.0;
    var traded = d.buyAmount ?? 0.0;
    if ((d.buyQty ?? 0) > 0) fills++;
    for (final sale in dRows.where((r) => r.sellDate == date)) {
      fees += sale.sellCommissionSec!;
      traded += sale.sellAmount!;
      fills++;
    }
    if (dRows.any((r) => r.sellDate == date)) {
      // Settlement liability equals the cash actually posted by the engine,
      // including its daily cent rounding, rather than unrounded fee algebra.
      pending.add(
        _PendingCash(
          dongpaId,
          cents(
            d.cashBalance - dCash + (d.buyAmount ?? 0) + (d.buyCommission ?? 0),
          ),
          settlementDate(date, c.extraSettlementDays),
        ),
      );
    }
    if (b.fillQty != null) {
      final amount = cents(b.fillQty!.abs() * b.fillPrice!);
      final fee = amount * c.commission;
      fees += fee;
      traded += amount;
      fills++;
      if (b.fillQty! < 0) {
        pending.add(
          _PendingCash(
            breakoutId,
            cents(b.cashBalance - bCash),
            settlementDate(date, c.extraSettlementDays),
          ),
        );
      }
    }
    dCash = d.cashBalance;
    bCash = b.cashBalance;
    dQty = d.holdingQty;
    bQty = b.holdingQty;
    bPrevious = b;

    final bondPlan = computeBondSgovRebalance(
      allocatedNotional: targets[bondStrategyId]!,
      currentQty: bondQty,
      latestClose: prevBar.sgov,
      date: date,
      holidays: holidays,
    )!;
    var bondTrade = 0;
    if (bondPlan.action == BondSgovRebalanceAction.sell) {
      bondTrade = -math.min(bondQty, -bondPlan.diffQty);
    } else if (bondPlan.action == BondSgovRebalanceAction.buy &&
        !c.buyPauseDates.contains(date)) {
      // Research close-fill assumption. The order cannot exceed available cash.
      final available = math.max(0.0, reserve - locked(bondStrategyId, date));
      bondTrade = math.min(
        bondPlan.diffQty,
        (available / (bar.sgov * (1 + c.commission))).floor(),
      );
    }
    if (bondTrade != 0) {
      final amount = cents(bondTrade.abs() * bar.sgov);
      final fee = cents(amount * c.commission);
      fees += fee;
      traded += amount;
      fills++;
      reserve += bondTrade > 0 ? -amount - fee : amount - fee;
      bondQty += bondTrade;
      if (bondTrade < 0) {
        pending.add(
          _PendingCash(
            bondStrategyId,
            amount - fee,
            settlementDate(date, c.extraSettlementDays),
          ),
        );
      }
      event(date, 'bond_fill', {
        'qty': bondTrade,
        'price': bar.sgov,
        'feeUsd': fee,
      });
    }
    reserve = cents(reserve);
    final receivable = income.fold<double>(0, (sum, p) => sum + p.amount);
    final cash = reserve + dCash + bCash;
    final equity = cents(
      cash + (dQty + bQty) * bar.soxl + bondQty * bar.sgov + receivable,
    );
    final expected =
        previousEquity +
        (prevDQty + prevBQty) * (bar.soxl - prevBar.soxl) +
        prevBondQty * (bar.sgov - prevBar.sgov) +
        earned -
        fees;
    final error = (equity - expected).abs();
    maxError = math.max(maxError, error);
    if (error > 0.031 ||
        [reserve, dCash, bCash, equity].any((v) => !v.isFinite || v < -0.001)) {
      throw StateError(
        'Cash/wealth conservation failed $date: error=$error cash=$cash '
        'expected=$expected equity=$equity fees=$fees earned=$earned '
        'prev=$previousEquity dQty=$prevDQty->$dQty bQty=$prevBQty->$bQty '
        'bond=$prevBondQty->$bondQty flows=$dFlow/$bFlow '
        'dBuy=${d.buyAmount}/${d.buyCommission} bFill=${b.fillQty}/${b.fillPrice}',
      );
    }
    final unsettled = pending.fold<double>(0, (sum, p) => sum + p.amount);
    if (unsettled > cash + 0.031) {
      throw StateError('Unsettled funds were spent $date');
    }
    final fundedD = cents(previousD + dFlow),
        fundedB = cents(previousB + bFlow);
    returnsD.add(fundedD > 0 ? d.totalAssets / fundedD - 1 : 0);
    returnsB.add(fundedB > 0 ? b.totalAssets / fundedB - 1 : 0);
    // Initial funding is not a 100% return observation.
    if (i == 0) {
      returnsD.clear();
      returnsB.clear();
    }
    gate = advance(gate, equity);
    peak = math.max(peak, equity);
    final dd = 1 - equity / peak;
    maxDd = math.max(maxDd, dd);
    totalFees += fees;
    turnover += traded;
    final actual = {
      dongpaId: d.totalAssets,
      breakoutId: b.totalAssets,
      bondStrategyId: reserve + bondQty * bar.sgov + receivable,
    };
    final gap = [
      dongpaId,
      breakoutId,
      bondStrategyId,
    ].map((id) => (actual[id]! - targets[id]!).abs() / equity).reduce(math.max);
    maxGap = math.max(maxGap, gap);
    rows.add({
      'date': dateDash(date),
      'equity': equity,
      'return': equity / c.capital - 1,
      'drawdown': dd,
      'cash': cents(cash),
      'settledCash': cents(cash - unsettled),
      'unsettled': cents(unsettled),
      'receivable': cents(receivable),
      'dongpaQty': dQty,
      'breakoutQty': bQty,
      'bondQty': bondQty,
      'dongpaCash': dCash,
      'breakoutCash': bCash,
      'reserveCash': reserve,
      'dongpaCapital': d.capital,
      'dongpaRenewed': d.isRenewed,
      'dongpaBuyQty': d.buyQty ?? 0,
      'breakoutFillQty': b.fillQty ?? 0,
      'dongpaBuyBlocked': blockedD.contains(date),
      'breakoutBuyBlocked': blockedB.contains(date),
      'fees': cents(fees),
      'feesToDate': cents(totalFees),
      'incomeToDate': cents(totalIncome),
      'incomeTaxToDate': cents(totalTax),
      'dial': dial,
      'gate': gate.level.name,
      'targets': Map<String, double>.of(targets),
      'actualSleeves': actual,
      'maxAllocationGap': gap,
      'conservationError': error,
    });
    previousEquity = equity;
  }
  return LoopReport(rows, events, {
    'start': dateDash(c.start),
    'end': dateDash(c.end),
    'sessions': rows.length,
    'initialCapital': c.capital,
    'finalEquity': previousEquity,
    'profitUsd': cents(previousEquity - c.capital),
    'return': previousEquity / c.capital - 1,
    'maxDrawdown': maxDd,
    'feesUsd': cents(totalFees),
    'grossIncomeUsd': cents(totalIncome),
    'withholdingUsd': cents(totalTax),
    'turnoverUsd': cents(turnover),
    'fills': fills,
    'oppositeSideBlocks': suppressed,
    'approvals': approvals,
    'maxAllocationGap': maxGap,
    'maxConservationError': maxError,
    'dial': c.dial,
    'commissionPerSide': c.commission,
    'sellPriority': c.sellPriority,
    'extraSettlementDays': c.extraSettlementDays,
    'fixedWeights': c.fixedWeights,
    'markToMarket': true,
    'liveExecutionVerified': false,
  });
}
