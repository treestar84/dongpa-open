import 'package:decimal/decimal.dart';

import '../../core/date_format.dart';
import '../../core/trading_date.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import '../../domain/dongpa/dongpa_sell_logic.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import '../../domain/nyse/nyse_calendar_store.dart';
import 'dongpa_calc.dart';
import 'dongpa_renewal.dart';

/// Computes a PROPOSED next state from exact terminal facts. A caller must
/// commit it atomically with the consumed day's evidence. No broker calls.
DongpaDaySettlement settleDongpaDay({
  required DongpaLedger opening,
  required DongpaConfig config,
  required String date,
  required DongpaMode mode,
  required List<DongpaOperatingLine> lines,
  required List<ExecutionStatement> statements,
  required String closingCashUsd,
  required int closingQty,
  bool paper = false,
  bool verifiedRenewalHistory = false,
}) {
  DongpaLedger.fromJson(opening.toJson());
  final state = opening.state;
  final day = parseTradingDate(date);
  final holidays = NyseCalendarStore.holidays;
  if (dateCompact(nextTradingDay(parseTradingDate(state.asOf), holidays)) !=
          date ||
      day.year < 2024 ||
      day.year > NyseCalendarStore.lastCoveredYear ||
      config.renewalPeriod <= 0 ||
      config.safeHoldDays <= 0 ||
      config.aggressiveHoldDays <= 0) {
    throw const SettlementReviewRequired('연속 거래일·갱신·보유일 설정을 확인하세요.');
  }
  if (lines.map((l) => l.id).toSet().length != lines.length ||
      lines.where((l) => l.side == 'buy').length > 1 ||
      statements.length != lines.length ||
      statements.map((s) => s.lineId).toSet().length != lines.length ||
      statements.map((s) => s.orderId).toSet().length != statements.length) {
    throw const SettlementReviewRequired('주문별 종료 증거가 누락되거나 중복되었습니다.');
  }
  var cash = settlementMoney(state.cash.toString());
  var fees = Decimal.zero;
  var realized = Decimal.zero;
  final lots = [...state.lots];
  final sold = <String>{};
  for (final line in lines) {
    DongpaOperatingLine.fromJson(line.toJson());
    final matches = statements.where((s) => s.lineId == line.id).toList();
    if (matches.length != 1) {
      throw const SettlementReviewRequired('알 수 없는 외부 주문/체결입니다.');
    }
    final s = matches.single;
    if (s.date != date ||
        s.orderId.trim().isEmpty ||
        s.currency != 'USD' ||
        s.side != line.side ||
        s.orderedQty != line.qty ||
        s.filledQty < 0 ||
        s.filledQty > line.qty ||
        s.status == ExecutionStatus.pending ||
        s.status == ExecutionStatus.unknown ||
        (s.filledQty > 0 &&
            (s.filledQty != line.qty || s.status != ExecutionStatus.filled)) ||
        (s.filledQty == 0 &&
            s.status != ExecutionStatus.expired &&
            s.status != ExecutionStatus.rejected &&
            s.status != ExecutionStatus.skipped &&
            s.status != ExecutionStatus.notSubmitted)) {
      throw const SettlementReviewRequired(
        '부분 체결·미체결·결과불명 상태는 사람이 회차·잔액을 확인해야 합니다.',
      );
    }
    final gross = settlementMoney(s.grossUsd);
    final cost = s.costs;
    if (cost == null ||
        cost.orderId != s.orderId ||
        cost.date != date ||
        cost.filledQty != s.filledQty ||
        settlementMoney(cost.grossUsd) != gross ||
        cost.evidence.trim().isEmpty ||
        (!paper && cost.source == ExecutionCostSource.paperAssumption)) {
      throw const SettlementReviewRequired(
        '주문·체결 수량·대금과 일치하는 확정 비용 증거가 필요합니다.',
      );
    }
    final fee = cost.total;
    if ((s.status == ExecutionStatus.skipped) !=
            (cost.source == ExecutionCostSource.policyNoExecution) ||
        (s.status == ExecutionStatus.notSubmitted) !=
            (cost.source == ExecutionCostSource.userNoExecution) ||
        ((s.status == ExecutionStatus.skipped ||
                s.status == ExecutionStatus.notSubmitted) &&
            ((s.status == ExecutionStatus.skipped && s.side != 'buy') ||
                s.filledQty != 0 ||
                gross != Decimal.zero ||
                fee != Decimal.zero))) {
      throw const SettlementReviewRequired('정책 미집행 증거가 주문 상태와 다릅니다.');
    }
    if (s.filledQty == 0) {
      if (gross != Decimal.zero || fee != Decimal.zero) {
        throw const SettlementReviewRequired('무체결 종료의 대금/비용이 일치하지 않습니다.');
      }
      continue;
    }
    if (gross <= Decimal.zero || (s.side == 'sell' && fee > gross)) {
      throw const SettlementReviewRequired('체결 대금·비용을 확인하세요.');
    }
    final limit =
        Decimal.parse(line.price.toString()) * Decimal.fromInt(line.qty);
    if (line.method == 'LOC' &&
        ((s.side == 'buy' && gross > limit) ||
            (s.side == 'sell' && gross < limit))) {
      throw const SettlementReviewRequired('LOC 지정가와 체결 대금이 일치하지 않습니다.');
    }
    fees += fee;
    if (s.side == 'buy') {
      if (line.id != 'buy:$date' ||
          state.lots.length >= config.seedSplit ||
          lots.any((l) => l.buyDate == date)) {
        throw const SettlementReviewRequired('일일 매수 회차 또는 점유 시드가 일치하지 않습니다.');
      }
      final average = (gross / Decimal.fromInt(s.filledQty))
          .toDecimal(scaleOnInfinitePrecision: 12)
          .toDouble();
      lots.add(
        DongpaOperatingLot(
          id: 'lot-$date',
          buyDate: date,
          qty: s.filledQty,
          costBasis: (gross + fee).toDouble(),
          targetPrice: calcSellTargetPrice(
            average,
            mode,
            config.safeSellRate,
            config.aggressiveSellRate,
          ),
          stopDate: dateCompact(
            calcStopLossDate(
              day,
              mode == DongpaMode.safe
                  ? config.safeHoldDays
                  : config.aggressiveHoldDays,
              holidays,
            ),
          ),
          evidence: '${cost.source.name}: ${cost.evidence}',
        ),
      );
      cash -= gross + fee;
    } else {
      final lot = state.lots
          .where((l) => l.id == line.lotId && line.id == 'sell:${l.buyDate}')
          .firstOrNull;
      if (lot == null || lot.qty != s.filledQty || !sold.add(lot.id)) {
        throw const SettlementReviewRequired('매도 체결에 대응하는 보유 회차가 없습니다.');
      }
      if (date.compareTo(lot.buyDate) <= 0 ||
          line.method != (date.compareTo(lot.stopDate) >= 0 ? 'MOC' : 'LOC') ||
          line.price !=
              (date.compareTo(lot.stopDate) >= 0 ? 0 : lot.targetPrice)) {
        throw const SettlementReviewRequired('매입 시 확정한 매도 목표가·손절일과 다릅니다.');
      }
      final net = gross - fee;
      realized += (net - settlementMoney(lot.costBasis.toString())).round(
        scale: 2,
      );
      cash += net;
      lots.removeWhere((l) => l.id == lot.id);
    }
  }
  cash = cash.round(scale: 2);
  final holding = lots.fold<int>(0, (sum, l) => sum + l.qty);
  if (cash < Decimal.zero ||
      cash != settlementMoney(closingCashUsd) ||
      closingQty != holding + state.outsideQty) {
    throw const SettlementReviewRequired(
      '예상 순현금·보유 수량과 마감 잔액이 다릅니다. 외부 거래·비용을 확인하세요.',
    );
  }
  final history = [...opening.realizedHistory, realized.toString()];
  final completed = state.completedDays + 1;
  var capital = state.capital;
  var renewals = opening.withdrawalRenewals;
  var withdrawal = 0.0;
  if (isRenewalDay(completed, config.renewalPeriod)) {
    if ((!paper && !verifiedRenewalHistory) ||
        history.length < config.renewalPeriod) {
      throw const SettlementReviewRequired(
        '투자금 갱신에는 완전한 손익 이력과 실제 갱신 확인이 필요합니다.',
      );
    }
    final active =
        config.withdrawalStartDate != null &&
        !day.isBefore(config.withdrawalStartDate!);
    if (active) renewals++;
    final curve = calcWithdrawalRate(
      config.withdrawalInitialRate,
      config.withdrawalFinalRate,
      calcRiseIndicator(
        renewals,
        config.withdrawalMaxYears * 25,
        config.withdrawalExponent,
      ),
    );
    final profit = calcProfitCompoundRate(config.profitCompoundRate, curve);
    final loss = calcLossCompoundRate(
      config.lossCompoundRate,
      profit,
      config.profitCompoundRate,
    );
    final sum = history
        .skip(history.length - config.renewalPeriod)
        .fold<double>(0, (sum, v) => sum + double.parse(v));
    capital = calcRenewedCapital(
      capital,
      calcCompoundAmount(sum, profit, loss),
      0,
    );
    withdrawal = active && sum > 0 ? sum * curve : 0;
  }
  var season = state.season;
  if (state.holdingQty == 0 && holding > 0 && opening.hasEverHeld) season++;
  final next = DongpaOperatingState(
    asOf: date,
    capital: capital,
    cash: cash.toDouble(),
    completedDays: completed,
    season: season,
    outsideQty: state.outsideQty,
    lots: lots,
    note: paper ? '가상 체결·가정 비용 자동 정산 · 실제 자산 아님' : '증빙 비용·종료 체결과 마감 잔액 대사',
  );
  DongpaOperatingState.fromJson(next.toJson());
  return DongpaDaySettlement(
    ledger: DongpaLedger(
      state: next,
      realizedHistory: history,
      withdrawalRenewals: renewals,
      hasEverHeld: opening.hasEverHeld || holding > 0,
    ),
    feesUsd: fees.toString(),
    realizedUsd: realized.toString(),
    cashChangeUsd: (cash - settlementMoney(state.cash.toString())).toString(),
    withdrawalPlannedUsd: withdrawal.toString(),
  );
}
