import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/date_format.dart';
import '../core/time.dart';
import '../domain/account/account_evidence.dart';
import '../domain/broker/broker_types.dart';
import '../domain/dongpa/dongpa_data_health.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/orders/order_lifecycle.dart';
import '../domain/strategy/strategy_allocation.dart';
import 'account_reconciliation_provider.dart';
import 'broker_provider.dart';
import 'dongpa_automation_provider.dart';
import 'dongpa_operating_provider.dart';
import 'dongpa_provider.dart';
import 'kis_provider.dart';
import 'orders_provider.dart';

enum ReviewAction { refresh, orders, ledger, settings, wait }

typedef ReviewHold = ({String reason, ReviewAction action});

bool canReviewPrice(DongpaDataHealth? health) =>
    health != null &&
    !health.isPriceStale &&
    health.lastPriceDate != null &&
    health.lastPriceDate == health.expectedLastTradingDay &&
    health.missingDates.isEmpty;

/// A SELL's source date identifies the purchased lot. A coincidentally
/// identical price and quantity on a different lot cannot authorize it.
String? matchingOperatingLine(
  DongpaOperatingPlanView? plan,
  DongpaOrderLine candidate,
  int qty,
) {
  if (plan == null) return null;
  final side = candidate.orderType.startsWith('BUY') ? 'buy' : 'sell';
  final id = '$side:${candidate.sourceDate.replaceAll('-', '')}';
  final line = plan.lines.where((l) => l.id == id).singleOrNull;
  if (line == null ||
      line.side != side ||
      line.qty != qty ||
      line.price != double.tryParse(candidate.brokerPrice) ||
      candidate.orderType != '${side.toUpperCase()}_${line.method}') {
    return null;
  }
  return id;
}

/// The only live Today route supported by the capital guard is KIS SOXL/AMEX.
/// Use the same exchange clock and early closes as the submission boundary.
int? todayCloseCutoff(DateTime et) => closeOrderCutoffMinute(
  DateTime(et.year, et.month, et.day),
  method: 'LOC',
  broker: BrokerId.kis,
  exchange: 'AMEX',
);

/// Both labels refer to one instant. A US early close and the DST shift
/// can change the Korean date or hour shown for the same order type.
String? todayCloseLabel(DateTime et) {
  final minute = todayCloseCutoff(et);
  if (minute == null) return null;
  final deadline = tz.TZDateTime(
    etZone,
    et.year,
    et.month,
    et.day,
    minute ~/ 60,
    minute % 60,
  );
  if (!todayCloseOrderOpen(deadline)) return null;
  final korea = tz.TZDateTime.from(deadline, tz.getLocation('Asia/Seoul'));
  return '접수 마감 ${hourMinute(deadline)} ET · 한국 ${korea.month}/${korea.day} ${hourMinute(korea)}';
}

bool todayCloseOrderOpen(DateTime et) => canSubmitLocMoc(
  nowEt: et,
  tradingDate: et,
  method: 'LOC',
  broker: BrokerId.kis,
  exchange: 'AMEX',
);

