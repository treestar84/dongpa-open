import 'dart:math' as math;

import '../../core/date_format.dart';
import '../../domain/backtest/replay_execution.dart';
import '../../domain/breakout/breakout_config.dart';
import '../../domain/breakout/breakout_types.dart';
import 'breakout_calc.dart';

/// 다음-거래일 MOC로 예약된 주문(어제 종가로 확정, 오늘 종가에 체결).
class _PendingOrder {
  _PendingOrder(this.type, this.equityAtSignal, this.nAtSignal);

  final BreakoutSignal type;

  /// 신호일 마감 자기자본(유닛 사이징 기준).
  final double equityAtSignal;

  /// 신호일 N(포지션 고정 변동성 — 사이징·간격·스톱 모두 이 값 사용).
  final double nAtSignal;
}

/// 진행 중 포지션 상태(가변). 터틀 규칙상 N은 진입 시점 값으로 고정한다.
class _Position {
  int holdingQty = 0;
  int unitCount = 0;
  double positionN = 0; // 최초 진입봉의 N — 간격/스톱/사이징에 고정 사용
  double lastEntryPrice = 0; // 마지막 유닛 체결가(피라미딩 간격 기준)
  double totalBuyAmount = 0; // 매입금액 합(원가 기준)
  double totalBuyCommission = 0;
  double stopPrice = 0;

  bool get isFlat => holdingQty == 0;
  double get avgEntryPrice => holdingQty == 0 ? 0 : totalBuyAmount / holdingQty;
}

