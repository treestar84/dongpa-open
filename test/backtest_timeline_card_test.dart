import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/presentation/verification/backtest_timeline_card.dart';
import 'support/lab_results.dart';

Finder byKey(String name) => find.byKey(ValueKey(name));

Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> build(WidgetTester t, BacktestRunResult result) async {
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: BacktestTimelineCard(result: result),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> narrow(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(320, 640));
  addTearDown(() => t.binding.setSurfaceSize(null));
  t.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  final sample = resultOf(
    path([
      point(-1, 120),
      point(0, 100),
      point(2, 105),
      point(3, 94.5),
      point(4, 120),
      point(33, 100),
      point(34, 110),
    ]),
    benchmark: [
      point(-1, 120),
      point(0, 100),
      point(2, 99),
      point(3, 98),
      point(4, 102),
      point(33, 100),
      point(34, 102),
    ],
  );

  testWidgets('월·연도·거래일을 이동하고 두 고점 기준을 구분한다', (t) async {
    await narrow(t);
    await build(t, sample);
    await tap(t, find.text('기간별 성과와 낙폭'));
    expect(find.text('2026년 4월'), findsOneWidget);
    expect(find.text('2026-04-03'), findsOneWidget);
    expect(find.text('같은 기간 단순 보유'), findsOneWidget);
    await tap(t, byKey('lab-period-previous'));
    expect(find.text('2026년 3월'), findsOneWidget);
    expect(find.text('+18.00%p'), findsOneWidget);
    expect(find.text('-10.00%'), findsOneWidget);
    await tap(t, byKey('lab-session-previous'));
    expect(find.text('2026-03-03'), findsOneWidget);
    expect(find.text('-21.25%'), findsOneWidget);
    expect(find.text(r'$94.50'), findsNWidgets(2));
    await tap(t, find.text('연도별'));
    expect(find.text('2026년'), findsOneWidget);
    expect(find.text('2026-03-03'), findsOneWidget);
    expect(find.text('-21.25%'), findsNWidgets(2));
    await tap(t, byKey('lab-session-next'));
    expect(find.text('2026-03-04'), findsOneWidget);
    await tap(t, find.text('월별'));
    await tap(t, byKey('lab-period-next'));
    expect(find.text('2026-04-03'), findsOneWidget);
    await build(t, resultOf(path([point(0, 110), point(2, 100)])));
    expect(find.text('거래일 상세'), findsNothing);
    await tap(t, find.text('기간별 성과와 낙폭'));
    expect(find.text('2026년 3월'), findsOneWidget);
    expect(find.text('2026-03-02'), findsOneWidget);
    expect(byKey('lab-session-picker'), findsNothing);
  });

  testWidgets('320dp 2배 글꼴에서 날짜 검색, 낙폭 이동과 저점 거래일 연결', (t) async {
    await narrow(t);
    await build(t, sample);
    await tap(t, find.text('기간별 성과와 낙폭'));
    await tap(t, byKey('lab-period-picker'));
    final input = byKey('lab-date-filter');
    await t.enterText(input, '199502');
    await t.pumpAndSettle();
    expect(find.text('일치하는 날짜가 없습니다.'), findsOneWidget);
    await t.enterText(input, '2026-03');
    await t.pumpAndSettle();
    await tap(t, find.widgetWithText(ListTile, '2026년 3월'));
    expect(find.text('2026-03-04'), findsOneWidget);
    await tap(t, byKey('lab-session-picker'));
    await t.enterText(input, '20260302');
    await t.pumpAndSettle();
    await tap(t, find.widgetWithText(ListTile, '2026-03-02'));
    expect(find.text('2026-03-02'), findsOneWidget);
    await tap(t, find.text('낙폭 구간'));
    expect(find.text('3거래일'), findsOneWidget);
    expect(find.text('2026-03-03'), findsOneWidget);
    await tap(t, find.text('미회복'));
    expect(find.text('종료일 현재 미회복'), findsOneWidget);
    expect(find.text('2거래일'), findsOneWidget);
    await tap(t, find.text('가장 긴 구간'));
    expect(find.text('3거래일'), findsOneWidget);
    await tap(t, byKey('lab-drawdown-next'));
    expect(find.text('2026-04-02'), findsOneWidget);
    await tap(t, byKey('lab-drawdown-previous'));
    await tap(t, byKey('lab-drawdown-picker'));
    await t.enterText(input, '0402');
    await t.pumpAndSettle();
    await tap(t, find.widgetWithText(ListTile, '저점 2026-04-02'));
    await tap(t, find.text('가장 깊은 구간'));
    await tap(t, find.text('저점 거래일 보기'));
    expect(find.text('2026년 3월'), findsOneWidget);
    expect(find.text('2026-03-03'), findsOneWidget);
    expect(find.text('-21.25%'), findsOneWidget);
  });

  testWidgets('성과선 양끝 선택, 수평선과 비교 제외 및 낙폭 없는 경로', (t) async {
    await narrow(t);
    await build(
      t,
      resultOf(
        path([point(0, 100), point(2, 100), point(3, 100)]),
        benchmark: [],
      ),
    );
    await tap(t, find.text('기간별 성과와 낙폭'));
    expect(find.text('같은 기간 단순 보유'), findsNothing);
    expect(find.text('전략 − 단순 보유'), findsNothing);
    final plot = byKey('lab-session-plot');
    await t.ensureVisible(plot);
    await t.pumpAndSettle();
    await t.tapAt(t.getRect(plot).centerLeft + const Offset(1, 0));
    await t.pumpAndSettle();
    expect(find.text('2026-03-02'), findsOneWidget);
    await t.tapAt(t.getRect(plot).centerRight - const Offset(1, 0));
    await t.pumpAndSettle();
    expect(find.text('2026-03-03'), findsOneWidget);
    await tap(t, find.text('낙폭 구간'));
    expect(find.text('이전 고점보다 낮았던 거래일이 없습니다.'), findsOneWidget);
  });

  testWidgets('전액 손실 이후의 기간 수익률은 미산출이고 미회복 구간은 남는다', (t) async {
    await narrow(t);
    await build(t, resultOf(path([point(0, 100), point(2, 0), point(33, 0)])));
    await tap(t, find.text('기간별 성과와 낙폭'));
    expect(find.text('미산출'), findsNWidgets(3));
    expect(find.text('-100.00%'), findsOneWidget);
    await tap(t, find.text('낙폭 구간'));
    expect(find.text('종료일 현재 미회복'), findsOneWidget);
    expect(find.text('2거래일'), findsOneWidget);
    await tap(t, find.text('저점 거래일 보기'));
    expect(find.text('2026-03-02'), findsOneWidget);
  });
  testWidgets('UTC 23시 월말 표시와 출금은 거래일 라벨을 유지한다', (t) async {
    await narrow(t);
    final close = point(31, 99, hour: 23);
    final raw = path(
      [point(30, 100, hour: 23), close],
      flows: [BacktestCashFlow(date: close.date, withdrawal: 4)],
    );
    await build(
      t,
      resultOf(raw, performance: timeWeightedSeries(raw), withdrawals: 4),
    );
    await tap(t, find.text('기간별 성과와 낙폭'));
    expect(find.text('2026년 3월'), findsOneWidget);
    expect(find.text('2026-03-31'), findsOneWidget);
    expect(find.text('2026-04-01'), findsNothing);
    expect(find.text(r'$4.00'), findsOneWidget);
    expect(find.text(r'$103.00'), findsOneWidget);
    expect(find.text(r'$99.00'), findsOneWidget);
  });
}
