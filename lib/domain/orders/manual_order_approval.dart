import 'dart:math';

import 'package:decimal/decimal.dart';

import '../../core/error.dart';
import '../account/account_models.dart';
import '../broker/broker_types.dart';
import 'order_lifecycle.dart';

/// One explicit UI confirmation, bound to immutable order terms. It is consumed
/// once in the same transaction as the submission intent, never a standing policy.
class ManualOrderApproval {
  ManualOrderApproval({
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.qty,
    required this.price,
    this.method = 'LOC',
    this.operatingCheckpointId,
    this.operatingLineId,
    this.reservationTradingDate,
    required this.approvedAt,
  }) : id = List.generate(
         32,
         (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
       ).join();

  final String? operatingCheckpointId;
  final String? operatingLineId;

  /// Explicitly binds consent to reservation reception and its target session.
  /// A regular-order approval cannot be reused for a broker reservation.
  final String? reservationTradingDate;
  final String id;
  final String symbol;
  final String exchange;
  final String side;
  final String qty;
  final String price;
  final String method;
  final DateTime approvedAt;
  static const validity = Duration(minutes: 2);

  Future<void> checkPermission() async {}

  void validate(TrackedOrder order, DateTime now) {
    final age = now.difference(approvedAt);
    if (age.isNegative ||
        age >= validity ||
        order.symbol != symbol ||
        order.exchange != exchange ||
        order.side.name != side ||
        order.qty != int.tryParse(qty) ||
        order.price != double.tryParse(price) ||
        order.method != method.toUpperCase()) {
      throw const BusinessError('승인한 주문 조건이 다르거나 승인이 만료되었습니다. 다시 확인하세요.');
    }
    if (order.isReservation != (reservationTradingDate != null) ||
        (reservationTradingDate != null &&
            order.tradingDate != reservationTradingDate)) {
      throw const BusinessError('승인한 주문 전송 방식 또는 미국 대상 거래일이 다릅니다.');
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'source': 'manual',
    if (operatingCheckpointId != null)
      'operatingCheckpointId': operatingCheckpointId,
    if (operatingLineId != null) 'operatingLineId': operatingLineId,
    'approvedAt': approvedAt.toUtc().toIso8601String(),
    'symbol': symbol,
    'exchange': exchange,
    'side': side,
    'qty': qty,
    'price': price,
    'method': method.toUpperCase(),
    if (reservationTradingDate != null)
      'reservationTradingDate': reservationTradingDate,
  };
}

abstract interface class ManualOrderSubmission {
  Future<OrderSubmitResult> submitApprovedOrder(ManualOrderApproval approval);
}

/// Call only after the existing confirmation dialog has accepted these exact
/// terms, using the repository captured BEFORE displaying that dialog.
Future<OrderSubmitResult> submitManuallyApprovedOrder(
  BrokerAccountRepository repository, {
  required String symbol,
  required String exchange,
  required String side,
  required String qty,
  required String price,
  String method = 'LOC',
  String? operatingCheckpointId,
  String? operatingLineId,
  required DateTime approvedAt,
}) {
  if (repository is ManualOrderSubmission) {
    return (repository as ManualOrderSubmission).submitApprovedOrder(
      ManualOrderApproval(
        symbol: symbol,
        exchange: exchange,
        side: side,
        qty: qty,
        price: price,
        method: method,
        approvedAt: approvedAt,
        operatingCheckpointId: operatingCheckpointId,
        operatingLineId: operatingLineId,
      ),
    );
  }
  if (!repository.isMock) {
    throw const BusinessError('승인 기록을 지원하지 않는 실주문 경로입니다.');
  }
  return repository.submitOrder(
    symbol: symbol,
    exchange: exchange,
    side: side,
    qty: qty,
    price: price,
    method: method,
  );
}

class OrderFundingEvidence {
  const OrderFundingEvidence({
    required this.revision,
    required this.availableCents,
    required this.maxQty,
  });
  final int revision;
  final int availableCents;
  final int maxQty;
}

/// Decimal arithmetic avoids binary rounding up available funds. Reservations
/// round UP to a cent. These are not estimated commissions or settled cash flows.
int orderCashCents(String price, int qty) {
  final value =
      Decimal.parse(price) * Decimal.fromInt(qty) * Decimal.fromInt(100);
  if (value < Decimal.zero || value > Decimal.fromInt(9000000000000000)) {
    throw const BusinessError('주문 금액 범위를 확인하세요.');
  }
  return value.ceil().toBigInt().toInt();
}

int availableCashCents(double value) {
  if (!value.isFinite || value < 0 || value > 90000000000000) {
    throw const BusinessError('주문가능 USD 금액을 확인할 수 없습니다.');
  }
  return (Decimal.parse(value.toString()) * Decimal.fromInt(100))
      .floor()
      .toBigInt()
      .toInt();
}
