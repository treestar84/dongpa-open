import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/app.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/presentation/guide/guide_entry.dart';
import 'package:trade_bot/presentation/guide/operating_guide_screen.dart';
import 'package:trade_bot/presentation/guide/operating_guide_steps.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/security_provider.dart';

Finder _guideTitle(String title) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.semanticsLabel == title &&
      w.data?.replaceAll('\u2060', '') == title,
  description: 'guide title $title',
);

extension on WidgetTester {
  Future<void> tapVisible(Finder target) async {
    if (target.evaluate().isEmpty) {
      await scrollUntilVisible(
        target,
        240,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await Scrollable.ensureVisible(element(target), alignment: .5);
    await pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    await tap(target);
    await pumpAndSettle();
  }
}

void main() {
  setUpAll(tz.initializeTimeZones);
  testWidgets(
    'opening the guide directly stays behind the existing app security boundary',
    (t) async {
      final security = Completer<SecuritySettings>();
      final router = createTradeRouter(initialLocation: operatingGuidePath);
      addTearDown(router.dispose);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith((_) => security.future),
            activeBrokerRepositoryProvider.overrideWith((_) async => null),
            accountSnapshotProvider.overrideWith((_) async => null),
            dongpaStateProvider.overrideWith(
              (_) async => throw const BusinessError('오프라인 테스트'),
            ),
            dongpaPriceDataProvider.overrideWith(
              (_) async => throw const BusinessError('오프라인 테스트'),
            ),
          ],
          child: MaterialApp.router(routerConfig: router, theme: AppTheme.dark),
        ),
      );
      await t.pump();
      expect(find.byType(OperatingGuideScreen), findsNothing);
      security.complete(
        const SecuritySettings(
          appLockEnabled: false,
          screenProtectionEnabled: false,
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(OperatingGuideScreen), findsOneWidget);
      expect(_guideTitle(EasyGuideStep.today.title), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  test(
    'device preferences restore the reading position and daily routine independently of the account',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final writer = ProviderContainer(
        observers: [NavSectionPersistenceObserver(prefs)],
      );
      addTearDown(writer.dispose);
      for (final expected in const [
        GuideProgress(intro: EasyGuideStep.orders),
        GuideProgress(step: GuideStep.limits),
        GuideProgress(step: GuideStep.limits, intro: EasyGuideStep.balance),
        GuideProgress(finished: true),
        GuideProgress(step: GuideStep.adjust, finished: true),
      ]) {
        writer.read(operatingGuideProgressProvider.notifier).state = expected;
        final reader = ProviderContainer(overrides: navSectionOverrides(prefs));
        final restored = reader.read(operatingGuideProgressProvider);
        expect(
          (restored.step, restored.intro, restored.finished),
          (expected.step, expected.intro, expected.finished),
        );
        reader.dispose();
      }
      expect(prefs.getKeys(), {'nav.operatingGuide'});
      final legacy = GuideProgress.restore('read/limits');
      expect(legacy.step, GuideStep.limits);
      expect(legacy.showsIntro, isFalse);
      expect(
        legacy.atIntro(EasyGuideStep.orders).finishIntro().stored,
        'read/limits',
      );
      expect(GuideProgress.restore('done/').showsIntro, isFalse);
      expect(GuideProgress.restore('done/adjust').step, GuideStep.adjust);
      expect(
        GuideProgress.restore('read/limits/obsolete').step,
        GuideStep.limits,
      );
      for (final old in [true, 'read/obsolete', 'invalid']) {
        expect(GuideProgress.restore(old).step, isNull);
      }
    },
  );

  testWidgets(
    'a newcomer can leave, resume, and finish three pages without an account',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 660);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final router = GoRouter(
        initialLocation: '/today',
        routes: [
          GoRoute(
            path: '/today',
            builder: (_, _) => const Scaffold(body: GuideHomeHeading()),
            routes: [
              GoRoute(
                path: 'guide',
                builder: (_, _) => const OperatingGuideScreen(),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      int brokerReads = 0;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            activeBrokerRepositoryProvider.overrideWith((_) async {
              brokerReads++;
              return null;
            }),
          ],
          child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
        ),
      );

      await t.pumpAndSettle();
      final next = find.byKey(const ValueKey('easy-guide-next'));
      await t.tapVisible(find.text('처음 사용법'));
      expect(_guideTitle(EasyGuideStep.today.title), findsOneWidget);
      expect(_guideTitle(GuideStep.rehearse.title), findsNothing);
      await t.tapVisible(next);
      expect(find.text('예시 · 3주를 주문한 경우'), findsOneWidget);
      expect(find.text('2주 체결 · 1주 미체결'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tapVisible(find.text('사용법 이어보기'));
      expect(_guideTitle(EasyGuideStep.orders.title), findsOneWidget);
      await t.tapVisible(find.text('이전'));
      expect(_guideTitle(EasyGuideStep.today.title), findsOneWidget);
      await t.tapVisible(next);
      await t.tapVisible(next);
      expect(_guideTitle(EasyGuideStep.balance.title), findsOneWidget);
      await t.tapVisible(find.text('오늘로 가기'));
      expect(router.state.uri.path, '/today');
      await t.tapVisible(find.text('일상 운용 순서'));
      expect(find.text('장 마감 후'), findsOneWidget);
      expect(_guideTitle(GuideStep.adjust.title), findsNothing);
      await t.tapVisible(find.text('처음 사용법 다시 보기'));
      expect(_guideTitle(EasyGuideStep.today.title), findsOneWidget);
      expect(brokerReads, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a detailed reader can try the short guide and return to the saved step',
    (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            operatingGuideProgressProvider.overrideWith(
              (_) => GuideProgress.restore('read/limits'),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const OperatingGuideScreen(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(_guideTitle(GuideStep.limits.title), findsOneWidget);
      await t.tapVisible(find.text('처음 사용법 보기'));
      await t.tapVisible(find.byKey(const ValueKey('easy-guide-next')));
      expect(_guideTitle(EasyGuideStep.orders.title), findsOneWidget);
      await t.tapVisible(find.text('읽던 가이드로'));
      expect(_guideTitle(GuideStep.limits.title), findsOneWidget);
    },
  );

  testWidgets(
    'guide actions stay reachable in landscape and tablet layouts with reduced motion',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = 2;
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      for (final size in [
        const Size(760, 344),
        const Size(1024, 768),
        const Size(375, 812),
      ]) {
        t.view.physicalSize = size;
        await t.pumpWidget(
          ProviderScope(
            key: ValueKey(size),
            overrides: [
              operatingGuideProgressProvider.overrideWith(
                (_) => const GuideProgress(step: GuideStep.limits),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark,
              home: const OperatingGuideScreen(),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('목차').hitTestable(), findsOneWidget);
        final next = find.byKey(const ValueKey('guide-next'));
        await t.scrollUntilVisible(
          next,
          200,
          scrollable: find.byType(Scrollable),
        );
        await Scrollable.ensureVisible(t.element(next), alignment: .5);
        await t.pumpAndSettle();
        await t.tap(next.hitTestable());
        await t.pumpAndSettle();
        expect(_guideTitle(GuideStep.fills.title), findsOneWidget);
      }
    },
  );

  testWidgets(
    'all steps are readable without a broker and the daily routine reopens at large text',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(344, 700);
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      int brokerReads = 0;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            activeBrokerRepositoryProvider.overrideWith((_) async {
              brokerReads++;
              return null;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const OperatingGuideScreen(),
          ),
        ),
      );

      await t.pumpAndSettle();
      await t.tapVisible(find.text('설정·운용 가이드'));
      await t.tapVisible(find.byKey(const ValueKey('guide-index-rehearse')));
      for (final step in GuideStep.values) {
        expect(_guideTitle(step.title), findsOneWidget);
        await t.tapVisible(find.byKey(const ValueKey('guide-next')));
      }
      expect(find.text('일상 운용 순서'), findsOneWidget);
      await t.tapVisible(find.text('필요할 때 더 보기'));
      await t.tapVisible(_guideTitle(GuideStep.adjust.title));
      expect(find.text(GuideStep.adjust.instruction), findsOneWidget);
      await t.tap(find.byTooltip('일상 운용 순서로 돌아가기'));
      await t.pumpAndSettle();
      await t.tapVisible(find.text('설정·운용 가이드'));
      await t.pumpAndSettle();
      await t.tapVisible(find.byKey(const ValueKey('guide-index-unknown')));
      await t.tapVisible(find.text('이전 단계'));
      expect(_guideTitle(GuideStep.fills.title), findsOneWidget);
      expect(brokerReads, 0);
      expect(t.takeException(), isNull);
    },
  );
}
