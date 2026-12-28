import 'package:flutter/material.dart';

import '../../domain/broker/broker_types.dart';
import '../../providers/currency_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';

/// Account figures can be converted only by the exchange rate captured with
/// this statement. Other screens may use a separate simulation reference rate.
class AccountMoney {
  AccountMoney({
    required this.requested,
    required this.broker,
    double? snapshotRate,
  }) : rate = snapshotRate != null && snapshotRate.isFinite && snapshotRate > 0
           ? snapshotRate
           : null;

  final DisplayCurrency requested;
  final BrokerId broker;
  final double? rate;

  DisplayCurrency get currency =>
      rate == null ? DisplayCurrency.usd : requested;

  String format(double? usd, {bool signed = false}) {
    if (usd == null || !usd.isFinite) return '미확인';
    final amount = currency == DisplayCurrency.krw ? usd * rate! : usd;
    if (!amount.isFinite) return '미확인';
    final sign = signed && amount >= 0 ? '+' : '';
    final text = currency == DisplayCurrency.krw
        ? formatKrw(amount)
        : formatUsd(amount);
    return '$sign$text';
  }

  Widget get caption {
    if (requested == DisplayCurrency.usd) return const SizedBox.shrink();
    final source = broker == BrokerId.kis ? 'KIS' : broker.shortName;
    final quote = rate;
    return Text(
      quote == null
          ? '이번 조회의 환율 미확인 · USD로 표시합니다.'
          : '표시 환율 1 USD = ₩${quote.toStringAsFixed(0)} 기준 ($source)',
      style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
    );
  }
}
