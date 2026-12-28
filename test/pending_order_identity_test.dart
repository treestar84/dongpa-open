import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/orders/order_cancellation.dart';
import 'package:trade_bot/data/orders/cancellation_journal.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/core/error.dart';

class _Broker extends Fake implements BrokerAccountRepository {
  _Broker(this.rows);
  final List<PendingOrder> rows;
  int transmissions = 0;
  String receipt = 'ok';
  String? sentQuantity;
  bool failQuery = false;
  @override
  bool isMock = false;
  @override
  String get accountNo => 'fixture';
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    if (failQuery) throw const ParseError('incomplete result');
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
    sentQuantity = qty;
    transmissions++;
    return CancelResult(cancelOrderNo: receipt, originalOrderNo: orderNo);
  }
}

class _Journal extends Fake implements CancellationJournal {
  int claims = 0;
  int releases = 0;
  int acknowledged = 0;
  Object? releaseError;
  void Function()? afterClaim;
  @override
  Future<void> release(PendingOrder order) async {
    releases++;
    if (releaseError != null) throw releaseError!;
  }

  @override
  Future<void> claim(PendingOrder order, int qty, DateTime at) async {
    claims++;
    afterClaim?.call();
  }

  @override
  Future<void> acknowledge(PendingOrder order, String receipt) async {
    acknowledged++;
  }
}

class _Orders extends Fake implements TrackedOrderStore {
  void Function()? afterLoad;
  @override
  Future<List<TrackedOrder>> load() async {
    afterLoad?.call();
    return items;
  }

  final items = <TrackedOrder>[];
}

