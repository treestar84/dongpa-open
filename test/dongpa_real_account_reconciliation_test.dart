import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:trade_bot/domain/account/account_models.dart';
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
  OrderPhase phase = OrderPhase.submitted,
}) => TrackedOrder(
  id: 'receipt-$no',
  phase: phase,
  method: 'LOC',
  side: OrderSide.buy,
  qty: 3,
  price: 40,
  createdAt: DateTime.utc(2026, 10, 8),
  tradingDate: '20261008',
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
  String qty = '0',
  List<PendingOrder> pendingOrders = const [],
  List<FilledOrder> fills = const [],
}) => AccountSnapshot(
  environment: 'real',
  fetchedAt: DateTime(2026, 10, 8),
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
