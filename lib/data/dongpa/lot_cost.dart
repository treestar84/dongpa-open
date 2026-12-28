import 'package:decimal/decimal.dart';

import '../../domain/dongpa/dongpa_types.dart';
import 'dongpa_calc.dart';

/// Use the same binary inputs and order of operations as the simulation for
/// each lot. Only the additive accounting bridge is decimal.
class LotCost {
  const LotCost._(
    this.gross,
    this.buyFee,
    this.sellFee,
    this.net,
    this.recorded,
  );

  final Decimal gross, buyFee, sellFee, net, recorded;
  Decimal get difference => recorded - net;
  Decimal get adjustment => net - (gross - buyFee - sellFee);

  static ({LotCost? cost, String? reason}) check(DongpaBoardRow row) {
    final units = row.buyQty;
    final buy = row.buyFillPrice;
    final sell = row.sellFillPrice;
    final paid = row.buyAmount;
    final received = row.sellAmount;
    final buyFee = row.buyCommission;
    final sellFee = row.sellCommissionSec;
    final pnl = row.realizedPnl;
    if (units == null ||
        units <= 0 ||
        buy == null ||
        sell == null ||
        paid == null ||
        received == null ||
        pnl == null ||
        !pnl.isFinite ||
        [buy, sell, paid, received].any((v) => !v.isFinite || v <= 0)) {
      return (cost: null, reason: '수량·체결가·금액 확인 필요');
    }
    if (buyFee == null ||
        sellFee == null ||
        !buyFee.isFinite ||
        !sellFee.isFinite ||
        buyFee < 0 ||
        sellFee < 0) {
      return (cost: null, reason: '매수·매도 비용 확인 필요');
    }
    if (calcBuyAmount(buy, units) != paid ||
        calcSellAmount(units, sell) != received) {
      return (cost: null, reason: '체결가 × 수량과 금액 불일치');
    }
    final net = calcRealizedPnl(received, sellFee, paid, buyFee);
    if (!net.isFinite) return (cost: null, reason: '재계산 범위 초과');
    Decimal d(double value) => Decimal.parse(value.toString());
    return (
      cost: LotCost._(
        d(received) - d(paid),
        d(buyFee),
        d(sellFee),
        d(net),
        d(pnl),
      ),
      reason: null,
    );
  }
}
