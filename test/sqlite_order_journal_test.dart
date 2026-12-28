import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/orders/cancellation_journal.dart';
import 'package:trade_bot/data/orders/order_cancellation.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/data/backup/backup_service.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

OrderAccountScope scope(
  String letter, {
  String environment = 'live',
  BrokerId broker = BrokerId.kis,
}) => OrderAccountScope(
  broker: broker,
  accountId: letter * 64,
  environment: environment,
);

TrackedOrder order(
  String id, {
  int qty = 2,
  String? orderNo,
  String strategy = 'dongpa_soxl',
}) => TrackedOrder(
  id: id,
  phase: OrderPhase.submitted,
  method: 'LOC',
  side: OrderSide.buy,
  qty: qty,
  price: 40,
  createdAt: DateTime(2026, 10, 2, 10),
  symbol: 'SOXL',
  exchange: 'AMEX',
  strategyId: strategy,
  orderNo: orderNo,
);

class _CancelBroker extends Fake implements BrokerAccountRepository {
  final bool loseResponse;
  _CancelBroker({this.loseResponse = false});
  @override
  bool get isMock => false;
  @override
  String get accountNo => 'fixture';
  @override
  BrokerId get brokerId => BrokerId.kis;
  int calls = 0;
  void Function()? afterQuery;
  void Function()? afterDispatch;
  static PendingOrder pending(String remaining) => PendingOrder(
    orderNo: '71',
    symbol: 'SOXL',
    exchange: 'AMEX',
    side: 'buy',
    qty: '8',
    remainingQty: remaining,
    price: 40,
    orderTime: '',
    tradingDate: '20261002',
  );
  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    afterQuery?.call();
    return [pending('3')];
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    expect(qty, '3');
    calls++;
    afterDispatch?.call();
    if (loseResponse) throw const NetworkError('fixture');
    return CancelResult(cancelOrderNo: '72', originalOrderNo: orderNo);
  }
}

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late String dbPath;
  late File legacy;
  SqliteTrackedOrderStore store(
    OrderAccountScope account,
  ) => SqliteTrackedOrderStore(
    enforceLiveCapitalSafety:
        false, // Isolate journal/settlement mechanics; guarded E2E is separate.
    scope: () async => account,
    database: () async => db,
    legacyPath: () async => legacy.path,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('order_journal');
    dbPath = '${dir.path}/orders.db';
    legacy = File('${dir.path}/tracked_orders.json');
    db = await AppDatabase.open(path: dbPath, factory: databaseFactoryFfi);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  for (final toMock in [true, false]) {
    for (final afterSend in [true, false]) {
      test(
        'a cancellation stays on its original live account · mock=$toMock afterSend=$afterSend',
        () async {
          final a = scope('a'), b = scope('b');
          final selected = StateProvider<OrderAccountScope>((_) => a);
          final c = ProviderContainer(
            overrides: [
              orderAccountScopeProvider.overrideWith(
                (ref) async => ref.watch(selected),
              ),
              orderDatabaseOpenerProvider.overrideWithValue(() async => db),
            ],
          );
          addTearDown(c.dispose);
          final order = _CancelBroker.pending('3');
          final key = cancelOrderKey(order);
          final originJournal = c.read(cancellationJournalProvider);
          final otherJournal = CancellationJournal(
            Future.value(b),
            () async => db,
          );
          await otherJournal.claim(order, 3, DateTime.now());
          void changeAccount() {
            c.read(selected.notifier).state = toMock
                ? scope('m', environment: 'mock')
                : b;
            expect(
              c.read(cancellationJournalProvider),
              isNot(same(originJournal)),
            );
          }

          final broker = _CancelBroker();
          if (afterSend) broker.afterDispatch = changeAccount;
          var first = true;
          final service = OrderCancellationService(
            store(a),
            DateTime.now,
            journal: originJournal,
            onChange: () {
              if (first && !afterSend) changeAccount();
              first = false;
            },
          );
          final result = service.cancel(
            origin: broker,
            original: order,
            isCurrent: () => c.read(selected).key == a.key,
          );
          if (afterSend) {
            expect((await result).cancelOrderNo, '72');
          } else {
            await expectLater(result, throwsA(isA<BusinessError>()));
          }
          expect(broker.calls, afterSend ? 1 : 0);
          expect(
            await originJournal.find(key),
            afterSend ? {'receipt': '72'} : null,
          );
          expect(await otherJournal.find(key), {'receipt': null});
          expect(
            await c.read(cancellationJournalProvider).recent(),
            toMock ? isEmpty : hasLength(1),
          );
        },
      );
    }
  }

  for (final rejected in [false, true]) {
    test(
      'failed SQLite final write preserves the broker response and blocks replay after reopen · rejection=$rejected',
      () async {
        // Fail only the follow-up statement. The initial durable reservation
        // must have committed before the fake broker can receive anything.
        final statement = rejected ? 'DELETE' : 'UPDATE OF receipt';
        await db.execute('''
          CREATE TEMP TRIGGER fail_finish BEFORE $statement ON ${CancellationJournal.table}
          BEGIN SELECT RAISE(ABORT, 'simulated storage failure'); END;
        ''');
        final origin = _CancelBroker();
        const refusal = BusinessError('synthetic refusal');
        if (rejected) origin.afterDispatch = () => throw refusal;
        final order = _CancelBroker.pending('8');
        final key = cancelOrderKey(order);
        final account = scope('a');
        final journal = CancellationJournal(
          Future.value(account),
          () async => db,
        );
        OrderCancellationService create() => OrderCancellationService(
          store(account),
          DateTime.now,
          journal: journal,
        );
        Future<CancelResult> submit(OrderCancellationService service) => service
            .cancel(origin: origin, original: order, isCurrent: () => true);
        final first = create();
        if (rejected) {
          await expectLater(submit(first), throwsA(same(refusal)));
        } else {
          expect((await submit(first)).cancelOrderNo, '72');
        }
        expect(first.sessionAttempt(origin, key), (
          receipt: rejected ? null : '72',
          releaseFailed: rejected,
        ));
        expect(await journal.find(key), {'receipt': null});
        await expectLater(submit(first), throwsA(isA<BusinessError>()));
        await db.close();
        db = await AppDatabase.open(path: dbPath, factory: databaseFactoryFfi);
        final second = create();
        expect(second.sessionAttempt(origin, key), isNull);
        expect(await journal.find(key), {'receipt': null});
        await expectLater(submit(second), throwsA(isA<BusinessError>()));
        expect(origin.calls, 1);
        expect(
          (await db.rawQuery('PRAGMA integrity_check')).single.values.single,
          'ok',
        );
      },
    );
  }

  test(
    'partial fill cancel survives timeout, reopen and backup, without crossing accounts',
    () async {
      final origin = _CancelBroker(loseResponse: true);
      CancellationJournal journal(String key) =>
          CancellationJournal(Future.value(scope(key)), () async => db);
      OrderCancellationService service(String key) => OrderCancellationService(
        store(scope(key)),
        DateTime.now,
        journal: journal(key),
      );
      final order = _CancelBroker.pending('8');
      await expectLater(
        service(
          'a',
        ).cancel(origin: origin, original: order, isCurrent: () => true),
        throwsA(isA<OrderResultUnknownError>()),
      );
      await db.close();
      db = await AppDatabase.open(path: dbPath, factory: databaseFactoryFfi);
      await expectLater(
        service(
          'a',
        ).cancel(origin: origin, original: order, isCurrent: () => true),
        throwsA(isA<BusinessError>()),
      );
      expect(origin.calls, 1);
      expect((await journal('a').recent()).single['quantity'], 3);
      expect(await journal('b').recent(), isEmpty);
      final other = _CancelBroker();
      var current = true;
      other.afterQuery = () => current = false;
      await expectLater(
        service(
          'b',
        ).cancel(origin: other, original: order, isCurrent: () => current),
        throwsA(isA<BusinessError>()),
      );
      expect(other.calls, 0);
      expect(await journal('b').recent(), isEmpty);
      other.afterQuery = null;
      await service(
        'b',
      ).cancel(origin: other, original: order, isCurrent: () => true);
      final backup = await OrderJournalBackup.export(db);
      await db.delete(CancellationJournal.table);
      await OrderJournalBackup.restore(db, backup);
      expect(
        (await journal('b').find(cancelOrderKey(order)))?['receipt'],
        '72',
      );
      expect(await journal('a').find(cancelOrderKey(order)), {'receipt': null});
      expect((await journal('b').recent()).single['receipt'], '72');
      expect((await journal('a').recent()).single['receipt'], isNull);
    },
  );

  test(
    'late broker receipt preserves concurrent reconciliation notes',
    () async {
      final journal = store(scope('a'));
      final intent = order('in-flight');
      await journal.prepareSubmission(intent);
      await journal.updateOrder(intent.annotate('조회 중', intent.createdAt));
      await journal.recordSubmissionOutcome(
        intent,
        (latest) => latest.attachOrderNo('00071'),
      );
      final result = (await journal.load()).single;
      expect(result.orderNo, '00071');
      expect(result.history.single.note, '조회 중');
      await expectLater(
        journal.recordSubmissionOutcome(
          intent,
          (latest) => latest.attachOrderNo('00072'),
        ),
        throwsA(isA<StorageError>()),
      );
    },
  );

  test('native ET timestamp remains a valid logical backup', () async {
    final original = TrackedOrder(
      id: 'tz-order',
      phase: OrderPhase.submitted,
      method: 'LOC',
      side: OrderSide.buy,
      qty: 2,
      price: 40,
      createdAt: tz.TZDateTime(
        tz.getLocation('America/New_York'),
        2026,
        10,
        2,
        15,
      ),
    );
    await store(scope('a')).prepareSubmission(original);
    final snapshot = await OrderJournalBackup.export(db);
    OrderJournalBackup.validate(snapshot);
    await OrderJournalBackup.restore(db, snapshot);
    expect((await store(scope('a')).load()).single.tradingDate, '20261002');
  });

  test(
    'ET trading date survives ISO offset normalization and backup restore',
    () async {
      final payload = trackedOrderToJson(order('late'));
      payload.remove('tradingDate'); // also cover the legacy timestamp format
      payload['createdAt'] = '2026-10-02T22:30:00.000-0400';
      final late = trackedOrderFromJson(payload);
      expect(late.createdAt.day, 3); // UTC is already the next day
      expect(late.tradingDate, '20261002');
      final active = store(scope('a'));
      await active.prepareSubmission(late);
      await active.updateOrder(late.attachOrderNo('B1'));
      expect((await active.load()).single.tradingDate, '20261002');
      await expectLater(
        active.prepareSubmission(order('duplicate')),
        throwsA(isA<BusinessError>()),
      );
      final snapshot = await OrderJournalBackup.export(db);
      await OrderJournalBackup.restore(db, snapshot);
      expect((await active.load()).single.tradingDate, '20261002');
    },
  );

  test(
    'actual SQLite upgrade preserves v1 data and creates operational tables',
    () async {
      await db.close();
      await databaseFactoryFfi.deleteDatabase(dbPath);
      db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('CREATE TABLE sentinel (value TEXT)');
            await db.insert('sentinel', {'value': 'keep'});
          },
        ),
      );
      await db.close();
      db = await AppDatabase.open(path: dbPath, factory: databaseFactoryFfi);
      expect(await db.getVersion(), 13);
      expect((await db.query('sentinel')).single['value'], 'keep');
      await store(scope('a')).prepareSubmission(order('one'));
      expect(await store(scope('a')).load(), hasLength(1));
    },
  );

  test(
    'same order ID is isolated by account, environment and broker',
    () async {
      final accounts = [
        scope('a'),
        scope('b'),
        scope('a', environment: 'mock'),
        scope('a', broker: BrokerId.kiwoom),
      ];
      for (var i = 0; i < accounts.length; i++) {
        await store(accounts[i]).append(order('same', qty: i + 1));
      }
      for (var i = 0; i < accounts.length; i++) {
        expect((await store(accounts[i]).load()).single.qty, i + 1);
      }
    },
  );

  test(
    'concurrent intent preparation allows only one broker attempt',
    () async {
      final results = await Future.wait([
        for (var i = 0; i < 8; i++)
          store(scope('a'))
              .prepareSubmission(order('intent-$i'))
              .then((_) => true, onError: (Object _) => false),
      ]);
      expect(results.where((value) => value), hasLength(1));
      expect(await store(scope('a')).load(), hasLength(1));
      expect(await db.query('order_journal_events'), hasLength(1));
    },
  );

  test(
    'crash with a saved intent survives reopening and blocks a new attempt',
    () async {
      await store(scope('a')).prepareSubmission(order('crash'));
      await db.close();
      db = await AppDatabase.open(path: dbPath, factory: databaseFactoryFfi);
      await expectLater(
        store(scope('a')).prepareSubmission(order('retry', qty: 3)),
        throwsA(isA<BusinessError>()),
      );
      expect((await store(scope('a')).load()).single.orderNo, isNull);
    },
  );

  test(
    'acknowledged duplicate blocked across new store instances, other strategy allowed',
    () async {
      await store(scope('a')).prepareSubmission(order('one'));
      await store(scope('a')).updateOrder(order('one', orderNo: 'B1'));
      await expectLater(
        store(scope('a')).prepareSubmission(order('two')),
        throwsA(isA<BusinessError>()),
      );
      await store(
        scope('a'),
      ).prepareSubmission(order('three', strategy: 'breakout_soxl'));
      expect(await store(scope('a')).load(), hasLength(2));
    },
  );

  test('audit insert failure rolls back intent too', () async {
    await db.execute(
      "CREATE TRIGGER reject_event BEFORE INSERT ON order_journal_events BEGIN SELECT RAISE(ABORT, 'disk failure'); END",
    );
    await expectLater(
      store(scope('a')).prepareSubmission(order('one')),
      throwsA(isA<DatabaseException>()),
    );
    expect(await store(scope('a')).load(), isEmpty);
  });

  test('operational history retains more than 50 rows', () async {
    for (var i = 0; i < 60; i++) {
      await store(scope('a')).append(order('row-$i'));
    }
    expect(await store(scope('a')).load(), hasLength(60));
  });

  test(
    'legacy requires explicit selection; source preserved; review is idempotent',
    () async {
      final original = jsonEncode([
        trackedOrderToJson(order('old', orderNo: 'B1')),
        trackedOrderToJson(order('other-account', orderNo: 'B2')),
      ]);
      await legacy.writeAsString(original);
      final active = store(scope('a'));
      expect(await active.load(), isEmpty);
      await expectLater(
        active.prepareSubmission(order('new')),
        throwsA(isA<BusinessError>()),
      );
      final review = (await active.pendingLegacyReview())!;
      await active.confirmLegacyReview(review, {'old'});
      await active.confirmLegacyReview(review, {'old'});
      expect((await active.load()).map((o) => o.id), ['old']);
      expect(await legacy.readAsString(), original);
      expect(await active.pendingLegacyReview(), isNull);
      expect(await store(scope('b')).pendingLegacyReview(), isNotNull);
    },
  );

  test(
    'legacy import is all-or-nothing on duplicate identity conflict',
    () async {
      await legacy.writeAsString(
        jsonEncode([
          trackedOrderToJson(order('new')),
          trackedOrderToJson(order('existing')),
        ]),
      );
      final active = store(scope('a'));
      await active.append(order('existing'));
      final review = (await active.pendingLegacyReview())!;
      await expectLater(
        active.confirmLegacyReview(review, {'new', 'existing'}),
        throwsA(isA<DatabaseException>()),
      );
      expect((await active.load()).map((o) => o.id), ['existing']);
      expect(await active.pendingLegacyReview(), isNotNull);
    },
  );

  test('corrupt legacy never becomes an empty successful import', () async {
    await legacy.writeAsString('{broken');
    await expectLater(
      store(scope('a')).prepareSubmission(order('new')),
      throwsA(isA<FormatException>()),
    );
    expect(await legacy.readAsString(), '{broken');
    expect(await store(scope('a')).load(), isEmpty);
  });

  test('stale update cannot erase a broker receipt', () async {
    final active = store(scope('a'));
    await active.prepareSubmission(order('one'));
    await active.updateOrder(order('one', orderNo: 'B1'));
    await expectLater(
      active.updateOrder(order('one').annotate('stale note', DateTime.now())),
      throwsA(isA<StorageError>()),
    );
    expect((await active.load()).single.orderNo, 'B1');
  });

  test(
    'logical backup restores transactionally without downgrading newer state',
    () async {
      final active = store(scope('a'));
      await active.prepareSubmission(order('one'));
      final snapshot = await OrderJournalBackup.export(db);
      await active.updateOrder(order('one', orderNo: 'B1'));
      await OrderJournalBackup.restore(db, snapshot);
      await OrderJournalBackup.restore(db, snapshot);
      expect((await active.load()).single.orderNo, 'B1');
      expect(await db.query('order_journal_events'), hasLength(2));
    },
  );

  test('backup bundle includes DB and restore leaves a durable HALT', () async {
    final active = store(scope('a'));
    await active.prepareSubmission(order('one'));
    final backup = BackupService(directory: dir, orderDatabase: () async => db);
    final file = File(await backup.exportBundle());
    final payload = await file.readAsString();
    expect(jsonDecode(payload)['order_journal']['orders'], hasLength(1));
    await db.delete('order_journal');
    final result = await backup.restoreBundle(payload);
    expect(result.restoredFiles, contains('trade_bot.db'));
    expect(await active.load(), hasLength(1));
    expect(await File('${dir.path}/HALT').exists(), isTrue);
  });
}