PendingOrder row({
  String qty = '8',
  String remaining = '3',
  double price = 40,
  String? date = '20261002',
  String side = 'buy',
  String number = 'A02',
}) => PendingOrder(
  orderNo: number,
  symbol: 'SOXL',
  exchange: 'AMEX',
  side: side,
  qty: qty,
  remainingQty: remaining,
  price: price,
  orderTime: '120000',
  tradingDate: date,
);
void main() {
  setUpAll(zones.initializeTimeZones);
  for (final (name, original, rows) in [
    (
      'same dispatch parameters on different dates',
      row(),
      [row(), row(date: '20261001')],
    ),
    ('sibling with missing date', row(), [row(), row(date: null)]),
    ('sibling with invalid date', row(), [row(), row(date: '20260230')]),
    ('sibling with whitespace', row(), [row(), row(number: ' A02 ')]),
    ('sibling with case mismatch', row(), [row(), row(number: 'a02')]),
    ('sibling missing identity', row(), [row(), row(number: '')]),
    (
      'invalid price',
      row(price: double.infinity),
      [row(price: double.infinity)],
    ),
    ('exponent in original amount', row(qty: '8e0'), [row()]),
    ('exponent in broker remaining', row(), [row(remaining: '3e0')]),
    (
      'fraction hidden by double rounding',
      row(),
      [row(qty: '8.000000000000000001')],
    ),
    (
      'arbitrary length overflows',
      row(qty: '9999999999999999999999999'),
      [row(qty: '9999999999999999999999999')],
    ),
    ('same identity, different quantity', row(), [row(qty: '7'), row()]),
    ('same identity, different side', row(), [row(), row(side: 'sell')]),
    ('unknown side', row(side: '?'), [row(side: '?')]),
    ('invalid date', row(date: '20260230'), [row(date: '20260230')]),
    (
      'approved remaining exceeds ordered quantity',
      row(remaining: '9'),
      [row()],
    ),
    ('ambiguous identifier', row(number: ' 42 '), [row(number: ' 42 ')]),
  ]) {
    test('invalid case $name leaves no attempt', () async {
      final broker = _Broker(rows);
      final journal = _Journal();
      final service = OrderCancellationService(
        _Orders(),
        DateTime.now,
        journal: journal,
      );
      Object? error;
      try {
        await service.cancel(
          origin: broker,
          original: original,
          isCurrent: () => true,
        );
      } catch (e) {
        error = e;
      }
      expect([journal.claims, broker.transmissions], [0, 0]);
      expect(error, isA<BusinessError>());
    });
  }

  TrackedOrder known(
    String id, {
    String? date = '20261002',
    String method = 'LIMIT',
    String? symbol = 'SOXL',
    String? exchange = 'AMEX',
    String no = 'A02',
    OrderPhase phase = OrderPhase.submitted,
  }) => TrackedOrder(
    id: id,
    phase: phase,
    method: method,
    side: OrderSide.buy,
    qty: 8,
    price: 40,
    orderNo: no,
    symbol: symbol,
    exchange: exchange,
    tradingDate: date,
    createdAt: DateTime.utc(2026, 10, 2, 16),
  );

  test('mock refresh may not drop the original date', () async {
    final repo = _Broker([row(date: null)])..isMock = true;
    final service = OrderCancellationService(_Orders(), DateTime.now);
    await expectLater(
      service.cancel(origin: repo, original: row(), isCurrent: () => true),
      throwsA(isA<BusinessError>()),
    );
    expect(repo.transmissions, 0);
    await service.cancel(
      origin: repo,
      original: row(date: null),
      isCurrent: () => true,
    );
    expect(repo.transmissions, 1);
  });

  for (final (equivalent, exchange, symbol) in <(String, String?, String?)>[
    ('A02', null, 'SOXL'),
    ('A02', 'AMEX', null),
    ('a02', 'AMEX', 'SOXL'),
    ('A02', 'AMEX', 'soxl'),
    (' A02 ', 'amex', 'SOXL'),
  ]) {
    test(
      'unreliable legacy attributes cannot bypass the KIS deadline · $equivalent $exchange $symbol',
      () async {
        final store = _Orders()
          ..items.add(
            known(
              'old',
              method: 'LOC',
              no: equivalent,
              symbol: symbol,
              exchange: exchange,
            ),
          );
        await expectLater(
          checkKisCancellationWindow(
            store,
            () => DateTime.utc(2026, 10, 2, 20),
            orderNo: 'A02',
            symbol: 'SOXL',
            exchange: 'AMEX',
          ),
          throwsA(isA<BusinessError>()),
        );
      },
    );
  }

  for (final zone in ['UTC', 'Asia/Seoul', 'America/New_York']) {
    for (final mock in [true, false]) {
      test('same cutoff instant in $zone · mock=$mock', () async {
        final instant = DateTime.utc(2026, 10, 2, 19, 50);
        final cutoff = tz.TZDateTime.from(instant, tz.getLocation(zone));
        final repo = _Broker([row()])..isMock = mock;
        final store = _Orders()..items.add(known('owned', method: 'LOC'));
        final journal = _Journal();
        var now = cutoff.add(const Duration(microseconds: 1));
        final service = OrderCancellationService(
          store,
          () => now,
          journal: journal,
        );
        Future<CancelResult> run(String id) => service.cancel(
          origin: repo,
          original: row(),
          isCurrent: () => true,
          expectedOrderId: id,
        );
        await expectLater(run('owned'), throwsA(isA<BusinessError>()));
        now = cutoff;
        await expectLater(run('replacement'), throwsA(isA<BusinessError>()));
        expect([journal.claims, repo.transmissions], [0, 0]);
        await run('owned');
        expect([journal.claims, repo.transmissions], [mock ? 0 : 1, 1]);
      });
    }
  }

  for (final method in ['LOC', 'MOC']) {
    for (final after in [true, false]) {
      test(
        '$method cutoff is enforced ${after ? "after" : "before"} claiming',
        () async {
          final repo = _Broker([row()]);
          final cutoff = DateTime.utc(2026, 10, 2, 19, 50);
          final late = cutoff.add(const Duration(microseconds: 1));
          var now = after ? cutoff : late;
          final store = _Orders()..items.add(known('owned', method: method));
          final journal = _Journal()..afterClaim = () => now = late;
          final service = OrderCancellationService(
            store,
            () => now,
            journal: journal,
          );
          await expectLater(
            service.cancel(
              origin: repo,
              original: row(),
              isCurrent: () => true,
              expectedOrderId: 'owned',
            ),
            throwsA(isA<BusinessError>()),
          );
          expect([
            journal.claims,
            journal.releases,
            repo.transmissions,
          ], after ? [1, 1, 0] : [0, 0, 0]);
        },
      );
    }
    test(
      'direct $method cutoff cannot rely on a date inferred from creation',
      () async {
        final store = _Orders()
          ..items.add(known('owned', method: method, date: null));
        await expectLater(
          checkKisCancellationWindow(
            store,
            () => DateTime(2026, 10, 2, 14),
            orderNo: 'A02',
            symbol: 'SOXL',
            exchange: 'AMEX',
          ),
          throwsA(isA<BusinessError>()),
        );
      },
    );
  }

  for (final error in [
    const StorageError('synthetic release'),
    Exception('synthetic release'),
  ]) {
    test(
      'failed release preserves the original refusal and blocks replay · ${error.runtimeType}',
      () async {
        final repo = _Broker([row()]);
        final store = _Orders()..items.add(known('original'));
        final journal = _Journal()
          ..releaseError = error
          ..afterClaim = () => store.items[0] = known('replacement');
        var signals = 0;
        final service = OrderCancellationService(
          store,
          DateTime.now,
          journal: journal,
          onChange: () => signals++,
        );
        Future<CancelResult> run() => service.cancel(
          origin: repo,
          original: row(),
          expectedOrderId: 'original',
          isCurrent: () => true,
        );
        await expectLater(
          run(),
          throwsA(
            isA<BusinessError>().having(
              (e) => e.message,
              'reason',
              contains('원주문 기록'),
            ),
          ),
        );
        expect(signals, 2);
        expect(
          [journal.claims, journal.releases, repo.transmissions],
          [1, 1, 0],
        );
        journal.afterClaim = null;
        store.items[0] = known('original');
        await expectLater(run(), throwsA(isA<BusinessError>()));
        expect(
          [journal.claims, journal.releases, repo.transmissions],
          [1, 1, 0],
        );
      },
    );
  }

  for (final receipt in ['', '0000', 'cancel no', 'abc\n123']) {
    test(
      'an invalid cancellation receipt keeps the original claim · ${receipt.codeUnits}',
      () async {
        final repo = _Broker([row()])..receipt = receipt;
        final journal = _Journal();
        final service = OrderCancellationService(
          _Orders(),
          DateTime.now,
          journal: journal,
        );
        Future<CancelResult> cancel() => service.cancel(
          origin: repo,
          original: row(),
          isCurrent: () => true,
        );
        await expectLater(cancel(), throwsA(isA<UnconfirmedOrderError>()));
        await expectLater(cancel(), throwsA(isA<BusinessError>()));
        expect(
          [
            journal.claims,
            journal.releases,
            journal.acknowledged,
            repo.transmissions,
          ],
          [1, 0, 0, 1],
        );
      },
    );
  }

  test(
    'a changed owner after claim cancels dispatch and releases the attempt',
    () async {
      final repo = _Broker([row()]);
      final store = _Orders()..items.add(known('original'));
      final journal = _Journal()
        ..afterClaim = () => store.items[0] = known('other');
      final service = OrderCancellationService(
        store,
        DateTime.now,
        journal: journal,
      );
      await expectLater(
        service.cancel(
          origin: repo,
          original: row(),
          expectedOrderId: 'original',
          isCurrent: () => true,
        ),
        throwsA(isA<BusinessError>()),
      );
      expect([journal.claims, journal.releases, repo.transmissions], [1, 1, 0]);
    },
  );

  test(
    'account review keeps the selected journal row up to the claim',
    () async {
      final repo = _Broker([row()]);
      final journal = _Journal();
      final store = _Orders();
      var current = true;
      final service = OrderCancellationService(
        store,
        DateTime.now,
        journal: journal,
      );
      Future<CancelResult> run() => service.cancel(
        origin: repo,
        original: row(),
        isCurrent: () => current,
        expectedOrderId: 'chosen',
      );
      await expectLater(run(), throwsA(isA<BusinessError>()));
      store.items.add(known('replacement'));
      await expectLater(run(), throwsA(isA<BusinessError>()));
      store.items[0] = known('chosen');
      store.afterLoad = () => current = false;
      await expectLater(run(), throwsA(isA<BusinessError>()));
      expect([journal.claims, repo.transmissions], [0, 0]);
      store.afterLoad = null;
      current = true;
      await run();
      expect([journal.claims, repo.transmissions], [1, 1]);
    },
  );

  test(
    'stale or duplicate active journal rows block before claim and release the temporary lock',
    () async {
      final broker = _Broker([row(remaining: '2')]);
      final store = _Orders(), journal = _Journal();
      final service = OrderCancellationService(
        store,
        DateTime.now,
        journal: journal,
      );
      Future<CancelResult> run() => service.cancel(
        origin: broker,
        original: row(),
        isCurrent: () => true,
      );
      for (final entries in [
        [known('missing', date: null)],
        [known('old', date: '20261001'), known('today')],
        [known('old', date: '20261001')],
        [known('bad', date: '20260931')],
      ]) {
        store.items
          ..clear()
          ..addAll(entries);
        await expectLater(run(), throwsA(isA<BusinessError>()));
        expect([journal.claims, broker.transmissions], [0, 0]);
      }
      store.items
        ..clear()
        ..addAll([
          known('done', date: '20261001', phase: OrderPhase.filled),
          known('today'),
        ]);
      await run();
      expect([journal.claims, broker.transmissions], [1, 1]);
      expect(broker.sentQuantity, '2');
      await expectLater(run(), throwsA(isA<BusinessError>()));
      expect([journal.claims, broker.transmissions], [1, 1]);
    },
  );

  test(
    'an incomplete refresh cannot claim a cancellation or block a later manual retry',
    () async {
      final broker = _Broker([row()])..failQuery = true;
      final journal = _Journal();
      final service = OrderCancellationService(
        _Orders(),
        DateTime.now,
        journal: journal,
      );
      Future<CancelResult> run() => service.cancel(
        origin: broker,
        original: row(),
        isCurrent: () => true,
      );
      await expectLater(run(), throwsA(isA<ParseError>()));
      expect([journal.claims, broker.transmissions], [0, 0]);
      broker.failQuery = false;
      await run();
      expect([journal.claims, broker.transmissions], [1, 1]);
    },
  );
}
