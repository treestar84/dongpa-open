import 'dart:convert';
import 'package:decimal/decimal.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import '../dongpa/dongpa_operating_store.dart';
import 'actual_execution_ledger.dart';
import 'broker_observation_store.dart';
import 'tracked_order_store.dart';

/// A cost proof must still reference its original full-fill observation.
/// Restores do not select an active cost revision, even when the proof is valid.
void validateExecutionCostBackup(Map<String, dynamic> snapshot) {
  final ids = <String>{};
  for (final row in snapshot['executionCosts'] as List) {
    final scope = row['scope'] as String;
    final p = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    final c = ExecutionCosts.fromJson(
      Map<String, dynamic>.from(p['costs'] as Map),
    );
    if (!ids.add('$scope:${row['id']}') ||
        p['entryMethod'] != 'manualStatementReview' ||
        operatingDigest(p) != row['id'] ||
        p['executionKey'] != row['execution_key'] ||
        DateTime.tryParse(p['recordedAt'] as String) == null ||
        c.source != ExecutionCostSource.brokerStatement ||
        c.evidence.trim().isEmpty ||
        c.evidence.length > 200 ||
        c.evidence.contains(RegExp(r'[\r\n]')) ||
        c.filledQty <= 0 ||
        settlementMoney(c.grossUsd) <= Decimal.zero ||
        c.total > settlementMoney(c.grossUsd)) {
      throw const FormatException('비용 증거 형식이 잘못되었습니다.');
    }
    final source = (snapshot['observations'] as List)
        .where((r) => r['scope'] == scope && r['digest'] == p['sourceDigest'])
        .toList();
    final orders = (snapshot['orders'] as List)
        .where((r) => r['scope'] == scope && r['id'] == c.orderId)
        .toList();
    if (source.length != 1 || orders.length != 1) {
      throw const FormatException('비용의 원본 체결/주문 증거가 없습니다.');
    }
    final order = trackedOrderFromJson(
      jsonDecode(orders.single['payload'] as String) as Map<String, dynamic>,
    );
    final observation = BrokerObservation.fromJson(
      jsonDecode(source.single['payload'] as String) as Map<String, dynamic>,
    );
    final fills = observation.fills
        .where(
          (f) =>
              executionIdentity(
                f.tradingDate!,
                f.orderNo,
                f.symbol,
                f.exchange,
                f.side,
              ) ==
              p['executionKey'],
        )
        .toList();
    if (fills.length != 1 ||
        order.strategyId != 'dongpa_soxl' ||
        order.symbol != 'SOXL' ||
        order.exchange != 'AMEX' ||
        order.orderNo != p['orderNo'] ||
        order.side.name != p['side'] ||
        order.tradingDate != c.date ||
        order.qty != c.filledQty) {
      throw const FormatException('비용과 동파 주문 연결이 다릅니다.');
    }
    final fill = fills.single;
    if (fill.symbol != order.symbol ||
        fill.exchange != order.exchange ||
        fill.orderNo != order.orderNo ||
        fill.side != order.side.name ||
        fill.tradingDate != c.date ||
        Decimal.parse(fill.filledQty) != Decimal.fromInt(c.filledQty) ||
        Decimal.parse(fill.filledPrice.toString()) *
                Decimal.fromInt(c.filledQty) !=
            settlementMoney(c.grossUsd)) {
      throw const FormatException('비용과 체결 수량/대금이 다릅니다.');
    }
    if (p['parentId'] != null &&
        !(snapshot['executionCosts'] as List).any(
          (r) =>
              r['scope'] == scope &&
              r['id'] == p['parentId'] &&
              r['execution_key'] == row['execution_key'],
        )) {
      throw const FormatException('비용 수정 이력이 없습니다.');
    }
  }
}
