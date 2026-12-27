import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/lifecycle_tracked_broker_repository.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

class _Broker extends Fake implements BrokerAccountRepository {
  @override
  BrokerId get brokerId => BrokerId.kis;
  int calls = 0;
  int fundingCalls = 0;
  double availableUsd = 100;
  Object? failure;
  Future<void> Function()? beforeReply;
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    fundingCalls++;
    return OrderableAmount(
      currency: 'USD',
      orderableAmountUsd: availableUsd,
      maxOrderableQty: 2,
      exchangeRate: 1300,
    );
  }

  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    calls++;
    await beforeReply?.call();
    if (failure != null) throw failure!;
    return const OrderSubmitResult(orderNo: 'receipt', orderTime: '140000');
  }
}

void main() {
  test('USD 주문 가능 금액은 제출 원금과 같은 센트 기준으로 비교한다', () {
    OrderableAmount offer(
      double amount, {
      String currency = 'USD',
      int qty = 3,
    }) => OrderableAmount(
      currency: currency,
      orderableAmountUsd: amount,
      maxOrderableQty: qty,
      exchangeRate: 1300,
    );
    expect(coversBuy(offer(0.30), '0.10', 3), isTrue);
    expect(coversBuy(offer(0.2999), '0.10', 3), isFalse);
    expect(coversBuy(offer(0.30), '0.101', 3), isFalse);
    expect(coversBuy(offer(0.31), '0.101', 3), isTrue);
    expect(coversBuy(offer(0.31, qty: 2), '0.10', 3), isFalse);
    expect(coversBuy(offer(1, currency: 'KRW'), '0.10', 3), isFalse);
    for (final value in [0.0, -1.0, double.infinity, double.nan, 1e21]) {
      expect(coversBuy(offer(value), '0.10', 3), isFalse);
      expect(quotedOrderCents(value.toString(), 3), isNull);
    }
  });

  sqfliteFfiInit();
  late Directory dir;
  late Database db;
  late SqliteTrackedOrderStore store;
  final now = DateTime.utc(2026, 10, 2, 14);
  final scope = OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'a' * 64,
    environment: 'live',
  );
  TrackedOrder order(String id, {String? receipt}) => TrackedOrder(
    id: id,
    phase: OrderPhase.submitted,
    method: 'LOC',
    side: OrderSide.buy,
    qty: 2,
    price: 40,
    createdAt: now,
    symbol: 'SOXL',
    exchange: 'AMEX',
    strategyId: id,
    orderNo: receipt,
  );
  ManualOrderApproval approval() => ManualOrderApproval(
    symbol: 'SOXL',
    exchange: 'AMEX',
    side: 'buy',
    qty: '2',
    price: '40',
    method: 'LOC',
    approvedAt: now,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('manual_funding');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    store = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => scope,
      database: () async => db,
      legacyPath: () async => '${dir.path}/legacy',
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> prepare(
    String id, {
    ManualOrderApproval? approved,
    int available = 10000,
  }) async => store.prepareApprovedSubmission(
    order(id, receipt: id),
    approved ?? approval(),
    now: now,
    funding: OrderFundingEvidence(
      revision: await store.fundingRevision(),
      availableCents: available,
      maxQty: 10,
    ),
  );

  test(
    'money rounds available down and reservation up without binary drift',
    () {
      expect(orderCashCents('0.29', 100), 2900);
      expect(orderCashCents('1.001', 3), 301);
      expect(availableCashCents(30.03), 3003);
      expect(availableCashCents(1.009), 100);
      for (final value in [double.nan, double.infinity, -1.0]) {
        expect(() => availableCashCents(value), throwsA(isA<BusinessError>()));
      }
    },
  );

  test('expired, future or changed terms cannot consume an approval', () async {
    for (final time in [
      now.subtract(const Duration(seconds: 1)),
      now.add(ManualOrderApproval.validity),
    ]) {
      await expectLater(
        store.prepareApprovedSubmission(order('a'), approval(), now: time),
        throwsA(isA<BusinessError>()),
      );
    }
    final changed = ManualOrderApproval(
      symbol: 'TQQQ',
      exchange: 'AMEX',
      side: 'buy',
      qty: '2',
      price: '40',
      approvedAt: now,
    );
    await expectLater(
      prepare('a', approved: changed),
      throwsA(isA<BusinessError>()),
    );
    expect(await db.query('order_approvals'), isEmpty);
  });

  test(
    'journal failure rolls back already inserted approval and reservation',
    () async {
      await db.execute(
        "CREATE TRIGGER fail_journal BEFORE INSERT ON order_journal BEGIN SELECT RAISE(ABORT, 'disk'); END",
      );
      await expectLater(prepare('a'), throwsA(anything));
      expect(await db.query('order_approvals'), isEmpty);
      expect(await db.query('order_cash_reservations'), isEmpty);
      expect(await store.fundingRevision(), 0);
    },
  );

  test(
    'reusing an approval never creates a second intent, even after restart',
    () async {
      final accepted = approval();
      await prepare('a', approved: accepted);
      await db.close();
      db = await AppDatabase.open(
        path: '${dir.path}/db',
        factory: databaseFactoryFfi,
      );
      await expectLater(
        prepare('b', approved: accepted, available: 100000),
        throwsA(anything),
      );
      expect(await store.load(), hasLength(1));
      expect(
        (await db.query('order_cash_reservations')).single['amount_cents'],
        8000,
      );
    },
  );

  test(
    'only full fill plus fresh cash query releases earlier reservation',
    () async {
      await prepare('a');
      final before = await store.fundingRevision();
      await store.updateOrder(
        (await store.load()).single.transition(OrderPhase.partiallyFilled, now),
      );
      await expectLater(prepare('b'), throwsA(isA<BusinessError>()));
      await store.updateOrder(
        (await store.load()).single.transition(OrderPhase.filled, now),
      );
      await expectLater(
        store.prepareApprovedSubmission(
          order('b'),
          approval(),
          now: now,
          funding: OrderFundingEvidence(
            revision: before,
            availableCents: 10000,
            maxQty: 10,
          ),
        ),
        throwsA(isA<BusinessError>()),
      );
      await prepare('b');
      final reservations = await db.query(
        'order_cash_reservations',
        orderBy: 'order_id',
      );
      expect(reservations.map((r) => r['released']).toList(), [1, 0]);
    },
  );

  test(
    'backup restores reservations as held and invalidates in-flight cash evidence',
    () async {
      await prepare('a');
      final snapshot = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(snapshot);
      final revision = await store.fundingRevision();
      await OrderJournalBackup.restore(db, snapshot);
      expect(await store.fundingRevision(), greaterThan(revision));
      expect(await db.query('order_approvals'), hasLength(1));
      expect((await db.query('order_cash_reservations')).single['released'], 0);
      final broken = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;
      (broken['reservations'] as List).single['amount_cents'] = 1;
      expect(() => OrderJournalBackup.validate(broken), throwsA(anything));
    },
  );

  test('one account reservation does not consume another account cash', () async {
    await prepare('a');
    final other = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => OrderAccountScope(
        broker: BrokerId.kis,
        accountId: 'b' * 64,
        environment: 'live',
      ),
      database: () async => db,
      legacyPath: () async => '${dir.path}/legacy',
    );
    await other.prepareApprovedSubmission(
      order('b'),
      approval(),
      now: now,
      funding: OrderFundingEvidence(
        revision: await other.fundingRevision(),
        availableCents: 8000,
        maxQty: 2,
      ),
    );
    expect(await db.query('order_cash_reservations'), hasLength(2));
  });

  test(
    'eight concurrent strategies cannot reuse one broker cash observation',
    () async {
      final revision = await store.fundingRevision();
      final results = await Future.wait(
        List.generate(8, (i) async {
          try {
            await store.prepareApprovedSubmission(
              order('$i', receipt: '$i'),
              approval(),
              now: now,
              funding: OrderFundingEvidence(
                revision: revision,
                availableCents: 10000,
                maxQty: 2,
              ),
            );
            return true;
          } on BusinessError {
            return false;
          }
        }),
      );
      expect(results.where((r) => r), hasLength(1));
      expect(await db.query('order_approvals'), hasLength(1));
    },
  );

  test(
    'RP locked cash blocks live buy before send, fresh redeemed cash permits a newly approved buy',
    () async {
      final broker = _Broker()..availableUsd = 0;
      final repo = LifecycleTrackedBrokerRepository(
        inner: broker,
        store: store,
        strategyId: 'dongpa_soxl',
        clock: () => now,
        requireManualApproval: true,
      );
      await expectLater(
        repo.submitApprovedOrder(approval()),
        throwsA(isA<BusinessError>()),
      );
      expect(broker.calls, 0);
      expect(await db.query('order_approvals'), isEmpty);
      expect(await db.query('order_cash_reservations'), isEmpty);
      broker.availableUsd = 100;
      expect((await repo.submitApprovedOrder(approval())).orderNo, 'receipt');
      expect(broker.fundingCalls, 2);
      expect(broker.calls, 1);
    },
  );
  test(
    'zero USD cash does not prevent a separately approved sell or require a funding inquiry',
    () async {
      final broker = _Broker()..availableUsd = 0;
      final repo = LifecycleTrackedBrokerRepository(
        inner: broker,
        store: store,
        strategyId: 'dongpa_soxl',
        clock: () => now,
        requireManualApproval: true,
      );
      final sell = ManualOrderApproval(
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'sell',
        qty: '2',
        price: '40',
        method: 'LOC',
        approvedAt: now,
      );
      expect((await repo.submitApprovedOrder(sell)).orderNo, 'receipt');
      expect(broker.calls, 1);
      expect(broker.fundingCalls, 0);
      expect(await db.query('order_cash_reservations'), isEmpty);
    },
  );

  test('승인 저장 뒤 전송 직전 앱 세션이 끊어지면 주문을 종료하고 예약금을 돌려준다', () async {
    var interrupted = false;
    final broker = _Broker();
    final repo = LifecycleTrackedBrokerRepository(
      inner: broker,
      store: store,
      strategyId: 'dongpa_soxl',
      clock: () => now,
      requireManualApproval: true,
      beforeSubmit: () async {
        if ((await db.query('order_approvals')).isNotEmpty) interrupted = true;
      },
    );
    final review = ManualOrderApproval(
      symbol: 'SOXL',
      exchange: 'AMEX',
      side: 'buy',
      qty: '2',
      price: '40',
      approvedAt: now,
      verifySession: () {
        if (interrupted) throw const BusinessError('검토 중단');
      },
    );
    expect(review.toJson(), isNot(contains('verifySession')));
    await expectLater(
      repo.submitApprovedOrder(review),
      throwsA(isA<BusinessError>()),
    );
    expect(interrupted, isTrue);
    expect(broker.calls, 0);
    expect((await store.load()).single.phase, OrderPhase.rejected);
    expect((await db.query('order_cash_reservations')).single['released'], 1);
  });

  test(
    'live path requires approval and persists it before contacting broker',
    () async {
      final broker = _Broker();
      broker.beforeReply = () async {
        expect(await db.query('order_approvals'), hasLength(1));
        expect(
          (await db.query('order_cash_reservations')).single['released'],
          0,
        );
        expect((await store.load()).single.orderNo, isNull);
      };
      final repo = LifecycleTrackedBrokerRepository(
        inner: broker,
        store: store,
        strategyId: 'dongpa_soxl',
        clock: () => now,
        requireManualApproval: true,
      );
      await expectLater(
        repo.submitOrder(
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          qty: '2',
          price: '40',
        ),
        throwsA(isA<BusinessError>()),
      );
      expect(broker.calls, 0);
      expect((await repo.submitApprovedOrder(approval())).orderNo, 'receipt');
      expect(
        (await store.load()).single.history.any(
          (e) => e.note?.contains('[수동승인]') ?? false,
        ),
        true,
      );
    },
  );

  test(
    'broker rejection releases cash; unknown response retains cash',
    () async {
      for (final error in [
        const KisApiError('rejected'),
        const KisOrderResultUnknownError(),
      ]) {
        final broker = _Broker()..failure = error;
        final repo = LifecycleTrackedBrokerRepository(
          inner: broker,
          store: store,
          strategyId: 'dongpa_soxl',
          clock: () => now,
          requireManualApproval: true,
        );
        await expectLater(
          repo.submitApprovedOrder(approval()),
          throwsA(same(error)),
        );
        final latest = (await store.load()).singleWhere(
          (o) => error is KisApiError
              ? o.phase == OrderPhase.rejected
              : o.phase == OrderPhase.submitted,
        );
        final row = (await db.query(
          'order_cash_reservations',
          where: 'order_id = ?',
          whereArgs: [latest.id],
        )).single;
        expect(row['released'], error is KisApiError ? 1 : 0);
      }
    },
  );

  test(
    'accepted broker order remains successful if local receipt write fails',
    () async {
      final broker = _Broker();
      broker.beforeReply = () async {
        await db.execute(
          "CREATE TRIGGER fail_receipt BEFORE UPDATE ON order_journal BEGIN SELECT RAISE(ABORT, 'disk'); END",
        );
      };
      var warning = false;
      final repo = LifecycleTrackedBrokerRepository(
        inner: broker,
        store: store,
        strategyId: 'dongpa_soxl',
        clock: () => now,
        requireManualApproval: true,
        onAuditFailure: (_) => warning = true,
      );
      expect((await repo.submitApprovedOrder(approval())).orderNo, 'receipt');
      expect(warning, true);
      expect((await store.load()).single.orderNo, isNull);
      expect((await db.query('order_cash_reservations')).single['released'], 0);
      await expectLater(
        repo.submitApprovedOrder(approval()),
        throwsA(isA<BusinessError>()),
      );
      expect(broker.calls, 1);
    },
  );

  test('approval, intent and cash reservation roll back together', () async {
    await db.execute(
      "CREATE TRIGGER fail_reserve BEFORE INSERT ON order_cash_reservations BEGIN SELECT RAISE(ABORT, 'disk'); END",
    );
    final revision = await store.fundingRevision();
    await expectLater(
      store.prepareApprovedSubmission(
        order('a'),
        approval(),
        now: now,
        funding: OrderFundingEvidence(
          revision: revision,
          availableCents: 10000,
          maxQty: 10,
        ),
      ),
      throwsA(anything),
    );
    expect(await store.load(), isEmpty);
    expect(await db.query('order_approvals'), isEmpty);
    expect(await db.query('order_cash_reservations'), isEmpty);
  });

  test('two strategies cannot spend the same cash query', () async {
    final revision = await store.fundingRevision();
    await store.prepareApprovedSubmission(
      order('a', receipt: 'A'),
      approval(),
      now: now,
      funding: OrderFundingEvidence(
        revision: revision,
        availableCents: 10000,
        maxQty: 10,
      ),
    );
    await expectLater(
      store.prepareApprovedSubmission(
        order('b'),
        approval(),
        now: now,
        funding: OrderFundingEvidence(
          revision: revision,
          availableCents: 10000,
          maxQty: 10,
        ),
      ),
      throwsA(isA<BusinessError>()),
    );
    await expectLater(
      store.prepareApprovedSubmission(
        order('b'),
        approval(),
        now: now,
        funding: OrderFundingEvidence(
          revision: await store.fundingRevision(),
          availableCents: 10000,
          maxQty: 10,
        ),
      ),
      throwsA(isA<BusinessError>()),
    );
    expect(await store.load(), hasLength(1));
  });
}
