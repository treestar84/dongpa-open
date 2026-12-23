import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/error.dart';
import '../domain/account/account_models.dart';
import 'kis_provider.dart';

final kisFundingClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

class KisFundingCheck {
  const KisFundingCheck(this.price, this.amount, this.checkedAt);
  final double price;
  final OrderableAmount amount;
  final DateTime checkedAt;
}

/// Read only. A successful inquiry never redeems RP or authorizes an order.
/// RP evaluation and integrated KRW/FX buying power are not added to USD cash.
final kisFundingCheckProvider = FutureProvider.autoDispose<KisFundingCheck>((
  ref,
) async {
  final repo = await ref.watch(kisRepositoryProvider.future);
  if (repo == null) throw const BusinessError('KIS 계좌 연결을 먼저 확인하세요.');
  final quote = await repo.getCurrentPrice(symbol: 'SOXL', exchange: 'AMEX');
  if (!quote.price.isFinite || quote.price <= 0) {
    throw const ParseError('SOXL 기준 가격이 미확인입니다. 다시 조회하세요.');
  }
  final amount = await repo.getOrderableAmount(
    symbol: 'SOXL',
    exchange: 'AMEX',
    price: quote.price.toStringAsFixed(4),
  );
  if (amount.currency.trim().toUpperCase() != 'USD' ||
      !amount.orderableAmountUsd.isFinite ||
      amount.orderableAmountUsd < 0 ||
      amount.maxOrderableQty < 0) {
    throw const ParseError('USD 주문 가능 금액/수량을 확인할 수 없습니다.');
  }
  return KisFundingCheck(
    quote.price,
    amount,
    ref.read(kisFundingClockProvider)(),
  );
});
