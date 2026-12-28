import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/data/orders/lifecycle_tracked_broker_repository.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'support/account_scope_fixture.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';
import 'package:trade_bot/presentation/history/order_lifecycle_card.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

TrackedOrder _tracked({
  required OrderPhase phase,
  String? id,
  String? tradingDate,
  String? strategy,
  OrderSide side = OrderSide.buy,
  double price = 40,
  List<PhaseTransition> history = const [],
}) => TrackedOrder(
  id: id ?? 'ord-${phase.name}',
  tradingDate: tradingDate,
  strategyId: strategy,
  phase: phase,
  method: 'LOC',
  side: side,
  qty: 10,
  price: price,
  createdAt: DateTime(2026, 5, 15, 10, 30),
  history: history,
);

Future<void> _pump(
  WidgetTester tester,
  List<TrackedOrder> orders, {
  OrderAuditFailure? auditFailure,
  ReconcileReport? reconcileReport,
  _LegacyStore? legacyStore,
  Map<String, int> reservations = const {},
  String? dongpaDay,
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...accountIdentityFixture(
          clock: () => DateTime(2026, 5, 15),
          scope: liveScope,
        ),
        recentCancellationsProvider.overrideWith((_) async => []),
        if (legacyStore == null)
          legacyOrderReviewProvider.overrideWith((_) async => null),
        orderPlanSourceProvider.overrideWith(
          (ref, id) async => (
            line: const DongpaOperatingLine(
              id: 'buy:20261002',
              side: 'buy',
              qty: 1,
              price: 40,
              method: 'LOC',
            ),
            previousClose: 40.0,
            mode: DongpaMode.safe,
          ),
        ),
        trackedOrdersProvider.overrideWith((ref) async => orders),
        orderCashReservationsProvider.overrideWith((ref) async => reservations),
        orderAuditFailureProvider.overrideWith((ref) => auditFailure),
        lastReconcileReportProvider.overrideWith((ref) => reconcileReport),
        if (legacyStore != null) ...[
          trackedOrderStoreProvider.overrideWithValue(legacyStore),
          legacyOrderReviewProvider.overrideWith(
            (ref) => legacyStore.pendingLegacyReview(),
          ),
        ],
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: OrderLifecycleCard(dongpaDay: dongpaDay),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final reduced in [true, false]) {
    testWidgets('주문 근거 비동기 로딩과 접근성 설정 변경 · 모션 해제 $reduced', (tester) async {
      final dispatcher = tester.platformDispatcher;
      addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
      dispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
        disableAnimations: reduced,
        accessibleNavigation: !reduced,
      );
      await _pump(tester, [_tracked(phase: OrderPhase.filled)]);
      final toggle = find.byKey(const ValueKey('decision-timeline-ord-filled'));
      expect(find.textContaining('회차 분할 매수'), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('회차 분할 매수'), findsOneWidget);
      dispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pumpAndSettle();
      expect(find.textContaining('회차 분할 매수'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.textContaining('회차 분할 매수'), findsNothing);
    });
  }

  testWidgets(
    'daily audit shows only the requested US date and Dongpa strategy',
    (t) async {
      await _pump(t, [
        _tracked(
          id: 'included',
          phase: OrderPhase.filled,
          tradingDate: '20261113',
          strategy: 'dongpa_soxl',
        ),
        _tracked(
          id: 'other-day',
          phase: OrderPhase.filled,
          tradingDate: '20261112',
          strategy: 'dongpa_soxl',
        ),
        _tracked(
          id: 'other-strategy',
          phase: OrderPhase.filled,
          tradingDate: '20261113',
          strategy: 'other',
        ),
      ], dongpaDay: '20261113');
      expect(find.byKey(const ValueKey('included')), findsOneWidget);
      expect(find.byKey(const ValueKey('other-day')), findsNothing);
      expect(find.byKey(const ValueKey('other-strategy')), findsNothing);
      expect(find.textContaining('동파 SOXL 주문 1건'), findsOneWidget);
    },
  );
  testWidgets('주문번호 검색과 다음 열 건이 오래된 주문까지 닿는다', (tester) async {
    await _pump(tester, [
      for (var i = 0; i < 13; i++)
        _tracked(id: 'qa-$i', phase: OrderPhase.filled).attachOrderNo('800$i'),
    ]);
    expect(find.byKey(const ValueKey('qa-12')), findsNothing);
    final more = find.byKey(const ValueKey('audit-show-more'));
    expect(more, findsOneWidget);
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('qa-12')), findsOneWidget);
    final search = find.byKey(const ValueKey('audit-order-search'));
    await tester.ensureVisible(search);
    await tester.enterText(search, '80012');
    await tester.pump();
    expect(find.byKey(const ValueKey('qa-12')), findsOneWidget);
    expect(find.byKey(const ValueKey('qa-1')), findsNothing);
  });
  testWidgets('미체결 예약금과 보수적 차감 기준을 표시한다', (tester) async {
    await _pump(
      tester,
      [_tracked(phase: OrderPhase.submitted)],
      reservations: {'a': 4001, 'b': 5999},
    );
    expect(
      find.byKey(const PageStorageKey('order-cash-reservations')),
      findsOneWidget,
    );
    expect(find.textContaining('USD 100.00'), findsOneWidget);
    await tester.tap(find.textContaining('USD 100.00'));
    await tester.pumpAndSettle();
    expect(find.textContaining('브로커 주문가능금액에서도 차감'), findsOneWidget);
  });
  testWidgets('이전 기록은 자동 선택하지 않고 확인한 항목만 이관한다', (tester) async {
    final store = _LegacyStore();
    await _pump(tester, const [], legacyStore: store);
    expect(find.textContaining('계좌 미확인 이전 주문 1건'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review-legacy-orders')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    expect(store.selected, isNull);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('계좌 대조 완료'));
    await tester.pumpAndSettle();
    expect(store.selected, {'ord-submitted'});
    expect(find.byKey(const ValueKey('review-legacy-orders')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('이전 기록 대조 중 원장 교체 시 이미 선택한 기록과 이관 동작을 버린다', (tester) async {
    final store = _LegacyStore();
    await _pump(tester, const [], legacyStore: store);
    final button = find.byKey(const ValueKey('review-legacy-orders'));
    final c = ProviderScope.containerOf(tester.element(button), listen: false);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    final refreshing = c.refresh(trackedOrdersProvider);
    expect(refreshing.isLoading, isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('계좌 대조 완료'), findsNothing);
    expect(find.textContaining('주문 기록이 변경'), findsOneWidget);
    await tester.tap(find.text('닫기'));
    await tester.pumpAndSettle();
    expect(store.selected, isNull);
  });

  testWidgets('이전 기록 검토 취소는 이관하지 않는다', (tester) async {
    final store = _LegacyStore();
    await _pump(tester, const [], legacyStore: store);
    await tester.tap(find.byKey(const ValueKey('review-legacy-orders')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(store.selected, isNull);
    expect(find.byKey(const ValueKey('review-legacy-orders')), findsOneWidget);
  });
  testWidgets('card is hidden when there are no tracked orders', (
    tester,
  ) async {
    await _pump(tester, const []);
    expect(find.byKey(const ValueKey('order-lifecycle-card')), findsNothing);
    expect(find.text('주문 생명주기'), findsNothing);
  });

  testWidgets('최근 열 건 밖의 접수 미확인 주문도 필터에서 찾는다', (tester) async {
    await _pump(tester, [
      for (var i = 0; i < 11; i++)
        _tracked(id: 'done-$i', phase: OrderPhase.filled),
      _tracked(phase: OrderPhase.submitted),
    ]);
    expect(find.text('결과 확인 중'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '확인 필요'));
    await tester.pumpAndSettle();
    expect(find.text('결과 확인 중'), findsOneWidget);
    expect(find.text('체결'), findsNothing);
  });
  testWidgets('card lists tracked orders with phase badge and transition', (
    tester,
  ) async {
    await _pump(tester, [
      _tracked(
        phase: OrderPhase.filled,
        side: OrderSide.buy,
        history: [
          PhaseTransition(
            from: OrderPhase.draft,
            to: OrderPhase.validated,
            at: DateTime(2026, 5, 15, 10, 30),
          ),
          PhaseTransition(
            from: OrderPhase.validated,
            to: OrderPhase.submitted,
            at: DateTime(2026, 5, 15, 10, 31),
          ),
          PhaseTransition(
            from: OrderPhase.submitted,
            to: OrderPhase.filled,
            at: DateTime(2026, 5, 15, 10, 32),
          ),
        ],
      ),
    ]);

    expect(find.byKey(const ValueKey('order-lifecycle-card')), findsOneWidget);
    expect(find.text('주문 생명주기'), findsOneWidget);
    expect(find.text('체결'), findsOneWidget);
    // 기본은 접힘 — 요약 한 줄만 보인다.
    expect(find.textContaining('3단계 · 총 소요'), findsOneWidget);
    expect(find.textContaining('초안 → 검증 완료'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('decision-timeline-ord-filled')),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('회차 분할 매수 · 안전 모드 · 전일 종가 USD 40.00'),
      findsOneWidget,
    );
    expect(find.textContaining('초안 → 검증 완료'), findsOneWidget);
    expect(find.textContaining('검증 완료 → 제출'), findsOneWidget);
    expect(find.textContaining('제출 → 전량체결'), findsOneWidget);
  });

  testWidgets('대사 판정/결과불명 노트는 경고 톤으로 표시된다', (tester) async {
    await _pump(tester, [
      _tracked(
        phase: OrderPhase.submitted,
        history: [
          PhaseTransition(
            from: OrderPhase.validated,
            to: OrderPhase.submitted,
            at: DateTime(2026, 5, 15, 10, 31, 5),
            note: '[결과불명] 전송 타임아웃',
          ),
        ],
      ),
    ]);

    await tester.tap(
      find.byKey(const ValueKey('decision-timeline-ord-submitted')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('[결과불명] 전송 타임아웃'), findsOneWidget);
  });

  testWidgets('감사 저장 실패는 주문 목록이 없어도 경고를 표시한다', (tester) async {
    await _pump(
      tester,
      const [],
      auditFailure: OrderAuditFailure(
        occurredAt: DateTime(2026, 7, 17),
        orderId: 'ord-123',
        message: 'disk full',
      ),
    );

    expect(
      find.byKey(const ValueKey('order-audit-failure-warning')),
      findsOneWidget,
    );
    expect(find.textContaining('브로커 체결·미체결 내역'), findsOneWidget);
    expect(find.textContaining('ord-123'), findsOneWidget);
  });

  testWidgets('거절 주문에 검증된 시세 없이 재가격을 제안하지 않는다', (tester) async {
    await _pump(tester, [
      _tracked(
        phase: OrderPhase.rejected,
        price: 40,
        history: [
          PhaseTransition(
            from: OrderPhase.submitted,
            to: OrderPhase.rejected,
            at: DateTime(2026, 5, 15, 10, 32),
          ),
        ],
      ),
    ]);

    expect(find.text('거부'), findsOneWidget);
    expect(find.textContaining('재가격 제안'), findsNothing);
    expect(find.textContaining('검증된 재가격 기준 시세가 없습니다'), findsOneWidget);
  });

  testWidgets('재시작 대사 발견(미기록 체결)은 배너로 표면화된다', (tester) async {
    final report = ReconcileReport(
      asOf: DateTime(2026, 7, 24, 9),
      findings: const [
        ReconcileFinding(
          type: ReconcileDeltaType.unknownFill,
          detail: '기록에 없는 체결 — SOXL buy 3주 @30.0. 앱이 제출하지 않은 매매입니다.',
          orderNo: 'B999',
          symbol: 'SOXL',
          ackKey: 'fill:B999',
        ),
      ],
    );
    await _pump(tester, [
      _tracked(phase: OrderPhase.filled),
    ], reconcileReport: report);

    expect(
      find.byKey(const ValueKey('order-reconcile-banner')),
      findsOneWidget,
    );
    expect(find.textContaining('HALT 발동됨'), findsOneWidget);
    expect(find.textContaining('기록에 없는 체결'), findsOneWidget);
  });

  testWidgets('matched만 있는 대사 결과는 배너를 만들지 않는다', (tester) async {
    final report = ReconcileReport(
      asOf: DateTime(2026, 7, 24, 9),
      findings: const [
        ReconcileFinding(
          type: ReconcileDeltaType.matched,
          detail: 'SOXL buy 1주 체결 일치',
        ),
      ],
    );
    await _pump(tester, [
      _tracked(phase: OrderPhase.filled),
    ], reconcileReport: report);

    expect(find.byKey(const ValueKey('order-reconcile-banner')), findsNothing);
  });

  testWidgets('대사 조회 실패는 주의 톤 배너로 표시된다', (tester) async {
    final report = ReconcileReport(
      asOf: DateTime(2026, 7, 24, 9),
      findings: const [],
      queryFailed: true,
    );
    await _pump(tester, [
      _tracked(phase: OrderPhase.filled),
    ], reconcileReport: report);

    expect(find.textContaining('재시작 대사 실패'), findsOneWidget);
  });
}

class _LegacyStore extends TrackedOrderStore {
  Set<String>? selected;
  @override
  Future<LegacyOrderReview?> pendingLegacyReview() async => selected == null
      ? LegacyOrderReview(
          sourceHash: 'test-hash',
          sourcePayload: '[]',
          orders: [_tracked(phase: OrderPhase.submitted)],
        )
      : null;
  @override
  Future<void> confirmLegacyReview(
    LegacyOrderReview review,
    Set<String> selectedIds,
  ) async {
    selected = Set.of(selectedIds);
  }
}
