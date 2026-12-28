import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_trade_book.dart';

import 'support/lab_results.dart';
import 'support/lab_trades.dart';

void main() {
  BacktestTradeBook inspect(List<TradeRecord> trades, {int? end = 13}) =>
      BacktestTradeBook(trades, end: end == null ? null : march(end));
  test('마감일 00시와 같은 날 늦은 시각, 주말 전후, 이미 청산한 기록', () {
    final book = inspect([
      trade(due: 12),
      trade(due: 13, hour: 23),
      trade(due: 14),
      trade(),
      trade(exit: 13, due: 12, soldAt: 40, pnl: 0, days: 11),
      trade(exit: 13, due: 13, soldAt: 39, pnl: -2),
      trade(exit: 13, due: 14, soldAt: 42, pnl: 4),
    ]);
    expect(book.dueCount, 2);
    expect(book.openCount, 4);
    expect(book.closedCount, 3);
    expect(book.unverifiedCount, 0);
    expect(book.query().realized, 2);
    expect(book.query(filter: TradeFilter.open).rows.length, 4);
    expect(book.query(filter: TradeFilter.open).realized, isNull);
    expect(book.query(filter: TradeFilter.due).rows.map((r) => r.index), [
      0,
      1,
    ]);
    expect(book.query(filter: TradeFilter.closed).rows.length, 3);
    expect(book.query(filter: TradeFilter.closed).realized, 2);
    expect(book.query(filter: TradeFilter.unverified).rows, isEmpty);
    expect(inspect([trade(due: 14)], end: 16).dueCount, 1);
  });

  test('불완전하고 모순된 진입·청산은 보존하되 예정일·미청산·실현손익에 넣지 않는다', () {
    final bad = [
      trade(qty: 0, due: 13),
      trade(qty: -1),
      trade(price: double.nan),
      trade(price: double.infinity),
      trade(price: 0),
      trade(due: 1),
      trade(entry: 14),
      trade(exit: 14, soldAt: 45, pnl: 10),
      trade(exit: 1, soldAt: 45, pnl: 10),
      trade(exit: 3, soldAt: 0, pnl: 10),
      trade(exit: 3, soldAt: double.nan, pnl: 10),
      trade(exit: 3, soldAt: 45, pnl: double.infinity),
      trade(exit: 3, soldAt: 45, pnl: double.nan),
      trade(exit: 3, soldAt: 45, pnl: 10, days: 0),
      trade(exit: 3, soldAt: 45, pnl: 10, days: -1),
      trade(exit: 3, pnl: 10),
      trade(exit: 3, soldAt: 45),
      trade(exit: 3),
      trade(soldAt: 45),
      trade(pnl: 10, due: 13),
      trade(days: 0),
    ];
    final book = inspect([...bad, trade(exit: 2, soldAt: 40, pnl: 0, days: 0)]);
    expect(book.unverifiedCount, bad.length);
    expect(book.dueCount, 0);
    expect(book.openCount, 0);
    expect(book.closedCount, 1);
    expect(book.query().rows.length, bad.length + 1);
    expect(book.query().realized, isNull);
    final unknown = book.query(filter: TradeFilter.unverified);
    expect(unknown.rows.every((r) => r.issue != null), isTrue);
    expect(unknown.rows.map((r) => r.trade).toSet(), bad.toSet());
    expect(book.query(filter: TradeFilter.closed).realized, 0);
    expect(inspect([trade()], end: null).unverifiedCount, 1);
    expect(
      BacktestTradeBook(
        [trade()],
        start: march(3),
        end: march(13),
      ).unverifiedCount,
      1,
    );
  });

  test('진입·청산·예정일, 수량, 태그 조건은 함께 적용한다', () {
    final book = inspect([
      trade(entry: 2, due: 13, tag: 'SF', qty: 28),
      trade(entry: 3, exit: 9, soldAt: 41, pnl: 1, tag: 'AG', qty: 3),
    ]);
    expect(
      book.query(search: ' sf   2026-03-02   28  20260313 ').rows.single.index,
      0,
    );
    expect(book.query(search: 'Ag 20260309 2026-03-03').rows.single.index, 1);
    expect(book.query(search: 'ag 20260313').rows, isEmpty);
    expect(book.query(search: 'sf', filter: TradeFilter.closed).rows, isEmpty);
    expect(book.query(search: '  ').rows.length, 2);
  });

  test('원본 순번으로 같은 날·같은 손익의 거래를 구분하며 미청산은 손익순 맨 뒤', () {
    final book = inspect([
      trade(entry: 3, hour: 14, exit: 4, soldAt: 41, pnl: 1),
      trade(entry: 3, hour: 9, exit: 4, soldAt: 41, pnl: 1),
      trade(entry: 2, exit: 3, soldAt: 39, pnl: -2),
      trade(entry: 5),
      trade(entry: 4, exit: 5, soldAt: 43, pnl: 5),
    ]);
    Iterable<int> ids(TradeOrder order) =>
        book.query(order: order).rows.map((r) => r.index);
    expect(ids(TradeOrder.newest), [3, 4, 0, 1, 2]);
    expect(ids(TradeOrder.oldest), [2, 0, 1, 4, 3]);
    expect(ids(TradeOrder.highest), [4, 0, 1, 2, 3]);
    expect(ids(TradeOrder.lowest), [2, 0, 1, 4, 3]);
    for (final sort in TradeOrder.values) {
      expect(book.query(order: sort).realized, 5);
    }
  });

  for (final count in [0, 1, 20, 21, 50, 51, 73, 5001]) {
    test('$count건의 첫 행부터 마지막 행까지 중복과 누락 없이 조회한다', () {
      final book = inspect(manyTrades(count), end: count + 3);
      final result = book.query();
      expect(result.pageCount, (count / 20).ceil());
      final all = [
        for (var i = 0; i < result.pageCount; i++) ...result.page(i),
      ];
      expect(
        all.map((r) => r.index),
        Iterable.generate(count, (i) => count - i - 1),
      );
      expect(result.closedCount, count);
      if (count > 0) {
        expect(result.realized, closeTo(count * 3.98, 1e-8));
        expect(book.query(search: 'FIRST').rows.single.index, 0);
        expect(
          identical(
            book.query(order: TradeOrder.oldest).rows.first.trade,
            all.last.trade,
          ),
          isTrue,
        );
      } else {
        expect(result.realized, isNull);
      }
      expect(result.rows.clear, throwsUnsupportedError);
    });
  }

  test('정렬을 바꾸어도 금액의 합은 같고 비유한 합계는 보류한다', () {
    final book = inspect([
      for (final pnl in [1e17, 1.0, -1e17])
        trade(exit: 3, soldAt: 41, pnl: pnl),
    ]);
    for (final order in TradeOrder.values) {
      expect(book.query(order: order).realized, 1);
    }
    final overflow = inspect(
      List.filled(2, trade(exit: 3, soldAt: 41, pnl: double.maxFinite)),
    );
    expect(overflow.query().realized, isNull);
  });

  test('신규 결과와 과거 결과는 실행 종료일로 같은 판정, 날짜 충돌은 보류', () {
    final raw = path(
      [point(1, 100), point(2, 100), point(13, 101)],
      trades: [trade(due: 13, hour: 22), trade(due: 14)],
    );
    final current = resultOf(raw, simulationEnd: march(13));
    final legacy = resultOf(raw);
    for (final result in [current, legacy]) {
      expect(result.pendingForcedExitCount, 1);
      expect(result.tradeBook.end, march(13));
      expect(result.tradeBook.query(filter: TradeFilter.due).rows.length, 1);
      expect(result.review.comparable, isTrue);
    }
    final mismatch = resultOf(raw, simulationEnd: march(14));
    expect(mismatch.review.comparable, isFalse);
    expect(mismatch.tradeBook.unverifiedCount, 2);
    expect(mismatch.pendingForcedExitCount, 0);
  });
}
