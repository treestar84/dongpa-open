import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_data_health.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/presentation/today/today_attention_card.dart';
import 'package:trade_bot/presentation/today/today_execution_status.dart';
import 'package:trade_bot/providers/account_display_provider.dart';
import 'package:trade_bot/providers/account_reconciliation_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_automation_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/today_attention_provider.dart';

import '../integration_test/ticket_sample.dart' show samplePlan;

const _live = OrderAccountScope(
  broker: BrokerId.kis,
  accountId: 'sample-a',
  environment: 'live',
);
const _mock = OrderAccountScope(
  broker: BrokerId.kis,
  accountId: 'sample-b',
  environment: 'mock',
);
const _configured = BrokerConfigStatus(
  brokerId: BrokerId.kis,
  isConfigured: true,
  environment: 'real',
);
final _instant = DateTime.utc(2026, 11, 13, 16);
final _order = TrackedOrder(
  id: 'sample-order',
  phase: OrderPhase.submitted,
  method: 'LOC',
  side: OrderSide.buy,
  qty: 1,
  price: 33,
  createdAt: _instant,
);

AccountSnapshot _snapshot({
  DateTime? at,
  String environment = 'real',
  List<String> errors = const [],
  Set<AccountQueryPart>? parts,
}) => AccountSnapshot(
  environment: environment,
  fetchedAt: at ?? _instant,
  balance: const AccountBalance(
    cashUsd: 500,
    totalEvalUsd: 0,
    unrealizedPnlUsd: 0,
    positions: [],
  ),
  errors: errors,
  verifiedParts: parts,
  pendingOrders: const [],
  filledOrders: const [],
);

DongpaDataHealth _health({bool missing = false, int offset = 0}) {
  final day = DateTime.parse(
    samplePlan.lastPriceDate!,
  ).add(Duration(days: offset));
  return DongpaDataHealth(
    lastPriceDate: day,
    expectedLastTradingDay: day,
    isPriceStale: false,
    staleDays: 0,
    missingDates: [if (missing) day],
    calendarExpiring: false,
    calendarCoverageEnd: DateTime(2028, 12, 31),
  );
}

class _Fixture {
  DateTime now = _instant;
  Future<BrokerId> Function() broker = () async => BrokerId.kis;
  Future<OrderAccountScope?> Function() scope = () async => _live;
  Future<BrokerConfigStatus> Function() config = () async => _configured;
  Future<bool> Function() halt = () async => false;
  Future<List<TrackedOrder>> Function() orders = () async => [];
  Future<AccountSnapshot?> Function() snapshot = () async => _snapshot();
  Future<DongpaDataHealth> Function() health = () async => _health();
  int comparisons = 0;
  int journalReads = 0;
  int snapshotReads = 0;

  late ProviderContainer providers;

  Future<void> start(WidgetTester tester, {Widget? content}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) => broker()),
          activeBrokerConfigStatusProvider.overrideWith((_) => config()),
          orderAccountScopeProvider.overrideWith((_) => scope()),
          haltTrippedProvider.overrideWith((_) => halt()),
          orderClockProvider.overrideWithValue(() => now),
          trackedOrdersProvider.overrideWith((_) {
            journalReads++;
            return orders();
          }),
          accountSnapshotProvider.overrideWith((_) {
            snapshotReads++;
            return snapshot();
          }),
          strategyRunStatesProvider.overrideWith((_) async => []),
          dongpaStateProvider.overrideWith((_) async => samplePlan),
          dongpaDataHealthProvider.overrideWith((_) => health()),
          dongpaAccountReconciliationViewProvider.overrideWith((_) {
            comparisons++;
            return const DongpaAccountReconciliation(
              localHoldingQty: 0,
              accountHoldingQty: 0,
              holdingQtyDiff: 0,
              localOrderCount: 0,
              accountPendingOrderCount: 0,
              matchedOrderCount: 0,
              pendingOrderDiff: 0,
              assetDiff: 0,
              assetsCompared: false,
              basisAsOf: '20261112',
            );
          }),
          dongpaAutomationProvider.overrideWith(
            (_) => DongpaAutomationController(
              OrderExecutionPolicyStore(
                () async => throw StateError('no database'),
              ),
              (_) async => throw StateError('no automation'),
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, child) {
            providers = ProviderScope.containerOf(context, listen: false);
            ref.watch(todayAttentionProvider);
            return content ?? const SizedBox.shrink();
          },
        ),
      ),
    );
    // Two asynchronous stages, account identity followed by account data.
    // Avoid advancing the fake timer used for the precise expiry test.
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
  }

  List<TodayCheck> get reasons =>
      providers.read(todayAttentionProvider).map((i) => i.reason).toList();
}