/// 돌파매매 결정론 일일 리플레이.
///
/// 터틀 규칙의 close-only 변형(상세는 [BreakoutConfig] 참조):
/// - 신호는 오늘 종가로 확정(edge-trigger), 체결은 다음 거래일 MOC(= 다음
///   거래일 종가). 룩어헤드 없음 — 미래 종가를 미리 스캔하지 않는다.
/// - 진입 = 오늘 종가 > 직전 entryChannelDays일 종가 최고 && 어제는 미돌파.
/// - 피라미딩 = 마지막 진입가 + 0.5N 도달, maxUnits까지. 각 유닛 후 스톱을
///   마지막 유닛가 − 2N으로 일괄 갱신(포지션 N 고정).
/// - 청산 = 스톱(종가 ≤ 스톱가) 또는 채널(종가 < exitChannelDays일 최저).
///   동일일 동시충족 시 **스톱 > 채널** 우선.
/// - 롱 온리(SOXL 컴패니언, 숏 없음).
List<BreakoutSimRow> simulateBreakout(
  BreakoutConfig config,
  List<(DateTime, double)> prices,
  DateTime today, {
  ReplayExecution? replayExecution,
}) {
  if (config.useDualSystem) {
    throw UnsupportedError('돌파 이중 시스템은 아직 구현되지 않아 계산을 중단합니다.');
  }
  replayExecution?.validateDates(
    prices
        .where((p) => !p.$1.isBefore(config.startDate) && !p.$1.isAfter(today))
        .map((p) => p.$1),
  );
  final closes = prices.map((e) => e.$2).toList();
  final atr = wilderAtrCloseOnly(closes, config.atrPeriod);
  // 워밍업: 채널 상단과 그 전일 값, ATR 시드가 모두 필요.
  final firstTradable = math.max(config.entryChannelDays, config.atrPeriod) + 1;

  final rows = <BreakoutSimRow>[];
  final pos = _Position();
  var cash = config.initialCapital;
  var tradeCount = 0;
  _PendingOrder? pending;

  for (var i = 0; i < prices.length; i++) {
    final date = prices[i].$1;
    if (date.isBefore(config.startDate) || date.isAfter(today)) continue;
    final close = closes[i];
    cash = replayExecution?.openingCash(date, cash) ?? cash;
    final spendableCash = replayExecution?.spendableCash(date, cash) ?? cash;

    double? fillPrice;
    int? fillQty;
    double? rowRealized;
    BreakoutSignal? fillReason;

    // (a) 어제 확정된 주문을 오늘 종가(MOC)로 체결.
    if (pending != null) {
      final p = pending;
      if (p.type == BreakoutSignal.entry || p.type == BreakoutSignal.pyramid) {
        final rawQty = calcUnitQty(
          p.equityAtSignal,
          config.riskPerTradeRate,
          config.stopLossAtrMultiple,
          p.nAtSignal,
        );
        final qty = (replayExecution?.blockedBuyDates.contains(date) ?? false)
            ? 0
            : clampQtyToCash(
                rawQty,
                close,
                config.commissionRate,
                spendableCash,
              );
        if (qty > 0) {
          final amount = breakoutBuyAmount(close, qty);
          final commission = breakoutCommission(amount, config.commissionRate);
          cash -= amount + commission;
          pos.holdingQty += qty;
          pos.totalBuyAmount += amount;
          pos.totalBuyCommission += commission;
          if (p.type == BreakoutSignal.entry) {
            pos.positionN = p.nAtSignal;
            pos.unitCount = 1;
          } else {
            pos.unitCount += 1;
          }
          pos.lastEntryPrice = close;
          pos.stopPrice = calcStopPrice(
            close,
            config.stopLossAtrMultiple,
            pos.positionN,
          );
          fillPrice = close;
          fillQty = qty;
          fillReason = p.type;
        }
        // qty==0(현금 부족·영유닛)이면 주문 실효.
      } else {
        // 청산: 전량 매도.
        if (pos.holdingQty > 0) {
          final qty = pos.holdingQty;
          final sellAmount = breakoutSellAmount(qty, close);
          final sellCommSec = breakoutSellCommissionSec(
            sellAmount,
            config.commissionRate,
            config.secFeeRate,
          );
          cash += sellAmount - sellCommSec;
          final realized = breakoutRealizedPnl(
            sellAmount,
            sellCommSec,
            pos.totalBuyAmount,
            pos.totalBuyCommission,
          );
          tradeCount += 1;
          rowRealized = realized;
          fillPrice = close;
          fillQty = -qty;
          fillReason = p.type;
          // 포지션 초기화.
          pos.holdingQty = 0;
          pos.unitCount = 0;
          pos.positionN = 0;
          pos.lastEntryPrice = 0;
          pos.totalBuyAmount = 0;
          pos.totalBuyCommission = 0;
          pos.stopPrice = 0;
        }
      }
      pending = null;
    }
    cash = round2dp(cash);

    // (b) 오늘 지표(모두 인과적 — 과거·오늘 종가만 사용).
    final n = atr[i];
    final channelHigh = donchianHigh(closes, i, config.entryChannelDays);
    final channelLow = donchianLow(closes, i, config.entryChannelDays);
    final exitChannelLow = donchianLow(closes, i, config.exitChannelDays);

    // (c) 오늘 종가로 신호 판정(워밍업 이후만).
    var signal = BreakoutSignal.none;
    if (i >= firstTradable) {
      if (pos.isFlat) {
        final prevChannelHigh = donchianHigh(
          closes,
          i - 1,
          config.entryChannelDays,
        );
        final todayBreak = close > channelHigh;
        final yesterdayBreak = closes[i - 1] > prevChannelHigh;
        if (todayBreak && !yesterdayBreak) {
          signal = BreakoutSignal.entry;
        }
      } else {
        // 청산 우선(스톱 > 채널), 그 다음 피라미딩.
        if (close <= pos.stopPrice) {
          signal = BreakoutSignal.stopLoss;
        } else if (close < exitChannelLow) {
          signal = BreakoutSignal.exitChannel;
        } else if (pos.unitCount < config.maxUnits &&
            close >=
                pos.lastEntryPrice +
                    config.pyramidSpacingAtrMultiple * pos.positionN) {
          signal = BreakoutSignal.pyramid;
        }
      }
    }

    // 다음-거래일 주문 예약.
    if (signal == BreakoutSignal.entry || signal == BreakoutSignal.pyramid) {
      final equity = round2dp(round2dp(pos.holdingQty * close) + cash);
      // 진입 신호(무포지션)면 N은 오늘 값, 피라미딩이면 포지션 고정 N 사용.
      final sizingN = pos.isFlat ? n : pos.positionN;
      pending = _PendingOrder(signal, equity, sizingN);
    } else if (signal == BreakoutSignal.exitChannel ||
        signal == BreakoutSignal.stopLoss) {
      pending = _PendingOrder(signal, 0, 0);
    }

    final evalAmount = round2dp(pos.holdingQty * close);
    final totalAssets = round2dp(evalAmount + cash);

    rows.add(
      BreakoutSimRow(
        date: date,
        close: close,
        n: n,
        channelHigh: channelHigh,
        channelLow: channelLow,
        exitChannelLow: exitChannelLow,
        signal: signal,
        unitCount: pos.unitCount,
        holdingQty: pos.holdingQty,
        avgEntryPrice: round2dp(pos.avgEntryPrice),
        stopPrice: pos.stopPrice,
        cashBalance: cash,
        evaluationAmount: evalAmount,
        totalAssets: totalAssets,
        tradeCount: tradeCount,
        positionN: pos.positionN,
        realizedPnl: rowRealized,
        fillPrice: fillPrice,
        fillQty: fillQty,
        fillReason: fillReason,
      ),
    );
  }

  return rows;
}

