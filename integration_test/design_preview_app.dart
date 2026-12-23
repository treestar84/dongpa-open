// Emulator-only entry point: use -PofflineQa=true; never reads broker credentials.
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:trade_bot/app.dart';
import 'package:trade_bot/domain/bigloop/advisory_scorecard.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/macro/macro_guide.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';

class _NoHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Design QA forbids network');
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  HttpOverrides.global = _NoHttp();
  runApp(
    ProviderScope(
      overrides: [
        kisConfigProvider.overrideWith((ref) async => null),
        kiwoomConfigProvider.overrideWith((ref) async => null),
        accountSnapshotProvider.overrideWith((ref) async => null),
        securitySettingsProvider.overrideWith(
          (ref) async => const SecuritySettings(
            appLockEnabled: false,
            screenProtectionEnabled: false,
          ),
        ),
        dongpaStateProvider.overrideWith(
          (ref) async => designPreviewDongpaState(),
        ),
        dongpaTqqqStateProvider.overrideWith(
          (ref) async => designPreviewDongpaState(),
        ),
        selectedMarketChartBarsProvider.overrideWith(
          (ref) async => [
            for (final bar in _chartPrices())
              MarketChartBar(
                time: bar.date,
                open: bar.close - .4,
                high: bar.close + 1.2,
                low: bar.close - 1.4,
                close: bar.close,
                volume: 100000,
              ),
          ],
        ),
        selectedIndicatorStatusesProvider.overrideWith((ref) async {
          final bars = _indicatorPrices();
          return [
            for (final status in calculateIndicatorStatuses(
              bars: bars,
              benchmarkBars: _indicatorPrices(benchmark: true),
            ))
              status.withDataContext(
                IndicatorDataContext(
                  priceAsOf: bars.last.time,
                  barCount: bars.length,
                  benchmarkSymbol: 'QQQ',
                  benchmarkAsOf: bars.last.time,
                  benchmarkFailed: false,
                ),
              ),
          ];
        }),
        macroDashboardProvider.overrideWith((ref) async => _macroPreview()),
        bigloopEnabledProvider.overrideWith((ref) async => true),
        bigloopAdvisoryProvider.overrideWith(
          (ref) async => AdvisoryOpinion(
            asOf: DateTime(2026, 11, 12, 9, 30),
            recommendedDial: 40,
            confidenceBand: 'medium',
            regimeLevel: 'neutral',
            topEvidence: const [
              AdvisoryEvidence(
                sourceId: 'indicator.trendTemplate',
                category: AdvisoryCategory.trend,
                stance: 1,
              ),
            ],
            caveats: const ['거시 지표 일부 미확인 · 최신 발표 확인 필요'],
            compositeScore: .15,
            categoryScores: const {
              AdvisoryCategory.trend: .65,
              AdvisoryCategory.momentum: .3,
              AdvisoryCategory.volatility: -.4,
              AdvisoryCategory.macro: 0,
            },
          ),
        ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.dark,
        routerConfig: createTradeRouter(initialLocation: '/operations'),
        debugShowCheckedModeBanner: false,
        builder: (context, child) => Column(
          children: [
            const SafeArea(
              bottom: false,
              child: Material(
                color: Color(0xFF333333),
                child: SizedBox(
                  width: double.infinity,
                  child: Padding(
                    padding: EdgeInsets.all(4),
                    child: Text(
                      '디자인 QA · 합성 데이터 · 주문 없음',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: child!,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

DongpaState designPreviewDongpaState() {
  const mobileSummary = DongpaMobileSummary(
    season: 1,
    buyCount: 1,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 0,
    unrealizedBuyPnlRate: 0,
    unrealizedCapitalPnlRate: 0,
  );
  return DongpaState(
    lastPriceDate: '2026-11-12',
    fetchedAt: '2026-11-13T01:00:00Z',
    records: [
      for (final bar in _chartPrices())
        DongpaBoardRow(
          date: bar.date.toIso8601String().substring(0, 10),
          season: 1,
          week: 1,
          tradingDay: 1,
          mode: 'SF',
          closePrice: bar.close,
          holdingQty: 10,
          evaluationAmount: bar.close * 10,
          cashBalance: 9000,
          totalAssets: 9000 + bar.close * 10,
          capital: 10000,
          isRenewed: false,
        ),
    ],
    prices: _chartPrices(),
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 10,
    cashBalance: 9000,
    totalAssets: 10000,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0,
      openPositionCount: 1,
      pendingPositionCount: 1,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 1000,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '2026-11-12',
      previousTradingDate: '2026-11-11',
      season: 1,
      tradingDay: 2,
      holdingQty: 10,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 0,
        totalAssets: 10000,
        assetPnlRate: 0,
      ),
    ),
    orderLines: const [
      DongpaOrderLine(
        orderType: 'SELL_LOC',
        price: 45,
        qty: 10,
        sourceDate: '2026-11-11',
        reservationDate: '2026-11-13',
        stopLossDate: '2026-12-01',
      ),
    ],
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

// Explicit synthetic observations for chart QA, isolated from production data.
List<PriceBar> _chartPrices() => [
  for (var i = 0; i <= 90; i++)
    if (DateTime(2026, 8, 14 + i).weekday <= DateTime.friday)
      PriceBar(
        date: DateTime(2026, 8, 14 + i),
        close: double.parse(
          (92 +
                  8 * i / 90 +
                  math.sin(i * math.pi / 15) * 3.5 +
                  math.sin(i * math.pi / 3) * .8)
              .toStringAsFixed(2),
        ),
      ),
];

MacroDashboardSnapshot _macroPreview() {
  const values = [.3, .25, .1, -.1, -.3, -.45, -.2, .05, .2, .3];
  final points = [
    for (var i = 0; i < values.length; i++)
      MacroDataPoint(date: DateTime.utc(2026, i + 1, 1), value: values[i]),
  ];
  return MacroDashboardSnapshot(
    fetchedAt: DateTime.utc(2026, 11, 12),
    sourceLabel: '디자인 QA 합성 데이터',
    growthCyclePoints: points,
    statuses: [
      for (final id in MacroIndicatorId.values)
        if (id != MacroIndicatorId.growthCycle)
          MacroIndicatorStatus(
            id: id,
            title: macroGuideRegistry[id]!.plainTitle,
            subtitle: 'QA 합성 데이터',
            state: MacroSignalState.neutral,
            valueLabel: '—',
            isAvailable: false,
            updatedAt: null,
            detailLines: const ['디자인 QA · 관측값 없음 상태'],
          ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.growthCycle,
        title: '경기 사이클',
        subtitle: 'QA 합성 데이터',
        state: MacroSignalState.caution,
        valueLabel: '0.30',
        updatedAt: points.last.date,
        metrics: const {'cfnaiMa3': .3, 'expansionThreshold': 0.0},
        detailLines: const ['디자인 검증용 합성 시계열입니다.'],
      ),
    ],
  );
}

List<MarketChartBar> _indicatorPrices({bool benchmark = false}) => [
  for (var i = 0; i < 460; i++)
    if (DateTime.utc(2025, 8, 10 + i).weekday <= DateTime.friday)
      MarketChartBar(
        time: DateTime.utc(2025, 8, 10 + i),
        open: (benchmark ? 400 : 70) + i * .06 + math.sin(i / 7) * 3 - .4,
        high: (benchmark ? 400 : 70) + i * .06 + math.sin(i / 7) * 3 + 1,
        low: (benchmark ? 400 : 70) + i * .06 + math.sin(i / 7) * 3 - 1,
        close: (benchmark ? 400 : 70) + i * .06 + math.sin(i / 7) * 3,
        volume: 100000 + i * 100,
      ),
];
