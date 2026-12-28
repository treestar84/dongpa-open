import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/providers/account_read_provider.dart';
import 'package:trade_bot/app.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/domain/performance/session_performance.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/presentation/guide/operating_guide_steps.dart';
import 'package:trade_bot/presentation/history/order_lifecycle_card.dart';
import 'package:trade_bot/presentation/operations/dongpa_automation_card.dart';
import 'package:trade_bot/presentation/operations/dongpa_close_card.dart';
import 'package:trade_bot/presentation/operations/dongpa_operating_card.dart';
import 'package:trade_bot/presentation/operations/dongpa_rehearsal_card.dart';
import 'package:trade_bot/presentation/operations/ops_strategy_settings_section.dart';
import 'package:trade_bot/presentation/settings/settings_tab.dart';
import 'package:trade_bot/presentation/shell/app_bottom_nav.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/widgets/korean_text.dart';
import 'package:trade_bot/presentation/today/today_execution_status.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_automation_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/order_coordinator_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/paper_provider.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

import 'design_preview_app.dart' show designPreviewDongpaState;

class _Offline extends HttpOverrides {
  int attempts = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('Offline guide fixture');
  }
}

void main() => runGuideJourney(ready: false);

void runGuideJourney({required bool ready}) {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final offline = _Offline();
  HttpOverrides.global = offline;
  tz.initializeTimeZones();
  testWidgets('from Today through every guide target, back to a saved routine', (
    t,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('nav.operatingGuide');
    final release = Completer<void>();
    final plan = ready ? designPreviewDongpaState() : null;
    // A regular Monday session keeps the trading-day checklist mounted.
    final now = DateTime.utc(2026, 12, 28, 15);
    final dbPath =
        '${await getDatabasesPath()}/guide-qa-${DateTime.now().microsecondsSinceEpoch}.db';
    final db = await AppDatabase.open(path: dbPath);
    addTearDown(() async {
      await db.close();
      await deleteDatabase(dbPath);
    });
    final snapshot = AccountSnapshot(
      environment: 'mock',
      fetchedAt: now,
      balance: const AccountBalance(
        cashUsd: 200,
        totalEvalUsd: 0,
        unrealizedPnlUsd: 0,
        positions: [],
      ),
      pendingOrders: const [],
      filledOrders: const [],
    );
    final container = ProviderContainer(
      observers: [NavSectionPersistenceObserver(prefs)],
      overrides: [
        ...navSectionOverrides(prefs),
        orderClockProvider.overrideWithValue(() => now),
        dongpaNowProvider.overrideWithValue(now),
        orderDatabaseOpenerProvider.overrideWithValue(() async => db),
        securitySettingsProvider.overrideWith(
          (_) async => const SecuritySettings(
            appLockEnabled: false,
            screenProtectionEnabled: false,
          ),
        ),
        activeBrokerRepositoryProvider.overrideWith((_) async => null),
        activeBrokerConfigStatusProvider.overrideWith(
          (_) async => const BrokerConfigStatus(
            brokerId: BrokerId.kis,
            isConfigured: false,
          ),
        ),
        confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
        kisConfigProvider.overrideWith((_) async => null),
        kiwoomConfigProvider.overrideWith((_) async => null),
        orderAccountScopeProvider.overrideWith((_) async => null),
        // A synthetic ready plan must not start coordination reads for
        // strategies outside this journey.
        bigloopCoordinationProvider.overrideWith((_) async => null),
        accountSnapshotProvider.overrideWith((_) async => snapshot),
        // A disconnected training example must never query a live identity.
        accountReadProvider.overrideWith(
          (_) => AccountRead(AccountReadStatus.current, snapshot),
        ),
        dongpaStateProvider.overrideWith((_) async {
          await release.future;
          if (plan != null) return plan;
          throw const BusinessError('연습용 미연결 상태');
        }),
        dongpaPriceDataProvider.overrideWith(
          (_) async => throw const BusinessError('오프라인 예시'),
        ),
        strategyRunStatesProvider.overrideWith((_) async => []),
        trackedOrdersProvider.overrideWith((_) async => []),
        brokerObservationProvider.overrideWith((_) async => null),
        haltTrippedProvider.overrideWith((_) async => true),
        paperSettleOnEntryProvider.overrideWith((_) async => 0),
        sessionPerformanceAutoRecordProvider.overrideWith(
          (_) async => ready
              ? const PerformanceResult.saveFailed()
              : const PerformanceResult.deferred(PerformanceHold.source),
        ),
        unknownOrderResolutionProvider.overrideWith((_) async {}),
      ],
    );
    final router = createTradeRouter();
    addTearDown(router.dispose);
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.dark,
          routerConfig: router,
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    Future<void> settle() async {
      await t.pump();
      await t.pumpAndSettle(
        const Duration(milliseconds: 80),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 13),
      );
    }

    Future<void> tap(Finder target) async {
      if (target.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          target,
          280,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await Scrollable.ensureVisible(t.element(target), alignment: .5);
      await settle();
      expect(target.hitTestable(), findsOneWidget);
      await t.tap(target);
      await settle();
    }

    Future<void> capture(String name) async {
      expect(t.takeException(), isNull, reason: name);
      if (const bool.fromEnvironment('CAPTURE_OPERATING_UX')) {
        debugPrint('DONGPA_UX_FRAME $name');
        await t.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 3)),
        );
      }
    }

    final entry = find.byKey(const ValueKey('operating-guide-entry'));
    for (var i = 0; i < 15 && entry.evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
    expect(entry, findsOneWidget);
    expect(container.read(dongpaStateProvider).isLoading, isTrue);
    expect(t.takeException(), isNull, reason: 'loading Today');
    release.complete();
    await settle();
    expect(container.read(dongpaStateProvider).hasError, !ready);
    for (final target in [
      find.text(ready ? '기록 저장 실패' : '자동 기록 보류'),
      find.descendant(
        of: find.byKey(const ValueKey('today-session-checklist-card')),
        matching: find.text('오늘 체크리스트'),
      ),
    ]) {
      await t.scrollUntilVisible(
        target,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(t.element(target), alignment: .5);
      await settle();
      expect(target.hitTestable(), findsOneWidget);
    }
    await t.scrollUntilVisible(
      entry,
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    await settle();
    expect(t.takeException(), isNull, reason: 'Today ready=$ready');
    debugPrint('GUIDE_QA ready=$ready loading=ok status=ok checklist=ok');
    container.read(accountSectionProvider.notifier).state =
        AccountSection.holdings;
    await tap(find.byKey(const ValueKey('operating-guide-entry')));
    expect(find.byType(AppBottomNav), findsNothing);
    final easyNext = find.byKey(const ValueKey('easy-guide-next'));
    final easyOpen = find.byKey(const ValueKey('easy-guide-open'));
    for (final page in EasyGuideStep.values) {
      expect(find.text(preventKoreanOrphanWrap(page.title)), findsOneWidget);
      if (page == EasyGuideStep.orders) {
        await t.pageBack();
        await settle();
        expect(find.text('사용법 이어보기'), findsOneWidget);
        await tap(find.byKey(const ValueKey('operating-guide-entry')));
        expect(find.text('2주 체결 · 1주 미체결'), findsOneWidget);
        await prefs.reload();
        expect(
          GuideProgress.restore(prefs.get('nav.operatingGuide')).intro,
          page,
        );
      }
      await capture(switch (page) {
        EasyGuideStep.today => '15-easy-today',
        EasyGuideStep.orders => '16-easy-orders',
        EasyGuideStep.balance => '17-easy-balance',
      });
      await tap(easyOpen);
      if (page == EasyGuideStep.balance) await capture('30-balance');
      if (page == EasyGuideStep.today) {
        expect(find.byType(TodayExecutionStatus), findsOneWidget);
      } else {
        expect(find.byType(AccountTab), findsOneWidget);
        expect(
          t.widget<AccountTab>(find.byType(AccountTab)).guideSection,
          page == EasyGuideStep.orders
              ? AccountSection.orders
              : AccountSection.summary,
        );
      }
      await t.pageBack();
      await settle();
      expect(container.read(operatingGuideProgressProvider).intro, page);
      await tap(easyNext);
    }
    expect(find.byType(AppBottomNav), findsOneWidget);
    await tap(find.byKey(const ValueKey('operating-guide-entry')));
    expect(find.text('일상 운용 순서'), findsOneWidget);
    await tap(find.text('설정·운용 가이드'));
    await tap(find.byKey(const ValueKey('guide-index-rehearse')));
    await capture('10-guide-start');
    await tap(find.text('목차'));
    await capture('11-guide-contents');
    await t.pageBack();
    await settle();
    final visited = <GuideTarget>{};
    for (final step in GuideStep.values) {
      expect(find.text(preventKoreanOrphanWrap(step.title)), findsOneWidget);
      if (step == GuideStep.limits) await capture('12-guide-limits');
      if (step == GuideStep.adjust) await capture('13-guide-adjust');
      if (visited.add(step.target)) {
        await tap(find.byKey(const ValueKey('guide-open-target')));
        final type = switch (step.target) {
          GuideTarget.rehearsal => DongpaRehearsalCard,
          GuideTarget.connection => SettingsTab,
          GuideTarget.balance || GuideTarget.orders => AccountTab,
          GuideTarget.allocation => StrategySettingsPanel,
          GuideTarget.ledger => DongpaOperatingCard,
          GuideTarget.notifications => NotificationSettingsSection,
          GuideTarget.automation => DongpaAutomationCard,
          GuideTarget.today => TodayExecutionStatus,
          GuideTarget.audit => OrderLifecycleCard,
          GuideTarget.close => DongpaCloseCard,
          GuideTarget.backup => BackupSection,
        };
        expect(find.byType(type), findsOneWidget, reason: step.target.name);
        if (step.target == GuideTarget.connection) {
          expect(find.text('연결 (KIS)'), findsOneWidget);
          expect(find.text('연결 (키움)'), findsNothing);
          expect(find.text('FRED API'), findsNothing);
        }
        if (step.target == GuideTarget.orders) {
          expect(
            t.widget<AccountTab>(find.byType(AccountTab)).guideSection,
            AccountSection.orders,
          );
          expect(
            container.read(accountSectionProvider),
            AccountSection.holdings,
          );
        }
        await t.pageBack();
        await settle();
        expect(find.text('운용 가이드'), findsOneWidget);
        expect(container.read(operatingGuideProgressProvider).step, step);
      }
      await tap(find.byKey(const ValueKey('guide-next')));
    }
    expect(visited, GuideTarget.values.toSet());
    expect(find.text('일상 운용 순서'), findsOneWidget);
    await capture('14-guide-routine');
    await t.pageBack();
    await settle();
    expect(find.byType(AppBottomNav), findsOneWidget);
    await tap(find.byKey(const ValueKey('operating-guide-entry')));
    expect(find.text('일상 운용 순서'), findsOneWidget);
    await prefs.reload();
    expect(
      GuideProgress.restore(prefs.get('nav.operatingGuide')).finished,
      isTrue,
    );
    expect(container.read(dongpaAutomationProvider).running, isFalse);
    for (final table in [
      'order_journal',
      'order_execution_policy_active',
      'order_cash_reservations',
    ]) {
      expect(await db.query(table), isEmpty, reason: table);
    }
    expect(offline.attempts, 0);
    debugPrint('GUIDE_QA ready=$ready saved=true HTTP=${offline.attempts}');
    await t.pumpWidget(const SizedBox.shrink());
  });
}
