import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/operations/portfolio_review_sheet.dart';

void main() {
  testWidgets(
    'frozen November comparison opens offline and switches without changing live allocation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PortfolioReviewButton())),
      );
      await tester.tap(find.text('과거 운용 비교'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2026-11-30'), findsOneWidget);
      expect(find.text('11월 수익률 -2.81%'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('동파 SOXL 단독').last);
      await tester.pumpAndSettle();
      expect(find.text('11월 수익률 -7.96%'), findsOneWidget);
      expect(find.text('고점에서 가장 크게 하락한 폭 21.95%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
