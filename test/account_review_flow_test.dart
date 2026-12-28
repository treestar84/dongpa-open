import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/notifications/notification_navigation.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/presentation/history/review_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

import 'support/account_scope_fixture.dart';

final _now = DateTime.utc(2026, 12, 28, 3, 59);
final _basis = DongpaOperatingCheckpoint(
  id: 'review',
  payload: {
    'state': DongpaOperatingState(
      asOf: '20261224',
      capital: 1000,
      cash: 900,
      completedDays: 1,
      season: 1,
      outsideQty: 2,
      lots: [],
      note: 'fixture',
    ).toJson(),
  },
);

TrackedOrder _local(String no, {String? id, bool moc = false}) => TrackedOrder(
  id: id ?? 'record-$no',
  phase: OrderPhase.submitted,
  method: moc ? 'MOC' : 'LOC',
  side: moc ? OrderSide.sell : OrderSide.buy,
  qty: 3,
  price: moc ? 0 : 40,
  orderNo: no,
  symbol: 'SOXL',
  exchange: 'AMEX',
  createdAt: _now,
  strategyId: 'dongpa_soxl',
  tradingDate: '20261224',
);
PendingOrder _pending(String no, {String qty = '3', String? remaining}) =>
    PendingOrder(
      symbol: 'SOXL',
      exchange: 'AMEX',
      price: 40,
      orderNo: no,
      side: 'buy',
      qty: qty,
      remainingQty: remaining ?? qty,
      orderTime: '095959',
      tradingDate: '20261224',
    );
AccountSnapshot _snapshot(List<PendingOrder> pending, {bool mock = false}) =>
    AccountSnapshot(
      environment: mock ? 'mock' : 'real',
      scopeKey: mock ? mockScope.key : liveScope.key,
      fetchedAt: _now,
      balance: const AccountBalance(
        cashUsd: 100,
        totalEvalUsd: 0,
        unrealizedPnlUsd: 0,
        positions: [],
      ),
      pendingOrders: pending,
      filledOrders: const [],
    );

