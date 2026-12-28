import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/orders/lifecycle_tracked_broker_repository.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/presentation/history/order_lifecycle_card.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

import 'support/account_scope_fixture.dart';

final _now = DateTime.utc(2026, 12, 28, 6);
TrackedOrder _item(
  int i, {
  OrderPhase phase = OrderPhase.filled,
  bool reservation = false,
  bool sell = false,
  String? number,
  String prefix = 'test',
  String method = 'LOC',
  double price = 40,
}) => TrackedOrder(
  id: '$prefix-$i',
  phase: phase,
  method: method,
  side: sell ? OrderSide.sell : OrderSide.buy,
  qty: 4,
  price: price,
  createdAt: _now,
  orderNo: number ?? 'N$i',
  tradingDate: '20261224',
  strategyId: 'dongpa_soxl',
  symbol: 'SOXL',
  exchange: 'AMEX',
  isReservation: reservation,
  reservationReceiptNo: reservation ? 'R$i' : null,
  reservationReceiptDate: reservation ? '20261223' : null,
);
final _rows = [
  for (var i = 1; i <= 106; i++) _item(i),
  _item(107, phase: OrderPhase.partiallyFilled, reservation: true, sell: true),
  _item(108, phase: OrderPhase.expired, sell: true),
  _item(109, phase: OrderPhase.rejected, reservation: true),
  _item(110, phase: OrderPhase.submitted, number: '    '),
];
const _search = ValueKey('audit-order-search');
Future<void> _pump(
  WidgetTester t, {
  List<TrackedOrder>? orders,
  Override? ledger,
  Override? scope,
  Override? legacy,
  Override? config,
  Override? plans,
  Override? cash,
  Override? cancels,
  OrderLifecycleCard card = const OrderLifecycleCard(showEmpty: true),
  bool warning = false,
  double width = 600,
  double scale = 1,
}) async {
  await t.binding.setSurfaceSize(Size(width, 1200));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
        config ??
            activeBrokerConfigStatusProvider.overrideWith(
              (_) async => const BrokerConfigStatus(
                brokerId: BrokerId.kis,
                isConfigured: true,
                environment: 'real',
              ),
            ),
        scope ?? orderAccountScopeProvider.overrideWith((_) async => liveScope),
        ledger ??
            trackedOrdersProvider.overrideWith((_) async => orders ?? _rows),
        legacy ?? legacyOrderReviewProvider.overrideWith((_) async => null),
        plans ?? orderPlanSourceProvider.overrideWith((_, _) async => null),
        cash ??
            orderCashReservationsProvider.overrideWith(
              (_) async => warning ? {'x': 4300} : {},
            ),
        orderAuditFailureProvider.overrideWith(
          (_) => warning
              ? OrderAuditFailure(
                  occurredAt: _now,
                  orderId: 'warning',
                  message: 'private',
                )
              : null,
        ),
        cancels ??
            recentCancellationsProvider.overrideWith(
              (_) async => warning
                  ? [
                      {
                        'trade_date': '20261222',
                        'symbol': 'SOXL',
                        'exchange': 'AMEX',
                        'quantity': 3,
                        'order_no': 'CAN-1',
                        'receipt': null,
                      },
                    ]
                  : [],
            ),
        activeBrokerRepositoryProvider.overrideWith((_) async => null),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: SingleChildScrollView(child: card)),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Finder _chip(String label) => find.widgetWithText(ChoiceChip, label);

