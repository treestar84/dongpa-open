import 'dart:convert';
import 'dart:io';

import 'package:trade_bot/data/dongpa/dongpa_state_builder.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';

DongpaState reviewSimulation({DateTime? cutoff}) => buildDongpaState(
  config: DongpaConfig.defaultConfig,
  priceData: DongpaPriceData.fromJson(
    jsonDecode(
          File(
            'test/fixtures/dongpa_live/synthetic_snapshot.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>,
  ),
  holidays: NyseCalendarStore.holidays,
  simCutoff: cutoff,
  realToday: DateTime(2026, 6, 2),
);

DongpaBoardRow reviewRow(
  String date, {
  double assets = 10000,
  double? close = 40,
  int season = 1,
  int day = 1,
  bool bought = true,
  bool projection = false,
  String? sold,
  double? net,
  double? buyFee = 0.8,
  double? sellFee = 1.2,
  double? soldAmount = 840,
  double buyPrice = 40,
  double sellPrice = 42,
  bool renew = false,
  String? stop,
}) => DongpaBoardRow(
  date: date,
  season: season,
  week: 1,
  tradingDay: day,
  mode: 'SF',
  closePrice: close,
  isProjection: projection,
  buyFillPrice: bought ? buyPrice : null,
  buyQty: bought ? 20 : null,
  buyAmount: bought ? buyPrice * 20 : null,
  buyCommission: bought ? buyFee : null,
  sellDate: sold,
  sellFillPrice: sold != null ? sellPrice : null,
  sellAmount: sold != null ? soldAmount : null,
  sellCommissionSec: sold != null ? sellFee : null,
  stopLossDate: stop,
  realizedPnl: net,
  holdingQty: 0,
  evaluationAmount: 0,
  cashBalance: assets,
  totalAssets: assets,
  capital: 10000,
  isRenewed: renew,
);

/// An explicit synthetic ledger for UI and Android tests. No files, broker
/// configuration, real prices or account data are read.
DongpaState reviewState(List<DongpaBoardRow> records) {
  final base = buildDongpaState(
    config: DongpaConfig.defaultConfig,
    priceData: const DongpaPriceData(
      prices: [],
      rsiPrices: [],
      symbolPrices: {},
    ),
    holidays: {},
    realToday: DateTime(2026, 12, 29),
  );
  final last = records.lastOrNull;
  return DongpaState(
    records: records,
    prices: [
      for (final r in records)
        if (r.closePrice != null && DateTime.tryParse(r.date) != null)
          PriceBar(date: DateTime.parse(r.date), close: r.closePrice!),
    ],
    currentMode: 'AG',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 0,
    cashBalance: 10000,
    totalAssets: last?.totalAssets ?? 10000,
    boardSummary: base.boardSummary,
    mobileSummary: base.mobileSummary,
    mobileView: base.mobileView,
    orderLines: const [],
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

List<DongpaBoardRow> reviewExample() => [
  for (int m = 1; m <= 10; m++)
    reviewRow(
      '2026-${m.toString().padLeft(2, '0')}-02',
      season: m,
      day: m,
      assets: 9800,
      bought: false,
    ),
  reviewRow(
    '2026-11-27',
    season: 11,
    day: 11,
    assets: 9800,
    sold: '2026-12-04',
    net: 38,
    renew: true,
  ),
  reviewRow(
    '2026-12-04',
    season: 11,
    day: 12,
    assets: 10000,
    close: 42,
    sold: '2026-12-08',
    net: 38.01,
    stop: '2026-12-08',
  ),
  reviewRow(
    '2026-12-08',
    season: 11,
    day: 13,
    assets: 9500,
    close: 39,
    bought: false,
  ),
  reviewRow(
    '2026-12-24',
    season: 11,
    day: 14,
    assets: 10120,
    close: 45,
    bought: false,
  ),
  reviewRow(
    '2026-12-28',
    season: 12,
    day: 15,
    assets: 10120,
    close: 51,
    bought: false,
    projection: true,
  ),
];
