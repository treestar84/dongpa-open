import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/broker/broker_dispatch.dart';
import 'package:trade_bot/data/orders/order_cancellation.dart';
import 'package:trade_bot/data/orders/cancellation_journal.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/presentation/operations/pending_order_cancel_section.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

import 'support/account_scope_fixture.dart';

final _stamp = DateTime.utc(2026, 12, 28, 17);
PendingOrder _pending({
  String? day = '20261228',
  String remaining = '4',
  String time = '094500',
  String number = 'P88',
  String qty = '10',
  String side = 'buy',
  double price = 40,
}) => PendingOrder(
  symbol: 'SOXL',
  exchange: 'AMEX',
  qty: qty,
  remainingQty: remaining,
  price: price,
  orderTime: time,
  orderNo: number,
  tradingDate: day,
  side: side,
);
TrackedOrder _order({
  String id = 'owner',
  String method = 'LOC',
  String? day = '20261228',
  double price = 40,
  OrderPhase phase = OrderPhase.partiallyFilled,
}) => TrackedOrder(
  id: id,
  method: method,
  phase: phase,
  createdAt: _stamp,
  orderNo: 'P88',
  symbol: 'SOXL',
  exchange: 'AMEX',
  side: OrderSide.buy,
  tradingDate: day,
  qty: 10,
  price: price,
);

class _Broker extends Fake implements BrokerAccountRepository {
  List<PendingOrder> rows = [_pending(remaining: '2')];
  int lookups = 0;
  final sent = <String>[];
  Completer<void>? wait;
  bool unknown = false;
  void Function()? onAuth;
  bool rejected = false;
  @override
  bool isMock = false;
  @override
  String accountNo = '12345678';
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    lookups++;
    if (wait != null) await wait!.future;
    return rows;
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    onAuth?.call();
    await BrokerDispatch.currentCheck?.call();
    sent.add(qty);
    if (rejected) throw const BusinessError('rejected');
    if (unknown) throw const NetworkError('private cancellation response');
    return CancelResult(cancelOrderNo: 'confirmed', originalOrderNo: orderNo);
  }
}

class _Journal extends Fake implements CancellationJournal {
  int claims = 0, releases = 0, acknowledged = 0;
  Map<String, Object?>? record;
  bool fail = false;
  Object? acknowledgeError;
  Object? releaseError;
  @override
  Future<Map<String, Object?>?> find(CancelOrderKey key) async {
    if (fail) throw StateError('private database');
    return record;
  }

  @override
  Future<void> claim(PendingOrder order, int qty, DateTime at) async {
    claims++;
    record = {'receipt': null};
  }

  @override
  Future<void> release(PendingOrder order) async {
    releases++;
    if (releaseError != null) throw releaseError!;
    record = null;
  }

  @override
  Future<void> acknowledge(PendingOrder order, String receipt) async {
    acknowledged++;
    if (acknowledgeError != null) throw acknowledgeError!;
    record = {'receipt': receipt};
  }
}

class _Store extends Fake implements TrackedOrderStore {
  List<TrackedOrder> rows = [_order()];
  @override
  Future<List<TrackedOrder>> load() async => rows;
}