void main() {
  testWidgets(
    'MOC and unverified prices do not look like zero-dollar executions',
    (t) async {
      await _pump(
        t,
        orders: [
          _item(
            1,
            method: 'MOC',
            price: 0,
            sell: true,
            phase: OrderPhase.submitted,
          ),
          _item(2, price: 0),
        ],
      );
      expect(find.text('4주 · 체결가 미정'), findsOneWidget);
      expect(find.text('4주 · 단가 미확인'), findsOneWidget);
      expect(find.textContaining(r'@ $0.00'), findsNothing);
    },
  );
  for (final fail in [true, false]) {
    testWidgets(
      'revoked display suppresses old journal and stale clipboard callback during config reload, error=$fail',
      (t) async {
        final copied = <String>[];
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final next = Completer<BrokerConfigStatus>();
        var reads = 0;
        await _pump(
          t,
          orders: [_item(7)],
          warning: true,
          config: activeBrokerConfigStatusProvider.overrideWith(
            (_) async => ++reads == 1
                ? const BrokerConfigStatus(
                    brokerId: BrokerId.kis,
                    isConfigured: true,
                    environment: 'real',
                  )
                : next.future,
          ),
        );
        final finder = find.widgetWithText(TextButton, '주문번호 N7');
        final c = ProviderScope.containerOf(t.element(finder), listen: false);
        final tap = t.widget<TextButton>(finder).onPressed!;
        tap();
        await t.pump();
        expect(copied, ['N7']);
        final configSub = c.listen(activeBrokerConfigStatusProvider, (_, _) {});
        addTearDown(configSub.close);
        await t.pumpAndSettle();
        final waiting = c.refresh(activeBrokerConfigStatusProvider);
        expect(waiting.isLoading && waiting.hasValue, isTrue);
        tap();
        await t.pump();
        expect(copied, ['N7']);
        expect(find.byKey(_search), findsNothing);
        expect(find.byIcon(Icons.copy_outlined), findsNothing);
        expect(find.textContaining('최근 취소 요청'), findsNothing);
        expect(find.textContaining('원금 예약'), findsNothing);
        expect(find.textContaining('주문 감사기록 저장에 실패'), findsNothing);
        if (fail) {
          next.completeError(StateError('private identity'));
        } else {
          next.complete(
            const BrokerConfigStatus(
              brokerId: BrokerId.kiwoom,
              isConfigured: true,
              environment: 'real',
            ),
          );
        }
        await t.pumpAndSettle();
        tap();
        await t.pump();
        expect(copied, ['N7']);
        expect(find.byIcon(Icons.copy_outlined), findsNothing);
        expect(find.textContaining('private identity'), findsNothing);
      },
    );
  }

  testWidgets(
    'older journal and cancel errors clear during retry and do not reappear on success',
    (t) async {
      final next = Completer<void>();
      var ledger = 0, cancels = 0;
      await _pump(
        t,
        ledger: trackedOrdersProvider.overrideWith((_) async {
          if (++ledger == 1) throw StateError('private ledger');
          await next.future;
          return [_item(42)];
        }),
        cancels: recentCancellationsProvider.overrideWith((_) async {
          if (++cancels == 1) throw StateError('private cancel');
          await next.future;
          return [];
        }),
      );
      final error = find.byKey(const ValueKey('order-journal-load-error'));
      final failedCancel = find.textContaining('취소 요청 기록을 읽지 못했습니다.');
      expect(error, findsOneWidget);
      expect(failedCancel, findsOneWidget);
      final c = ProviderScope.containerOf(t.element(error), listen: false);
      final retry = c.refresh(trackedOrdersProvider);
      final retryCancel = c.refresh(recentCancellationsProvider);
      expect(
        retry.isLoading &&
            retry.hasError &&
            retryCancel.isLoading &&
            retryCancel.hasError,
        isTrue,
      );
      await t.pumpAndSettle();
      expect(find.text('계좌 주문 기록 조회 중…'), findsOneWidget);
      expect(error, findsNothing);
      expect(failedCancel, findsNothing);
      next.complete();
      await t.pumpAndSettle();
      expect(find.text('주문번호 N42'), findsOneWidget);
      expect(error, findsNothing);
      expect(failedCancel, findsNothing);
    },
  );

  testWidgets(
    'independently refreshed source, reservation and cancellation data never retain previous rows or private errors',
    (t) async {
      final pending = Completer<void>();
      var reads = 0, checks = 0, summaries = 0;
      await _pump(
        t,
        orders: [_item(1)],
        plans: orderPlanSourceProvider.overrideWith((_, _) async {
          if (++reads == 1) return null;
          await pending.future;
          throw StateError('private plan');
        }),
        cash: orderCashReservationsProvider.overrideWith((_) async {
          if (++checks == 1) return {'one': 11000};
          await pending.future;
          throw StateError('private reserve');
        }),
        cancels: recentCancellationsProvider.overrideWith((_) async {
          if (++summaries == 1) {
            return [
              {
                'trade_date': '20261222',
                'symbol': 'SOXL',
                'exchange': 'AMEX',
                'quantity': 3,
                'order_no': 'CAN-1',
                'receipt': null,
              },
            ];
          }
          await pending.future;
          throw StateError('private cancellation');
        }),
      );
      await _tap(t, find.byKey(const ValueKey('decision-timeline-test-1')));
      final c = ProviderScope.containerOf(
        t.element(find.byKey(_search)),
        listen: false,
      );
      expect(find.textContaining('USD 110.00'), findsOneWidget);
      expect(find.textContaining('최근 취소 요청 1건'), findsOneWidget);
      expect(find.text('연결된 원장 계획 없음'), findsOneWidget);
      final oldCash = c.refresh(orderCashReservationsProvider);
      final oldPlan = c.refresh(orderPlanSourceProvider('test-1'));
      final oldCancels = c.refresh(recentCancellationsProvider);
      expect(
        [oldCash, oldPlan, oldCancels].every((s) => s.hasValue && s.isLoading),
        isTrue,
      );
      await t.pump();
      expect(find.textContaining('USD 110.00'), findsNothing);
      expect(find.textContaining('최근 취소 요청 1건'), findsNothing);
      expect(find.text('연결된 원장 계획 없음'), findsNothing);
      expect(find.text('주문 근거 조회 중…'), findsOneWidget);
      pending.complete();
      await t.pumpAndSettle();
      expect(find.textContaining('private'), findsNothing);
      expect(find.textContaining('매수 예약금을 읽지 못했습니다'), findsOneWidget);
      expect(find.textContaining('취소 요청 기록을 읽지 못했습니다'), findsOneWidget);
      expect(find.text('저장된 주문 근거 조회 실패'), findsOneWidget);
      expect(find.text('주문번호 N1'), findsOneWidget);
    },
  );

  testWidgets(
    'a single missing target cannot fall back to the entire journal',
    (t) async {
      await _pump(
        t,
        card: const OrderLifecycleCard(
          orderId: 'unknown-target',
          showEmpty: true,
        ),
      );
      expect(find.byKey(_search), findsNothing);
      expect(find.byKey(const ValueKey('test-1')), findsNothing);
      expect(find.textContaining('해당 주문을 찾을 수 없습니다'), findsOneWidget);
    },
  );

  testWidgets(
    'combine review, reservation, side and token search then reset; warnings stay independent',
    (t) async {
      await _pump(t, warning: true);
      expect(find.textContaining('원장 전체 110건 · 결과 110건'), findsOneWidget);
      await _tap(t, _chip('확인 필요'));
      expect(find.textContaining('결과 4건'), findsOneWidget);
      expect(find.byKey(const ValueKey('test-107')), findsOneWidget);
      expect(find.textContaining('남은 수량과 추가 체결'), findsOneWidget);
      await _tap(t, _chip('매도만'));
      expect(find.textContaining('결과 2건'), findsOneWidget);
      await _tap(t, _chip('예약 주문'));
      expect(find.textContaining('결과 1건'), findsOneWidget);
      await t.enterText(find.byKey(_search), '  sOXL  동파 loc 2026-12-24  R107');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('test-107')), findsOneWidget);
      await t.enterText(find.byKey(_search), 'NOTHING');
      await t.pumpAndSettle();
      expect(find.textContaining('결과 0건'), findsOneWidget);
      expect(find.textContaining('주문 감사기록 저장에 실패했습니다'), findsOneWidget);
      expect(find.textContaining('최근 취소 요청 1건'), findsOneWidget);
      expect(find.textContaining('매수 원금 예약 1건'), findsOneWidget);
      await _tap(t, find.text('검색·필터 초기화'));
      expect(find.byKey(const ValueKey('test-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('test-11')), findsNothing);
      expect(find.textContaining('원장 전체 110건 · 결과 110건'), findsOneWidget);
      expect(
        t.widget<TextField>(find.byKey(_search)).controller!.text,
        isEmpty,
      );
    },
  );

  testWidgets(
    'retained journal and active clipboard capability disappear on reload and failure',
    (t) async {
      final next = Completer<List<TrackedOrder>>();
      var calls = 0;
      await _pump(
        t,
        ledger: trackedOrdersProvider.overrideWith(
          (_) async => ++calls == 1 ? [_item(7)] : next.future,
        ),
      );
      final copy = find.text('주문번호 N7');
      await _tap(t, find.byKey(const ValueKey('decision-timeline-test-7')));
      expect(find.text('연결된 원장 계획 없음'), findsOneWidget);
      final c = ProviderScope.containerOf(t.element(copy), listen: false);
      final pending = c.refresh(trackedOrdersProvider);
      expect(pending.isLoading && pending.hasValue, isTrue);
      await t.pump();
      expect(copy, findsNothing);
      expect(find.byIcon(Icons.copy_outlined), findsNothing);
      expect(find.byKey(_search), findsNothing);
      expect(find.text('연결된 원장 계획 없음'), findsNothing);
      expect(find.text('계좌 주문 기록 조회 중…'), findsOneWidget);
      next.completeError(StateError('private'));
      await t.pumpAndSettle();
      expect(copy, findsNothing);
      expect(
        find.byKey(const ValueKey('order-journal-load-error')),
        findsOneWidget,
      );
      expect(find.textContaining('private'), findsNothing);
      expect(find.textContaining('실전 주문 기록이 없습니다'), findsNothing);
    },
  );

  testWidgets(
    'same-broker switch hides old scopes immediately and clears pagination, expansion and filters',
    (t) async {
      final next = Completer<OrderAccountScope?>();
      var loads = 0;
      await _pump(
        t,
        scope: orderAccountScopeProvider.overrideWith(
          (_) async => ++loads == 1 ? liveScope : next.future,
        ),
        ledger: trackedOrdersProvider.overrideWith((ref) async {
          final scope = await ref.watch(orderAccountScopeProvider.future);
          return [
            for (var i = 0; i < 35; i++)
              _item(i, number: '${scope!.accountId}-$i'),
          ];
        }),
      );
      await t.enterText(find.byKey(_search), 'fixture');
      await t.pumpAndSettle();
      await _tap(t, _chip('매수만'));
      await _tap(t, find.byKey(const ValueKey('audit-show-more')));
      await _tap(t, find.byKey(const ValueKey('decision-timeline-test-11')));
      expect(find.text('연결된 원장 계획 없음'), findsOneWidget);
      final c = ProviderScope.containerOf(
        t.element(find.byKey(_search)),
        listen: false,
      );
      final waiting = c.refresh(orderAccountScopeProvider);
      expect(waiting.isLoading && waiting.hasValue, isTrue);
      await t.pump();
      expect(find.textContaining('fixture'), findsNothing);
      next.complete(
        OrderAccountScope(
          broker: liveScope.broker,
          environment: 'live',
          accountId: 'second',
        ),
      );
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byKey(_search)).controller!.text,
        isEmpty,
      );
      expect(t.widget<ChoiceChip>(_chip('매수만')).selected, isFalse);
      expect(find.text('주문번호 second-0'), findsOneWidget);
      expect(find.byKey(const ValueKey('test-11')), findsNothing);
      await _tap(t, find.byKey(const ValueKey('audit-show-more')));
      expect(find.text('연결된 원장 계획 없음'), findsNothing);
    },
  );

  testWidgets('direct notice keeps its two requested rows only', (t) async {
    await _pump(
      t,
      card: const OrderLifecycleCard(noticeOrders: ['test-110', 'test-99']),
    );
    expect(find.text('알림의 주문 2 / 2건'), findsOneWidget);
    expect(find.byKey(_search), findsNothing);
    expect(find.byKey(const ValueKey('test-99')), findsOneWidget);
    expect(find.byKey(const ValueKey('test-110')), findsOneWidget);
    expect(find.byKey(const ValueKey('test-1')), findsNothing);
    expect(find.byIcon(Icons.copy_outlined), findsOneWidget);
  });

  testWidgets(
    'direct unconfirmed recognizes whitespace and avoids copying it at narrow width',
    (t) async {
      await _pump(
        t,
        card: const OrderLifecycleCard(initialUnconfirmed: true),
        width: 320,
        scale: 2,
      );
      expect(find.byKey(const ValueKey('test-110')), findsOneWidget);
      expect(find.byKey(const ValueKey('test-109')), findsNothing);
      expect(find.byIcon(Icons.copy_outlined), findsNothing);
      expect(find.textContaining('주문번호가 확인되지 않았습니다'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