void main() {
  setUpAll(tz.initializeTimeZones);
  test('차단 → 미확인 → 자동 운용 → 대사 → 조회 → 가격 순서와 건수', () {
    final group = prioritizeToday(
      halted: true,
      account: AccountVisibility.live,
      awaiting: 2,
      automated: true,
      mismatch: true,
      observation: ObservationState.fresh,
    );
    expect(group.map((i) => i.reason), [
      TodayCheck.halted,
      TodayCheck.awaitingReceipt,
      TodayCheck.automation,
      TodayCheck.comparisonMismatch,
      TodayCheck.price,
    ]);
    expect(group[1].count, 2);
    expect(group.where((i) => i.count != null), hasLength(1));
    expect(
      prioritizeToday(
        halted: null,
        account: AccountVisibility.live,
        awaiting: 0,
        observation: ObservationState.stale,
        mismatch: true,
      ).map((i) => i.reason),
      [
        TodayCheck.haltUnknown,
        TodayCheck.comparisonMissing,
        TodayCheck.stale,
        TodayCheck.price,
      ],
    );
    for (final account in [AccountVisibility.live, AccountVisibility.mock]) {
      expect(
        prioritizeToday(
          halted: false,
          account: account,
          awaiting: 0,
          observation: ObservationState.fresh,
          priceVerified: true,
          mismatch: account == AccountVisibility.mock,
        ),
        isEmpty,
      );
    }
  });

  test('계좌가 불확실하거나 미연결이면 이전 계좌의 모든 수치와 대사를 제외', () {
    for (final (account, check) in [
      (AccountVisibility.checking, TodayCheck.switching),
      (AccountVisibility.disconnected, TodayCheck.disconnected),
      (AccountVisibility.unavailable, TodayCheck.identityFailed),
    ]) {
      expect(
        prioritizeToday(
          halted: true,
          account: account,
          awaiting: 100,
          automated: true,
          mismatch: true,
        ),
        [
          (reason: TodayCheck.halted, count: null),
          (reason: check, count: null),
        ],
      );
    }
    for (final loading in [true, false]) {
      expect(
        prioritizeToday(
          halted: false,
          account: AccountVisibility.live,
          journalLoading: loading,
          automated: true,
          mismatch: true,
          observation: ObservationState.fresh,
          priceVerified: true,
        ).map((i) => i.reason),
        [
          loading ? TodayCheck.journalLoading : TodayCheck.journalFailed,
          TodayCheck.automation,
        ],
      );
    }
  });

  for (final (name, change, check)
      in <(String, void Function(_Fixture), TodayCheck)>[
        (
          '다른 증권사 선택',
          (f) => f.broker = () async => BrokerId.kiwoom,
          TodayCheck.identityFailed,
        ),
        (
          '설정 증권사 불일치',
          (f) => f.config = () async => const BrokerConfigStatus(
            brokerId: BrokerId.kiwoom,
            isConfigured: true,
            environment: 'real',
          ),
          TodayCheck.identityFailed,
        ),
        (
          '다른 원장',
          (f) => f.scope = () async => const OrderAccountScope(
            broker: BrokerId.kiwoom,
            environment: 'live',
            accountId: 'sample-a',
          ),
          TodayCheck.identityFailed,
        ),
        (
          '빈 계좌 키',
          (f) => f.scope = () async => const OrderAccountScope(
            broker: BrokerId.kis,
            environment: 'live',
            accountId: ' ',
          ),
          TodayCheck.identityFailed,
        ),
        (
          '모의 원장과 실전 설정',
          (f) => f.scope = () async => _mock,
          TodayCheck.identityFailed,
        ),
        (
          '설정은 있고 원장 없음',
          (f) => f.scope = () async => null,
          TodayCheck.identityFailed,
        ),
        (
          '계좌 미연결',
          (f) {
            f.scope = () async => null;
            f.config = () async => const BrokerConfigStatus(
              brokerId: BrokerId.kis,
              isConfigured: false,
            );
          },
          TodayCheck.disconnected,
        ),
      ]) {
    testWidgets('$name 시 개별 기록을 조회하지 않는다', (tester) async {
      final f = _Fixture();
      change(f);
      await f.start(tester);
      expect(f.reasons, [check]);
      expect([f.journalReads, f.snapshotReads, f.comparisons], [0, 0, 0]);
    });
  }

  for (final field in [
    'broker',
    'config',
    'scope',
    'journal',
    'halt',
    'snapshot',
    'prices',
  ]) {
    testWidgets('$field 갱신 중과 실패 후 이전 값을 재사용하지 않는다', (tester) async {
      final f = _Fixture()..orders = () async => [_order];
      await f.start(tester);
      expect(f.reasons, [TodayCheck.awaitingReceipt]);
      final gate = Completer<Never>();
      final c = f.providers;
      switch (field) {
        case 'broker':
          f.broker = () => gate.future;
          c.invalidate(confirmedBrokerProvider);
        case 'config':
          f.config = () => gate.future;
          c.invalidate(activeBrokerConfigStatusProvider);
        case 'scope':
          f.scope = () => gate.future;
          c.invalidate(orderAccountScopeProvider);
        case 'journal':
          f.orders = () => gate.future;
          c.invalidate(trackedOrdersProvider);
        case 'halt':
          f.halt = () => gate.future;
          c.invalidate(haltTrippedProvider);
        case 'snapshot':
          f.snapshot = () => gate.future;
          c.invalidate(accountSnapshotProvider);
        case 'prices':
          f.health = () => gate.future;
          c.invalidate(dongpaDataHealthProvider);
      }
      await tester.pump();
      for (final loading in [true, false]) {
        if (!loading) {
          gate.completeError(StateError('do not display'));
          await tester.pump();
        }
        final (inProgress, failed) = switch (field) {
          'journal' => (TodayCheck.journalLoading, TodayCheck.journalFailed),
          'halt' => (TodayCheck.haltUnknown, TodayCheck.haltUnknown),
          'snapshot' => (TodayCheck.fetching, TodayCheck.queryFailed),
          'prices' => (TodayCheck.price, TodayCheck.price),
          _ => (TodayCheck.switching, TodayCheck.identityFailed),
        };
        final check = loading ? inProgress : failed;
        expect(f.reasons, switch (field) {
          'halt' => [check, TodayCheck.awaitingReceipt],
          'prices' => [TodayCheck.awaitingReceipt, check],
          'snapshot' => [
            TodayCheck.awaitingReceipt,
            TodayCheck.comparisonMissing,
            check,
          ],
          _ => [check],
        }, reason: 'loading=$loading');
      }
    });
  }

  testWidgets('조회 후 119.999초까지 유효하고 120초에 인터넷 요청 없이 만료', (tester) async {
    final f = _Fixture();
    await f.start(tester);
    expect(f.reasons, isEmpty);
    const first = Duration(milliseconds: 119999);
    f.now = _instant.add(first);
    await tester.pump(first);
    expect(f.reasons, isEmpty);
    f.now = _instant.add(const Duration(minutes: 2));
    await tester.pump(const Duration(milliseconds: 1));
    expect(f.reasons, [TodayCheck.comparisonMissing, TodayCheck.stale]);
    expect([f.journalReads, f.snapshotReads], [1, 1]);
  });

  for (final (name, snapshot, check) in [
    (
      '미래',
      _snapshot(at: _instant.add(const Duration(microseconds: 1))),
      TodayCheck.futureObservation,
    ),
    ('부분 실패', _snapshot(errors: ['secret']), TodayCheck.queryFailed),
    (
      '검증 누락',
      _snapshot(parts: {AccountQueryPart.pending}),
      TodayCheck.incomplete,
    ),
    ('실전 모의 혼재', _snapshot(environment: 'mock'), TodayCheck.incomplete),
    ('미조회', null, TodayCheck.incomplete),
  ]) {
    testWidgets('$name 결과에서는 대사 결과를 사용하지 않는다', (tester) async {
      final f = _Fixture()..snapshot = () async => snapshot;
      await f.start(tester);
      expect(f.reasons, [TodayCheck.comparisonMissing, check]);
      expect(f.comparisons, 0);
    });
  }

  testWidgets('한 분 안에 도착한 새 조회는 직전 표시 시각보다 늦어도 정상이며 미래 조회는 숨긴다', (
    tester,
  ) async {
    final f = _Fixture();
    f.scope = () async => _mock;
    f.config = () async => const BrokerConfigStatus(
      brokerId: BrokerId.kis,
      isConfigured: true,
      environment: 'mock',
    );
    f.snapshot = () async => _snapshot(environment: 'mock', at: f.now);
    await f.start(
      tester,
      content: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TodayExecutionStatus(onRefresh: () async {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('계좌 조회 완료'), findsOneWidget);
    f.now = f.now.add(const Duration(seconds: 15));
    f.providers.invalidate(accountSnapshotProvider);
    await tester.pumpAndSettle();
    expect(f.reasons, isEmpty);
    expect(find.textContaining('계좌 조회 완료'), findsOneWidget);
    f.snapshot = () async => _snapshot(
      environment: 'mock',
      at: f.now.add(const Duration(seconds: 1)),
    );
    f.providers.invalidate(accountSnapshotProvider);
    await tester.pumpAndSettle();
    expect(f.reasons, [TodayCheck.futureObservation]);
    expect(
      find.textContaining('계좌 조회 시각 확인 필요 · 마지막 정상 조회 미확인'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-open-pending')),
        matching: find.text('확인 필요'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('모의 계좌는 실전 대사를 생략하되 가격일과 누락을 검사한다', (tester) async {
    final f = _Fixture();
    f.config = () async => const BrokerConfigStatus(
      brokerId: BrokerId.kis,
      isConfigured: true,
      environment: 'mock',
    );
    f.scope = () async => _mock;
    f.snapshot = () async => _snapshot(environment: 'mock');
    await f.start(tester);
    expect(f.reasons, isEmpty);
    for (final health in [_health(missing: true), _health(offset: -1)]) {
      f.health = () async => health;
      f.providers.invalidate(dongpaDataHealthProvider);
      await tester.pump();
      expect(f.reasons, [TodayCheck.price]);
    }
    expect(f.comparisons, 0);
  });

  testWidgets('320px 글자 2배와 모션 해제에서 점검 펼침, 계좌 변경과 정상 상태', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final scope = StateProvider<OrderAccountScope>((_) => _live);
    final empty = StateProvider<bool>((_) => false);
    final c = ProviderContainer(
      overrides: [
        accountDisplayProvider.overrideWith(
          (ref) => AccountDisplay(AccountVisibility.live, ref.watch(scope)),
        ),
        todayAttentionProvider.overrideWith(
          (ref) => ref.watch(empty)
              ? []
              : [
                  for (final reason in TodayCheck.values)
                    (reason: reason, count: 3),
                ],
        ),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              textScaler: TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: Scaffold(
              body: SingleChildScrollView(child: TodayAttentionCard()),
            ),
          ),
        ),
      ),
    );
    final more = find.byKey(const ValueKey('today-attention-more'));
    expect(find.text('접수 미확인 · 3건'), findsNothing);
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final reason in TodayCheck.values) {
      expect(
        find.byKey(ValueKey('today-attention-${reason.name}')),
        findsOneWidget,
      );
    }
    expect(find.textContaining('다시 보내지 말고'), findsOneWidget);
    c.read(scope.notifier).state = const OrderAccountScope(
      broker: BrokerId.kis,
      accountId: 'sample-c',
      environment: 'live',
    );
    await tester.pumpAndSettle();
    expect(find.text('접수 미확인 · 3건'), findsNothing);
    c.read(empty.notifier).state = true;
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-attention')), findsNothing);
  });

  testWidgets('상단 이동은 감사 필터와 계좌 섹션을 열고 브로커·주문 저장소를 호출하지 않는다', (tester) async {
    var calls = 0;
    final reason = StateProvider<TodayCheck>((_) => TodayCheck.halted);
    final c = ProviderContainer(
      overrides: [
        accountDisplayProvider.overrideWithValue(
          const AccountDisplay(AccountVisibility.live, _live),
        ),
        todayAttentionProvider.overrideWith(
          (ref) => [(reason: ref.watch(reason), count: 1)],
        ),
        activeBrokerRepositoryProvider.overrideWith((_) async {
          calls++;
          throw StateError('no broker');
        }),
        trackedOrderStoreProvider.overrideWith((_) {
          calls++;
          throw StateError('no writes');
        }),
      ],
    );
    addTearDown(c.dispose);
    final router = GoRouter(
      initialLocation: '/today',
      routes: [
        GoRoute(
          path: '/today',
          builder: (_, _) => const Scaffold(body: TodayAttentionCard()),
        ),
        for (final path in ['/account', '/dashboard', '/settings'])
          GoRoute(
            path: path,
            builder: (_, _) => Scaffold(body: Text(path)),
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    for (final (check, path, section) in [
      (TodayCheck.halted, '/settings', null),
      (TodayCheck.switching, '/settings', null),
      (TodayCheck.journalFailed, '/dashboard?section=orders', null),
      (
        TodayCheck.awaitingReceipt,
        '/dashboard?section=orders&filter=unconfirmed',
        null,
      ),
      (
        TodayCheck.comparisonMismatch,
        '/account',
        AccountSection.reconciliation,
      ),
      (TodayCheck.futureObservation, '/account', AccountSection.summary),
    ]) {
      c.read(reason.notifier).state = check;
      router.go('/today');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('today-attention-open-${check.name}')),
      );
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), path);
      if (section != null) expect(c.read(accountSectionProvider), section);
      if (path == '/settings') {
        expect(
          c.read(settingsFocusProvider),
          check == TodayCheck.halted
              ? SettingsFocus.halt
              : SettingsFocus.connection,
        );
      }
      expect(tester.takeException(), isNull);
    }
    expect(calls, 0);
  });
  testWidgets('상세 화면을 보는 동안 우선순위 카드가 사라져도 복귀하면 하단 탐색을 복원한다', (tester) async {
    final display = StateProvider<bool>((_) => true);
    var requests = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountDisplayProvider.overrideWithValue(
            const AccountDisplay(AccountVisibility.live, _live),
          ),
          orderAccountScopeProvider.overrideWith((_) async => _live),
          todayAttentionProvider.overrideWith(
            (ref) => ref.watch(display)
                ? [(reason: TodayCheck.automation, count: null)]
                : [],
          ),
          dongpaAutomationProvider.overrideWith(
            (_) => DongpaAutomationController(
              OrderExecutionPolicyStore(() async {
                requests++;
                throw StateError('no policy');
              }),
              (_) async {
                requests++;
                throw StateError('no automation');
              },
            ),
          ),
          activeBrokerRepositoryProvider.overrideWith((_) async {
            requests++;
            throw StateError('no broker');
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayAttentionCard())),
      ),
    );
    final c = ProviderScope.containerOf(
      tester.element(find.byType(TodayAttentionCard)),
      listen: false,
    );
    for (final hide in [true, false]) {
      c.read(display.notifier).state = true;
      await tester.pumpAndSettle();
      await tester.tap(find.text('자동 운용 확인'));
      await tester.pumpAndSettle();
      expect(c.read(strategyDetailOpenProvider), isTrue);
      final detail = tester.widget<StrategyDetailScreen>(
        find.byType(StrategyDetailScreen),
      );
      expect(detail.focus, DongpaDetailPanel.automation);
      if (hide) {
        c.read(display.notifier).state = false;
        await tester.pumpAndSettle();
        expect(find.text('자동 운용 확인', skipOffstage: false), findsNothing);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(c.read(strategyDetailOpenProvider), isFalse);
      expect(tester.takeException(), isNull);
      expect(requests, 0);
    }
  });
}
