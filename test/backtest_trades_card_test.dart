import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_trade_book.dart';
import 'package:trade_bot/presentation/verification/backtest_trades_card.dart';
import 'support/lab_trades.dart';

Finder key(String value) => find.byKey(ValueKey(value));
Finder row(int i) => key('backtest-lab-trade-row-$i');
Finder get input => key('lab-trade-query');

Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> build(
  WidgetTester t,
  List<TradeRecord> trades, {
  int end = 78,
}) async {
  final book = BacktestTradeBook(trades, end: march(end));
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 26),
            child: BacktestTradesCard(book: book),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('320dp·두 배 글꼴, 73건 전체 합계와 마지막 페이지 13건·첫 거래·정렬·초기화', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await build(t, manyTrades(73));
    await tap(t, find.text('트레이드 목록'));
    expect(find.text('현재 1–20 / 73건'), findsOneWidget);
    expect(find.text('검색 결과 청산 73건 실현손익'), findsOneWidget);
    expect(find.text(r'+$290.54'), findsOneWidget);
    expect(row(72), findsOneWidget);
    expect(row(0), findsNothing);
    await tap(t, key('lab-trade-page-next'));
    expect(find.text('현재 21–40 / 73건'), findsOneWidget);
    expect(row(52), findsOneWidget);
    await tap(t, key('lab-trade-bottom-next'));
    expect(find.text('현재 41–60 / 73건'), findsOneWidget);
    expect(key('lab-trade-range').hitTestable(), findsOneWidget);
    await tap(t, find.text('마지막으로'));
    expect(find.text('현재 61–73 / 73건'), findsOneWidget);
    expect(row(0), findsOneWidget);
    expect(row(12), findsOneWidget);
    expect(row(13), findsNothing);
    expect(find.text(r'+$290.54'), findsOneWidget);
    await tap(t, find.textContaining('#1 · first SF'));
    expect(find.text('2026-03-03'), findsOneWidget);
    expect(find.text(r'$40.00'), findsOneWidget);
    expect(find.text(r'$42.00'), findsOneWidget);
    expect(find.text('1일'), findsOneWidget);
    await tap(t, key('lab-trade-order-oldest'));
    expect(find.text('현재 1–20 / 73건'), findsOneWidget);
    expect(row(0), findsOneWidget);
    await t.enterText(input, 'first 20260302 10주');
    await t.pumpAndSettle();
    expect(find.text('전체 73건 중 검색 결과 1건'), findsOneWidget);
    expect(find.text('검색 결과 청산 1건 실현손익'), findsOneWidget);
    expect(key('lab-trade-page-next'), findsNothing);
    await tap(t, key('lab-trade-filter-open'));
    expect(find.text('조건에 맞는 거래가 없습니다.'), findsOneWidget);
    await tap(t, key('lab-trade-reset'));
    expect(t.widget<TextField>(input).controller!.text, isEmpty);
    expect(row(72), findsOneWidget);
    expect(row(0), findsNothing);
    expect(find.text('현재 1–20 / 73건'), findsOneWidget);
  });

  testWidgets('미청산과 도래를 구분하고 불완전 기록이 섞이면 합계를 보류한다', (t) async {
    await build(t, [
      trade(due: 13, hour: 22, tag: 'SF'),
      trade(due: 14, tag: 'AG'),
      trade(exit: 9, due: 13, soldAt: 38, pnl: -4.01, tag: 'AG'),
      trade(exit: 6, due: 12, soldAt: 41, tag: 'SF'),
      trade(exit: 9, soldAt: 42, pnl: 4.13, tag: 'SF'),
    ], end: 13);
    await tap(t, find.text('트레이드 목록'));
    expect(find.textContaining('확인 필요 1건이 포함되어'), findsOneWidget);
    expect(find.text('보유중'), findsOneWidget);
    expect(find.text('예정일 도래 · 미청산'), findsOneWidget);
    expect(find.text('기록 확인 필요'), findsOneWidget);
    expect(find.text(r'+$0.12'), findsNothing);
    await tap(t, key('lab-trade-filter-closed'));
    expect(find.text(r'+$0.12'), findsOneWidget);
    await tap(t, key('lab-trade-order-lowest'));
    expect(t.getTopLeft(row(2)).dy, lessThan(t.getTopLeft(row(4)).dy));
    await tap(t, key('lab-trade-order-highest'));
    expect(t.getTopLeft(row(2)).dy, greaterThan(t.getTopLeft(row(4)).dy));
    await tap(t, key('lab-trade-filter-due'));
    expect(row(0), findsOneWidget);
    expect(row(1), findsNothing);
    expect(row(2), findsNothing);
    expect(find.text('검색 결과에 청산 거래가 없습니다.'), findsOneWidget);
    await tap(t, find.text('예정일 도래 · 미청산'));
    expect(find.text('2026-03-13'), findsOneWidget);
    expect(find.text('비용 차감 후 실현손익'), findsNothing);
    await tap(t, key('lab-trade-filter-open'));
    expect(find.text('미청산 2건은 실현손익에서 제외합니다.'), findsOneWidget);
    await t.enterText(input, 'AG 2026-03-14');
    await t.pumpAndSettle();
    expect(row(1), findsOneWidget);
    expect(row(0), findsNothing);
    await tap(t, find.byTooltip('검색어 지우기'));
    await tap(t, key('lab-trade-filter-unverified'));
    await tap(t, find.text('기록 확인 필요'));
    expect(find.textContaining('청산가와 손익 기록이 완전하지'), findsOneWidget);
    expect(find.textContaining('NaN'), findsNothing);
  });

  testWidgets('실행을 바꾸면 빈 상태·검색·정렬·페이지가 새로 시작한다', (t) async {
    await build(t, []);
    await tap(t, find.text('트레이드 목록'));
    expect(find.text('트레이드 없음'), findsOneWidget);
    expect(input, findsNothing);
    await build(t, manyTrades(51));
    await tap(t, find.text('트레이드 목록'));
    await tap(t, key('lab-trade-order-oldest'));
    await t.enterText(input, 'sf');
    await t.pumpAndSettle();
    await tap(t, key('lab-trade-page-next'));
    await build(t, manyTrades(50));
    expect(input, findsNothing);
    await tap(t, find.text('트레이드 목록'));
    expect(t.widget<TextField>(input).controller!.text, isEmpty);
    expect(find.text('현재 1–20 / 50건'), findsOneWidget);
    expect(row(49), findsOneWidget);
    expect(row(0), findsNothing);
  });
}
