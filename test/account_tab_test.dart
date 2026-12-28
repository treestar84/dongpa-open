import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'support/account_scope_fixture.dart';
import 'dart:async';
import 'package:trade_bot/providers/account_reconciliation_provider.dart';
import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/presentation/theme/colors.dart';
import 'package:trade_bot/presentation/widgets/currency_toggle_button.dart';
import 'package:trade_bot/providers/backtest_provider.dart';
import 'package:trade_bot/providers/currency_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

DongpaState _dongpaState() {
  const mobileSummary = DongpaMobileSummary(
    season: 1,
    buyCount: 1,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 10,
    unrealizedBuyPnlRate: 0.02,
    unrealizedCapitalPnlRate: 0.001,
  );

  return DongpaState(
    records: const [
      DongpaBoardRow(
        date: '2026-05-15',
        season: 1,
        week: 1,
        tradingDay: 1,
        mode: 'SF',
        seedAmount: 1000,
        buyOrderPrice: 42,
        closePrice: 43,
        buyFillPrice: 42,
        buyQty: 10,
        buyAmount: 420,
        buyCommission: 0.3,
        sellTargetPrice: 45,
        stopLossDate: '2026-06-15',
        holdingQty: 10,
        currentEvalPnl: 10,
        currentEvalPnlRate: 2.38,
        evaluationAmount: 430,
        cashBalance: 9580,
        totalAssets: 10010,
        capital: 10000,
        isRenewed: false,
      ),
    ],
    prices: [PriceBar(date: DateTime(2026, 5, 15), close: 43)],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 10,
    cashBalance: 9580,
    totalAssets: 10010,
    boardSummary: const DongpaBoardSummary(
      latestPrice: 43,
      assetPnlRate: 0.1,
      openPositionCount: 1,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 420,
      totalEvalAmount: 430,
      totalEvalPnl: 10,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '2026-05-15',
      previousTradingDate: '2026-05-14',
      season: 1,
      tradingDay: 1,
      holdingQty: 10,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 10,
        totalAssets: 10010,
        assetPnlRate: 0.1,
      ),
    ),
    orderLines: const [
      DongpaOrderLine(
        orderType: 'SELL_LOC',
        price: 45,
        qty: 10,
        sourceDate: '2026-05-15',
        reservationDate: '2026-06-14',
        stopLossDate: '2026-06-15',
      ),
    ],
    mergedOrderLines: const [
      DongpaMergedOrderLine(
        orderType: 'SELL_LOC',
        price: 45,
        qty: 10,
        sourceDates: ['2026-05-15'],
      ),
    ],
    weekModes: const [],
    lastPriceDate: '2026-05-15',
  );
}

DongpaState _dongpaStateWithDailyPnlTrend() {
  const mobileSummary = DongpaMobileSummary(
    season: 1,
    buyCount: 1,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 35,
    unrealizedBuyPnlRate: 0.02,
    unrealizedCapitalPnlRate: 0.0035,
  );
  const assets = [
    10000.0,
    10010.0,
    10005.0,
    10015.0,
    10020.0,
    10018.0,
    10030.0,
    10025.0,
    10040.0,
    10035.0,
  ];
  final records = [
    for (var i = 0; i < assets.length; i++)
      DongpaBoardRow(
        date: '2026-05-${(6 + i).toString().padLeft(2, '0')}',
        season: 1,
        week: 1,
        tradingDay: i + 1,
        mode: 'SF',
        closePrice: 40 + i.toDouble(),
        holdingQty: 10,
        evaluationAmount: 420 + i.toDouble(),
        cashBalance: assets[i] - 420 - i.toDouble(),
        totalAssets: assets[i],
        capital: 10000,
        isRenewed: false,
      ),
  ];

  return DongpaState(
    records: records,
    prices: [
      for (var i = 0; i < assets.length; i++)
        PriceBar(date: DateTime(2026, 5, 6 + i), close: 40 + i.toDouble()),
    ],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 10,
    cashBalance: 9615,
    totalAssets: 10035,
    boardSummary: const DongpaBoardSummary(
      latestPrice: 49,
      assetPnlRate: 0.35,
      openPositionCount: 1,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 420,
      totalEvalAmount: 455,
      totalEvalPnl: 35,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '2026-05-15',
      previousTradingDate: '2026-05-14',
      season: 1,
      tradingDay: 10,
      holdingQty: 10,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 35,
        totalAssets: 10035,
        assetPnlRate: 0.35,
      ),
    ),
    orderLines: const [],
    mergedOrderLines: const [],
    weekModes: const [],
    lastPriceDate: '2026-05-15',
  );
}

