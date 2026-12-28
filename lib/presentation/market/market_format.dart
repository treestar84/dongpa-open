import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../domain/market/market_models.dart';
import '../theme/colors.dart';

class EmptyMarketData extends StatelessWidget {
  const EmptyMarketData({super.key, this.message = '데이터 없음'});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(message, style: const TextStyle(color: AppColors.textMuted)),
    );
  }
}

Color directionColor(MarketPriceDirection direction) {
  return switch (direction) {
    MarketPriceDirection.up => AppColors.marketUp,
    MarketPriceDirection.down => AppColors.marketDown,
    MarketPriceDirection.flat => AppColors.textSecondary,
    MarketPriceDirection.unavailable => AppColors.textMuted,
  };
}

Color signedColor(double value) {
  if (value > 0) return AppColors.marketUp;
  if (value < 0) return AppColors.marketDown;
  return AppColors.textSecondary;
}

// money_text.dart의 NumberFormat 기반 포맷(정본)과 동일하게 천단위 콤마를 적용.
final _moneyWholeFmt = NumberFormat('#,##0');
final _moneyDecimalFmt = NumberFormat('#,##0.00');

String money(double value) => value % 1 == 0
    ? _moneyWholeFmt.format(value)
    : _moneyDecimalFmt.format(value);

String signedMoney(double value) {
  final sign = value > 0 ? '+' : '';
  return '$sign${money(value)}';
}

String signedPercent(double value) {
  final sign = value > 0 ? '+' : '';
  return '$sign${value.toStringAsFixed(2)}%';
}

String compactInt(int value) {
  if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
  if (value >= 1000) return '${(value / 1000).toStringAsFixed(0)}K';
  return value.toString();
}

final _kstFormat = DateFormat('yyyy.MM.dd HH:mm:ss', 'en_US');

String marketKst(DateTime value) =>
    '${_kstFormat.format(value.toUtc().add(const Duration(hours: 9)))} KST';

/// Preserve sub-cent prices (especially consecutive book levels).
String marketPrice(double price) {
  if (!price.isFinite) return '미확인';
  if (price.abs() >= 1e15 || double.parse(price.toStringAsFixed(2)) != price) {
    return price.toString();
  }
  return money(price);
}
