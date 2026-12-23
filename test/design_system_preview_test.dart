import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:trade_bot/app.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/widgets/section_card.dart';
import 'package:trade_bot/presentation/widgets/top_category_tabs.dart';

void main() {
  test('app button themes share the 8dp corner scale', () {
    final theme = AppTheme.dark;
    const states = <WidgetState>{};

    final elevatedShape = theme.elevatedButtonTheme.style?.shape?.resolve(
      states,
    );
    final outlinedShape = theme.outlinedButtonTheme.style?.shape?.resolve(
      states,
    );
    final textShape = theme.textButtonTheme.style?.shape?.resolve(states);
    final filledShape = theme.filledButtonTheme.style?.shape?.resolve(states);
    final iconShape = theme.iconButtonTheme.style?.shape?.resolve(states);

    for (final shape in [
      elevatedShape,
      outlinedShape,
      textShape,
      filledShape,
      iconShape,
      theme.chipTheme.shape,
    ]) {
      expect(shape, isA<RoundedRectangleBorder>());
      final rounded = shape! as RoundedRectangleBorder;
      expect(rounded.borderRadius, BorderRadius.circular(8));
    }
  });

  testWidgets('top category tabs render as text only', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: TopCategoryTabs<String>(
            items: const ['오늘', '지표'],
            selected: '오늘',
            labelOf: (item) => item,
            onChanged: (_) {},
          ),
        ),
      ),
    );

    final selectedText = tester.widget<Text>(find.text('오늘'));
    final unselectedText = tester.widget<Text>(find.text('지표'));
    final materials = tester.widgetList<Material>(
      find.descendant(
        of: find.byType(TopCategoryTab),
        matching: find.byType(Material),
      ),
    );

    expect(materials, isNotEmpty);
    for (final material in materials) {
      expect(material.color, Colors.transparent);
      expect(material.borderRadius, isNull);
    }
    final selectedWeight = selectedText.style?.fontWeight ?? FontWeight.normal;
    final unselectedWeight =
        unselectedText.style?.fontWeight ?? FontWeight.normal;
    expect(selectedWeight.value, greaterThan(unselectedWeight.value));
  });

  testWidgets('section panels keep surface without outer border', (
    tester,
  ) async {
    final cardShape = AppTheme.dark.cardTheme.shape;
    expect(cardShape, isA<RoundedRectangleBorder>());
    expect((cardShape! as RoundedRectangleBorder).side, BorderSide.none);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const Scaffold(
          body: SectionCard(title: '패널', child: Text('내용')),
        ),
      ),
    );

    final material = tester.widget<Material>(
      find.descendant(
        of: find.byType(SectionCard),
        matching: find.byType(Material),
      ),
    );
    final shape = material.shape;

    expect(shape, isA<RoundedRectangleBorder>());
    expect((shape! as RoundedRectangleBorder).side, BorderSide.none);
  });

  testWidgets('design system preview renders current mobile components', (
    tester,
  ) async {
    final router = createTradeRouter(initialLocation: '/design-system');
    addTearDown(router.dispose);

    await tester.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp.router(
        theme: AppTheme.dark,
        routerConfig: router,
        debugShowCheckedModeBanner: false,
      ),
    );
    await tester.pump();

    expect(find.text('디자인 시스템 미리보기'), findsOneWidget);
    expect(find.text('동파 트레이더 모바일 UI'), findsOneWidget);
    expect(find.text('저장'), findsOneWidget);
    expect(find.text('전체 주문/경고 출력'), findsOneWidget);
  });
}
