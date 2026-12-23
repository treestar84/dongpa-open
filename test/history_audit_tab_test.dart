import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/app.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/history/history_audit_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';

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

String _dateStr(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

DongpaState _stateWithManyAuditRows() {
  final records = [
    for (var i = 0; i < 55; i++)
      DongpaBoardRow(
        date: _dateStr(DateTime(2026, 7, 1).add(Duration(days: i))),
        season: 3,
        week: 1 + (i ~/ 5),
        tradingDay: i + 1,
        mode: i.isEven ? 'SF' : 'AG',
        seedAmount: 1000,
        buyOrderPrice: 40.0 + i,
        closePrice: 41.0 + i,
        buyFillPrice: 40.0 + i,
        buyQty: 10,
        buyAmount: 400.0 + i,
        buyCommission: 0.3,
        sellTargetPrice: 44.0 + i,
        stopLossDate: _dateStr(DateTime(2026, 8, 1).add(Duration(days: i))),
        holdingQty: 10,
        currentEvalPnl: i.toDouble(),
        currentEvalPnlRate: i / 100,
        evaluationAmount: 410.0 + i,
        cashBalance: 9500.0 + i,
        totalAssets: 10000.0 + i,
        capital: 10000,
        isRenewed: i % 20 == 0,
      ),
  ];

  const mobileSummary = DongpaMobileSummary(
    season: 3,
    buyCount: 55,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 54,
    unrealizedBuyPnlRate: 0.05,
    unrealizedCapitalPnlRate: 0.005,
  );

  return DongpaState(
    records: records,
    prices: const [],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 10,
    cashBalance: 9554,
    totalAssets: 10054,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0.54,
      openPositionCount: 55,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 400,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '2026-08-24',
      previousTradingDate: '2026-08-21',
      season: 3,
      tradingDay: 55,
      holdingQty: 10,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 54,
        totalAssets: 10054,
        assetPnlRate: 0.54,
      ),
    ),
    orderLines: const [],
    mergedOrderLines: const [],
    weekModes: const [],
    lastPriceDate: '2026-08-24',
  );
}

AccountSnapshot _snapshotWithExecutionAuditFills({
  List<FilledOrder> filledOrders = const [
    FilledOrder(
      orderNo: 'F-buy',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'buy',
      ordQty: '18',
      filledQty: '18',
      filledPrice: 36,
      orderTime: '093000',
    ),
    FilledOrder(
      orderNo: 'F-sell',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      ordQty: '4',
      filledQty: '4',
      filledPrice: 38,
      orderTime: '094500',
    ),
  ],
}) => AccountSnapshot(
  environment: 'real',
  fetchedAt: DateTime(2026, 6, 21, 8),
  balance: const AccountBalance(
    cashUsd: 9600,
    totalEvalUsd: 612,
    unrealizedPnlUsd: 32,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'NASD',
        qty: '18',
        avgPrice: 36,
        evalUsd: 612,
        pnlUsd: 32,
      ),
    ],
  ),
  pendingOrders: const [],
  filledOrders: filledOrders,
);

