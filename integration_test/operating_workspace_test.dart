import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/app.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_automation_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/order_coordinator_provider.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/providers/paper_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';
import 'design_preview_app.dart' show designPreviewDongpaState;

class _NoHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Offline workspace QA');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  HttpOverrides.global = _NoHttp();
  testWidgets(
    'Home count opens matching orders, broker fills, settings and approval',
    (t) async {
      final now = toEt(DateTime.utc(2026, 11, 13, 20, 37));
      final created = now.subtract(const Duration(minutes: 8));
      final orders = [
        TrackedOrder(
          id: 'ux-pending',
          phase: OrderPhase.submitted,
          symbol: 'SOXL',
          strategyId: 'dongpa_soxl',
          tradingDate: '20261113',
          method: 'LOC',
          side: OrderSide.buy,
          qty: 4,
          price: 40.8,
          createdAt: created,
          history: [
            PhaseTransition(
              from: OrderPhase.draft,
              to: OrderPhase.validated,
              at: created,
              note: '계좌와 승인 한도 확인',
            ),
            PhaseTransition(
              from: OrderPhase.validated,
              to: OrderPhase.submitted,
              at: created.add(const Duration(seconds: 2)),
              note: '응답 시간 초과 · 증권사 접수 확인 중',
            ),
          ],
        ),
        TrackedOrder(
          id: 'ux-partial',
          phase: OrderPhase.partiallyFilled,
          symbol: 'SOXL',
          strategyId: 'dongpa_soxl',
          tradingDate: '20261113',
          method: 'LOC',
          side: OrderSide.sell,
          qty: 6,
          price: 43.5,
          createdAt: created,
          orderNo: '00004729',
        ),
        TrackedOrder(
          id: 'ux-rejected',
          phase: OrderPhase.rejected,
          symbol: 'SOXL',
          strategyId: 'dongpa_soxl',
          tradingDate: '20261113',
          method: 'LOC',
          side: OrderSide.buy,
          qty: 1,
          price: 38,
          createdAt: created,
        ),
      ];
      var failHaltRead = true;
      final account = OrderAccountScope(
        broker: BrokerId.kis,
        accountId: 'a' * 64,
        environment: 'live',
      );
      final snapshot = AccountSnapshot(
        scopeKey: account.key,
        environment: 'real',
        fetchedAt: now.subtract(const Duration(minutes: 4)),
        balance: const AccountBalance(
          cashUsd: 9400,
          totalEvalUsd: 435,
          unrealizedPnlUsd: 15,
          positions: [
            Position(
              symbol: 'SOXL',
              exchange: 'AMEX',
              qty: '10',
              avgPrice: 42,
              evalUsd: 435,
              pnlUsd: 15,
            ),
          ],
        ),
        pendingOrders: const [
          PendingOrder(
            orderNo: '00004729',
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'sell',
            qty: '6',
            remainingQty: '2',
            price: 43.5,
            orderTime: '152900',
            tradingDate: '20261113',
          ),
        ],
        filledOrders: const [
          FilledOrder(
            orderNo: '00004729',
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'sell',
            ordQty: '6',
            filledQty: '4',
            filledPrice: 43.5,
            orderTime: '153200',
            tradingDate: '20261113',
          ),
        ],
      );
      final data = designPreviewDongpaState();
      final overrides = [
        dailyOrderUsageProvider.overrideWith(
          (_, _) async => (count: 1, buyCents: 4000),
        ),
        kisConfigProvider.overrideWith((_) async => null),
        kiwoomConfigProvider.overrideWith((_) async => null),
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
            isConfigured: true,
            environment: 'real',
            accountMask: '****0000',
          ),
        ),
        confirmedBrokerProvider.overrideWith((_) async => account.broker),
        orderAccountScopeProvider.overrideWith((_) async => account),
        bigloopCoordinationProvider.overrideWith((_) async => null),
        dongpaPriceDataProvider.overrideWith(
          (_) async => DongpaPriceData(
            prices: [
              for (final bar in data.prices)
                (bar.date.toIso8601String().substring(0, 10), bar.close),
            ],
            rsiPrices: const [],
            symbolPrices: const {},
            fetchedAt: data.fetchedAt,
          ),
        ),
        dongpaStateProvider.overrideWith((_) async => data),
        dongpaEffectiveConfigProvider.overrideWith(
          (_) async => DongpaConfig.defaultConfig,
        ),
        dongpaNowProvider.overrideWithValue(now),
        orderClockProvider.overrideWithValue(() => now),
        strategyRunStatesProvider.overrideWith((_) async => []),
        paperSettleOnEntryProvider.overrideWith((_) async => 0),
        sessionPerformanceAutoRecordProvider.overrideWith((_) async => null),
        trackedOrdersProvider.overrideWith((_) async => orders),
        orderPlanSourceProvider.overrideWith(
          (_, id) async => id != 'ux-pending'
              ? null
              : (
                  line: const DongpaOperatingLine(
                    id: 'buy:20261113',
                    side: 'buy',
                    qty: 4,
                    price: 40.8,
                    method: 'LOC',
                  ),
                  previousClose: 42.0,
                  mode: DongpaMode.safe,
                ),
        ),
        accountSnapshotProvider.overrideWith((_) async => snapshot),
        unknownOrderResolutionProvider.overrideWith((_) async {}),
        brokerObservationProvider.overrideWith((_) async => null),
        haltTrippedProvider.overrideWith((_) async {
          if (failHaltRead) throw StateError('offline fixture');
          return false;
        }),
        orderCashReservationsProvider.overrideWith(
          (_) async => {'ux-pending': 16320},
        ),
        recentCancellationsProvider.overrideWith((_) async => []),
        legacyOrderReviewProvider.overrideWith((_) async => null),
      ];
      final router = createTradeRouter();
      Future<void> settle() async {
        await t.pump();
        await t.pumpAndSettle(
          const Duration(milliseconds: 80),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 9),
        );
      }

      Future<void> frame(String name) async {
        expect(t.takeException(), isNull, reason: name);
        if (const bool.fromEnvironment('CAPTURE_OPERATING_UX')) {
          debugPrint('DONGPA_UX_FRAME $name');
          await t.runAsync(
            () => Future<void>.delayed(const Duration(seconds: 3)),
          );
        }
      }

      await t.pumpWidget(
        ProviderScope(
          overrides: overrides,
          child: MaterialApp.router(
            routerConfig: router,
            theme: AppTheme.dark,
            debugShowCheckedModeBanner: false,
          ),
        ),
      );
      await settle();
      Future<void> reveal(Finder target, {double alignment = .45}) async {
        if (target.evaluate().isEmpty) {
          final vertical = find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          );
          await t.scrollUntilVisible(
            target,
            280,
            scrollable: vertical.first,
            maxScrolls: 25,
          );
        }
        await Scrollable.ensureVisible(t.element(target), alignment: alignment);
        await settle();
      }

      final haltTarget = find.byKey(
        const ValueKey('today-attention-open-haltUnknown'),
      );
      await reveal(haltTarget);
      await t.tap(haltTarget);
      await settle();
      expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '운용·안전')).selected,
        isTrue,
      );
      expect(find.text('신규 실주문 차단 상태 미확인'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('kill-switch-halt-sentinel')),
        findsNothing,
      );
      router.go('/today');
      await settle();
      final unknown = find.byKey(const ValueKey('home-open-unconfirmed'));
      final pending = find.byKey(const ValueKey('home-open-pending'));
      await reveal(unknown);
      expect(
        find.descendant(of: unknown, matching: find.text('1건')),
        findsOneWidget,
      );
      expect(find.text('주문 차단 상태 조회 실패'), findsOneWidget);
      expect(
        find.descendant(of: pending, matching: find.textContaining('조회 당시 1건')),
        findsOneWidget,
      );
      failHaltRead = false;
      final retryHalt = find.text('차단 상태 다시 조회');
      await reveal(retryHalt);
      final todayScroll = Scrollable.of(t.element(retryHalt)).position;
      await t.tap(retryHalt);
      await settle();
      expect(find.text('주문 차단 상태 조회 실패'), findsNothing);
      todayScroll.jumpTo(0);
      await settle();
      final first = find.byKey(
        const ValueKey('today-attention-open-awaitingReceipt'),
      );
      await reveal(first);
      expect(find.text('접수 미확인 · 1건'), findsOneWidget);
      await t.tap(first);
      await settle();
      expect(
        t
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '접수 미확인'))
            .selected,
        isTrue,
      );
      expect(find.byKey(const ValueKey('ux-pending')), findsOneWidget);
      expect(find.byKey(const ValueKey('ux-rejected')), findsNothing);
      router.go('/today');
      await settle();
      final daily = find.text('주문 원장에 3건 기록');
      await reveal(daily);
      await t.tap(daily);
      await settle();
      expect(find.textContaining('동파 SOXL 주문 3건'), findsOneWidget);
      expect(find.byKey(const ValueKey('ux-pending')), findsOneWidget);
      router.go('/today');
      await settle();
      await reveal(pending, alignment: .50);
      await frame('01-home');
      await reveal(unknown);
      await t.tap(unknown);
      await settle();
      expect(
        t
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '접수 미확인'))
            .selected,
        isTrue,
      );
      expect(find.byKey(const ValueKey('ux-rejected')), findsNothing);
      expect(find.byKey(const ValueKey('ux-partial')), findsNothing);
      expect(find.byKey(const ValueKey('ux-pending')), findsOneWidget);
      await frame('02-audit');
      router.go('/dashboard?section=orders&order=ux-pending');
      await settle();
      final reason = find.textContaining('계획 근거 · 회차 분할 매수');
      expect(reason, findsOneWidget);
      await t.ensureVisible(reason);
      await settle();
      await frame('03-decision');
      router.go('/today');
      await settle();
      await reveal(pending);
      await t.tap(pending);
      await settle();
      expect(find.textContaining('잔여 2주 / 주문 6주'), findsOneWidget);
      await frame('04-account');
      router.go('/settings');
      await settle();
      final category = find.widgetWithText(ChoiceChip, '운용·안전');
      await reveal(category);
      await t.tap(category);
      await settle();
      expect(t.widget<ChoiceChip>(category).selected, isTrue);
      expect(find.textContaining('실전투자 · ****0000'), findsOneWidget);
      await frame('05-settings');
      // Mount the same strategy detail and order segment reached from 운용 → 동파 SOXL.
      await t.pumpWidget(
        ProviderScope(
          key: const ValueKey('detail'),
          overrides: overrides,
          child: MaterialApp(
            theme: AppTheme.dark,
            debugShowCheckedModeBanner: false,
            home: const StrategyDetailScreen(
              strategyId: 'dongpa_soxl',
              initialSegment: 1,
            ),
          ),
        ),
      );
      await settle();
      final approve = find.text('한도 확인·자동 주문 승인');
      final list = find.byKey(const PageStorageKey('strategy-detail-orders'));
      final scroll = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      await t.scrollUntilVisible(
        approve,
        470,
        scrollable: scroll,
        maxScrolls: 70,
      );
      await settle();
      await Scrollable.ensureVisible(t.element(approve), alignment: .5);
      await settle();
      expect(approve.hitTestable(), findsOneWidget);
      await t.tap(approve);
      await settle();
      expect(find.text('실제 자동 주문 범위 승인'), findsOneWidget);
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      for (final (i, value) in [(1, '400'), (2, '6'), (3, '3')]) {
        await t.ensureVisible(fields.at(i));
        await t.enterText(fields.at(i), value);
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await settle();
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await t.ensureVisible(find.text('실제 자동 주문 범위 승인'));
      await settle();
      await frame('06-approval');
      await t.pumpWidget(const SizedBox.shrink());
      await settle();
      router.dispose();
    },
  );
}
