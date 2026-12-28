import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/providers/security_provider.dart';
// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'package:trade_bot/app.dart';
import 'package:trade_bot/data/notifications/notification_navigation.dart';
import 'package:trade_bot/data/notifications/notification_scheduler.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/notification_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/notification_provider.dart';

class _FakeNotificationScheduler extends DongpaNotificationScheduler {
  NotificationSettings? rescheduled;
  DongpaNotificationProfile? rescheduledProfile;

  @override
  Future<void> reschedule(
    NotificationSettings settings, {
    DongpaNotificationProfile? profile,
  }) async {
    rescheduled = settings;
    rescheduledProfile = profile;
  }
}

DongpaState _stateWithNotificationTargets() {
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
    records: const [],
    prices: const [],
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
      asOfDate: '2026-05-18',
      previousTradingDate: '2026-05-15',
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
        sourceDate: '2026-05-15',
        reservationDate: '2026-06-14',
        stopLossDate: '2026-06-15',
      ),
    ],
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

final _matchedAccountSnapshot = AccountSnapshot(
  environment: 'mock',
  fetchedAt: DateTime(2026, 5, 18),
  balance: const AccountBalance(
    cashUsd: 9000,
    totalEvalUsd: 1000,
    unrealizedPnlUsd: 0,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'NASD',
        qty: '10',
        avgPrice: 100,
        evalUsd: 1000,
        pnlUsd: 0,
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

void main() {
  setUpAll(() => tz.initializeTimeZones());

  testWidgets('앱 기본 스모크 테스트', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
        ],
        child: TradeApp(enableNotificationScheduleSync: false),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('router opens market tab at /market', (
    WidgetTester tester,
  ) async {
    final router = createTradeRouter(initialLocation: '/market');
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Resolve both unconfigured sources without platform storage.
          // Demo prices are only eligible once both checks finish.
          kisConfigProvider.overrideWith((_) async => null),
          kiwoomConfigProvider.overrideWith((_) async => null),
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    // Security settings resolve before the market branch mounts and loads data.
    await tester.pumpAndSettle();

    final bottomNav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bottomNav.selectedIndex, 1);
    expect(find.text('시세'), findsWidgets);
    expect(find.text('데모 시세'), findsWidgets);
    expect(find.text('SOXL'), findsWidgets);
  });

  testWidgets('app renders today dashboard account and settings routes', (
    WidgetTester tester,
  ) async {
    for (final route in [
      '/today',
      '/dashboard',
      '/macro',
      '/indicators',
      '/operations',
      '/account',
      '/settings',
    ]) {
      final router = createTradeRouter(initialLocation: route);
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => SecuritySettings.defaults,
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            debugShowCheckedModeBanner: false,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(NavigationBar), findsOneWidget);
    }
  });

  testWidgets('account drawer exposes account subsections and updates title', (
    WidgetTester tester,
  ) async {
    final router = createTradeRouter(initialLocation: '/account');
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    tester
        .state<ScaffoldState>(
          find.byWidgetPredicate(
            (widget) => widget is Scaffold && widget.drawer != null,
          ),
        )
        .openDrawer();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('잔고'), findsOneWidget);
    expect(find.text('동파 대사'), findsOneWidget);
    expect(find.text('보유'), findsOneWidget);
    expect(find.text('주문/체결'), findsOneWidget);
    expect(find.text('계좌 상세 카테고리는 화면 상단 탭에서 전환합니다.'), findsNothing);

    final ordersTile = tester.widget<ListTile>(
      find.ancestor(of: find.text('주문/체결'), matching: find.byType(ListTile)),
    );
    ordersTile.onTap!();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('계좌  ›  주문/체결'), findsOneWidget);
  });

  testWidgets('알림 시작 payload는 관련 탭으로 진입한다', (WidgetTester tester) async {
    final navigation = DongpaNotificationNavigationController()
      ..setLaunchPayload(DongpaNotificationKind.accountReconciliation.name);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
        ],
        child: TradeApp(
          notificationNavigation: navigation,
          enableNotificationScheduleSync: false,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final bottomNav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bottomNav.selectedIndex, 4);
  });

  testWidgets('실행 중 알림 payload는 관련 탭으로 이동한다', (WidgetTester tester) async {
    final navigation = DongpaNotificationNavigationController();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
        ],
        child: TradeApp(
          notificationNavigation: navigation,
          enableNotificationScheduleSync: false,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    navigation.handleRuntimePayload(
      DongpaNotificationKind.accountReconciliation.name,
    );
    await tester.pump(const Duration(milliseconds: 100));

    final bottomNav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bottomNav.selectedIndex, 4);
  });

  testWidgets('앱은 동파 상태 기준으로 저장된 알림 예약을 동기화한다', (WidgetTester tester) async {
    final scheduler = _FakeNotificationScheduler();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsProvider.overrideWith(
            (ref) async => SecuritySettings.defaults,
          ),
          notificationSettingsProvider.overrideWith(
            (ref) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              accountReconciliationReminder: true,
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(scheduler),
          dongpaStateProvider.overrideWith(
            (ref) async => _stateWithNotificationTargets(),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
        ],
        child: const TradeApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(scheduler.rescheduled?.enabled, isTrue);
    expect(scheduler.rescheduledProfile?.dailyOrderActive, isTrue);
    expect(scheduler.rescheduledProfile?.brokerChecklistActive, isTrue);
    expect(scheduler.rescheduledProfile?.accountReconciliationActive, isFalse);
  });
}
