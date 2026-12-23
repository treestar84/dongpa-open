import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/presentation/theme/colors.dart';
import 'package:trade_bot/presentation/widgets/monthly_pnl_heatmap.dart';

DailyPerformance _perf(String date, double assets) => DailyPerformance(
  date: date,
  totalAssets: assets,
  cashBalance: 0,
  holdingQty: 0,
  realizedPnlToDate: 0,
  unrealizedPnl: 0,
  drawdownRate: 0,
);

Future<void> _pump(WidgetTester tester, Map<DateTime, double> dailyPnl) async {
  await tester.binding.setSurfaceSize(const Size(420, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MonthlyPnlHeatmap(dailyPnl: dailyPnl),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('dailyPnlFromHistory', () {
    test('총자산 전일 대비 증감을 손익으로 계산하고 첫날은 제외', () {
      final map = dailyPnlFromHistory([
        _perf('2026-03-02', 10000),
        _perf('2026-03-03', 10120),
        _perf('2026-03-04', 9980),
      ]);
      expect(map[DateTime(2026, 3, 2)], isNull); // 기준일 없음
      expect(map[DateTime(2026, 3, 3)], closeTo(120, 1e-9));
      expect(map[DateTime(2026, 3, 4)], closeTo(-140, 1e-9));
    });
  });

  group('heatmapCellColor', () {
    test('양수는 이익색(핑크) 계열, 음수는 손실색(파랑) 계열, 무데이터는 회색', () {
      final positive = heatmapCellColor(100, 100);
      final negative = heatmapCellColor(-100, 100);
      final none = heatmapCellColor(null, 100);
      // 핑크(positive)는 red 채널 우세, 파랑(negative)은 blue 채널 우세.
      expect(positive.r, greaterThan(positive.b));
      expect(negative.b, greaterThan(negative.r));
      expect(none, AppColors.surfaceVariant);
      expect(heatmapCellColor(0, 100), AppColors.surfaceVariant);
    });

    test('손익 크기가 클수록 농도가 짙어진다', () {
      final weak = heatmapCellColor(20, 100);
      final strong = heatmapCellColor(100, 100);
      expect(strong.r, greaterThan(weak.r));
    });
  });

  testWidgets('히트맵이 렌더되고 데이터 있는 날 셀이 존재한다', (tester) async {
    await _pump(tester, {DateTime(2026, 3, 3): 120, DateTime(2026, 3, 4): -80});
    expect(find.byKey(const ValueKey('heatmap-month-label')), findsOneWidget);
    expect(find.text('2026년 3월'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('heatmap-cell-2026-03-03')),
      findsOneWidget,
    );
  });

  testWidgets('셀 색 매핑: 양수/음수/무데이터', (tester) async {
    await _pump(tester, {
      DateTime(2026, 3, 3): 120,
      DateTime(2026, 3, 4): -120,
    });

    Color cellColor(String key) {
      final container = tester.widget<Container>(find.byKey(ValueKey(key)));
      return (container.decoration as BoxDecoration).color!;
    }

    final gain = cellColor('heatmap-cell-2026-03-03');
    final loss = cellColor('heatmap-cell-2026-03-04');
    final empty = cellColor('heatmap-cell-2026-03-10'); // 데이터 없는 날

    expect(gain.r, greaterThan(gain.b));
    expect(loss.b, greaterThan(loss.r));
    expect(empty, AppColors.surfaceVariant);
  });

  testWidgets('월 전환: 다음 달로 이동하면 라벨이 바뀐다', (tester) async {
    await _pump(tester, {DateTime(2026, 2, 10): 50, DateTime(2026, 3, 3): 120});
    // 최신 데이터 월(3월)에서 시작.
    expect(find.text('2026년 3월'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('heatmap-prev-month')));
    await tester.pumpAndSettle();
    expect(find.text('2026년 2월'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('heatmap-next-month')));
    await tester.pumpAndSettle();
    expect(find.text('2026년 3월'), findsOneWidget);
  });

  testWidgets('계좌 기록이 바뀌면 표시한 달을 새 범위에 맞추고 빠진 날과 0을 구분한다', (t) async {
    final data = ValueNotifier(<DateTime, double>{DateTime(2026, 7, 10): 12});
    addTearDown(data.dispose);
    final semantics = t.ensureSemantics();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ValueListenableBuilder(
              valueListenable: data,
              builder: (_, value, _) => MonthlyPnlHeatmap(dailyPnl: value),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2026년 7월'), findsOneWidget);
    data.value = {DateTime(2026, 4, 10): 0};
    await t.pumpAndSettle();
    expect(find.text('2026년 4월'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('4월 10일, 변동 없음')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('4월 11일, 미기록')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('셀 탭 시 손익 스낵바가 뜬다', (tester) async {
    await _pump(tester, {DateTime(2026, 3, 3): 120});
    await tester.tap(find.byKey(const ValueKey('heatmap-cell-2026-03-03')));
    await tester.pump();
    expect(find.textContaining('3월 3일'), findsOneWidget);
  });
}
