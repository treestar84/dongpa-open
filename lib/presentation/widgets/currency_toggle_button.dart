import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/currency_provider.dart';
import '../theme/colors.dart';

class CurrencyToggleButton extends ConsumerWidget {
  const CurrencyToggleButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    return TextButton.icon(
      key: const ValueKey('currency-toggle'),
      onPressed: () =>
          ref.read(displayCurrencyProvider.notifier).state = currency.toggled,
      icon: const Icon(Icons.swap_horiz, size: 18),
      label: Text(currency.code),
      style: TextButton.styleFrom(
        foregroundColor: AppColors.accentLight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
    );
  }
}

class CurrencyRateCaption extends ConsumerWidget {
  const CurrencyRateCaption({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    if (currency == DisplayCurrency.usd) return const SizedBox.shrink();
    final rateInfo = ref.watch(usdKrwRateProvider);
    final formattedRate = rateInfo.rate.toStringAsFixed(0);
    final source = _rateSourceLabel(rateInfo);
    return Text(
      '표시 환율 1 USD = ₩$formattedRate 기준 ($source)',
      style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
    );
  }
}

String _rateSourceLabel(UsdKrwRateInfo info) {
  if (info.isFallback) return 'fallback';
  final normalized = info.source.toLowerCase();
  if (normalized.contains('kis')) return 'KIS';
  if (normalized.contains('키움') || normalized.contains('kiwoom')) return '키움';
  return info.source;
}
