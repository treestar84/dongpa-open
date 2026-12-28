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
  String? sentQuantity;
  bool failQuery = false;
  @override
  bool get isMock => false;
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
    return CancelResult(cancelOrderNo: 'ok', originalOrderNo: orderNo);
  }
}

class _Journal extends Fake implements CancellationJournal {
  int claims = 0;
  @override
  Future<void> claim(PendingOrder order, int qty, DateTime at) async {
    claims++;
  }

  @override
  Future<void> acknowledge(PendingOrder order, String receipt) async {}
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
    OrderPhase phase = OrderPhase.submitted,
  }) => TrackedOrder(
    id: id,
    phase: phase,
    method: 'LIMIT',
    side: OrderSide.buy,
    qty: 8,
    price: 40,
    orderNo: 'A02',
    symbol: 'SOXL',
    exchange: 'AMEX',
    tradingDate: date,
    createdAt: DateTime.utc(2026, 10, 2, 16),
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