void main() {
  testWidgets('History app bar refresh reloads execution audit data sources', (
    tester,
  ) async {
    var accountReads = 0;
    var runStateReads = 0;
    final router = createTradeRouter(initialLocation: '/operations');
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithAuditRows(),
          ),
          accountSnapshotProvider.overrideWith((ref) async {
            accountReads += 1;
            return _snapshotWithExecutionAuditFills();
          }),
          strategyRunStatesProvider.overrideWith((ref) async {
            runStateReads += 1;
            return const [
              StrategyRunState(
                strategyId: 'dongpa_soxl',
                mode: 'operating',
                notes: [],
              ),
            ];
          }),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(NavigationBar)),
    );
    container.read(operationsSectionProvider.notifier).state =
        OperationsSection.audit;
    container.read(historySectionProvider.notifier).state =
        HistorySection.execution;
    await tester.pump(const Duration(milliseconds: 100));

    expect(accountReads, 1);
    expect(runStateReads, 1);

    await tester.tap(find.byTooltip('새로고침'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(accountReads, 2);
    expect(runStateReads, 2);
  });

  testWidgets('Strategy audit exposes PNL and 운용 원장 audit workflow', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithAuditRows(),
          ),
        ],
        child: const MaterialApp(home: HistoryAuditTab()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('감사 요약'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('history-section-tab-pnl')));
    await tester.pumpAndSettle();

    expect(find.text('PNL 감사'), findsOneWidget);
    expect(find.text('월별 PNL'), findsOneWidget);
    expect(find.text('시즌 PNL'), findsOneWidget);
    expect(find.text('2026-06'), findsOneWidget);
    expect(find.text('시즌 2'), findsWidgets);
    expect(find.text('승률'), findsOneWidget);
    expect(find.text('거래 횟수'), findsOneWidget);
    expect(find.text('실현손익 내역'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-section-tab-record')));
    await tester.pumpAndSettle();

    expect(find.text('운용 원장 감사'), findsOneWidget);
    expect(find.text('손절'), findsWidgets);

    await tester.tap(find.widgetWithText(ChoiceChip, '손절'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2026-06-01'), findsWidgets);

    await tester.tap(find.textContaining('2026-06-01 ·').last);
    await tester.pumpAndSettle();

    expect(find.text('계산 근거'), findsOneWidget);
    expect(find.text('시드 금액'), findsOneWidget);
    expect(find.text('매도 목표가'), findsOneWidget);
    expect(find.text('매수'), findsOneWidget);
    expect(find.text('매도'), findsOneWidget);
    expect(find.text('손익'), findsOneWidget);
    expect(find.text('갱신·인출'), findsOneWidget);
    expect(find.text('갱신/복리 반영'), findsOneWidget);
    expect(find.textContaining('갱신일'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('record-audit-view-toggle')),
        matching: find.text('표'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('일별 운용 이력'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('record-audit-view-toggle')),
        matching: find.text('원장'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('거래 원장 상세'), findsOneWidget);
    expect(find.text('매수대금'), findsOneWidget);
    expect(find.text('수수+SEC'), findsOneWidget);
  });

  testWidgets('Strategy 운용 원장 audit explicitly reveals rows beyond 50', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 5000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithManyAuditRows(),
          ),
        ],
        child: const MaterialApp(home: HistoryAuditTab()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('history-section-tab-record')));
    await tester.pumpAndSettle();

    expect(find.text('표시 50행 / 필터 결과 55행'), findsOneWidget);
    expect(find.textContaining('운용 원장 더 보기 (5행 남음)'), findsOneWidget);
    expect(find.textContaining('2026-07-01'), findsNothing);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('record-audit-show-more')),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('record-audit-show-more')));
    await tester.pumpAndSettle();

    expect(find.text('표시 55행 / 필터 결과 55행'), findsOneWidget);
    expect(find.textContaining('2026-07-01'), findsOneWidget);
    expect(find.byKey(const ValueKey('record-audit-show-more')), findsNothing);
  });

  testWidgets(
    'shows account execution audit with strategy comments from filled orders',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => SecuritySettings.defaults,
            ),
            dongpaStateProvider.overrideWith(
              (ref) async => _stateWithAuditRows(),
            ),
            accountSnapshotProvider.overrideWith(
              (ref) async => _snapshotWithExecutionAuditFills(),
            ),
            strategyRunStatesProvider.overrideWith(
              (ref) async => const [
                StrategyRunState(
                  strategyId: 'dongpa_soxl',
                  mode: 'operating',
                  notes: [],
                ),
              ],
            ),
          ],
          child: const MaterialApp(home: HistoryAuditTab()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('history-section-tab-execution')),
      );
      await tester.pumpAndSettle();

      expect(find.text('내 체결 감사'), findsOneWidget);
      expect(find.textContaining('동파법 SOXL 기준 실행 해석'), findsOneWidget);
      expect(find.textContaining('최근 체결 기준'), findsOneWidget);
      expect(find.textContaining('SOXL 18주'), findsOneWidget);
      expect(find.textContaining('계좌 18주'), findsOneWidget);
      expect(find.textContaining('전략 25주'), findsOneWidget);
      expect(find.textContaining('부분 실행 상태'), findsOneWidget);
      expect(find.textContaining('매수 · SOXL · 18주'), findsOneWidget);
      expect(find.textContaining('매도 · SOXL · 4주'), findsOneWidget);
      expect(find.textContaining(r'동파 기준 주문가 $35.00'), findsWidgets);
      expect(find.textContaining('AG · 시즌 2 · 5주차'), findsWidgets);
      expect(find.textContaining('실제 체결가를 우선으로 해석'), findsWidgets);
      expect(find.text('전략 주문가'), findsNothing);
      expect(find.text('전략 맥락'), findsNothing);
      expect(find.text('체결가'), findsNothing);
      expect(find.text('체결 시각'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('history-section-tab-record')),
      );
      await tester.pumpAndSettle();
      expect(find.text('운용 원장 감사'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('record-audit-view-toggle')),
          matching: find.text('표'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('일별 운용 이력'), findsOneWidget);
    },
  );

  testWidgets('execution audit shows empty account guidance without fills', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithAuditRows(),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async =>
                _snapshotWithExecutionAuditFills(filledOrders: const []),
          ),
        ],
        child: const MaterialApp(home: HistoryAuditTab()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('history-section-tab-execution')),
    );
    await tester.pumpAndSettle();

    expect(find.text('내 체결 감사'), findsOneWidget);
    expect(find.text('최근 30일 체결 내역이 없습니다'), findsOneWidget);
    expect(find.text('KIS 체결 데이터 대기 중'), findsOneWidget);
  });

  testWidgets(
    'execution audit projection supports non dongpa strategy labels',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => SecuritySettings.defaults,
            ),
            dongpaStateProvider.overrideWith(
              (ref) async => _stateWithAuditRows(),
            ),
            accountSnapshotProvider.overrideWith(
              (ref) async => _snapshotWithExecutionAuditFills(),
            ),
            strategyRunStatesProvider.overrideWith(
              (ref) async => const [
                StrategyRunState(
                  strategyId: 'legacy_accumulation',
                  mode: 'operating',
                  notes: [],
                ),
              ],
            ),
          ],
          child: const MaterialApp(home: HistoryAuditTab()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('history-section-tab-execution')),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('누적 매수 기준 실행 해석'), findsOneWidget);
      expect(find.textContaining('동파 기준 주문가'), findsNothing);
    },
  );
}
