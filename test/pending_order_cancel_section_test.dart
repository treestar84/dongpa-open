import 'package:timezone/data/latest.dart' as zones;
import 'support/account_scope_fixture.dart';
// 미체결 주문 취소 섹션 위젯 테스트(2026-07-26, 전략 통제 요소 감사에서 발견한
// 격차 보완 — 돌파·bond_sgov는 취소 UI가 없었음). 심볼 필터링, 빈 목록,
// 취소 확인/취소, 성공/실패 메시지, 심볼 중복 경고 문구를 검증한다.
import 'package:flutter/material.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/presentation/operations/pending_order_cancel_section.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

class _FakeRepo implements BrokerAccountRepository {
  _FakeRepo({
    this.shouldThrow = false,
    this.unknown = false,
    this.isMock = true,
  });
  final bool unknown;
  List<PendingOrder> latest = const [_soxlOrder, _soxlOrder2, _sgovOrder];

  final bool shouldThrow;
  int cancelCount = 0;
  String? lastCanceledOrderNo;

  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  final bool isMock;
  @override
  String get accountNo => 'FAKE';
  @override
  Future<AccountBalance> getBalance() async => throw UnimplementedError();
  @override
  Future<List<PendingOrder>> getPendingOrders() async => latest;
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => const [];
  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async => throw UnimplementedError();
  @override
  Future<double> getUsdKrwRate() async => 1300;
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async => throw UnimplementedError();
  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async => throw UnimplementedError();

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    cancelCount++;
    lastCanceledOrderNo = orderNo;
    if (unknown) throw const UnconfirmedOrderError();
    if (shouldThrow) throw const KisApiError('명시적 거절');
    return CancelResult(cancelOrderNo: 'C-$orderNo', originalOrderNo: orderNo);
  }
}

AccountSnapshot _snapshotWithPendingOrders(
  List<PendingOrder> orders, {
  _FakeRepo? source,
}) {
  return AccountSnapshot(
    environment: 'mock',
    fetchedAt: DateTime.utc(2026, 11, 16, 17),
    scopeKey: mockScope.key,
    sourceToken: source == null ? null : accountSourceToken(source),
    balance: const AccountBalance(
      cashUsd: 10000,
      totalEvalUsd: 0,
      unrealizedPnlUsd: 0,
      positions: [],
    ),
    pendingOrders: orders,
    filledOrders: const [],
  );
}

const _soxlOrder = PendingOrder(
  orderNo: 'O-1',
  symbol: 'SOXL',
  exchange: 'NASD',
  side: 'buy',
  qty: '10',
  remainingQty: '10',
  price: 40.5,
  orderTime: '09:31:00',
);

const _soxlOrder2 = PendingOrder(
  orderNo: 'O-3',
  symbol: 'SOXL',
  exchange: 'NASD',
  side: 'sell',
  qty: '2',
  remainingQty: '2',
  price: 41.0,
  orderTime: '09:33:00',
);

const _sgovOrder = PendingOrder(
  orderNo: 'O-2',
  symbol: 'SGOV',
  exchange: 'NASD',
  side: 'sell',
  qty: '5',
  remainingQty: '5',
  price: 100.2,
  orderTime: '09:32:00',
);

