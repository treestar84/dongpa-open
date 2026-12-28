import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/providers/account_read_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

import 'support/account_scope_fixture.dart';

final _stamp = DateTime.utc(2026, 12, 28, 3);
AccountSnapshot _snapshot({
  String? key,
  bool partial = false,
  String environment = 'mock',
  DateTime? fetched,
}) => AccountSnapshot(
  environment: environment,
  scopeKey: key,
  fetchedAt: fetched ?? _stamp,
  verifiedParts: partial ? const {AccountQueryPart.balance} : null,
  balance: const AccountBalance(
    cashUsd: 213,
    totalEvalUsd: 12,
    unrealizedPnlUsd: 0,
    positions: [],
  ),
  pendingOrders: const [],
  filledOrders: const [],
);

void main() {
  final current = _snapshot(key: mockScope.key);
  for (final (name, snapshot, status) in [
    ('same identity', current, AccountReadStatus.current),
    ('no identity', _snapshot(), AccountReadStatus.unavailable),
    (
      'different account',
      _snapshot(key: 'kis:mock:other'),
      AccountReadStatus.unavailable,
    ),
    (
      'broker changed',
      _snapshot(key: 'kiwoom:mock:fixture'),
      AccountReadStatus.unavailable,
    ),
    (
      'environment changed',
      _snapshot(key: mockScope.key, environment: 'real'),
      AccountReadStatus.unavailable,
    ),
    (
      'partial',
      _snapshot(key: mockScope.key, partial: true),
      AccountReadStatus.partial,
    ),
    (
      'future',
      _snapshot(
        key: mockScope.key,
        fetched: _stamp.add(const Duration(microseconds: 1)),
      ),
      AccountReadStatus.future,
    ),
    (
      'expired',
      _snapshot(
        key: mockScope.key,
        fetched: _stamp.subtract(const Duration(minutes: 2)),
      ),
      AccountReadStatus.expired,
    ),
  ]) {
    test('scope, full response and clock gate $name', () async {
      final c = ProviderContainer(
        overrides: [
          ...accountIdentityFixture(clock: () => _stamp),
          accountSnapshotProvider.overrideWith((_) async => snapshot),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(accountReadProvider, (_, _) {});
      expect(sub.read().snapshot, isNull);
      await c.pump();
      expect(sub.read().status, status);
      final hidden =
          status == AccountReadStatus.future ||
          status == AccountReadStatus.unavailable;
      expect(sub.read().snapshot, hidden ? isNull : same(snapshot));
      expect(
        sub.read().isCurrent(snapshot, _stamp),
        status == AccountReadStatus.current,
      );
      expect(
        sub.read().isCurrent(_snapshot(key: mockScope.key), _stamp),
        isFalse,
      );
      expect(
        sub.read().isCurrent(snapshot, _stamp.add(const Duration(minutes: 2))),
        isFalse,
      );
      expect(
        sub.read().isCurrent(
          snapshot,
          _stamp.subtract(const Duration(seconds: 1)),
        ),
        isFalse,
      );
    });
  }

  test(
    'same broker scope rotation hides retained balance on loading, error and completion',
    () async {
      final next = Completer<OrderAccountScope?>();
      var n = 0;
      final c = ProviderContainer(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          activeBrokerConfigStatusProvider.overrideWith(
            (_) async => const BrokerConfigStatus(
              brokerId: BrokerId.kis,
              isConfigured: true,
              environment: 'mock',
              accountMask: '****8888',
            ),
          ),
          orderAccountScopeProvider.overrideWith(
            (_) async => switch (++n) {
              1 => mockScope,
              2 => next.future,
              _ => const OrderAccountScope(
                broker: BrokerId.kis,
                accountId: 'changed',
                environment: 'mock',
              ),
            },
          ),
          orderClockProvider.overrideWithValue(() => _stamp),
          accountSnapshotProvider.overrideWith((_) async => current),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(accountReadProvider, (_, _) {});
      await c.pump();
      expect(sub.read().current, isTrue);
      c.invalidate(orderAccountScopeProvider);
      expect(c.read(orderAccountScopeProvider).hasValue, isTrue);
      expect(sub.read().status, AccountReadStatus.loading);
      expect(sub.read().snapshot, isNull);
      next.completeError(StateError('private'));
      await c.pump();
      expect(sub.read().status, AccountReadStatus.unavailable);
      expect(sub.read().snapshot, isNull);
      c.invalidate(orderAccountScopeProvider);
      await c.pump();
      expect(sub.read().snapshot, isNull);
    },
  );

  testWidgets(
    'refresh with retained previous data hides the entire account until success',
    (tester) async {
      var reads = 0;
      final next = Completer<AccountSnapshot?>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(clock: () => _stamp),
            unknownOrderResolutionProvider.overrideWith((_) async {}),
            accountSnapshotProvider.overrideWith(
              (_) async => ++reads == 1 ? current : next.future,
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: AccountTab())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('계좌 잔고'), findsOneWidget);
      await tester.tap(find.byTooltip('계좌 다시 조회'));
      await tester.pump();
      expect(find.text('계좌 잔고'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      next.completeError(StateError('private details'));
      await tester.pumpAndSettle();
      expect(find.textContaining('private details'), findsNothing);
      expect(find.text('계좌 잔고'), findsNothing);
      expect(find.text('계좌 다시 조회'), findsOneWidget);
      expect(reads, 2);
    },
  );

  testWidgets(
    'clock advanced 100s while suspended leaves at most 20s on resume',
    (tester) async {
      var now = _stamp;
      var reads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(clock: () => now),
            unknownOrderResolutionProvider.overrideWith((_) async {}),
            accountSnapshotProvider.overrideWith((_) async {
              reads++;
              return current;
            }),
          ],
          child: const MaterialApp(home: Scaffold(body: AccountTab())),
        ),
      );
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = _stamp.add(const Duration(seconds: 100));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('오래된 조회'), findsNothing);
      now = _stamp.add(const Duration(seconds: 121));
      await tester.pump(const Duration(seconds: 21));
      await tester.pumpAndSettle();
      expect(find.textContaining('오래된 조회'), findsOneWidget);
      expect(reads, 1);
    },
  );

  for (final resume in [false, true]) {
    testWidgets('expiry without a network refresh, resume=$resume', (
      tester,
    ) async {
      var now = _stamp;
      var requests = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(clock: () => now),
            unknownOrderResolutionProvider.overrideWith((_) async {}),
            accountSnapshotProvider.overrideWith((_) async {
              requests++;
              return current;
            }),
          ],
          child: const MaterialApp(home: Scaffold(body: AccountTab())),
        ),
      );
      await tester.pumpAndSettle();
      now = _stamp.add(const Duration(seconds: 119));
      if (!resume) await tester.pump(const Duration(seconds: 119));
      expect(find.textContaining('오래된 조회'), findsNothing);
      now = _stamp.add(const Duration(minutes: 2));
      if (resume) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      } else {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('오래된 조회'), findsOneWidget);
      expect(find.text('계좌 잔고'), findsOneWidget);
      expect(requests, 1);
    });
  }
}