class _Case {
  final broker = _Broker();
  final store = _Store();
  final journal = _Journal();
  PendingOrder target = _pending();
  late List<PendingOrder> rows = [target];
  late _Broker origin = broker;
  DateTime now = _stamp;
  bool partial = false, foreign = false, failed = false;
  Completer<void>? updating;
  late ProviderContainer c;
  Future<void> pump(
    WidgetTester t, {
    bool mock = false,
    bool remount = false,
  }) async {
    final scope = mock ? mockScope : liveScope;
    if (mock) broker.isMock = true;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountIdentityFixture(clock: () => now, scope: scope),
          cancellationJournalProvider.overrideWithValue(journal),
          trackedOrderStoreProvider.overrideWithValue(store),
          trackedOrdersProvider.overrideWith((_) async {
            if (updating != null) await updating!.future;
            if (failed) throw StateError('private ledger');
            return store.rows;
          }),
          activeBrokerRepositoryProvider.overrideWith((_) async => origin),
          accountSnapshotProvider.overrideWith(
            (_) async => AccountSnapshot(
              scopeKey: foreign ? 'kis:live:other' : scope.key,
              sourceToken: accountSourceToken(broker),
              environment: mock ? 'mock' : 'real',
              fetchedAt: _stamp,
              balance: const AccountBalance(
                cashUsd: 10,
                totalEvalUsd: 0,
                unrealizedPnlUsd: 0,
                positions: [],
              ),
              pendingOrders: rows,
              filledOrders: const [],
              verifiedParts: partial ? {AccountQueryPart.pending} : null,
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: mock || remount
                ? Consumer(
                    builder: (_, ref, _) {
                      final latest = ref
                          .watch(accountSnapshotProvider)
                          .asData
                          ?.value;
                      if (latest == null) return const SizedBox.shrink();
                      return PendingOrderCancelSection.forAccount(
                        latest.pendingOrders.single,
                        key: ObjectKey(latest),
                      );
                    },
                  )
                : PendingOrderCancelSection.forAccount(target),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    c = ProviderScope.containerOf(
      t.element(find.byType(PendingOrderCancelSection)),
      listen: false,
    );
  }

  void expectNoDispatch({int lookups = 0}) {
    expect(broker.lookups, lookups);
    expect(broker.sent, isEmpty);
    expect(journal.claims, 0);
  }

  Future<void> open(WidgetTester t) async {
    await t.tap(find.text('이 주문 취소 검토'));
    await t.pumpAndSettle();
    expect(find.text('주문번호 P88'), findsOneWidget);
    expect(find.textContaining('잔여 4주'), findsOneWidget);
    expect(find.textContaining('12345678'), findsNothing);
    expectNoDispatch();
  }

  Future<void> submit(WidgetTester t) async {
    await t.tap(find.text('취소 제출'));
    await t.pumpAndSettle();
  }
}

void main() {
  setUpAll(zones.initializeTimeZones);
  for (final adapter in [false, true]) {
    test(
      'mock revoked at ${adapter ? "adapter" : "preflight"} leaves no published attempt and allows a fresh review',
      () async {
        final store = _Store();
        var active = true;
        var results = 0;
        final service = OrderCancellationService(
          store,
          () => _stamp,
          onSessionChange: () => results++,
        );
        final repo = _Broker()..isMock = true;
        if (adapter) {
          repo.onAuth = () => active = false;
        } else {
          repo.rows = [];
        }
        final order = _pending();
        Future<CancelResult> request() => service.cancel(
          origin: repo,
          original: order,
          expectedOrderId: 'owner',
          isCurrent: () => active,
          isAttemptCurrent: () =>
              service.sessionAttempt(repo, cancelOrderKey(order)) == null,
        );
        await expectLater(request(), throwsA(isA<BusinessError>()));
        expect(service.sessionAttempt(repo, cancelOrderKey(order)), isNull);
        expect(repo.sent, isEmpty);
        expect(results, 0);
        active = true;
        repo.onAuth = null;
        repo.rows = [_pending(remaining: '2')];
        await request();
        expect(
          service.sessionAttempt(repo, cancelOrderKey(order))?.receipt,
          'confirmed',
        );
        expect(repo.sent, ['2']);
        expect(results, 1);
      },
    );
  }
  for (final unknown in [false, true]) {
    testWidgets(
      'mock cancellation survives account widget replacement and refresh · unknown=$unknown',
      (t) async {
        final x = _Case();
        x.broker.unknown = unknown;
        await x.pump(t, mock: true);
        await x.open(t);
        await x.submit(t);
        expect(x.broker.sent, ['2']);
        expect(x.journal.claims, 0);
        x.rows = [_pending(remaining: '2')];
        x.c.invalidate(accountSnapshotProvider);
        await t.pumpAndSettle();
        expect(find.text('이 주문 취소 검토'), findsNothing);
        expect(find.text('취소 결과 확인'), findsOneWidget);
        await t.tap(find.text('취소 결과 확인'));
        await t.pumpAndSettle();
        expect(
          find.text(unknown ? '취소 접수번호 미확인' : '취소 접수번호 confirmed'),
          findsOneWidget,
        );
        expect(find.text('현재 미체결 2주'), findsOneWidget);
        await t.tap(find.text('다시 조회'));
        await t.pumpAndSettle();
        expect(x.broker.sent, ['2']);
        expect(x.journal.claims, 0);
        expect(x.broker.lookups, 3);
        final service = x.c.read(orderCancellationProvider);
        final key = cancelOrderKey(x.target);
        expect(service.sessionAttempt(x.broker, key), isNotNull);
        final other = _Broker()
          ..isMock = true
          ..accountNo = 'other';
        expect(service.sessionAttempt(other, key), isNull);
        expect(service.sessionAttempt(_Broker(), key), isNull);
        expect(
          service.sessionAttempt(
            x.broker,
            cancelOrderKey(_pending(day: '20261224')),
          ),
          isNull,
        );
        await expectLater(
          service.cancel(
            origin: x.broker,
            original: x.target,
            isCurrent: () => true,
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(x.broker.lookups, 3);
        expect(x.broker.sent, ['2']);
        x.origin = other;
        x.c.invalidate(activeBrokerRepositoryProvider);
        await t.pumpAndSettle();
        expect(find.text('조회할 계좌를 다시 확인하세요.'), findsOneWidget);
        expect(find.textContaining('취소 접수번호'), findsNothing);
        await t.tap(find.text('닫기'));
        await t.pumpAndSettle();
        expect(find.text('취소 제출'), findsNothing);
      },
    );
  }
  testWidgets('MOC review never presents zero as a known execution price', (
    t,
  ) async {
    final x = _Case()..target = _pending(price: 0);
    x.store.rows = [_order(price: 0, method: 'MOC')];
    await x.pump(t);
    await x.open(t);
    expect(find.textContaining('단가 미확인'), findsOneWidget);
    expect(find.textContaining(r'$0.0'), findsNothing);
    x.expectNoDispatch();
  });
  for (final (description, change) in <(String, void Function(_Case))>[
    (
      'same wire target another day',
      (x) => x.rows.add(_pending(day: '20261224')),
    ),
    (
      'same wire target another side',
      (x) => x.rows.add(_pending(side: 'sell')),
    ),
    ('same number missing date', (x) => x.rows.add(_pending(day: null))),
    ('equivalent but different object', (x) => x.rows = [_pending()]),
    (
      'duplicate active owner',
      (x) => x.store.rows.add(_order(id: 'other', day: '20261224')),
    ),
    ('inferred trading date', (x) => x.store.rows = [_order(day: null)]),
    ('price change', (x) => x.store.rows = [_order(price: 39)]),
    (
      'only terminal order',
      (x) => x.store.rows = [_order(phase: OrderPhase.filled)],
    ),
    ('partial account', (x) => x.partial = true),
    ('scope mismatch', (x) => x.foreign = true),
    ('mismatched origin instance', (x) => x.origin = _Broker()),
    ('different environment', (x) => x.broker.isMock = true),
    (
      'future observation',
      (x) => x.now = _stamp.subtract(const Duration(seconds: 1)),
    ),
    (
      'expired observation',
      (x) => x.now = _stamp.add(const Duration(seconds: 120)),
    ),
    ('failed ledger', (x) => x.failed = true),
    ('uncertain prior claim', (x) => x.journal.record = {'receipt': null}),
    (
      'prior cancellation receipt',
      (x) => x.journal.record = {'receipt': 'earlier'},
    ),
    ('unavailable cancellation store', (x) => x.journal.fail = true),
  ]) {
    testWidgets('no new review · $description', (t) async {
      final x = _Case();
      change(x);
      await x.pump(t);
      expect(find.text('이 주문 취소 검토'), findsNothing);
      expect(find.text('취소 제출'), findsNothing);
      expect(find.textContaining('private'), findsNothing);
      x.expectNoDispatch();
    });
  }

  for (final source in [
    'scope',
    'broker',
    'journal',
    'snapshot',
    'attempt',
    'expired',
  ]) {
    testWidgets('dialog revokes approval after $source replacement or expiry', (
      t,
    ) async {
      final x = _Case();
      await x.pump(t);
      await x.open(t);
      switch (source) {
        case 'scope':
          x.c.invalidate(orderAccountScopeProvider);
        case 'broker':
          x.c.invalidate(activeBrokerRepositoryProvider);
        case 'journal':
          x.c.invalidate(trackedOrdersProvider);
        case 'snapshot':
          x.c.invalidate(accountSnapshotProvider);
        case 'attempt':
          x.c.invalidate(cancelAttemptProvider(cancelOrderKey(x.target)));
        case 'expired':
          x.now = _stamp.add(const Duration(seconds: 120));
          await t.pump(const Duration(seconds: 120));
      }
      await t.pumpAndSettle();
      expect(find.text('취소 제출'), findsNothing);
      expect(find.text('주문번호 P88'), findsNothing);
      expect(find.textContaining('기록이 바뀌었습니다'), findsOneWidget);
      await t.tap(find.text('닫기'));
      await t.pumpAndSettle();
      x.expectNoDispatch();
    });
  }

  testWidgets(
    'retained prior async data cannot be acted on or leaked while refreshing',
    (t) async {
      final x = _Case();
      await x.pump(t);
      expect(find.text('이 주문 취소 검토'), findsOneWidget);
      x.updating = Completer<void>();
      final current = x.c.refresh(trackedOrdersProvider);
      expect(current.isLoading && current.hasValue, isTrue);
      await t.pumpAndSettle();
      expect(find.text('이 주문 취소 검토'), findsNothing);
      x.failed = true;
      x.updating!.complete();
      await t.pumpAndSettle();
      expect(find.text('이 주문 취소 검토'), findsNothing);
      x.expectNoDispatch();
    },
  );

  testWidgets(
    'clock expiry just before a tap cannot reuse an active-looking approval',
    (t) async {
      final x = _Case();
      await x.pump(t);
      await x.open(t);
      x.now = _stamp.add(const Duration(seconds: 120));
      await x.submit(t);
      x.expectNoDispatch();
    },
  );
  for (final change in [
    'owner',
    'attempt',
    'expiry',
    'broker',
    'snapshot',
    'duplicate',
  ]) {
    testWidgets('no claim after a changed $change during the broker refresh', (
      t,
    ) async {
      final x = _Case();
      await x.pump(t);
      await x.open(t);
      x.broker.wait = Completer<void>();
      await t.tap(find.text('취소 제출'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(x.broker.lookups, 1);
      switch (change) {
        case 'owner':
          x.store.rows = [_order(id: 'other')];
        case 'attempt':
          x.c.invalidate(cancelAttemptProvider(cancelOrderKey(x.target)));
        case 'expiry':
          x.now = _stamp.add(const Duration(seconds: 120));
        case 'broker':
          x.origin = _Broker();
          x.c.invalidate(activeBrokerRepositoryProvider);
        case 'snapshot':
          x.c.invalidate(accountSnapshotProvider);
        case 'duplicate':
          x.broker.rows.add(_pending(day: '20261224'));
      }
      await t.pump();
      x.broker.wait!.complete();
      await t.pumpAndSettle();
      x.expectNoDispatch(lookups: 1);
    });
  }
  testWidgets(
    'a refused cancellation with a failed release is not described as accepted',
    (t) async {
      final x = _Case();
      x.broker.rejected = true;
      x.journal.releaseError = const StorageError('private database');
      await x.pump(t, remount: true);
      await x.open(t);
      await x.submit(t);
      expect(x.broker.sent, ['2']);
      expect(
        [x.journal.claims, x.journal.releases, x.journal.acknowledged],
        [1, 1, 0],
      );
      x.c.invalidate(accountSnapshotProvider);
      await t.pumpAndSettle();
      expect(find.text('이 주문 취소 검토'), findsNothing);
      await t.tap(find.text('취소 결과 확인'));
      await t.pumpAndSettle();
      expect(find.textContaining('기기 기록 해제 미확인'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(x.broker.sent, ['2']);
    },
  );
  for (final error in [
    const StorageError('private acknowledgement'),
    Exception('private acknowledgement'),
  ]) {
    testWidgets(
      'confirmed receipt with storage failure survives replacement and does not leak across accounts · ${error.runtimeType}',
      (t) async {
        final x = _Case();
        x.journal.acknowledgeError = error;
        await x.pump(t, remount: true);
        await x.open(t);
        await x.submit(t);
        expect(x.broker.sent, ['2']);
        expect(
          [x.journal.claims, x.journal.releases, x.journal.acknowledged],
          [1, 0, 1],
        );
        expect(x.journal.record, {'receipt': null});
        if (error is StorageError) {
          // An UPDATE affecting no rows may mean the claim has disappeared.
          x.journal.record = null;
          x.c.invalidate(cancelAttemptProvider);
        }
        x.rows = [_pending(remaining: '2')];
        x.c.invalidate(accountSnapshotProvider);
        await t.pumpAndSettle();
        expect(find.text('이 주문 취소 검토'), findsNothing);
        await t.tap(find.text('취소 결과 확인'));
        await t.pumpAndSettle();
        expect(find.text('취소 접수번호 confirmed'), findsOneWidget);
        expect(find.textContaining('기기 저장 미확인'), findsOneWidget);
        expect(find.textContaining('private'), findsNothing);
        x.journal.record = {'receipt': 'persisted'};
        await t.tap(find.text('다시 조회'));
        await t.pumpAndSettle();
        expect(find.text('취소 접수번호 persisted'), findsOneWidget);
        expect(find.textContaining('기기 저장 미확인'), findsNothing);
        expect(x.broker.sent, ['2']);
        x.origin = _Broker()..accountNo = 'another';
        x.c.invalidate(activeBrokerRepositoryProvider);
        await t.pumpAndSettle();
        expect(find.textContaining('취소 접수번호'), findsNothing);
        expect(find.textContaining('기기 저장 미확인'), findsNothing);
        x.c.invalidate(orderCancellationProvider);
        x.origin = x.broker;
        x.c.invalidate(activeBrokerRepositoryProvider);
        await t.pumpAndSettle();
        expect(find.text('취소 접수번호 persisted'), findsOneWidget);
        expect(find.text('이 주문 취소 검토'), findsNothing);
        expect(x.broker.sent, ['2']);
      },
    );
  }

  for (final unknown in [true, false]) {
    testWidgets(
      'rechecked residual dispatches once, retains outcome across provider invalidation · unknown=$unknown',
      (t) async {
        final x = _Case();
        x.broker.unknown = unknown;
        x.store.rows.add(
          _order(id: 'old', day: '20261223', phase: OrderPhase.filled),
        );
        await x.pump(t);
        await x.open(t);
        await x.submit(t);
        expect(x.broker.sent, ['2']);
        expect(
          [x.journal.claims, x.journal.releases, x.journal.acknowledged],
          [1, 0, unknown ? 0 : 1],
        );
        expect(find.text('이 주문 취소 검토'), findsNothing);
        expect(find.text('취소 결과 확인'), findsOneWidget);
        expect(find.textContaining('private'), findsNothing);
        await t.tap(find.text('취소 결과 확인'));
        await t.pumpAndSettle();
        expect(find.text('현재 미체결 2주'), findsOneWidget);
        expect(
          find.text(unknown ? '취소 접수번호 미확인' : '취소 접수번호 confirmed'),
          findsOneWidget,
        );
        expect(x.broker.sent, ['2']);
      },
    );
  }
}