Future<void> _pumpSection(
  WidgetTester tester, {
  required List<PendingOrder> pendingOrders,
  String symbol = 'SOXL',
  String? strategyId,
  Set<String>? confirmedOrderNos,
  String? ambiguousSymbolNote,
  BrokerAccountRepository? repo,
  List<Override> overrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...overrides,
        accountSnapshotProvider.overrideWith(
          (ref) async => _snapshotWithPendingOrders(pendingOrders),
        ),
        activeBrokerRepositoryProvider.overrideWith(
          (ref) async => repo ?? _FakeRepo(),
        ),
        if (strategyId != null)
          strategyTrackedOrderNosProvider(
            strategyId,
          ).overrideWith((ref) async => confirmedOrderNos ?? const {}),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PendingOrderCancelSection(
              symbol: symbol,
              strategyId: strategyId,
              ambiguousSymbolNote: ambiguousSymbolNote,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(zones.initializeTimeZones);
  testWidgets(
    'restored cancellation reads the receipt and current remaining quantity without dispatch',
    (t) async {
      const order = PendingOrder(
        orderNo: 'reused',
        tradingDate: '20261113',
        exchange: 'NASD',
        symbol: 'SOXL',
        side: 'buy',
        qty: '10',
        remainingQty: '3',
        price: 40.5,
        orderTime: '12:10',
      );
      final repo = _FakeRepo(isMock: false)..latest = [order];
      await _pumpSection(
        t,
        pendingOrders: [order],
        repo: repo,
        overrides: [
          cancelAttemptProvider.overrideWith(
            (ref, key) async =>
                key.date == '20261113' && key.orderNo == 'reused'
                ? {'receipt': 'saved-receipt'}
                : null,
          ),
        ],
      );
      await t.tap(find.text('취소 결과 확인'));
      await t.pumpAndSettle();
      expect(find.text('취소 접수번호 saved-receipt'), findsOneWidget);
      expect(find.text('현재 미체결 3주'), findsOneWidget);
      expect(repo.cancelCount, 0);
    },
  );
  testWidgets(
    'account cancellation requires the exact original and confirms its remaining quantity',
    (t) async {
      const pending = PendingOrder(
        orderNo: 'O-1',
        symbol: 'SOXL',
        exchange: 'NASD',
        side: 'buy',
        qty: '10',
        remainingQty: '4',
        price: 40.5,
        orderTime: '10:40',
        tradingDate: '20261116',
      );
      TrackedOrder tracked(String day) => TrackedOrder(
        id: 'app-order',
        orderNo: 'O-1',
        symbol: 'SOXL',
        exchange: 'NASD',
        phase: OrderPhase.partiallyFilled,
        method: 'LIMIT',
        side: OrderSide.buy,
        qty: 10,
        price: 40.5,
        createdAt: DateTime.utc(2026, 11, 16),
        tradingDate: day,
      );
      final repo = _FakeRepo();
      for (final day in ['20261113', '20261116']) {
        await t.pumpWidget(
          ProviderScope(
            key: ValueKey(day),
            overrides: [
              ...accountIdentityFixture(
                clock: () => DateTime.utc(2026, 11, 16, 17),
              ),
              accountSnapshotProvider.overrideWith(
                (_) async =>
                    _snapshotWithPendingOrders([pending], source: repo),
              ),
              trackedOrdersProvider.overrideWith((_) async => [tracked(day)]),
              activeBrokerRepositoryProvider.overrideWith((_) async => repo),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: PendingOrderCancelSection.forAccount(pending),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final action = find.text('이 주문 취소 검토');
        if (day != pending.tradingDate) {
          expect(action, findsNothing);
          expect(find.textContaining('원주문 대조 필요'), findsOneWidget);
          continue;
        }
        await t.tap(action);
        await t.pumpAndSettle();
        expect(find.textContaining('잔여 4주'), findsOneWidget);
        await t.tap(find.text('닫기'));
        await t.pumpAndSettle();
      }
      expect(repo.cancelCount, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('미체결이 없으면 "미체결 없음"을 보여준다', (tester) async {
    await _pumpSection(tester, pendingOrders: const []);

    expect(find.text('미체결 없음'), findsOneWidget);
  });

  testWidgets('심볼로 필터링해 일치하는 주문만 보여준다', (tester) async {
    await _pumpSection(
      tester,
      pendingOrders: const [_soxlOrder, _sgovOrder],
      symbol: 'SOXL',
    );

    expect(find.textContaining('주문번호 O-1'), findsOneWidget);
    expect(find.textContaining('주문번호 O-2'), findsNothing);
  });

  testWidgets('취소 탭 → 닫기를 누르면 취소 API가 호출되지 않는다', (tester) async {
    final repo = _FakeRepo();
    await _pumpSection(tester, pendingOrders: const [_soxlOrder], repo: repo);

    await tester.tap(
      find.byKey(const ValueKey('pending-order-cancel-SOXL-O-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('닫기'));
    await tester.pumpAndSettle();

    expect(repo.cancelCount, 0);
  });

  testWidgets('취소 탭 → 취소 제출을 누르면 API가 호출되고 성공 메시지가 뜬다', (tester) async {
    final repo = _FakeRepo();
    await _pumpSection(tester, pendingOrders: const [_soxlOrder], repo: repo);

    await tester.tap(
      find.byKey(const ValueKey('pending-order-cancel-SOXL-O-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소 제출'));
    await tester.pumpAndSettle();

    expect(repo.cancelCount, 1);
    expect(repo.lastCanceledOrderNo, 'O-1');
    expect(find.textContaining('취소 요청 접수'), findsOneWidget);
  });

  testWidgets(
    'a timed-out cancellation can be checked repeatedly without resending',
    (t) async {
      final repo = _FakeRepo(unknown: true);
      await _pumpSection(t, pendingOrders: const [_soxlOrder], repo: repo);
      await t.tap(find.byKey(const ValueKey('pending-order-cancel-SOXL-O-1')));
      await t.pumpAndSettle();
      await t.tap(find.text('취소 제출'));
      await t.pumpAndSettle();
      await t.tap(find.text('취소 결과 확인'));
      await t.pumpAndSettle();
      expect(find.text('현재 미체결 10주'), findsOneWidget);
      expect(find.text('취소 접수번호 미확인'), findsOneWidget);
      repo.latest = [];
      await t.tap(find.text('다시 조회'));
      await t.pumpAndSettle();
      expect(find.textContaining('미체결 목록에 없습니다'), findsOneWidget);
      expect(repo.cancelCount, 1);
    },
  );

  testWidgets('취소 API가 실패하면 실패 메시지를 보여준다', (tester) async {
    final repo = _FakeRepo(shouldThrow: true);
    await _pumpSection(tester, pendingOrders: const [_soxlOrder], repo: repo);

    await tester.tap(
      find.byKey(const ValueKey('pending-order-cancel-SOXL-O-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소 제출'));
    await tester.pumpAndSettle();

    expect(find.textContaining('취소 실패'), findsOneWidget);
  });

  testWidgets('심볼 중복 경고 문구가 카드와 확인 다이얼로그 양쪽에 표시된다', (tester) async {
    await _pumpSection(
      tester,
      pendingOrders: const [_soxlOrder],
      ambiguousSymbolNote: '동파도 SOXL을 매매합니다 — 확인하세요.',
    );

    // strategyId 없이 호출하면 전부 미확인 취급이라 카드에 이미 경고가 뜬다.
    expect(find.textContaining('동파도 SOXL을 매매합니다'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('pending-order-cancel-SOXL-O-1')),
    );
    await tester.pumpAndSettle();

    // 다이얼로그에도 다시 표시되어(카드 1 + 다이얼로그 1) 총 2건이 된다.
    expect(find.textContaining('동파도 SOXL을 매매합니다'), findsNWidgets(2));
  });

  group('strategyId 기반 확인됨/미확인 분리', () {
    testWidgets('추적된 orderNo와 일치하면 "확인됨" 배지가 뜨고 경고 문구는 없다', (tester) async {
      await _pumpSection(
        tester,
        pendingOrders: const [_soxlOrder],
        strategyId: 'breakout_soxl',
        confirmedOrderNos: const {'O-1'},
        ambiguousSymbolNote: '동파도 SOXL을 매매합니다 — 확인하세요.',
      );

      expect(find.text('확인됨'), findsOneWidget);
      expect(find.textContaining('동파도 SOXL을 매매합니다'), findsNothing);
    });

    testWidgets('추적된 게 없으면(빈 집합) 전부 미확인으로 취급해 경고와 함께 보여준다', (tester) async {
      await _pumpSection(
        tester,
        pendingOrders: const [_soxlOrder],
        strategyId: 'breakout_soxl',
        confirmedOrderNos: const {},
        ambiguousSymbolNote: '동파도 SOXL을 매매합니다 — 확인하세요.',
      );

      expect(find.text('확인됨'), findsNothing);
      expect(find.textContaining('동파도 SOXL을 매매합니다'), findsOneWidget);
      expect(find.textContaining('주문번호 O-1'), findsOneWidget);
    });

    testWidgets('일부만 확인되면 확인된 것과 미확인을 함께 보여준다', (tester) async {
      await _pumpSection(
        tester,
        pendingOrders: const [_soxlOrder, _soxlOrder2],
        strategyId: 'breakout_soxl',
        confirmedOrderNos: const {'O-1'},
        ambiguousSymbolNote: '동파도 SOXL을 매매합니다 — 확인하세요.',
      );

      expect(find.text('확인됨'), findsOneWidget);
      expect(find.textContaining('주문번호 O-1'), findsOneWidget);
      expect(find.textContaining('주문번호 O-3'), findsOneWidget);
      expect(find.textContaining('동파도 SOXL을 매매합니다'), findsOneWidget);
    });

    testWidgets('확인된 주문은 취소 확인 다이얼로그에 경고 문구가 없다', (tester) async {
      await _pumpSection(
        tester,
        pendingOrders: const [_soxlOrder],
        strategyId: 'breakout_soxl',
        confirmedOrderNos: const {'O-1'},
        ambiguousSymbolNote: '동파도 SOXL을 매매합니다 — 확인하세요.',
      );

      await tester.tap(
        find.byKey(const ValueKey('pending-order-cancel-SOXL-O-1')),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('동파도 SOXL을 매매합니다'), findsNothing);
    });
  });
}
