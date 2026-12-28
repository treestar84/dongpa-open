import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:trade_bot/app.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/guide/operating_guide_steps.dart';
import 'package:trade_bot/presentation/shell/app_bottom_nav.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/widgets/error_banner.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/paper_provider.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

void main() {
  setUpAll(tz.initializeTimeZones);
  for (final (size, scale) in [
    (const Size(411, 914), 1.0),
    (const Size(320, 540), 2.0),
  ]) {
    testWidgets('첫 조회가 실패해도 가이드 진입·복귀·다시 시도 중 접근성 정보가 유지된다 · $size', (t) async {
      // testWidgets enables semantics for the duration of this test.
      await t.binding.setSurfaceSize(size);
      addTearDown(() => t.binding.setSurfaceSize(null));
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final router = createTradeRouter();
      addTearDown(router.dispose);
      final first = Completer<DongpaState>();
      var plans = 0;
      var prices = 0;
      var accounts = 0;
      final c = ProviderContainer(
        overrides: [
          securitySettingsProvider.overrideWith(
            (_) async => SecuritySettings.defaults,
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
          accountSnapshotProvider.overrideWith((_) async {
            accounts++;
            return null;
          }),
          dongpaStateProvider.overrideWith((_) async {
            plans++;
            if (plans == 1) return first.future;
            throw const BusinessError('자료 다시 확인 필요');
          }),
          dongpaPriceDataProvider.overrideWith((_) async {
            prices++;
            throw const BusinessError('오프라인 예시');
          }),
          strategyRunStatesProvider.overrideWith((_) async => []),
          trackedOrdersProvider.overrideWith((_) async => []),
          brokerObservationProvider.overrideWith((_) async => null),
          haltTrippedProvider.overrideWith((_) async => true),
          paperSettleOnEntryProvider.overrideWith((_) async => 0),
          sessionPerformanceAutoRecordProvider.overrideWith((_) async => null),
          sessionIsTradingDayProvider.overrideWithValue(false),
          unknownOrderResolutionProvider.overrideWith((_) async {}),
        ],
      );
      addTearDown(c.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      final entry = find.byKey(const ValueKey('operating-guide-entry'));
      expect(entry, findsOneWidget);
      first.completeError(const BusinessError('합성 조회 실패'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      for (int round = 0; round < 2; round++) {
        await t.ensureVisible(entry);
        await t.pumpAndSettle();
        expect(
          t.getSemantics(entry).label,
          contains(round == 0 ? '처음 사용법' : '사용법 이어보기'),
        );
        await t.tap(entry);
        await t.pumpAndSettle();
        expect(find.byType(AppBottomNav), findsNothing);
        expect(find.byKey(const ValueKey('easy-guide-open')), findsOneWidget);
        expect(
          c.read(operatingGuideProgressProvider).intro,
          EasyGuideStep.today,
        );
        expect(t.takeException(), isNull);
        await t.pageBack();
        await t.pumpAndSettle();
        expect(find.byType(AppBottomNav), findsOneWidget);
        expect(t.takeException(), isNull);
      }
      expect(plans, 1);
      expect(prices, lessThanOrEqualTo(1));
      expect(accounts, 1);
      final retry = find
          .descendant(
            of: find.byType(ErrorBanner),
            matching: find.text('다시 시도'),
          )
          .last;
      if (find.byType(ErrorBanner).evaluate().isEmpty) {
        await t.scrollUntilVisible(
          find.byType(ErrorBanner),
          250,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await t.ensureVisible(retry);
      await t.pumpAndSettle();
      expect(find.text('합성 조회 실패'), findsOneWidget);
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(find.text('자료 다시 확인 필요'), findsOneWidget);
      expect(plans, 2);
      expect(accounts, 2);
      expect(prices, lessThanOrEqualTo(2));
      expect(t.takeException(), isNull);
    });
  }
}
