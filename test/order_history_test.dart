import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/core/broker_fields.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/account/order_history.dart';
import 'package:trade_bot/presentation/account/order_history_card.dart';
import 'package:trade_bot/presentation/operations/pending_order_cancel_section.dart';

final _at = DateTime.utc(2026, 12, 28, 4, 59);

PendingOrder _open(
  String no, {
  String? day = '20261224',
  String side = 'buy',
  String amount = '4',
  String quantity = '6',
  String time = '120000',
  double price = 40,
  String symbol = 'SOXL',
  String exchange = 'AMEX',
}) => PendingOrder(
  orderNo: no,
  symbol: symbol,
  exchange: exchange,
  side: side,
  qty: quantity,
  remainingQty: amount,
  price: price,
  orderTime: time,
  tradingDate: day,
);
FilledOrder _fill(
  String no, {
  String? day = '20261224',
  String side = 'buy',
  String amount = '2',
  String quantity = '6',
  String time = '1200',
  double price = 40,
  String symbol = 'SOXL',
  String exchange = 'AMEX',
}) => FilledOrder(
  orderNo: no,
  symbol: symbol,
  exchange: exchange,
  side: side,
  ordQty: quantity,
  filledQty: amount,
  filledPrice: price,
  orderTime: time,
  tradingDate: day,
);

