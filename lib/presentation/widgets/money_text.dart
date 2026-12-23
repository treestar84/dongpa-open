import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../providers/currency_provider.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../theme/colors.dart';

final _usdFmt = NumberFormat.currency(locale: 'en_US', symbol: '\$');
final _krwFmt = NumberFormat.currency(
  locale: 'ko_KR',
  symbol: '₩',
  decimalDigits: 0,
);
String formatKrw(double amount) => _krwFmt.format(amount);

/// 공용 USD 포맷(천단위 콤마 + 소수 2자리). 동파 패리티 표 등에서 직접
/// `'\$${x.toStringAsFixed(2)}'`를 쓰지 말고 이 헬퍼로 수렴한다.
String formatUsd(double amountUsd) => _usdFmt.format(amountUsd);

String formatDongpaUnit(DongpaOrderPricing order) =>
    order.isMarketOnClose ? '체결가 미정' : formatUsd(order.price);

/// [formatUsd]에 부호(+/-)를 명시적으로 붙인 버전. 음수는 NumberFormat이
/// 이미 '-'를 앞에 붙이므로 그대로, 양수만 '+'를 추가한다.
String formatSignedUsd(double amountUsd) =>
    amountUsd >= 0 ? '+${formatUsd(amountUsd)}' : formatUsd(amountUsd);

String formatUsdForCurrency(
  double amountUsd,
  DisplayCurrency currency, {
  double usdKrwRate = fallbackUsdKrwRate,
}) => currency == DisplayCurrency.krw
    ? _krwFmt.format(
        displayAmountFromUsd(amountUsd, currency, usdKrwRate: usdKrwRate),
      )
    : _usdFmt.format(amountUsd);

String formatCompactUsdForCurrency(
  double amountUsd,
  DisplayCurrency currency, {
  double usdKrwRate = fallbackUsdKrwRate,
}) {
  if (currency == DisplayCurrency.krw) {
    return '₩${(displayAmountFromUsd(amountUsd, currency, usdKrwRate: usdKrwRate) / 1000000).toStringAsFixed(0)}M';
  }
  return '\$${(amountUsd / 1000).toStringAsFixed(0)}k';
}

final _pctFmt = NumberFormat('+#,##0.##%;-#,##0.##%');

class MoneyText extends ConsumerWidget {
  const MoneyText(
    this.amount, {
    super.key,
    this.currency = 'USD',
    this.style,
    this.colorize = false,
  });

  const MoneyText.pct(
    this.amount, {
    super.key,
    this.style,
    this.colorize = true,
  }) : currency = '%';

  final double amount;
  final String currency;
  final TextStyle? style;
  final bool colorize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Color? color;
    if (colorize) {
      if (amount > 0) color = AppColors.positive;
      if (amount < 0) color = AppColors.negative;
    }

    final displayCurrency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    final text = switch (currency) {
      'USD' => formatUsdForCurrency(
        amount,
        displayCurrency,
        usdKrwRate: usdKrwRate,
      ),
      'KRW' => _krwFmt.format(amount),
      '%' => _pctFmt.format(amount / 100),
      _ => amount.toStringAsFixed(2),
    };

    return Text(
      text,
      style: (style ?? const TextStyle()).copyWith(
        color: color ?? style?.color,
        fontFeatures:
            style?.fontFeatures ?? const [FontFeature.tabularFigures()],
      ),
    );
  }
}

extension DecimalMoneyX on Decimal {
  String toUsd() => _usdFmt.format(toDouble());
  String toPct() => _pctFmt.format(toDouble() / 100);
}
