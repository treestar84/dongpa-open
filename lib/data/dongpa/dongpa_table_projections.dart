import 'package:decimal/decimal.dart';

import '../../domain/dongpa/dongpa_types.dart';

class DongpaDailyPriceRow {
  const DongpaDailyPriceRow({
    required this.date,
    required this.close,
    required this.diff,
  });

  final String date;
  final double close;
  final double? diff;
}

class DongpaRecordColumn {
  const DongpaRecordColumn({required this.label, required this.valueFor});

  final String label;
  final String Function(DongpaBoardRow row) valueFor;
}

class DongpaPnlSummaryProjection {
  const DongpaPnlSummaryProjection({
    required this.totalRealizedPnl,
    required this.tradeCount,
    required this.winCount,
    required this.lossCount,
  });

  final double totalRealizedPnl;
  final int tradeCount;
  final int winCount;
  final int lossCount;

  int get flatCount => tradeCount - winCount - lossCount;
  double get winRate => tradeCount == 0 ? 0 : winCount / tradeCount * 100;
}

class DongpaRealizedTradeRow {
  const DongpaRealizedTradeRow({
    required this.buyDate,
    required this.sellDate,
    required this.mode,
    required this.qty,
    required this.buyPrice,
    required this.sellPrice,
    required this.realizedPnl,
  });

  final String buyDate;
  final String sellDate;
  final String mode;
  final int? qty;
  final double? buyPrice;
  final double? sellPrice;
  final double realizedPnl;
}

List<DongpaDailyPriceRow> buildDailyPriceRows(DongpaPriceData priceData) {
  final pairs = priceData.symbolPrices['SOXL'] ?? priceData.prices;
  final rows = <DongpaDailyPriceRow>[];
  double? prev;
  for (final (date, close) in pairs) {
    rows.add(
      DongpaDailyPriceRow(
        date: date,
        close: close,
        diff: prev == null ? null : close - prev,
      ),
    );
    prev = close;
  }
  return rows.reversed.toList();
}

DongpaPnlSummaryProjection buildPnlSummaryProjection(
  List<DongpaBoardRow> records,
) {
  final realized = records
      .where((row) => !row.isProjection && row.realizedPnl?.isFinite == true)
      .toList();
  final winCount = realized.where((row) => row.realizedPnl! > 0).length;
  final lossCount = realized.where((row) => row.realizedPnl! < 0).length;
  return DongpaPnlSummaryProjection(
    totalRealizedPnl: realized
        .fold(
          Decimal.zero,
          (sum, row) => sum + Decimal.parse(row.realizedPnl!.toString()),
        )
        .toDouble(),
    tradeCount: realized.length,
    winCount: winCount,
    lossCount: lossCount,
  );
}

List<DongpaRealizedTradeRow> buildRealizedTradeRows(
  List<DongpaBoardRow> records,
) => [
  for (final row
      in records.where((row) => row.realizedPnl != null).toList().reversed)
    DongpaRealizedTradeRow(
      buyDate: row.date,
      sellDate: row.sellDate ?? '-',
      mode: row.mode,
      qty: row.buyQty,
      buyPrice: row.buyFillPrice,
      sellPrice: row.sellFillPrice,
      realizedPnl: row.realizedPnl ?? 0,
    ),
];

final dongpaBoardDenseColumns = <DongpaRecordColumn>[
  DongpaRecordColumn(label: '날짜', valueFor: (row) => row.date),
  DongpaRecordColumn(label: '주차', valueFor: (row) => '${row.week}'),
  DongpaRecordColumn(label: '모드', valueFor: (row) => row.mode),
  DongpaRecordColumn(label: '1회시드', valueFor: (row) => _money(row.seedAmount)),
  DongpaRecordColumn(
    label: '매수주문가',
    valueFor: (row) => _money(row.buyOrderPrice),
  ),
  DongpaRecordColumn(label: '종가', valueFor: (row) => _money(row.closePrice)),
  DongpaRecordColumn(
    label: '매도목표가',
    valueFor: (row) => _money(row.sellTargetPrice),
  ),
  DongpaRecordColumn(
    label: '손절예정일',
    valueFor: (row) => row.stopLossDate ?? '-',
  ),
  DongpaRecordColumn(
    label: 'D',
    valueFor: (row) => row.daysHeld?.toString() ?? '-',
  ),
  DongpaRecordColumn(
    label: '매수체결',
    valueFor: (row) => _money(row.buyFillPrice),
  ),
  DongpaRecordColumn(
    label: '수량',
    valueFor: (row) => row.buyQty?.toString() ?? '-',
  ),
  DongpaRecordColumn(label: '매도일', valueFor: (row) => row.sellDate ?? '-'),
  DongpaRecordColumn(
    label: '매도체결',
    valueFor: (row) => _money(row.sellFillPrice),
  ),
  DongpaRecordColumn(label: '보유', valueFor: (row) => '${row.holdingQty}'),
  DongpaRecordColumn(
    label: '평가손익',
    valueFor: (row) => _signedMoney(row.currentEvalPnl),
  ),
  DongpaRecordColumn(
    label: '실현손익',
    valueFor: (row) => _signedMoney(row.realizedPnl),
  ),
];

final dongpaRecordLedgerColumns = <DongpaRecordColumn>[
  DongpaRecordColumn(label: '시즌', valueFor: (row) => '${row.season}'),
  ...dongpaBoardDenseColumns,
  DongpaRecordColumn(label: '거래일', valueFor: (row) => '${row.tradingDay}'),
  DongpaRecordColumn(label: '매수대금', valueFor: (row) => _money(row.buyAmount)),
  DongpaRecordColumn(
    label: '수수료',
    valueFor: (row) => _money(row.buyCommission),
  ),
  DongpaRecordColumn(label: '매도대금', valueFor: (row) => _money(row.sellAmount)),
  DongpaRecordColumn(
    label: '수수+SEC',
    valueFor: (row) => _money(row.sellCommissionSec),
  ),
  DongpaRecordColumn(label: '갱신', valueFor: (row) => row.isRenewed ? 'Y' : '-'),
  DongpaRecordColumn(label: '투자금갱신', valueFor: (row) => _money(row.capital)),
  DongpaRecordColumn(
    label: '복리금액',
    valueFor: (row) => _signedMoney(row.compoundAmount),
  ),
  DongpaRecordColumn(
    label: '이익복리율',
    valueFor: (row) => _percent(row.effectiveProfitCompoundRate),
  ),
  DongpaRecordColumn(
    label: '손실복리율',
    valueFor: (row) => _percent(row.effectiveLossCompoundRate),
  ),
  DongpaRecordColumn(
    label: '평가금',
    valueFor: (row) => _money(row.evaluationAmount),
  ),
  DongpaRecordColumn(label: '예수금', valueFor: (row) => _money(row.cashBalance)),
  DongpaRecordColumn(label: '총자산', valueFor: (row) => _money(row.totalAssets)),
];

String _money(double? value) =>
    value == null ? '-' : '\$${value.toStringAsFixed(2)}';

String _signedMoney(double? value) {
  if (value == null) return '-';
  final sign = value >= 0 ? '+' : '';
  return '$sign\$${value.toStringAsFixed(2)}';
}

String _percent(double? value) {
  if (value == null) return '-';
  return '${(value * 100).toStringAsFixed(2)}%';
}