Future<void> _pump(
  WidgetTester t,
  Widget child, {
  double width = 520,
  double scale = 1,
}) async {
  await t.binding.setSurfaceSize(Size(width, 1300));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(zones.initializeTimeZones);
  test(
    'same number on distinct dates is separate history but ambiguous for date-less cancellation',
    () {
      final orders = OrderHistory.pending([
        _open('a'),
        _open('a', day: '20261223'),
      ], _at);
      expect(orders.select(query: '20261224'), hasLength(1));
      expect(
        orders.rows.every((r) => r.issues.contains(OrderRowIssue.reused)),
        isTrue,
      );
      expect(
        OrderHistory.total(orders.select(query: '20261224'), current: true),
        isNull,
      );
      final fills = OrderHistory.fills([
        _fill('a'),
        _fill('a', day: '20261223'),
      ], _at);
      expect(OrderHistory.total(fills.rows, current: true), 4);
      expect(OrderHistory.total(fills.rows, current: false), isNull);
    },
  );

  test(
    'ET civil dates, reported time, identity, quantity and finite prices are validated separately',
    () {
      final rows = OrderHistory.fills([
        _fill('1', day: '20261128', time: '23:59:59'),
        _fill('2', day: '20261127', time: '23:60:00'),
        _fill('3', day: '20261228', time: '24:00'),
        _fill('4', day: '20260229', time: '23:59'),
        _fill('5', day: null, time: '1234:56'),
        _fill(' ', side: '?', amount: '7', price: double.nan),
        _fill('7', amount: '2e0', quantity: '6.0000000000000001', price: -20),
        _fill('8', amount: '0', price: 0),
      ], _at).rows;
      expect(rows.first.issues, isEmpty);
      expect(rows[1].issues, {OrderRowIssue.date, OrderRowIssue.time});
      expect(rows[2].date, isNull);
      expect(rows[2].time, isNull);
      expect(rows[3].date, isNull);
      expect(rows[3].time, '23:59');
      expect(rows[4].time, isNull);
      expect(rows[5].issues, {
        OrderRowIssue.identity,
        OrderRowIssue.side,
        OrderRowIssue.quantity,
        OrderRowIssue.price,
      });
      expect(rows[6].issues, {
        OrderRowIssue.original,
        OrderRowIssue.quantity,
        OrderRowIssue.price,
      });
      expect(rows[7].issues, {OrderRowIssue.quantity, OrderRowIssue.price});
      expect(rows[5].side, isNull);
      expect(rows[5].amount, isNull);
      expect(rows[5].orderNo, isNull);
    },
  );

  test(
    'filters can never hide an ambiguous full-response receipt for aggregation',
    () {
      for (final sibling in [
        _open('A', side: 'sell'),
        _open(' A ', side: 'sell'),
        _open('A', day: null, side: 'sell'),
        _open('a', symbol: 'SPY', side: 'sell'),
      ]) {
        final book = OrderHistory.pending([_open('A'), sibling], _at);
        final selected = book.select(query: 'SOXL 20261224', side: 'buy');
        expect(selected, hasLength(1));
        expect(OrderHistory.total(selected, current: true), isNull);
        expect(book.select(issuesOnly: true), hasLength(2));
      }
      final fills = OrderHistory.fills([
        _fill('BA'),
        _fill('BA', side: 'sell'),
      ], _at);
      expect(
        OrderHistory.total(fills.select(side: 'buy'), current: true),
        isNull,
      );
    },
  );

  test(
    'totals have a single venue, direction and symbol, across every matching row',
    () {
      final book = OrderHistory.pending([
        for (var i = 0; i < 326; i++) _open('B-$i'),
        _open('X-1', exchange: 'NASD'),
        _open('X-2', side: 'sell'),
        _open('X-3', symbol: 'SPY'),
        _open('X-4', amount: '1e0'),
      ], _at);
      expect(
        OrderHistory.total(
          book.select(query: 'amex  soXL B- 2026-12-24'),
          current: true,
        ),
        1304,
      );
      expect(OrderHistory.total(book.rows, current: true), isNull);
      expect(OrderHistory.total(book.select(query: 'X-3'), current: true), 4);
      expect(
        OrderHistory.total(book.select(query: 'X-3'), current: false),
        isNull,
      );
      expect(
        OrderHistory.total(book.select(query: 'unknown'), current: true),
        isNull,
      );
      for (final next in [
        _open('2', exchange: 'NASD'),
        _open('2', side: 'sell'),
        _open('2', symbol: 'SPY'),
        _open('2', amount: '$maxExactShares', quantity: '$maxExactShares'),
      ]) {
        expect(
          OrderHistory.total(
            OrderHistory.pending([_open('1'), next], _at).rows,
            current: true,
          ),
          isNull,
        );
      }
    },
  );

  for (final count in [25, 26, 231]) {
    testWidgets('fills show all-result sums while paging at $count rows', (
      t,
    ) async {
      await _pump(
        t,
        OrderHistoryCard.fills(
          [for (var i = 1; i <= count; i++) _fill('F-$i')],
          _at,
          current: true,
        ),
      );
      expect(find.text('전체 $count행 · 결과 $count행 · 25행 표시'), findsOneWidget);
      expect(find.textContaining('체결 수량 합계 ${2 * count}주'), findsOneWidget);
      final more = find.byKey(const ValueKey('account-fills-more'));
      if (count == 25) {
        expect(more, findsNothing);
        return;
      }
      expect(find.byKey(const ValueKey('account-fills-row-25')), findsNothing);
      await _tap(t, 'account-fills-more');
      expect(
        find.byKey(const ValueKey('account-fills-row-25')),
        findsOneWidget,
      );
      if (count == 26) expect(more, findsNothing);
      final search = find.byKey(const ValueKey('account-fills-search'));
      await t.enterText(search, '  F-$count   amex  SOXL  20261224 ');
      await t.pumpAndSettle();
      expect(
        find.byKey(ValueKey('account-fills-row-${count - 1}')),
        findsOneWidget,
      );
      expect(find.textContaining('결과 1행 · 1행 표시'), findsOneWidget);
      expect(find.textContaining('체결 수량 합계 2주'), findsOneWidget);
      await _tap(t, 'account-fills-sell');
      expect(find.text('조건과 일치하는 행이 없습니다.'), findsOneWidget);
      await _tap(t, 'account-fills-reset');
      expect(find.byKey(const ValueKey('account-fills-row-25')), findsNothing);
    });
  }

  testWidgets(
    'read-only historical orders keep search and paging without cancellation or misleading quantities at 320dp',
    (t) async {
      await _pump(
        t,
        OrderHistoryCard.pending(
          [
            for (var i = 1; i <= 25; i++) _open('N$i'),
            _open(
              'X01',
              side: '?',
              day: '20261131',
              quantity: '3',
              amount: '4',
              time: '256987',
              price: double.infinity,
            ),
          ],
          _at,
          current: false,
          historical: true,
        ),
        width: 320,
        scale: 2,
      );
      expect(find.byType(PendingOrderCancelSection), findsNothing);
      expect(find.textContaining('수량 합계 보류'), findsOneWidget);
      await _tap(t, 'account-pending-more');
      await _tap(t, 'account-pending-issues');
      expect(find.textContaining('결과 1행'), findsOneWidget);
      expect(find.text('구분 미확인'), findsOneWidget);
      expect(find.text('매도'), findsNothing);
      expect(find.textContaining('증권사 시각 미확인'), findsOneWidget);
      expect(find.textContaining('잔여 미확인 / 주문 3주'), findsOneWidget);
      for (final raw in ['2026-11-31', '25:69:87', '잔여 4주', 'Infinity']) {
        expect(find.textContaining(raw), findsNothing);
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('new order response resets query, pagination and issues', (
    t,
  ) async {
    final rows = List.generate(60, (i) => _fill('old-$i'));
    await _pump(t, OrderHistoryCard.fills(rows, _at, current: true));
    await t.enterText(
      find.byKey(const ValueKey('account-fills-search')),
      'old',
    );
    await t.pumpAndSettle();
    await _tap(t, 'account-fills-more');
    await _tap(t, 'account-fills-issues');
    await _pump(
      t,
      OrderHistoryCard.fills(
        List.generate(52, (i) => _fill('new-$i')),
        _at,
        current: true,
      ),
    );
    expect(find.textContaining('결과 52행 · 25행 표시'), findsOneWidget);
    expect(find.textContaining('old'), findsNothing);
  });
}
