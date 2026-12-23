import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import '../../domain/dongpa/dongpa_sell_logic.dart';
import 'dongpa_calc.dart';

List<DongpaOperatingLine> buildDongpaOperatingPlan({
  required DongpaOperatingState state,
  required DongpaConfig config,
  required String tradingDate,
  required double previousClose,
  required DongpaMode mode,
  required Set<DateTime> holidays,
}) {
  DongpaOperatingState.fromJson(state.toJson());
  parseTradingDate(tradingDate);
  final prior = parseTradingDate(state.asOf);
  if (dateCompact(nextTradingDay(prior, holidays)) != tradingDate ||
      !isTradingDay(prior, holidays) ||
      !validOperatingMoney(previousClose, positive: true) ||
      config.seedSplit <= 0 ||
      config.seedSplit > 100 ||
      !config.safeBuyRate.isFinite ||
      !config.aggressiveBuyRate.isFinite ||
      config.safeBuyRate <= -1 ||
      config.aggressiveBuyRate <= -1) {
    throw const BusinessError('확인한 마지막 거래일의 다음 거래일만 계획할 수 있습니다. 날짜·설정을 확인하세요.');
  }
  final lines = <DongpaOperatingLine>[];
  if (state.lots.length < config.seedSplit) {
    final price = calcBuyOrderPrice(
      previousClose,
      mode,
      config.safeBuyRate,
      config.aggressiveBuyRate,
    );
    final seed = state.completedDays == 0
        ? calcFirstDaySeedAmount(state.capital, config.seedSplit)
        : calcEffectiveSeedAmount(state.capital, state.cash, config.seedSplit);
    final qty = calcBuyQty(seed, price);
    if (qty * price > state.cash + 0.0000001) {
      throw const BusinessError(
        '첫날 시드 주문이 배정 현금을 초과합니다. 실제 자본·현금을 다시 확인하세요.',
      );
    }
    if (qty > 0) {
      lines.add(
        DongpaOperatingLine(
          id: 'buy:$tradingDate',
          side: 'buy',
          qty: qty,
          price: price,
          method: 'LOC',
        ),
      );
    }
  }
  for (final lot in state.lots) {
    lines.add(
      DongpaOperatingLine(
        id: 'sell:${lot.buyDate}',
        lotId: lot.id,
        side: 'sell',
        qty: lot.qty,
        price: lot.stopDate.compareTo(tradingDate) <= 0 ? 0 : lot.targetPrice,
        method: lot.stopDate.compareTo(tradingDate) <= 0 ? 'MOC' : 'LOC',
      ),
    );
  }
  return List.unmodifiable(lines);
}
