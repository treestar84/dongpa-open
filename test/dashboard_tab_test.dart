import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/presentation/dashboard/dashboard_tab.dart';
import 'package:trade_bot/presentation/widgets/currency_toggle_button.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';

DongpaState _stateWithAuditRows() {
  const records = [
    DongpaBoardRow(
      date: '2026-05-01',
      season: 1,
      week: 1,
      tradingDay: 1,
      mode: 'SF',
      seedAmount: 1000,
      buyOrderPrice: 40,
      closePrice: 39,
      buyFillPrice: 39,
      buyQty: 25,
      buyAmount: 975,
      buyCommission: 0.68,
      sellTargetPrice: 41,
      stopLossDate: '2026-05-31',
      holdingQty: 25,
      currentEvalPnl: 50,
      currentEvalPnlRate: 5.12,
      evaluationAmount: 1025,
      cashBalance: 9024.32,
      totalAssets: 10049.32,
      capital: 10000,
      isRenewed: false,
    ),
    DongpaBoardRow(
      date: '2026-05-10',
      season: 1,
      week: 2,
      tradingDay: 6,
      mode: 'SF',
      seedAmount: 1000,
      buyOrderPrice: 41,
      closePrice: 42,
      buyFillPrice: 41,
      buyQty: 24,
      buyAmount: 984,
      buyCommission: 0.69,
      sellTargetPrice: 44,
      stopLossDate: '2026-06-10',
      sellDate: '2026-05-20',
      sellFillPrice: 44,
      sellAmount: 1056,
      sellCommissionSec: 0.74,
      realizedPnl: 70.57,
      holdingQty: 25,
      currentEvalPnl: 50,
      currentEvalPnlRate: 5.12,
      evaluationAmount: 1025,
      cashBalance: 10095.15,
      totalAssets: 11120.15,
      capital: 10000,
      isRenewed: false,
    ),
    DongpaBoardRow(
      date: '2026-06-01',
      season: 2,
      week: 5,
      tradingDay: 11,
      mode: 'AG',
      seedAmount: 1100,
      buyOrderPrice: 35,
      closePrice: 34,
      buyFillPrice: 34,
      buyQty: 32,
      buyAmount: 1088,
      buyCommission: 0.76,
      sellTargetPrice: 38,
      stopLossDate: '2026-06-20',
      sellDate: '2026-06-20',
      sellFillPrice: 34,
      sellAmount: 1088,
      sellCommissionSec: 0.76,
      realizedPnl: -1.52,
      holdingQty: 25,
      currentEvalPnl: 30,
      currentEvalPnlRate: 3.0,
      evaluationAmount: 1020,
      cashBalance: 10093.63,
      totalAssets: 11113.63,
      capital: 10070,
      isRenewed: true,
      compoundAmount: 70,
    ),
    DongpaBoardRow(
      date: '2026-06-20',
      season: 2,
      week: 8,
      tradingDay: 24,
      mode: 'AG',
      closePrice: 34,
      holdingQty: 25,
      evaluationAmount: 1020,
      cashBalance: 10093.63,
      totalAssets: 11113.63,
      capital: 10070,
      isRenewed: false,
    ),
  ];

  const mobileSummary = DongpaMobileSummary(
    season: 2,
    buyCount: 1,
    stopLossCount: 1,
    seasonRealizedPnl: -1.52,
    seasonRealizedBuyPnlRate: -0.001,
    seasonRealizedCapitalPnlRate: -0.0001,
    unrealizedPnl: 30,
    unrealizedBuyPnlRate: 0.03,
    unrealizedCapitalPnlRate: 0.003,
  );

  return DongpaState(
    records: records,
    prices: [
      PriceBar(date: DateTime(2026, 5, 1), close: 39),
      PriceBar(date: DateTime(2026, 6, 20), close: 34),
    ],
    currentMode: 'AG',
    currentCapital: 10070,
    totalRealizedPnl: 69.05,
    holdingQty: 25,
    cashBalance: 10093.63,
    totalAssets: 11113.63,
    boardSummary: const DongpaBoardSummary(
      latestPrice: 34,
      assetPnlRate: 11.13,
      openPositionCount: 1,
      pendingPositionCount: 0,
      todayStopLossCount: 1,
      totalHoldQty: 25,
      totalBuyAmount: 975,
      totalEvalAmount: 1020,
      totalEvalPnl: 30,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '2026-06-20',
      previousTradingDate: '2026-06-19',
      season: 2,
      tradingDay: 11,
      holdingQty: 25,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 69.05,
        unrealizedPnl: 30,
        totalAssets: 11113.63,
        assetPnlRate: 11.13,
      ),
    ),
    orderLines: const [],
    mergedOrderLines: const [],
    weekModes: const [],
    lastPriceDate: '2026-06-20',
  );
}

void main() {
  testWidgets(
    'Dashboard exposes PNL and 운용 원장 summaries without posing as full audit',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            confirmedBrokerProvider.overrideWith((ref) async => BrokerId.kis),
            dongpaStateProvider.overrideWith(
              (ref) async => _stateWithAuditRows(),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(actions: const [CurrencyToggleButton()]),
              body: const DashboardTab(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PNL 요약'), findsOneWidget);
      expect(find.text('PNL 감사'), findsNothing);
      expect(find.text('월별 PNL'), findsOneWidget);
      expect(find.text('시즌 PNL'), findsOneWidget);
      expect(find.text('2026-06'), findsOneWidget);
      expect(find.text('시즌 2'), findsWidgets);
      expect(find.text('운용 원장 요약'), findsOneWidget);
      expect(find.text('운용 원장 감사'), findsNothing);
      expect(find.text('오픈'), findsOneWidget);
      expect(find.text('청산'), findsWidgets);
      expect(find.text('갱신'), findsOneWidget);
      expect(find.text('손절'), findsWidgets);

      await tester.ensureVisible(find.widgetWithText(ChoiceChip, '청산'));
      await tester.tap(find.widgetWithText(ChoiceChip, '청산'));
      await tester.pumpAndSettle();
      expect(find.text('2026-06-01 · S2 D11 · AG'), findsOneWidget);

      await tester.ensureVisible(find.text('2026-06-01 · S2 D11 · AG'));
      await tester.tap(find.text('2026-06-01 · S2 D11 · AG'));
      await tester.pumpAndSettle();

      expect(find.text('계산 근거'), findsOneWidget);
      expect(find.text('시드 금액'), findsOneWidget);
      expect(find.text('매도 목표가'), findsOneWidget);
      expect(find.text('갱신/복리 반영'), findsOneWidget);
      expect(find.textContaining('갱신일'), findsOneWidget);
    },
  );

  testWidgets('toggles dashboard money between USD and KRW', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((ref) async => BrokerId.kis),
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithAuditRows(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: const [CurrencyToggleButton()]),
            body: const DashboardTab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('동파 총자산 (USD)'), findsOneWidget);
    expect(find.textContaining(r'$11,113.63'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('currency-toggle')));
    await tester.pumpAndSettle();

    expect(find.text('동파 총자산 (KRW)'), findsOneWidget);
    expect(find.textContaining('대체 환율'), findsOneWidget);
    expect(find.textContaining('₩15,003,400'), findsWidgets);
  });
}
