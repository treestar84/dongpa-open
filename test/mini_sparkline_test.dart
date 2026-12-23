import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/widgets/mini_sparkline.dart';

Future<void> _pump(WidgetTester tester, List<double> values) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(child: MiniSparkline(values: values)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('값이 2개 이상이면 LineChart를 렌더한다', (tester) async {
    await _pump(tester, [100, 110, 105, 130]);
    expect(find.byType(LineChart), findsOneWidget);
  });

  testWidgets('값이 부족하면 아무것도 그리지 않는다', (tester) async {
    await _pump(tester, [100]);
    expect(find.byType(LineChart), findsNothing);
  });
}