Future<GoRouter> _pump(
  WidgetTester tester, {
  required List<TrackedOrder> local,
  required List<PendingOrder> pending,
  Override? journal,
  Override? checkpoint,
  Future<void> Function()? beforeConfig,
  bool mock = false,
  double width = 440,
  double scale = 1,
  String? initial,
  void Function()? onFetch,
  void Function()? onDispose,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 1350));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final router = GoRouter(
    initialLocation: initial ?? '/account',
    routes: [
      GoRoute(
        path: '/account',
        builder: (_, _) => const Scaffold(
          body: AccountTab(guideSection: AccountSection.reconciliation),
        ),
      ),
      GoRoute(
        path: '/dashboard',
        builder: (_, state) => Scaffold(
          body: ReviewTab(
            section: state.uri.queryParameters['section'],
            noticeScope: state.uri.queryParameters['scope'],
            fromAccount: state.uri.queryParameters['from'] == 'account',
            noticeOrders: state.uri.queryParametersAll['order'] ?? const [],
          ),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...accountIdentityFixture(
          clock: () => _now,
          beforeConfig: beforeConfig,
          scope: mock ? mockScope : liveScope,
        ),
        accountSnapshotProvider.overrideWith((ref) async {
          ref.watch(orderAccountScopeProvider.future);
          if (onDispose != null) ref.onDispose(onDispose);
          onFetch?.call();
          return _snapshot(pending, mock: mock);
        }),
        unknownOrderResolutionProvider.overrideWith((_) async {}),
        activeBrokerRepositoryProvider.overrideWith((_) async => null),
        dongpaStateProvider.overrideWith(
          (_) async => throw StateError('no simulation'),
        ),
        checkpoint ??
            dongpaOperatingCheckpointProvider.overrideWith((_) async => _basis),
        journal ?? trackedOrdersProvider.overrideWith((_) async => local),
        orderPlanSourceProvider.overrideWith((_, _) async => null),
        legacyOrderReviewProvider.overrideWith((_) async => null),
        orderCashReservationsProvider.overrideWith((_) async => {}),
        recentCancellationsProvider.overrideWith((_) async => []),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _tap(WidgetTester t, String label) async {
  final f = find.text(label);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(tz.initializeTimeZones);
  testWidgets(
    'receipt detail labels a zero-price MOC instruction as undecided',
    (t) async {
      await _pump(t, local: [_local('M', moc: true)], pending: []);
      await _tap(t, '앱에만 있음');
      expect(find.textContaining('3주 · 체결가 미정'), findsOneWidget);
      expect(find.textContaining('USD 0.0'), findsNothing);
    },
  );
  testWidgets(
    'equal counts with distinct receipts show the difference and open account rows without a new fetch',
    (t) async {
      var fetches = 0;
      await _pump(
        t,
        local: [_local('a'), _local('b')],
        pending: [_pending('c'), _pending('b')],
        onFetch: () => fetches++,
      );
      expect(
        find.textContaining('미국 동부 2026-11-28 – 2026-12-27'),
        findsOneWidget,
      );
      expect(find.text('확정 회차 0주 · 전략 외 2주 · 증권사 0주'), findsOneWidget);
      expect(find.text('로컬 2개 · 계좌 2개 · 매칭 1개'), findsOneWidget);
      expect(find.text('원주문 3묶음 · 검토 2묶음'), findsOneWidget);
      expect(find.text('앱에만 있음'), findsOneWidget);
      expect(find.text('증권사에만 있음'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('앱에만 있음')).dy,
        lessThan(t.getTopLeft(find.text('양쪽 확인')).dy),
      );
      expect(find.textContaining('비교 제외'), findsOneWidget);
      await _tap(t, '미체결·체결 내역 보기');
      expect(find.textContaining('미체결 주문 ('), findsOneWidget);
      expect(fetches, 1);
    },
  );
  testWidgets(
    'duplicate evidence expands both candidates and a scoped link isolates exactly one journal entry',
    (t) async {
      final router = await _pump(
        t,
        local: [
          _local('B', id: 'id-a'),
          _local('B', id: 'id-&/b'),
          _local('C'),
        ],
        pending: [_pending('B')],
      );
      await _tap(t, '중복 · 연결 보류');
      expect(find.text('실행 감사 열기 · id-a'), findsOneWidget);
      expect(find.textContaining('앱 2건 · 증권사 1건'), findsOneWidget);
      await _tap(t, '실행 감사 열기 · id-&/b');
      final uri = router.routerDelegate.currentConfiguration.uri;
      expect(uri.queryParameters['scope'], notificationScope(liveScope.key));
      expect(uri.queryParameters['order'], 'id-&/b');
      expect(uri.toString(), isNot(contains('fixture')));
      expect(find.byKey(const ValueKey('id-&/b')), findsOneWidget);
      expect(find.byKey(const ValueKey('id-a')), findsNothing);
      expect(find.textContaining('알림의 주문'), findsNothing);
      expect(find.text('전체 주문 보기'), findsOneWidget);
    },
  );

  testWidgets(
    'a scoped journal link does not retain a disposed account snapshot listener',
    (t) async {
      var requests = 0, disposals = 0;
      await _pump(
        t,
        local: [_local('A')],
        pending: [],
        onFetch: () => requests++,
        onDispose: () => disposals++,
      );
      await _tap(t, '앱에만 있음');
      await _tap(t, '실행 감사 열기 · record-A');
      final c = ProviderScope.containerOf(
        t.element(find.text('전체 주문 보기')),
        listen: false,
      );
      await t.pumpAndSettle();
      expect(disposals, 1);
      expect(c.exists(accountSnapshotProvider), isFalse);
      c.invalidate(orderAccountScopeProvider);
      await t.pumpAndSettle();
      expect(requests, 1);
    },
  );

  testWidgets(
    'scoped audit link hides a retained scope until the configuration is resolved',
    (t) async {
      final next = Completer<void>();
      var checks = 0;
      await _pump(
        t,
        beforeConfig: () async {
          if (++checks > 1) await next.future;
        },
        local: [_local('A')],
        pending: [],
        initial:
            '/dashboard?section=orders&from=account&order=record-A&scope=${notificationScope(liveScope.key)}',
      );
      final order = find.byKey(const ValueKey('record-A'));
      expect(order, findsOneWidget);
      final c = ProviderScope.containerOf(t.element(order), listen: false);
      final configSub = c.listen(activeBrokerConfigStatusProvider, (_, _) {});
      addTearDown(configSub.close);
      await t.pumpAndSettle();
      final config = c.refresh(activeBrokerConfigStatusProvider);
      expect(config.isLoading && config.hasValue, isTrue);
      await t.pump();
      expect(order, findsNothing);
      expect(find.text('대사 계좌 확인 중…'), findsOneWidget);
      next.complete();
      await t.pumpAndSettle();
      expect(order, findsOneWidget);
    },
  );

  for (final route in [
    '?section=orders&scope=other&order=record-A&from=account',
    '?section=orders&order=record-A&from=account',
    '?section=orders&scope=${notificationScope(liveScope.key)}&from=account',
    '?section=orders&scope=${notificationScope(liveScope.key)}&order=record-A&order=record-B&from=account',
  ]) {
    testWidgets(
      'wrong account or malformed deep link never widens to all rows · $route',
      (t) async {
        await _pump(
          t,
          local: [_local('A')],
          pending: [],
          initial: '/dashboard$route',
        );
        expect(find.text('현재 계좌에서 이 주문을 확인할 수 없습니다.'), findsOneWidget);
        expect(find.byKey(const ValueKey('record-A')), findsNothing);
        expect(find.text('주문 생명주기'), findsNothing);
      },
    );
  }

  testWidgets(
    '10 groups at a time, field conflicts and partial receipts stay distinct',
    (t) async {
      await _pump(
        t,
        local: [for (var i = 0; i < 24; i++) _local('B$i')],
        pending: [
          _pending('B0', qty: '4'),
          _pending('B1', remaining: '2'),
          for (var i = 2; i < 24; i++) _pending('B$i'),
        ],
      );
      expect(find.text('원주문 24묶음 · 검토 2묶음'), findsOneWidget);
      expect(find.text('양쪽 확인'), findsNWidgets(8));
      expect(find.text('원주문 확인 · 잔량 검토'), findsOneWidget);
      await _tap(t, '주문 정보 불일치');
      expect(find.textContaining('확인 항목 · 원수량'), findsOneWidget);
      await _tap(t, '원주문 더 보기 · 10 / 24');
      expect(find.text('양쪽 확인'), findsNWidgets(18));
      await _tap(t, '원주문 더 보기 · 20 / 24');
      expect(find.text('양쪽 확인'), findsNWidgets(22));
    },
  );

  for (final checkpoint in [false, true]) {
    testWidgets(
      'hide comparisons and open details while refreshing ${checkpoint ? "checkpoint" : "ledger"}, including errors',
      (t) async {
        final orders = [_local('A')];
        final nextOrders = Completer<List<TrackedOrder>>();
        final nextPoint = Completer<DongpaOperatingCheckpoint?>();
        var reads = 0;
        await _pump(
          t,
          local: orders,
          pending: [],
          journal: checkpoint
              ? null
              : trackedOrdersProvider.overrideWith(
                  (_) async => ++reads == 1 ? orders : nextOrders.future,
                ),
          checkpoint: checkpoint
              ? dongpaOperatingCheckpointProvider.overrideWith(
                  (_) async => ++reads == 1 ? _basis : nextPoint.future,
                )
              : null,
        );
        await _tap(t, '앱에만 있음');
        final link = find.text('실행 감사 열기 · record-A');
        expect(link, findsOneWidget);
        final c = ProviderScope.containerOf(t.element(link), listen: false);
        if (checkpoint) {
          final loading = c.refresh(dongpaOperatingCheckpointProvider);
          expect(loading.isLoading && loading.hasValue, isTrue);
        } else {
          final loading = c.refresh(trackedOrdersProvider);
          expect(loading.isLoading && loading.hasValue, isTrue);
        }
        await t.pump();
        expect(link, findsNothing);
        expect(find.text('SOXL 수량 대사'), findsNothing);
        if (checkpoint) {
          nextPoint.completeError(StateError('private ledger'));
        } else {
          nextOrders.completeError(StateError('private ledger'));
        }
        await t.pumpAndSettle();
        expect(link, findsNothing);
        expect(find.textContaining('private ledger'), findsNothing);
        expect(find.textContaining('원장 조회 실패'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'distinguish missing checkpoint and accept large text without overflowing',
    (t) async {
      await _pump(
        t,
        local: [],
        pending: [],
        width: 320,
        scale: 2,
        checkpoint: dongpaOperatingCheckpointProvider.overrideWith(
          (_) async => null,
        ),
      );
      expect(find.textContaining('실제 회차·잔액을 먼저'), findsOneWidget);
      expect(find.text('전략에서 실제 회차·잔액 조정'), findsOneWidget);
      expect(find.text('SOXL 수량 대사'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'large text keeps expanded conflict and duplicate candidates accessible at 320dp',
    (t) async {
      await _pump(
        t,
        local: [
          _local('b'),
          _local('a', id: 'one'),
          _local('a', id: 'two'),
        ],
        pending: [
          _pending('a'),
          _pending('b', qty: '4'),
        ],
        width: 320,
        scale: 2,
      );
      await _tap(t, '중복 · 연결 보류');
      expect(find.text('실행 감사 열기 · two'), findsOneWidget);
      await _tap(t, '주문 정보 불일치');
      expect(find.textContaining('확인 항목 · 원수량'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('mock data never presents an operating comparison', (t) async {
    await _pump(t, local: [_local('A')], pending: [], mock: true);
    expect(find.textContaining('모의 계좌입니다.'), findsOneWidget);
    expect(find.text('전략에서 실제 회차·잔액 조정'), findsNothing);
    expect(find.text('SOXL 수량 대사'), findsNothing);
  });
}
