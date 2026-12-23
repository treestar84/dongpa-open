import 'package:flutter_riverpod/flutter_riverpod.dart';

const fallbackUsdKrwRate = 1350.0;

class UsdKrwRateInfo {
  const UsdKrwRateInfo({
    required this.rate,
    required this.source,
    required this.fetchedAt,
    this.isFallback = false,
  });

  factory UsdKrwRateInfo.fallback() => UsdKrwRateInfo(
    rate: fallbackUsdKrwRate,
    source: 'fallback',
    fetchedAt: DateTime.fromMillisecondsSinceEpoch(0),
    isFallback: true,
  );

  final double rate;
  final String source;
  final DateTime fetchedAt;
  final bool isFallback;
}

enum DisplayCurrency { usd, krw }

final displayCurrencyProvider = StateProvider<DisplayCurrency>(
  (_) => DisplayCurrency.usd,
);

final usdKrwRateProvider = StateProvider<UsdKrwRateInfo>(
  (_) => UsdKrwRateInfo.fallback(),
);

extension DisplayCurrencyX on DisplayCurrency {
  String get code => switch (this) {
    DisplayCurrency.usd => 'USD',
    DisplayCurrency.krw => 'KRW',
  };

  String get label => switch (this) {
    DisplayCurrency.usd => '달러',
    DisplayCurrency.krw => '원화',
  };

  DisplayCurrency get toggled => switch (this) {
    DisplayCurrency.usd => DisplayCurrency.krw,
    DisplayCurrency.krw => DisplayCurrency.usd,
  };
}

double displayAmountFromUsd(
  double amountUsd,
  DisplayCurrency currency, {
  double usdKrwRate = fallbackUsdKrwRate,
}) {
  return switch (currency) {
    DisplayCurrency.usd => amountUsd,
    DisplayCurrency.krw => amountUsd * usdKrwRate,
  };
}
