import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/design_system/ds_motion.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/widgets/history_chart.dart';
import 'package:trade_bot/presentation/widgets/money_text.dart';

final _points = [
  HistoryChartPoint(DateTime(2026, 1, 1), 1000.13),
  HistoryChartPoint(DateTime(2026, 3, 5), 902.54),
  HistoryChartPoint(DateTime(2026, 4, 1), 1100.75),
];

Future<void> _pump(
  WidgetTester tester, {
  List<HistoryChartPoint>? points,
  bool reduced = false,
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(const Size(320, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduced,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            HistoryChart(
              title: '자산 추이',
              sourceLabel: '계산 원장 · USD',
              points: points ?? _points,
              formatValue: formatUsd,
            ),
            const SizedBox(height: 1500),
            const Text('스크롤 끝'),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'keeps exact observations and calendar spacing; range is relative to latest record',
    (tester) async {
      await _pump(tester);
      var chart = tester.widget<LineChart>(find.byType(LineChart));
      final spots = chart.data.lineBarsData.single.spots;
      expect(spots.map((p) => p.y), [1000.13, 902.54, 1100.75]);
      expect(spots[1].x - spots[0].x, 63);
      expect(spots[2].x - spots[1].x, 27);
      expect(chart.duration, Duration.zero);
      expect(find.text(r'$1,100.75'), findsOneWidget);
      await tester.tap(find.text('30일'));
      await tester.pumpAndSettle();
      chart = tester.widget<LineChart>(find.byType(LineChart));
      expect(chart.data.lineBarsData.single.spots.map((p) => p.y), [
        902.54,
        1100.75,
      ]);
      expect(find.text('2개 기록'), findsOneWidget);
      await tester.tap(find.text('전체'));
      await tester.pumpAndSettle();
      expect(find.text('3개 기록'), findsOneWidget);
    },
  );

  testWidgets(
    'tap and long press inspect exact dates; previous, next and latest remain usable',
    (tester) async {
      await _pump(tester);
      final plot = find.byKey(const ValueKey('history-chart-plot'));
      final rect = tester.getRect(plot);
      await tester.tapAt(Offset(rect.left + 2, rect.center.dy));
      await tester.pumpAndSettle();
      expect(find.text(r'$1,000.13'), findsOneWidget);
      expect(find.text('선택한 기록 · 2026.01.01'), findsOneWidget);
      await tester.tap(find.byTooltip('다음 기록'));
      await tester.pumpAndSettle();
      expect(find.text(r'$902.54'), findsOneWidget);
      final gesture = await tester.startGesture(
        Offset(rect.left + 2, rect.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(Offset(rect.right - 2, rect.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text(r'$1,100.75'), findsOneWidget);
      await tester.tap(find.text('최신'));
      await tester.pumpAndSettle();
      expect(find.text('최신 기록 · 2026.04.01'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'vertical drag over chart scrolls the page instead of selecting a price',
    (tester) async {
      await _pump(tester);
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      await tester.drag(
        find.byKey(const ValueKey('history-chart-plot')),
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(50));
      expect(find.text('최신 기록 · 2026.04.01'), findsOneWidget);
    },
  );

  testWidgets(
    'expanded sheet preserves source and range and closes with reduced motion',
    (tester) async {
      await _pump(tester, reduced: true, scale: 1.6);
      await tester.tap(find.text('30일'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('자산 추이 크게 보기'));
      await tester.pumpAndSettle();
      expect(find.text('계산 원장 · USD').hitTestable(), findsOneWidget);
      expect(find.text('2개 기록'), findsWidgets);
      final context = tester.element(find.byTooltip('차트 닫기'));
      expect(DsMotion.sheet(context).duration, Duration.zero);
      final segment = tester.widget<SegmentedButton<int>>(
        find.byType(SegmentedButton<int>).last,
      );
      expect(segment.selected, {0});
      expect(segment.style!.animationDuration, Duration.zero);
      await tester.tap(find.byTooltip('차트 닫기'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('차트 닫기'), findsNothing);
      expect(find.text('2개 기록'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty and invalid data do not become a zero-value chart', (
    tester,
  ) async {
    await _pump(tester, points: []);
    expect(find.byType(LineChart), findsNothing);
    expect(find.text('아직 표시할 기록이 없습니다.'), findsOneWidget);
    await _pump(
      tester,
      points: [HistoryChartPoint(DateTime(2026), double.nan)],
    );
    expect(find.byType(LineChart), findsNothing);
    expect(find.textContaining('유효하지 않은 값'), findsOneWidget);
  });

  testWidgets('a single zero observation remains a visible real point', (
    tester,
  ) async {
    await _pump(tester, points: [HistoryChartPoint(DateTime(2026), 0)]);
    final chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData.single.spots.single.y, 0);
    expect(chart.data.maxX, greaterThan(chart.data.minX));
    expect(chart.data.maxY, greaterThan(chart.data.minY));
    expect(find.text(r'$0.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