/// Explain the first actionable blocker, using existing read-only views.
/// Opening Today must not create a real ledger plan, clear HALT or run orders.
/// An empty result never authorizes transmission. The gateway and database
/// still validate the exact live plan, funding, ownership and cutoff.
final todayLiveHoldProvider = Provider.autoDispose<ReviewHold?>((ref) {
  const checking = (reason: '주문 조건을 확인하고 있습니다.', action: ReviewAction.wait);
  final halt = ref.watch(haltTrippedProvider);
  if (halt.isLoading) return checking;
  if (halt.hasError) {
    return (reason: '신규 주문 차단 여부를 확인할 수 없습니다.', action: ReviewAction.refresh);
  }
  if (halt.requireValue) {
    return (reason: 'HALT 발동 · 신규 주문이 차단됐습니다.', action: ReviewAction.orders);
  }
  final journal = ref.watch(trackedOrdersProvider);
  if (journal.isLoading) return checking;
  if (journal.hasError) {
    return (reason: '이 계좌의 주문 기록을 읽을 수 없습니다.', action: ReviewAction.refresh);
  }
  final unknown = journal.requireValue.where((o) => o.awaitingReceipt).length;
  if (unknown > 0) {
    return (
      reason: '접수 미확인 $unknown건 · 다시 보내지 말고 증권사 내역과 대조하세요.',
      action: ReviewAction.orders,
    );
  }
  if (ref.watch(dongpaAutomationProvider).running) {
    return (
      reason: '자동 주문 실행 중 · 수동 제출 전 세션을 중지하세요.',
      action: ReviewAction.wait,
    );
  }
  final modes = ref.watch(strategyRunStatesProvider);
  if (modes.isLoading) return checking;
  if (modes.hasError ||
      strategyRunModeOf(modes.asData?.value, 'dongpa_soxl') != 'operating') {
    return (
      reason: '실전 운용을 확인할 수 없어 계획만 표시합니다.',
      action: ReviewAction.settings,
    );
  }

  final clock = ref.watch(orderClockProvider);
  final now = clock();
  final cutoff = todayCloseCutoff(now);
  if (cutoff == null || !todayCloseOrderOpen(now)) {
    return (reason: '현재 미국 거래일의 마감 주문 접수 시간이 아닙니다.', action: ReviewAction.wait);
  }
  final elapsed = Duration(
    hours: now.hour,
    minutes: now.minute,
    seconds: now.second,
    milliseconds: now.millisecond,
    microseconds: now.microsecond,
  );
  final timer = Timer(
    Duration(minutes: cutoff, microseconds: 1) - elapsed,
    ref.invalidateSelf,
  );
  ref.onDispose(timer.cancel);

  final account = ref.watch(accountSnapshotProvider);
  final snapshot = account.asData?.value;
  if (account.isLoading) return checking;
  if (account.hasError ||
      snapshot == null ||
      snapshot.environment != 'real' ||
      !isCompleteAccountSnapshot(snapshot)) {
    return (
      reason: '실계좌 잔고·미체결·체결을 모두 확인해야 합니다.',
      action: ReviewAction.refresh,
    );
  }
  if (!ref.watch(accountEvidenceFreshProvider(snapshot.fetchedAt))) {
    return (
      reason: '계좌 조회가 만료됐거나 조회 시각이 올바르지 않습니다.',
      action: ReviewAction.refresh,
    );
  }
  final data = ref.watch(dongpaStateProvider);
  final health = ref.watch(dongpaDataHealthProvider);
  if (data.isLoading || health.isLoading) return checking;
  final state = data.asData?.value;
  final prices = health.asData?.value;
  if (state == null ||
      !canReviewPrice(prices) ||
      state.lastPriceDate != dateDash(prices!.expectedLastTradingDay) ||
      state.records.lastOrNull?.date != dateDash(now)) {
    return (
      reason: '대상 거래일과 직전 종가, 빠진 시세가 있는지 확인하세요.',
      action: ReviewAction.refresh,
    );
  }
  final reconciliation = ref.watch(dongpaAccountReconciliationProvider);
  if (reconciliation.isLoading) return checking;
  if (reconciliation.hasError) {
    return (reason: '대사 자료를 다시 확인하세요.', action: ReviewAction.ledger);
  }
  final review = reconciliation.asData?.value;
  if (review != null &&
      review.basisAsOf != dateCompact(prices.expectedLastTradingDay)) {
    return (
      reason: '확정 원장의 기준일이 직전 미국 거래일과 다릅니다. 마감 내역을 확인하세요.',
      action: ReviewAction.ledger,
    );
  }
  if (review == null ||
      review.hasMismatch ||
      !review.holdingComparisonAvailable) {
    return (
      reason: review == null
          ? '확정한 실제 원장을 확인할 수 없습니다.'
          : '보유 수량 또는 미체결 내역이 실제 원장과 다릅니다.',
      action: ReviewAction.ledger,
    );
  }
  final preview = ref.watch(dongpaOperatingPreviewProvider);
  if (preview.isLoading) return checking;
  final plan = preview.asData?.value;
  if (plan == null ||
      plan.tradingDate != dateCompact(now) ||
      plan.previousClose != state.boardSummary.latestPrice) {
    return (
      reason: '실제 원장으로 오늘의 주문표를 계산할 수 없습니다. 설정과 기준 종가를 확인하세요.',
      action: ReviewAction.ledger,
    );
  }
  return null;
});