/// 리플레이 + 요약 + 미체결 예정 주문(다음 거래일)을 담은 상태를 산출한다.
///
/// 마지막 행([today])의 신호가 곧 "다음 거래일에 낼 주문"이다(아직 미체결).
/// 진입/피라미딩 예정 수량은 오늘 마감 자본·현금으로 추정(내일 종가·현금은
/// 미확정이므로 참고값).
BreakoutState buildBreakoutState(
  BreakoutConfig config,
  List<(DateTime, double)> prices,
  DateTime today,
) {
  final rows = simulateBreakout(config, prices, today);

  var stopLossCount = 0;
  var totalRealized = 0.0;
  for (final r in rows) {
    if (r.realizedPnl != null) totalRealized += r.realizedPnl!;
    if (r.fillReason == BreakoutSignal.stopLoss) stopLossCount += 1;
  }

  final orderLines = <BreakoutOrderLine>[];
  if (rows.isNotEmpty) {
    final last = rows.last;
    final srcDate = dateDash(last.date);
    switch (last.signal) {
      case BreakoutSignal.entry:
      case BreakoutSignal.pyramid:
        // 실체결(_PendingOrder)과 동일한 N을 쓴다: 진입 신호는 오늘 N,
        // 피라미딩은 포지션 고정 N(진입봉 N). 스톱가에서 역산하던 근사는
        // 마지막 유닛 체결가·반올림 때문에 실체결과 어긋나 제거했다.
        final sizingN = last.signal == BreakoutSignal.entry
            ? last.n
            : (last.positionN > 0 ? last.positionN : last.n);
        final rawQty = calcUnitQty(
          last.totalAssets,
          config.riskPerTradeRate,
          config.stopLossAtrMultiple,
          sizingN,
        );
        final qty = clampQtyToCash(
          rawQty,
          last.close,
          config.commissionRate,
          last.cashBalance,
        );
        if (qty > 0) {
          orderLines.add(
            BreakoutOrderLine(
              orderType: 'MOC 매수',
              price: last.close,
              qty: qty,
              reason: last.signal == BreakoutSignal.entry
                  ? '진입: ${config.entryChannelDays}일 채널 돌파'
                  : '피라미딩 +1유닛 (${last.unitCount + 1}/${config.maxUnits})',
              sourceDate: srcDate,
            ),
          );
        }
      case BreakoutSignal.exitChannel:
        orderLines.add(
          BreakoutOrderLine(
            orderType: 'MOC 매도',
            price: last.close,
            qty: last.holdingQty,
            reason: '${config.exitChannelDays}일 채널 이탈 청산',
            sourceDate: srcDate,
          ),
        );
      case BreakoutSignal.stopLoss:
        orderLines.add(
          BreakoutOrderLine(
            orderType: 'MOC 매도',
            price: last.close,
            qty: last.holdingQty,
            reason: '2N 손절 (스톱 ${last.stopPrice.toStringAsFixed(2)})',
            sourceDate: srcDate,
          ),
        );
      case BreakoutSignal.none:
        break;
    }
  }

  final last = rows.isNotEmpty ? rows.last : null;
  return BreakoutState(
    rows: rows,
    orderLines: orderLines,
    holdingQty: last?.holdingQty ?? 0,
    unitCount: last?.unitCount ?? 0,
    avgEntryPrice: last?.avgEntryPrice ?? 0,
    stopPrice: last?.stopPrice ?? 0,
    cashBalance: last?.cashBalance ?? config.initialCapital,
    evaluationAmount: last?.evaluationAmount ?? 0,
    totalAssets: last?.totalAssets ?? config.initialCapital,
    totalRealizedPnl: round2dp(totalRealized),
    tradeCount: last?.tradeCount ?? 0,
    stopLossCount: stopLossCount,
    lastPriceDate: last != null ? dateDash(last.date) : null,
    lastClose: last?.close,
    lastN: last?.n,
  );
}
