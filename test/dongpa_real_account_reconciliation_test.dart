import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/core/broker_fields.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/account/operating_evidence.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

DongpaOperatingState basis({
  int qty = 0,
  int outside = 0,
  String date = '20261007',
}) => DongpaOperatingState(
  asOf: date,
  capital: 1000,
  cash: 500,
  completedDays: 0,
  season: 1,
  outsideQty: outside,
  note: 'confirmed',
  lots: [
    if (qty > 0)
      DongpaOperatingLot(
        id: 'lot',
        buyDate: date,
        qty: qty,
        costBasis: qty * 40,
        targetPrice: 42,
        stopDate: '20261020',
        evidence: 'receipt',
      ),
  ],
);
TrackedOrder receipt({
  String no = '1',
  int qty = 3,
  String? day = '20261008',
  String? reservation,
  OrderPhase phase = OrderPhase.submitted,
}) => TrackedOrder(
  id: 'receipt-$no-$qty',
  phase: phase,
  method: 'LOC',
  side: OrderSide.buy,
  qty: qty,
  price: 40,
  createdAt: DateTime.utc(2026, 10, 8),
  tradingDate: day,
  isReservation: reservation != null,
  reservationReceiptDate: reservation != null ? '20261007' : null,
  reservationReceiptNo: reservation,
  orderNo: no,
  symbol: 'SOXL',
  exchange: 'AMEX',
);
PendingOrder pending({
  String no = '1',
  String remaining = '3',
  String qty = '3',
  double price = 40,
  String? date = '20261008',
}) => PendingOrder(
  orderNo: no,
  symbol: 'SOXL',
  exchange: 'AMEX',
  side: 'buy',
  qty: qty,
  remainingQty: remaining,
  price: price,
  orderTime: '120000',
  tradingDate: date,
);
AccountSnapshot snapshot({
  DateTime? at,
  String qty = '0',
  List<PendingOrder> pendingOrders = const [],
  List<FilledOrder> fills = const [],
}) => AccountSnapshot(
  environment: 'real',
  fetchedAt: at ?? DateTime.utc(2026, 10, 8, 16),
  balance: AccountBalance(
    cashUsd: 500,
    totalEvalUsd: 0,
    unrealizedPnlUsd: 0,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'AMEX',
        qty: qty,
        avgPrice: 40,
        evalUsd: 0,
        pnlUsd: 0,
      ),
    ],
  ),
  pendingOrders: pendingOrders,
  filledOrders: fills,
);
void main() {
  setUpAll(zones.initializeTimeZones);

  for (final bad in [
    pending(remaining: '0'),
    pending(remaining: '4'),
    pending(remaining: '3e0'),
    pending(qty: '3e0'),
    pending(qty: '3.00000000000000001'),
  ]) {
    test(
      'invalid pending quantities ${bad.qty}/${bad.remainingQty} defer a numerically equal holding',
      () {
        final r = reconcileDongpaOperatingAccount(
          state: basis(qty: 3),
          snapshot: snapshot(qty: '3', pendingOrders: [bad]),
          trackedOrders: [receipt()],
        );
        expect(r.holdingComparisonAvailable, isFalse);
        expect(r.executionReviewRequired, isTrue);
        expect(r.holdingQtyMatched, isFalse);
      },
    );
  }

  for (final bad in [maxExactShares + 1, 1e20]) {
    test('journal rejects quantity outside the exact range · $bad', () {
      final json = trackedOrderToJson(receipt());
      expect(
        () => trackedOrderFromJson({...json, 'qty': bad}),
        throwsFormatException,
      );
      expect(
        trackedOrderFromJson({...json, 'qty': maxExactShares}).qty,
        maxExactShares,
      );
    });
  }

  test('quantity or aggregate overflow is never a holding match', () {
    expect(sumShares([maxExactShares, 1]), isNull);
    expect(sumShares([maxExactShares, 0]), maxExactShares);
    expect(sumShares([-1]), isNull);
    expect(exactShares('1' * 10000), isNull);
    final comparison = reconcileDongpaOperatingAccount(
      state: basis(qty: maxExactShares, outside: 1),
      snapshot: snapshot(qty: '0'),
      trackedOrders: [],
    );
    expect(comparison.hasMismatch, isTrue);
    expect(comparison.holdingQtyMatched, isFalse);
    expect(
      comparison.evidence!.review,
      contains(OperatingReview.invalidHoldings),
    );
  });

  test(
    'different order numbers on the same day explain both sides, never a lookalike',
    () {
      final r = reconcileDongpaOperatingAccount(
        state: basis(qty: 1, outside: 3),
        snapshot: snapshot(
          qty: '4',
          pendingOrders: [
            pending(no: '1'),
            pending(no: '3'),
          ],
        ),
        trackedOrders: [
          receipt(no: '01'),
          receipt(no: '3'),
        ],
      );
      final evidence = r.evidence!;
      expect(evidence.lotQty, 1);
      expect(evidence.outsideQty, 3);
      expect(evidence.brokerQty, 4);
      expect(r.pendingOrderDiff, 0);
      expect(r.matchedOrderCount, 1);
      expect(r.hasMismatch, isTrue);
      expect(evidence.receipts.map((r) => r.status), [
        ReceiptStatus.localOnly,
        ReceiptStatus.brokerOnly,
        ReceiptStatus.matched,
      ]);
      expect(evidence.receipts.first.local.single.orderNo, '01');
    },
  );

  test('all conflicts within one receipt stay available for review', () {
    final r = reconcileDongpaOperatingAccount(
      state: basis(),
      snapshot: snapshot(
        pendingOrders: [
          const PendingOrder(
            orderNo: '1',
            symbol: 'SOXL',
            exchange: 'NASD',
            side: 'sell',
            qty: '4',
            remainingQty: '5',
            price: 41,
            orderTime: '120000',
            tradingDate: '20261008',
          ),
        ],
      ),
      trackedOrders: [receipt()],
    );
    final detail = r.evidence!.receipts.single;
    expect(detail.status, ReceiptStatus.conflict);
    expect(detail.conflicts, ReceiptConflict.values.toSet());
    expect(detail.identified, isFalse);
    expect(detail.local.single.id, receipt().id);
    expect(r.hasMismatch, isTrue);
  });

  for (final no in ['', '   ', '0000', 'A 1', '1\u200B']) {
    test('unusable receipt cannot match · $no', () {
      final local = receipt(no: no);
      final r = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(pendingOrders: [pending(no: no)]),
        trackedOrders: [local],
      );
      expect(r.pendingOrdersMatched, isFalse);
      expect(r.hasMismatch, isTrue);
      expect(local.awaitingReceipt, isTrue);
      expect(receipt(no: '', reservation: no).awaitingReceipt, isTrue);
    });
  }

  test('legacy fallback dates are not upgraded to confirmed broker dates', () {
    final raw = trackedOrderToJson(receipt())..remove('tradingDate');
    final legacy = trackedOrderFromJson(raw);
    for (final value in [
      receipt(day: null),
      legacy,
      trackedOrderFromJson(trackedOrderToJson(legacy)),
      legacy.transition(
        OrderPhase.partiallyFilled,
        DateTime.utc(2026, 10, 8, 13),
      ),
    ]) {
      expect(
        reconcileDongpaOperatingAccount(
          state: basis(),
          snapshot: snapshot(pendingOrders: [pending()]),
          trackedOrders: [value],
        ).pendingOrdersMatched,
        isFalse,
      );
    }
  });

  test('duplicate receipts never pair by amount or list order', () {
    for (final reversed in [false, true]) {
      final rows = [pending(), pending(qty: '2', remaining: '2')];
      final entries = [receipt(qty: 2), receipt()];
      for (final (p, local) in [
        (rows, entries),
        (rows, [receipt()]),
        ([pending()], entries),
      ]) {
        final r = reconcileDongpaOperatingAccount(
          state: basis(),
          snapshot: snapshot(pendingOrders: reversed ? p.reversed.toList() : p),
          trackedOrders: reversed ? local.reversed.toList() : local,
        );
        expect(r.matchedOrderCount, 0);
        expect(r.hasMismatch, isTrue);
      }
    }
  });

  test(
    'decreased remaining quantity forces review even before journal transition',
    () {
      final r = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(pendingOrders: [pending(remaining: '2')]),
        trackedOrders: [receipt()],
      );
      expect(r.pendingOrdersMatched, isTrue);
      expect(r.executionReviewRequired, isTrue);
      expect(r.holdingComparisonAvailable, isFalse);
      expect(r.hasMismatch, isTrue);
    },
  );

  test('only exact, bounded, unsigned share counts are evidence', () {
    for (final raw in [
      '3e0',
      '3.000000000000000001',
      '9999999999999999999999999',
      '03.1',
      '-0',
      '+3',
      ' 3 ',
    ]) {
      final r = reconcileDongpaOperatingAccount(
        state: basis(qty: 3),
        snapshot: snapshot(
          qty: raw,
          pendingOrders: [pending(qty: raw)],
        ),
        trackedOrders: [receipt()],
      );
      expect(r.holdingComparisonAvailable, isFalse, reason: raw);
      expect(r.pendingOrdersMatched, isFalse, reason: raw);
      expect(r.hasMismatch, isTrue);
    }
    for (final raw in ['3', '03.000', '3.0']) {
      final r = reconcileDongpaOperatingAccount(
        state: basis(qty: 3),
        snapshot: snapshot(
          qty: raw,
          pendingOrders: [pending(qty: raw)],
        ),
        trackedOrders: [receipt()],
      );
      expect(r.hasMismatch, isFalse, reason: raw);
    }
  });

  test('invalid dates never get sorted before the operating checkpoint', () {
    for (final date in ['2026-10-08', '20260931', '', null]) {
      final r = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(
          fills: [
            FilledOrder(
              orderNo: 'A1',
              symbol: 'SOXL',
              exchange: 'AMEX',
              side: 'buy',
              ordQty: '3',
              filledQty: '2',
              filledPrice: 40,
              orderTime: '100000',
              tradingDate: date,
            ),
          ],
        ),
        trackedOrders: [],
      );
      expect(r.executionReviewRequired, isTrue, reason: date);
    }
    expect(
      reconcileDongpaOperatingAccount(
        state: basis(date: '20260931'),
        snapshot: snapshot(),
        trackedOrders: [],
      ).hasMismatch,
      isTrue,
    );
  });

  test('ET lookback is identical in UTC, Seoul and New York', () {
    final utc = DateTime.utc(2026, 10, 7, 23, 40);
    for (final at in [
      utc,
      utc.toLocal(),
      for (final name in ['Asia/Seoul', 'America/New_York'])
        tz.TZDateTime.from(utc, tz.getLocation(name)),
    ]) {
      for (final (date, review) in [
        ('20260908', false),
        ('20260907', true),
        ('20261008', true),
      ]) {
        final r = reconcileDongpaOperatingAccount(
          state: basis(date: date),
          snapshot: snapshot(at: at),
          trackedOrders: [],
        );
        expect(r.executionReviewRequired, review, reason: '$date / $at');
      }
    }
  });
  test(
    'confirmed zero holdings and no sent receipts are matched; whole-account assets are not strategy assets',
    () {
      final r = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(),
        trackedOrders: [],
      );
      expect(r.localHoldingQty, 0);
      expect(r.localOrderCount, 0);
      expect(r.hasMismatch, isFalse);
      expect(r.assetsCompared, isFalse);
    },
  );
  test('actual holdings include human-confirmed outside lots', () {
    final r = reconcileDongpaOperatingAccount(
      state: basis(qty: 2, outside: 4),
      snapshot: snapshot(qty: '6'),
      trackedOrders: [],
    );
    expect(r.holdingQtyMatched, isTrue);
    expect(
      reconcileDongpaOperatingAccount(
        state: basis(qty: 2),
        snapshot: snapshot(qty: '1'),
        trackedOrders: [],
      ).hasMismatch,
      isTrue,
    );
  });
  test(
    'pending requires exact receipt, date, original qty and price; lookalikes do not match',
    () {
      final matched = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(pendingOrders: [pending()]),
        trackedOrders: [receipt()],
      );
      expect(matched.pendingOrdersMatched, isTrue);
      for (final p in [
        pending(no: '2'),
        pending(date: null),
        pending(qty: '4'),
        pending(price: 41),
        pending(remaining: '3.2'),
      ]) {
        expect(
          reconcileDongpaOperatingAccount(
            state: basis(),
            snapshot: snapshot(pendingOrders: [p]),
            trackedOrders: [receipt()],
          ).pendingOrdersMatched,
          isFalse,
        );
      }
    },
  );
  test(
    'draft/validated unsent orders do not count as missing broker pending',
    () {
      final r = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(),
        trackedOrders: [
          receipt(phase: OrderPhase.draft),
          receipt(phase: OrderPhase.validated),
        ],
      );
      expect(r.localOrderCount, 0);
      expect(r.hasMismatch, isFalse);
    },
  );
  test(
    'partial/external fills require operating review instead of rewriting lots',
    () {
      final f = FilledOrder(
        orderNo: 'external',
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        ordQty: '1',
        filledQty: '1',
        filledPrice: 40,
        orderTime: '120000',
        tradingDate: '20261008',
      );
      final r = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(qty: '1', fills: [f]),
        trackedOrders: [],
      );
      expect(r.executionReviewRequired, isTrue);
      expect(r.holdingComparisonAvailable, isFalse);
      expect(r.hasMismatch, isTrue);
      final partial = reconcileDongpaOperatingAccount(
        state: basis(),
        snapshot: snapshot(pendingOrders: [pending(remaining: '2')]),
        trackedOrders: [receipt(phase: OrderPhase.partiallyFilled)],
      );
      expect(partial.executionReviewRequired, isTrue);
    },
  );
  test(
    'fractional, invalid and negative holdings require review, never rounding to a match',
    () {
      for (final qty in ['0.4', '-1', 'NaN', 'oops']) {
        final r = reconcileDongpaOperatingAccount(
          state: basis(),
          snapshot: snapshot(qty: qty),
          trackedOrders: [],
        );
        expect(r.executionReviewRequired, isTrue);
        expect(r.holdingComparisonAvailable, isFalse);
      }
    },
  );
  test(
    'a checkpoint outside available lookback or in the future requires review',
    () {
      for (final date in ['20260101', '20261009']) {
        expect(
          reconcileDongpaOperatingAccount(
            state: basis(date: date),
            snapshot: snapshot(),
            trackedOrders: [],
          ).executionReviewRequired,
          isTrue,
        );
      }
    },
  );
}
