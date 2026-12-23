import 'dart:math' as math;
import '../../domain/dongpa/dongpa_config.dart';

double _floor2dp(double v) => (v * 100).floorToDouble() / 100;

double _round2dp(double v) {
  if (v < 0) return -_round2dp(-v);
  return (v * 100 + 0.5).floorToDouble() / 100;
}

double calcBuyOrderPrice(
  double prevClose,
  DongpaMode mode,
  double safeBuyRate,
  double aggressiveBuyRate,
) {
  final rate = mode == DongpaMode.safe ? safeBuyRate : aggressiveBuyRate;
  return _floor2dp(prevClose * (1 + rate));
}

double calcSellTargetPrice(
  double fillPrice,
  DongpaMode mode,
  double safeSellRate,
  double aggressiveSellRate,
) {
  final rate = mode == DongpaMode.safe ? safeSellRate : aggressiveSellRate;
  return _round2dp(fillPrice * (1 + rate));
}

double calcSeedAmount(double capital, int split) {
  if (split == 0) return 0;
  return (capital / split).floorToDouble();
}

double calcEffectiveSeedAmount(double capital, double cash, int split) {
  return math.min(calcSeedAmount(capital, split), cash);
}

// 첫 거래일에만 자본을 분할 수로 나눈 값을 절삭 없이 쓴다.
// 이후에는 정수 단위로 내리고 가용 현금을 한도로 둔다.
double calcFirstDaySeedAmount(double capital, int split) {
  if (split == 0) return 0;
  return capital / split;
}

int calcBuyQty(double seedAmount, double buyOrderPrice) {
  if (buyOrderPrice <= 0) return 0;
  return (seedAmount / buyOrderPrice).floor();
}

double? calcBuyFill(double buyOrderPrice, double close) {
  return buyOrderPrice >= close ? close : null;
}

double calcBuyAmount(double fillPrice, int qty) => fillPrice * qty;

// 수수료를 먼저 절삭하면 다음 주문의 수량이 달라질 수 있다.
// 일말 예수금을 계산할 때만 센트 단위로 반올림한다.
double calcCommission(double amount, double commissionRate) {
  return amount * commissionRate;
}

double calcSellCommissionSec(
  double sellAmount,
  double commissionRate,
  double secFeeRate,
) {
  return sellAmount * commissionRate + sellAmount * secFeeRate;
}

double calcRealizedPnl(
  double sellAmount,
  double sellCommissionSec,
  double buyAmount,
  double buyCommission,
) {
  return _round2dp(sellAmount - sellCommissionSec - buyAmount - buyCommission);
}

double calcSellAmount(int qty, double sellFillPrice) => qty * sellFillPrice;

double calcEvaluationAmount(int holdingQty, double close) {
  return _round2dp(holdingQty * close);
}