final _accountSnapshot = AccountSnapshot(
  environment: 'mock',
  scopeKey: mockScope.key,
  displayUsdKrwRate: 1320,
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: const AccountBalance(
    cashUsd: 9580,
    totalEvalUsd: 430,
    unrealizedPnlUsd: 10,
    cashKrw: 12645600,
    totalEvalKrw: 567600,
    unrealizedPnlKrw: 13200,
    totalAssetsKrw: 13213200,
    rpAmountKrw: 300000,
    totalPurchaseUsd: 420,
    totalPurchaseKrw: 554400,
    totalDepositUsd: 9580,
    totalDepositKrw: 12645600,
    unrealizedPnlPct: 47.86,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'NASD',
        qty: '10',
        avgPrice: 42,
        evalUsd: 430,
        pnlUsd: 10,
        evalKrw: 567600,
        pnlKrw: 13200,
        pnlPctOverride: 2.38,
      ),
    ],
  ),
  pendingOrders: const [
    PendingOrder(
      orderNo: 'P1',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '10',
      remainingQty: '10',
      price: 45,
      orderTime: '090000',
    ),
  ],
  filledOrders: const [],
);

AccountSnapshot _snapshotWithManyFilledOrders() => AccountSnapshot(
  environment: 'mock',
  scopeKey: mockScope.key,
  displayUsdKrwRate: 1320,
  fetchedAt: DateTime(2026, 5, 17, 9),
  balance: _accountSnapshot.balance,
  pendingOrders: const [],
  filledOrders: [
    for (var i = 1; i <= 25; i++)
      FilledOrder(
        orderNo: 'F$i',
        symbol: 'SOXL',
        exchange: 'NASD',
        side: i.isEven ? 'buy' : 'sell',
        ordQty: '$i',
        filledQty: '$i',
        filledPrice: 40 + i.toDouble(),
        orderTime: '09${i.toString().padLeft(2, '0')}00',
      ),
  ],
);

final _liveSnapshot = AccountSnapshot(
  environment: 'real',
  scopeKey: liveScope.key,
  displayUsdKrwRate: 1320,
  fetchedAt: _accountSnapshot.fetchedAt,
  balance: _accountSnapshot.balance,
  pendingOrders: _accountSnapshot.pendingOrders,
  filledOrders: _accountSnapshot.filledOrders,
);

