import 'package:decimal/decimal.dart';

import '../../core/error.dart';
import '../account/account_models.dart';
import 'dongpa_settlement.dart';

/// Account totals are a reconciliation constraint. Ownership and remaining
/// acquisition cost come from the operator's statement for the selected lot.
int confirmedSoxlShares(AccountBalance balance) {
  final rows = balance.positions.where((p) => p.symbol == 'SOXL');
  if (rows.isEmpty) return 0;
  final row = rows.singleOrNull;
  if (row == null || row.exchange != 'AMEX' || row.currency != 'USD') {
    throw const BusinessError('SOXL 거래소·통화·중복 보유 행을 증권사에서 확인하세요.');
  }
  final qty = Decimal.tryParse(row.qty);
  if (qty == null ||
      qty < Decimal.zero ||
      qty.scale != 0 ||
      !qty.toBigInt().isValidInt) {
    throw const BusinessError('SOXL 실제 보유 수량을 정수 주 단위로 확인하세요.');
  }
  return qty.toBigInt().toInt();
}

/// The journal currently stores USD as JSON numbers. Reject a review that
/// would silently round the amount when the checkpoint is reopened.
double reviewedOperatingUsd(String text) {
  final Decimal amount;
  try {
    amount = settlementMoney(text.trim());
  } on SettlementReviewRequired catch (error) {
    throw BusinessError(error.reason);
  }
  final stored = amount.toDouble();
  if (Decimal.parse(stored.toString()) != amount) {
    throw const BusinessError(
      '입력한 USD 금액의 정밀도를 원장에 보존할 수 없습니다. 명세의 소수 자릿수를 확인하세요.',
    );
  }
  return stored;
}

Decimal cashAfterOutsideAllocation(AccountBalance balance, String outsideUsd) {
  if (!balance.cashUsdVerified || !balance.cashUsd.isFinite) {
    throw const BusinessError('확인된 USD 예수금이 필요합니다.');
  }
  final cash = settlementMoney(
    Decimal.parse(balance.cashUsd.toString()).toString(),
  );
  final outside = settlementMoney(outsideUsd.trim());
  if (outside > cash) throw const BusinessError('동파 외 현금이 계좌 예수금을 초과합니다.');
  return cash - outside;
}

Decimal statementLotCost(String principalUsd, {String? feesUsd}) {
  final principal = settlementMoney(principalUsd.trim());
  if (principal <= Decimal.zero) {
    throw const BusinessError('잔여 매입대금 또는 총원가는 0보다 커야 합니다.');
  }
  final fees = feesUsd == null ? Decimal.zero : settlementMoney(feesUsd.trim());
  return settlementMoney((principal + fees).toString());
}
