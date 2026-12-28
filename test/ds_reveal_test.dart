import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/design_system/ds_motion.dart';

void main() {
  for (final mode in ['disabled', 'accessible', 'animated']) {
    testWidgets('DsReveal handles async content and collapse · $mode', (
      tester,
    ) async {
      Widget panel(double height, {bool visible = true}) => MediaQuery(
        data: MediaQueryData(
          disableAnimations: mode == 'disabled',
          accessibleNavigation: mode == 'accessible',
        ),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: DsReveal(
              visible: visible,
              child: SizedBox(
                key: const ValueKey('content'),
                height: height,
                width: 300,
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(panel(24));
      await tester.pumpWidget(panel(100));
      expect(tester.takeException(), isNull);
      expect(
        find.byType(AnimatedSize),
        mode == 'animated' ? findsOneWidget : findsNothing,
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(DsReveal)).height, 100);
      await tester.pumpWidget(panel(100, visible: false));
      expect(find.byKey(const ValueKey('content')), findsNothing);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(DsReveal)).height, 0);
    });
  }
}
