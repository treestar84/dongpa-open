import '../../core/error.dart';
import '../../core/trading_date.dart';
import 'manual_order_approval.dart';
import 'order_lifecycle.dart';

class OrderExecutionPolicy {
  static const maxDateSpanDays = 30;
  static const maxDailyBuyCents = 9000000000000;
  static const maxOrderQty = 1000000000;
  static const maxDailyOrders = 100;
  OrderExecutionPolicy({
    required this.scope,
    required this.configHash,
    required this.firstDate,
    required this.lastDate,
    required this.dailyBuyCents,
    required this.maxQty,
    required this.dailyOrders,
    required this.approvedAt,
  }) {
    final first = parseTradingDate(firstDate),
        last = parseTradingDate(lastDate);
    if (!RegExp(r'^(kis|kiwoom):live:[a-f0-9]{64}$').hasMatch(scope) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(configHash) ||
        last.isBefore(first) ||
        last.difference(first).inDays > maxDateSpanDays ||
        dailyBuyCents <= 0 ||
        dailyBuyCents > maxDailyBuyCents ||
        maxQty <= 0 ||
        maxQty > maxOrderQty ||
        dailyOrders <= 0 ||
        dailyOrders > maxDailyOrders) {
      throw const BusinessError('자동 주문의 계좌·설정·기간(최대 31일)·금액·수량·건수를 확인하세요.');
    }
  }
  final String scope, configHash, firstDate, lastDate;
  final int dailyBuyCents, maxQty, dailyOrders;
  final DateTime approvedAt;
  Map<String, dynamic> toJson() => {
    'scope': scope,
    'strategyId': 'dongpa_soxl',
    'configHash': configHash,
    'firstDate': firstDate,
    'lastDate': lastDate,
    'dailyBuyCents': dailyBuyCents,
    'maxQty': maxQty,
    'dailyOrders': dailyOrders,
    'approvedAt': approvedAt.toUtc().toIso8601String(),
  };
  factory OrderExecutionPolicy.fromJson(Map<String, dynamic> j) {
    if (j['strategyId'] != 'dongpa_soxl') {
      throw const BusinessError('자동 주문 전략이 다릅니다.');
    }
    return OrderExecutionPolicy(
      scope: j['scope'],
      configHash: j['configHash'],
      firstDate: j['firstDate'],
      lastDate: j['lastDate'],
      dailyBuyCents: j['dailyBuyCents'],
      maxQty: j['maxQty'],
      dailyOrders: j['dailyOrders'],
      approvedAt: DateTime.parse(j['approvedAt']),
    );
  }
  void validateOrder(TrackedOrder order, DateTime now) {
    if (now.isBefore(approvedAt) ||
        order.tradingDate.compareTo(firstDate) < 0 ||
        order.tradingDate.compareTo(lastDate) > 0 ||
        order.strategyId != 'dongpa_soxl' ||
        order.symbol != 'SOXL' ||
        order.exchange != 'AMEX' ||
        order.qty > maxQty ||
        !{'LOC', 'MOC'}.contains(order.method) ||
        (order.side == OrderSide.buy && order.method != 'LOC')) {
      throw const BusinessError('승인한 자동 주문 정책의 범위를 벗어났습니다.');
    }
  }
}

/// Uses the same submission pipeline while preserving a distinct approval source.
class PolicyOrderApproval extends ManualOrderApproval {
  PolicyOrderApproval({
    required this.policyId,
    required this.sessionId,
    required this.active,
    required this.checkPolicy,
    required super.symbol,
    required super.exchange,
    required super.side,
    required super.qty,
    required super.price,
    required super.method,
    required super.approvedAt,
    required String super.operatingCheckpointId,
    required String super.operatingLineId,
  });
  final String policyId, sessionId;
  final bool Function() active;
  final Future<void> Function() checkPolicy;
  @override
  void validate(TrackedOrder order, DateTime now) {
    if (!active()) throw const BusinessError('자동 주문 세션이 중지되었습니다.');
    super.validate(order, now);
  }

  @override
  Future<void> checkPermission() async {
    if (!active()) throw const BusinessError('자동 주문 세션이 중지되었습니다.');
    await checkPolicy();
    if (!active()) throw const BusinessError('자동 주문 세션이 중지되었습니다.');
  }

  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(),
    'source': 'standingPolicy',
    'policyId': policyId,
    'sessionId': sessionId,
  };
}