void main() {
  setUpAll(zones.initializeTimeZones);
  testWidgets('계좌 전환 후 새 잔고를 기다리는 동안 이전 계좌 본문을 숨긴다', (t) async {
    final switched = StateProvider<bool>((_) => false);
    final next = Completer<AccountSnapshot?>();
    final container = ProviderContainer(
      overrides: [
        ...accountIdentityFixture(clock: () => _accountSnapshot.fetchedAt),
        unknownOrderResolutionProvider.overrideWith((_) async {}),
        accountSnapshotProvider.overrideWith(
          (ref) async =>
              ref.watch(switched) ? await next.future : _accountSnapshot,
        ),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AccountTab())),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('계좌 잔고'), findsOneWidget);
    container.read(switched.notifier).state = true;
    await t.pump();
    expect(find.text('계좌 잔고'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    next.complete(null);
    await t.pumpAndSettle();
    expect(find.text('계좌 잔고'), findsNothing);
  });

  testWidgets('조회 실패 뒤 보유 0주와 빈 주문 목록을 확정하지 않는다', (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountIdentityFixture(clock: () => DateTime.utc(2026, 12, 1)),
          unknownOrderResolutionProvider.overrideWith((ref) async {}),
          accountSnapshotProvider.overrideWith(
            (ref) async => AccountSnapshot(
              environment: 'mock',
              scopeKey: mockScope.key,
              displayUsdKrwRate: 1320,
              fetchedAt: DateTime.utc(2026, 12, 1),
              balance: const AccountBalance(
                cashUsd: 0,
                totalEvalUsd: 0,
                unrealizedPnlUsd: 0,
                positions: [],
              ),
              pendingOrders: const [],
              filledOrders: const [],
              errors: const ['연결 확인 실패'],
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AccountTab())),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('account-section-tab-holdings')));
    await t.pumpAndSettle();
    expect(find.text('보유 종목 없음'), findsNothing);
    expect(find.text('보유 종목 확인 필요'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('account-section-tab-orders')));
    await t.pumpAndSettle();
    expect(find.text('미체결 주문 없음'), findsNothing);
    expect(find.text('체결 내역 없음'), findsNothing);
  });

  testWidgets('Account tab shows confirmed operating reconciliation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountIdentityFixture(
            clock: () => _liveSnapshot.fetchedAt,
            scope: liveScope,
          ),
          unknownOrderResolutionProvider.overrideWith((_) async {}),
          trackedOrdersProvider.overrideWith((_) async => []),
          dongpaOperatingCheckpointProvider.overrideWith(
            (_) async =>
                DongpaOperatingCheckpoint(id: 'fixture', payload: const {}),
          ),
          dongpaAccountReconciliationProvider.overrideWith(
            (ref) async => const DongpaAccountReconciliation(
              localHoldingQty: 10,
              accountHoldingQty: 10,
              holdingQtyDiff: 0,
              localOrderCount: 1,
              accountPendingOrderCount: 1,
              matchedOrderCount: 1,
              pendingOrderDiff: 0,
              assetDiff: 0,
              assetsCompared: false,
              basisAsOf: '20260515',
            ),
          ),
          accountSnapshotProvider.overrideWith((ref) async => _liveSnapshot),
          dongpaStateProvider.overrideWith((ref) async => _dongpaState()),
          usdKrwRateProvider.overrideWith(
            (ref) => UsdKrwRateInfo(
              rate: 1320,
              source: 'test KIS',
              fetchedAt: DateTime(2026, 5, 23),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: [CurrencyToggleButton()]),
            body: AccountTab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('account-section-tabs')), findsOneWidget);
    expect(find.text('동파 대사'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('account-section-tab-reconciliation')),
    );
    await tester.pumpAndSettle();

    expect(find.text('SOXL 수량 대사'), findsOneWidget);
    expect(find.textContaining('실제 원장 10주 · 계좌 10주 · 차이 0'), findsOneWidget);
    expect(find.text('미체결 주문 대사'), findsOneWidget);
    expect(find.textContaining('로컬 1개 · 계좌 1개 · 매칭 1개'), findsOneWidget);
    expect(find.text('자산 비교'), findsOneWidget);
    expect(find.text('실제 원장 기준일'), findsOneWidget);
    expect(find.text('20260515'), findsWidgets);
    expect(find.text('예약/손절 확인'), findsOneWidget);
    expect(find.text('MOC 0개 · 예약 1개'), findsOneWidget);
    expect(find.text('시뮬레이션 주문 후보 (미전송)'), findsOneWidget);
    expect(find.textContaining('SOXL LOC \$45.00 × 10주'), findsOneWidget);
  });

  testWidgets('Account tab shows unknown-order resolution summary', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final createdAt = DateTime(2026, 5, 20, 9);
    final confirmed = TrackedOrder(
      id: 'ord-1',
      phase: OrderPhase.filled,
      method: 'MOC',
      side: OrderSide.buy,
      qty: 5,
      price: 44.0,
      createdAt: createdAt,
      orderNo: 'A1',
      history: [
        PhaseTransition(
          from: OrderPhase.submitted,
          to: OrderPhase.submitted,
          at: createdAt,
          note: '[결과불명] 전송 타임아웃',
        ),
        PhaseTransition(
          from: OrderPhase.submitted,
          to: OrderPhase.filled,
          at: createdAt,
          note: '[대사] 체결 확인 (주문번호 A1)',
        ),
      ],
    );
    final unresolved = TrackedOrder(
      id: 'ord-2',
      phase: OrderPhase.submitted,
      method: 'LOC',
      side: OrderSide.sell,
      qty: 2,
      price: 48.0,
      createdAt: createdAt,
      history: [
        PhaseTransition(
          from: OrderPhase.submitted,
          to: OrderPhase.submitted,
          at: createdAt,
          note: '[결과불명] 전송 타임아웃',
        ),
        PhaseTransition(
          from: OrderPhase.submitted,
          to: OrderPhase.submitted,
          at: createdAt,
          note: '[대사] 내역 미발견(수동 확인 필요)',
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountIdentityFixture(
            clock: () => _liveSnapshot.fetchedAt,
            scope: liveScope,
          ),
          unknownOrderResolutionProvider.overrideWith((_) async {}),
          dongpaOperatingCheckpointProvider.overrideWith(
            (_) async =>
                DongpaOperatingCheckpoint(id: 'fixture', payload: const {}),
          ),
          dongpaAccountReconciliationProvider.overrideWith(
            (ref) async => const DongpaAccountReconciliation(
              localHoldingQty: 10,
              accountHoldingQty: 10,
              holdingQtyDiff: 0,
              localOrderCount: 1,
              accountPendingOrderCount: 1,
              matchedOrderCount: 1,
              pendingOrderDiff: 0,
              assetDiff: 0,
              assetsCompared: false,
            ),
          ),
          accountSnapshotProvider.overrideWith((ref) async => _liveSnapshot),
          dongpaStateProvider.overrideWith((ref) async => _dongpaState()),
          trackedOrdersProvider.overrideWith(
            (ref) async => [confirmed, unresolved],
          ),
          usdKrwRateProvider.overrideWith(
            (ref) => UsdKrwRateInfo(
              rate: 1320,
              source: 'test KIS',
              fetchedAt: DateTime(2026, 5, 23),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: [CurrencyToggleButton()]),
            body: AccountTab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('account-section-tab-reconciliation')),
    );
    await tester.pumpAndSettle();

    expect(find.text('결과불명 주문'), findsOneWidget);
    expect(find.text('2건 → 해소 1건'), findsOneWidget);
  });

  for (final krwTotals in [false, true]) {
    testWidgets('320dp 큰 글자에서 잔고 금액과 손익률을 잘라내지 않는다 (원화 집계 $krwTotals)', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final snapshot = krwTotals
          ? _accountSnapshot
          : AccountSnapshot(
              environment: 'mock',
              scopeKey: mockScope.key,
              displayUsdKrwRate: 1320,
              fetchedAt: _accountSnapshot.fetchedAt,
              balance: const AccountBalance(
                cashUsd: 9580,
                totalEvalUsd: 430,
                unrealizedPnlUsd: 10,
                positions: [],
              ),
              pendingOrders: const [],
              filledOrders: const [],
            );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(clock: () => _accountSnapshot.fetchedAt),
            accountSnapshotProvider.overrideWith((_) async => snapshot),
            unknownOrderResolutionProvider.overrideWith((_) async {}),
            dongpaStateProvider.overrideWith((_) async => _dongpaState()),
            displayCurrencyProvider.overrideWith((_) => DisplayCurrency.krw),
            usdKrwRateProvider.overrideWith(
              (_) => UsdKrwRateInfo(
                rate: 1320,
                source: 'test KIS',
                fetchedAt: snapshot.fetchedAt,
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(actions: [CurrencyToggleButton()]),
              body: const AccountTab(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      void checkAmount(String value) {
        final amount = find.text(value);
        expect(amount, findsOneWidget);
        final bounds = tester.getRect(amount);
        expect(bounds.left, greaterThanOrEqualTo(32));
        expect(bounds.right, lessThanOrEqualTo(288));
        if (krwTotals) expect(find.textContaining('+47.86%'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      checkAmount('₩13,213,200');
      await tester.tap(find.byKey(const ValueKey('currency-toggle')));
      await tester.pumpAndSettle();
      checkAmount(r'$10,010.00');
    });
  }

  testWidgets('toggles account money between USD and KRW', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountIdentityFixture(clock: () => _accountSnapshot.fetchedAt),
          accountSnapshotProvider.overrideWith((ref) async => _accountSnapshot),
          dongpaStateProvider.overrideWith((ref) async => _dongpaState()),
          displayCurrencyProvider.overrideWith((ref) => DisplayCurrency.krw),
          usdKrwRateProvider.overrideWith(
            (ref) => UsdKrwRateInfo(
              rate: 1320,
              source: 'test KIS',
              fetchedAt: DateTime(2026, 5, 23),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: [CurrencyToggleButton()]),
            body: AccountTab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('계좌 잔고'), findsOneWidget);
    expect(find.textContaining('한투 기준'), findsOneWidget);
    expect(find.text('해외주식 조회 총자산'), findsOneWidget);
    expect(find.text('RP 평가금액'), findsOneWidget);
    expect(find.text('평가금액'), findsOneWidget);
    expect(find.text('매입금액'), findsOneWidget);
    expect(find.text('총예수금'), findsOneWidget);
    expect(find.text('평가손익'), findsOneWidget);
    expect(find.text('₩13,213,200'), findsOneWidget);
    expect(find.text('₩300,000'), findsOneWidget);
    expect(find.text('₩567,600'), findsOneWidget);
    expect(find.text('₩554,400'), findsOneWidget);
    expect(find.text('₩12,645,600'), findsOneWidget);
    final pnlFinder = find.byKey(const ValueKey('account-kis-app-pnl'));
    expect(pnlFinder, findsOneWidget);
    final pnlText = tester.widget<Text>(pnlFinder);
    expect(pnlText.data, contains('+₩13,200'));
    expect(pnlText.data, contains('+47.86%'));
    expect(pnlText.style?.color, AppColors.sell);
    expect(find.text('표시 환율 1 USD = ₩1320 기준 (KIS)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('currency-toggle')));
    await tester.pumpAndSettle();

    expect(find.text(r'$10,010.00'), findsOneWidget);
  });

  testWidgets('KRW account toggle converts USD values with the selected rate', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final mismatchedKrwSnapshot = AccountSnapshot(
      environment: 'mock',
      scopeKey: mockScope.key,
      displayUsdKrwRate: 1320,
      fetchedAt: DateTime(2026, 5, 17, 9),
      balance: const AccountBalance(
        cashUsd: 1000,
        totalEvalUsd: 100,
        unrealizedPnlUsd: 10,
        cashKrw: 1000000,
        totalEvalKrw: 100000,
        unrealizedPnlKrw: 10000,
        totalAssetsKrw: 1100000,
        totalAssetsUsd: 1100,
        totalPurchaseUsd: 100,
        totalPurchaseKrw: 100000,
        totalDepositUsd: 1000,
        totalDepositKrw: 1000000,
        positions: [],
      ),
      pendingOrders: const [],
      filledOrders: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountIdentityFixture(clock: () => _accountSnapshot.fetchedAt),
          accountSnapshotProvider.overrideWith(
            (ref) async => mismatchedKrwSnapshot,
          ),
          dongpaStateProvider.overrideWith((ref) async => _dongpaState()),
          displayCurrencyProvider.overrideWith((ref) => DisplayCurrency.krw),
          usdKrwRateProvider.overrideWith(
            (ref) => UsdKrwRateInfo(
              rate: 1320,
              source: 'test KIS',
              fetchedAt: DateTime(2026, 5, 23),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: [CurrencyToggleButton()]),
            body: AccountTab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('₩1,452,000'), findsOneWidget);
    expect(find.text('₩1,320,000'), findsOneWidget);
    expect(find.text('₩132,000'), findsWidgets);
    expect(find.text('₩1,100,000'), findsNothing);
    expect(find.text('₩1,000,000'), findsNothing);
    expect(find.text('표시 환율 1 USD = ₩1320 기준 (KIS)'), findsOneWidget);
  });

  testWidgets(
    'Account orders section opens orders by default and shows pnl trend submenu with chart and table',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(clock: () => _accountSnapshot.fetchedAt),
            accountSnapshotProvider.overrideWith(
              (ref) async => _accountSnapshot,
            ),
            dongpaStateProvider.overrideWith(
              (ref) async => _dongpaStateWithDailyPnlTrend(),
            ),
            dailyPerformanceHistoryProvider.overrideWith(
              (ref) async => const [],
            ),
            usdKrwRateProvider.overrideWith(
              (ref) => UsdKrwRateInfo(
                rate: 1320,
                source: 'test KIS',
                fetchedAt: DateTime(2026, 5, 23),
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: AccountTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('동파 전략 계산 손익'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('account-section-tab-orders')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('account-orders-subtabs')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-orders-subtab-orders')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-orders-subtab-pnlTrend')),
        findsOneWidget,
      );
      expect(find.text('미체결 주문 (1)'), findsOneWidget);
      expect(find.text('체결 내역 (최근 30일 · 전체 0건)'), findsOneWidget);
      expect(find.text('동파 전략 계산 손익'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('account-orders-subtab-pnlTrend')),
      );
      await tester.pumpAndSettle();

      expect(find.text('동파 전략 계산 손익'), findsOneWidget);
      expect(find.text('오늘 손익'), findsOneWidget);
      expect(find.text('7일 합계'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-daily-pnl-trend-chart')),
        findsOneWidget,
      );
      expect(find.text('2026-05-09 ~ 2026-05-15'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-daily-pnl-trend-table')),
        findsOneWidget,
      );
      expect(find.text('일자'), findsOneWidget);
      expect(find.text('손익'), findsOneWidget);
      expect(find.text('2026-05-15'), findsOneWidget);
      expect(find.textContaining('-'), findsWidgets);

      await tester.tap(
        find.byKey(const ValueKey('account-pnl-trend-range-oneMonth')),
      );
      await tester.pumpAndSettle();

      expect(find.text('1개월 합계'), findsOneWidget);
      expect(find.text('2026-05-07 ~ 2026-05-15'), findsOneWidget);
      expect(find.text('2026-05-07'), findsOneWidget);
    },
  );

  testWidgets(
    'the performance calendar hides stale evidence during refresh and recovers from a read failure',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const record = DailyPerformance(
        date: '2026-11-27',
        priceDate: '2026-11-25',
        phase: PerformancePhase.beforeClose,
        totalAssets: 150,
        cashBalance: 110,
        holdingQty: 1,
        realizedPnlToDate: 0,
        unrealizedPnl: 10,
        drawdownRate: 0,
      );
      final pending = Completer<List<DailyPerformance>>();
      var reads = 0;
      final container = ProviderContainer(
        overrides: [
          ...accountIdentityFixture(clock: () => _accountSnapshot.fetchedAt),
          accountSnapshotProvider.overrideWith((_) async => _accountSnapshot),
          dongpaStateProvider.overrideWith(
            (_) async => _dongpaStateWithDailyPnlTrend(),
          ),
          dailyPerformanceHistoryProvider.overrideWith((_) async {
            reads++;
            if (reads == 2) return pending.future;
            return [
              record.copyWith(
                date: '2026-11-25',
                priceDate: '2026-11-25',
                phase: PerformancePhase.afterClose,
                totalAssets: 145,
              ),
              if (reads == 1)
                record
              else
                record.copyWith(
                  priceDate: record.date,
                  phase: PerformancePhase.afterClose,
                ),
            ];
          }),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: AccountTab())),
        ),
      );
      await tester.pumpAndSettle();
      for (final key in [
        'account-section-tab-orders',
        'account-orders-subtab-pnlTrend',
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }
      final before = find.textContaining('가격 기준일 2026-11-25');
      final chart = find.byKey(const ValueKey('account-monthly-pnl-heatmap'));
      expect(before, findsOneWidget);
      expect(chart, findsOneWidget);
      final refresh = container.refresh(dailyPerformanceHistoryProvider);
      expect(refresh.isLoading, isTrue);
      expect(refresh.hasValue, isTrue);
      expect(reads, 2);
      await tester.pump();
      expect(before, findsNothing);
      expect(chart, findsNothing);
      pending.completeError(StateError('sensitive path'));
      await tester.pumpAndSettle();
      expect(find.textContaining('sensitive path'), findsNothing);
      expect(find.text('모의 성과 기록을 읽지 못했습니다.'), findsOneWidget);
      expect(chart, findsNothing);
      final retry = find.text('성과 다시 읽기');
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(reads, 3);
      expect(chart, findsOneWidget);
      expect(before, findsNothing);
      expect(find.textContaining('가격 기준일 2026-11-27 · 마감 후'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets(
    'order and fill conditions survive scrolling between both lists on one statement',
    (t) async {
      await t.binding.setSurfaceSize(const Size(350, 710));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final snapshot = AccountSnapshot(
        environment: 'mock',
        scopeKey: mockScope.key,
        fetchedAt: _accountSnapshot.fetchedAt,
        balance: _accountSnapshot.balance,
        pendingOrders: [
          for (final number in ['QA88', 'QA99'])
            PendingOrder(
              symbol: 'SOXL',
              exchange: 'AMEX',
              qty: '4',
              remainingQty: '4',
              price: 40,
              orderTime: '110000',
              tradingDate: '20260515',
              side: 'buy',
              orderNo: number,
            ),
        ],
        filledOrders: [
          for (final i in [1, 2, 3, 4, 5])
            FilledOrder(
              orderNo: 'F$i',
              symbol: 'QQQ',
              exchange: 'NASD',
              side: 'sell',
              ordQty: '$i',
              filledQty: '$i',
              filledPrice: 80,
              orderTime: '100100',
              tradingDate: '20260515',
            ),
        ],
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(clock: () => snapshot.fetchedAt),
            accountSnapshotProvider.overrideWith((_) async => snapshot),
            unknownOrderResolutionProvider.overrideWith((_) async {}),
            dongpaStateProvider.overrideWith((_) async => _dongpaState()),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(1.6),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const Scaffold(body: AccountTab()),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('account-section-tab-orders')));
      await t.pumpAndSettle();
      final vertical = find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first;
      Finder key(String id) => find.byKey(ValueKey(id));
      Future<void> show(Finder target, {bool up = false}) async {
        if (target.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            target,
            up ? -300 : 300,
            scrollable: vertical,
          );
        }
        await Scrollable.ensureVisible(t.element(target), alignment: .4);
        await t.pumpAndSettle();
      }

      Future<void> search(Finder field, String value) async {
        await show(field);
        await t.enterText(field, value);
        await t.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        // enterText caches the last editable even after losing focus.
        t.binding.focusedEditable = null;
        await t.pumpAndSettle();
      }

      final pending = key('account-pending-search'),
          fills = key('account-fills-search');
      await search(pending, 'QA88');
      expect(find.textContaining('매수 잔량 합계 4주'), findsOneWidget);
      await search(fills, 'QQQ NASD');
      expect(find.textContaining('매도 체결 수량 합계 15주'), findsOneWidget);
      await show(key('account-fills-row-4'));
      await search(fills, 'F2');
      expect(find.textContaining('매도 체결 수량 합계 2주'), findsOneWidget);
      await show(pending, up: true);
      expect(t.widget<TextField>(pending).controller!.text, 'QA88');
      expect(find.textContaining('매수 잔량 합계 4주'), findsOneWidget);
      await show(fills);
      expect(t.widget<TextField>(fills).controller!.text, 'F2');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Account filled orders shows rows beyond previous 20 cap', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 5000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountIdentityFixture(clock: () => _accountSnapshot.fetchedAt),
          accountSnapshotProvider.overrideWith(
            (ref) async => _snapshotWithManyFilledOrders(),
          ),
          dongpaStateProvider.overrideWith((ref) async => _dongpaState()),
          usdKrwRateProvider.overrideWith(
            (ref) => UsdKrwRateInfo(
              rate: 1320,
              source: 'test KIS',
              fetchedAt: DateTime(2026, 5, 23),
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AccountTab())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('account-section-tab-orders')));
    await tester.pumpAndSettle();

    expect(find.text('체결 내역 (최근 30일 · 전체 25건)'), findsOneWidget);
    expect(find.textContaining('증권사 시각 09:01:00'), findsOneWidget);
    expect(find.textContaining('증권사 시각 09:25:00'), findsOneWidget);
    expect(find.textContaining('USD 65.00'), findsOneWidget);
  });
}
