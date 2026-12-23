/// bond_ief(중기국채 전환 루프) 리밸런싱 규칙 — 순수 함수. `bond_sgov_calc.dart`
/// 와 동일 규칙(목표 주수 = floor(배분×0.98/종가), ±1주 밴드, 주 1회 리밸런싱,
/// 배분 축소는 요일 무관 즉시 매도).
library;

import 'dart:math' as math;

import '../../domain/dongpa/dongpa_sell_logic.dart' show isTradingDay;

/// 리밸런싱 행동. hold는 목표-현재 차이가 밴드 이내(±1주).
enum BondIefRebalanceAction { hold, buy, sell }

/// [computeBondIefRebalance]의 산출물.
class BondIefRebalancePlan {
  const BondIefRebalancePlan({
    required this.currentQty,
    required this.targetQty,
    required this.diffQty,
    required this.action,
    required this.referencePrice,
    required this.isImmediateReduction,
  });

  final int currentQty;
  final int targetQty;

  /// targetQty − currentQty. 양수면 매수 방향, 음수면 매도 방향.
  final int diffQty;
  final BondIefRebalanceAction action;
  final double referencePrice;

  /// true면 주 1회 리밸런싱일이 아닌데도 배분 축소로 인해 즉시 매도가
  /// 트리거된 경우다.
  final bool isImmediateReduction;
}

/// [date]가 그 주(월~금)의 첫 거래일이면 true("주 1회 운영일"). 월요일이
/// 휴장이면 그 다음 거래일이 자동으로 그 주의 리밸런싱일이 된다.
bool isBondIefRebalanceDay(DateTime date, Set<DateTime> holidays) {
  if (!isTradingDay(date, holidays)) return false;
  final monday = date.subtract(Duration(days: date.weekday - 1));
  final mondayDate = DateTime(monday.year, monday.month, monday.day);
  final target = DateTime(date.year, date.month, date.day);
  var cursor = mondayDate;
  while (cursor.isBefore(target)) {
    if (isTradingDay(cursor, holidays)) return false;
    cursor = cursor.add(const Duration(days: 1));
  }
  return true;
}

/// 목표 주수 = floor(allocatedNotional × (1 − cashBufferRate) / latestClose).
/// [latestClose]가 stale(비유한·0 이하)이면 산출 자체를 거부하고 null을
/// 반환한다(fail-closed) — 낡은 가격으로 잘못된 매매 규모를 만들지 않는다.
///
/// [date]가 그 주의 리밸런싱일이 아니면, 목표가 현재보다 **증가**하는 방향은
/// hold로 보류하지만(주 1회 원칙) 목표가 **감소**하는 방향은 밴드를 넘는 즉시
/// 매도를 허용한다 — 배분이 줄었는데 일주일을 과다 노출 상태로 대기하는 것을
/// 막기 위함이다.
BondIefRebalancePlan? computeBondIefRebalance({
  required double allocatedNotional,
  required int currentQty,
  required double latestClose,
  required DateTime date,
  required Set<DateTime> holidays,
  double cashBufferRate = 0.02,
  int bandShares = 1,
}) {
  if (!latestClose.isFinite || latestClose <= 0) return null;
  if (!allocatedNotional.isFinite || allocatedNotional < 0) return null;

  final investable = allocatedNotional * (1 - cashBufferRate);
  final targetQty = investable <= 0 ? 0 : (investable / latestClose).floor();
  final diff = targetQty - currentQty;
  final isReduction = diff < 0;
  final exceedsBand = diff.abs() > bandShares;
  final rebalanceDay = isBondIefRebalanceDay(date, holidays);

  BondIefRebalanceAction action;
  var isImmediateReduction = false;
  if (!exceedsBand) {
    action = BondIefRebalanceAction.hold;
  } else if (rebalanceDay) {
    action = diff > 0
        ? BondIefRebalanceAction.buy
        : BondIefRebalanceAction.sell;
  } else if (isReduction) {
    action = BondIefRebalanceAction.sell;
    isImmediateReduction = true;
  } else {
    action = BondIefRebalanceAction.hold;
  }

  return BondIefRebalancePlan(
    currentQty: currentQty,
    targetQty: math.max(targetQty, 0),
    diffQty: diff,
    action: action,
    referencePrice: latestClose,
    isImmediateReduction: isImmediateReduction,
  );
}
