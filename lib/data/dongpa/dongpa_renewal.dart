import 'dart:math' as math;

bool isRenewalDay(int tradingDayCount, int renewalPeriod) {
  if (renewalPeriod == 0) return false;
  return tradingDayCount % renewalPeriod == 0;
}

double calcPeriodRealizedSum(
  List<double> dailyRealized,
  int currentIndex,
  int renewalPeriod,
) {
  final start = (currentIndex - renewalPeriod + 1).clamp(0, currentIndex);
  return dailyRealized
      .sublist(start, currentIndex + 1)
      .fold(0.0, (a, b) => a + b);
}

double calcCompoundAmount(
  double periodSum,
  double profitRate,
  double lossRate,
) {
  return periodSum >= 0 ? periodSum * profitRate : periodSum * lossRate;
}

double calcProfitCompoundRate(double baseProfitRate, double? withdrawalRate) {
  return baseProfitRate - (withdrawalRate ?? 0.0);
}

double calcLossCompoundRate(
  double baseLossRate,
  double profitCompoundRateCalc,
  double baseProfitRate,
) {
  if (baseProfitRate == 0) return 0;
  return baseLossRate * (profitCompoundRateCalc / baseProfitRate);
}

double calcRenewedCapital(
  double prevCapital,
  double? compoundAmount,
  double seedIncrease,
) {
  final compound = compoundAmount ?? 0.0;
  final raw = prevCapital + compound + seedIncrease;
  return (raw * 100).round() / 100;
}

double calcRiseIndicator(
  int withdrawalRenewalCount,
  double maxPeriods,
  double exponent,
) {
  if (maxPeriods == 0) return 1.0;
  final ratio = withdrawalRenewalCount / maxPeriods;
  return math.min(math.pow(ratio, exponent).toDouble(), 1.0);
}

double calcWithdrawalRate(
  double initialRate,
  double finalRate,
  double riseIndicator,
) {
  return initialRate + (finalRate - initialRate) * riseIndicator;
}
