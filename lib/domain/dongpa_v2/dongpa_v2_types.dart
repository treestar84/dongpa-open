import 'package:decimal/decimal.dart';

enum DongpaV2Mode { safe, aggressive }

enum DongpaV2BuyStatus { filled, unfilled, waitingForSlot, insufficientCash }

enum DongpaV2SellOrderType { loc, moc }

class DongpaV2PriceBar {
  const DongpaV2PriceBar({required this.date, required this.close});

  final DateTime date;
  final double close;
}

class DongpaV2WeekMode {
  const DongpaV2WeekMode({
    required this.start,
    required this.end,
    required this.mode,
    required this.rsi,
    required this.previousRsi,
  });

  final DateTime start;
  final DateTime end;
  final DongpaV2Mode mode;
  final double rsi;
  final double previousRsi;
}

class DongpaV2Position {
  const DongpaV2Position({
    required this.buyDate,
    required this.mode,
    required this.buyFillPrice,
    required this.qty,
    required this.buyAmount,
    required this.buyCommission,
    required this.sellTargetPrice,
    required this.stopLossDate,
    this.sellDate,
    this.sellFillPrice,
    this.sellAmount,
    this.sellFees,
    this.realizedPnl,
  });

  final DateTime buyDate;
  final DongpaV2Mode mode;
  final Decimal buyFillPrice;
  final int qty;
  final Decimal buyAmount;
  final Decimal buyCommission;
  final Decimal sellTargetPrice;
  final DateTime stopLossDate;
  final DateTime? sellDate;
  final Decimal? sellFillPrice;
  final Decimal? sellAmount;
  final Decimal? sellFees;
  final Decimal? realizedPnl;

  bool isOpenAfter(DateTime date) =>
      !buyDate.isAfter(date) && (sellDate == null || sellDate!.isAfter(date));

  bool occupiesSlotBefore(DateTime date) =>
      buyDate.isBefore(date) && (sellDate == null || !sellDate!.isBefore(date));
}

class DongpaV2DailyRow {
  const DongpaV2DailyRow({
    required this.date,
    required this.tradingDay,
    required this.season,
    required this.mode,
    required this.closePrice,
    required this.seedAmount,
    required this.buyOrderPrice,
    required this.buyStatus,
    this.buyPosition,
    required this.preBuyHorseCount,
    required this.postSellHorseCount,
    required this.holdingQty,
    required this.dailyRealizedPnl,
    required this.cumulativeRealizedPnl,
    required this.seedIncrease,
    required this.monthlyWithdrawal,
    required this.manualWithdrawal,
    required this.totalWithdrawal,
    required this.capital,
    required this.cashBalance,
    required this.evaluationAmount,
    required this.totalAssets,
    required this.cumulativeSeedIncrease,
    required this.returnRate,
    required this.peakAssets,
    required this.drawdown,
    required this.maxDrawdown,
    required this.isRenewalDay,
    this.periodRealizedPnl,
    this.compoundAmount,
  });

  final DateTime date;
  final int tradingDay;
  final int season;
  final DongpaV2Mode mode;
  final Decimal closePrice;
  final Decimal seedAmount;
  final Decimal buyOrderPrice;
  final DongpaV2BuyStatus buyStatus;
  final DongpaV2Position? buyPosition;
  final int preBuyHorseCount;
  final int postSellHorseCount;
  final int holdingQty;
  final Decimal dailyRealizedPnl;
  final Decimal cumulativeRealizedPnl;
  final Decimal seedIncrease;
  final Decimal monthlyWithdrawal;
  final Decimal manualWithdrawal;
  final Decimal totalWithdrawal;
  final Decimal capital;
  final Decimal cashBalance;
  final Decimal evaluationAmount;
  final Decimal totalAssets;
  final Decimal cumulativeSeedIncrease;
  final double returnRate;
  final Decimal peakAssets;
  final double drawdown;
  final double maxDrawdown;
  final bool isRenewalDay;
  final Decimal? periodRealizedPnl;
  final Decimal? compoundAmount;
}

class DongpaV2ShadowOrder {
  const DongpaV2ShadowOrder({
    required this.side,
    required this.orderType,
    required this.price,
    required this.qty,
    required this.sourceDate,
    required this.orderDate,
    this.expirationDate,
  });

  final String side;
  final String orderType;
  final Decimal price;
  final int qty;
  final DateTime sourceDate;
  final DateTime orderDate;
  final DateTime? expirationDate;

  /// V2 is deliberately disconnected from broker submission until a separate
  /// parity approval changes the execution architecture.
  bool get executable => false;
}

class DongpaV2MonthlySummary {
  const DongpaV2MonthlySummary({
    required this.year,
    required this.month,
    required this.realizedPnl,
    required this.withdrawal,
    required this.endingAssets,
  });

  final int year;
  final int month;
  final Decimal realizedPnl;
  final Decimal withdrawal;
  final Decimal endingAssets;
}

class DongpaV2SeasonSummary {
  const DongpaV2SeasonSummary({
    required this.season,
    required this.startDate,
    required this.endDate,
    required this.realizedPnl,
    required this.buyCount,
    required this.forcedSellCount,
  });

  final int season;
  final DateTime startDate;
  final DateTime endDate;
  final Decimal realizedPnl;
  final int buyCount;
  final int forcedSellCount;
}

class DongpaV2State {
  const DongpaV2State({
    required this.rows,
    required this.positions,
    required this.weekModes,
    required this.shadowOrders,
    required this.monthlySummaries,
    required this.seasonSummaries,
    required this.asOfDate,
  });

  final List<DongpaV2DailyRow> rows;
  final List<DongpaV2Position> positions;
  final List<DongpaV2WeekMode> weekModes;
  final List<DongpaV2ShadowOrder> shadowOrders;
  final List<DongpaV2MonthlySummary> monthlySummaries;
  final List<DongpaV2SeasonSummary> seasonSummaries;
  final DateTime? asOfDate;

  bool get isEmpty => rows.isEmpty;
  DongpaV2DailyRow? get latest => rows.isEmpty ? null : rows.last;
  bool get brokerSubmissionAllowed => false;
}
