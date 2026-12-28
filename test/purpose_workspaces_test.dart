import 'support/account_scope_fixture.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:trade_bot/app.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:trade_bot/presentation/shell/app_shell.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/advisory_reading.dart';
import 'package:trade_bot/domain/bigloop/advisory_scorecard.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/presentation/indicators/market_reading_tab.dart';
import 'package:trade_bot/presentation/shell/app_bottom_nav.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';

AdvisoryOpinion opinion({
  bool hold = false,
  Map<AdvisoryCategory, double> scores = const {
    AdvisoryCategory.trend: 1,
    AdvisoryCategory.momentum: -1,
  },
}) => AdvisoryOpinion(
  asOf: DateTime(2026, 11, 12, 9),
  recommendedDial: hold ? null : 40,
  confidenceBand: 'medium',
  regimeLevel: 'neutral',
  topEvidence: const [],
  caveats: hold ? ['데이터 부족으로 판단 보류'] : [],
  compositeScore: .1,
  categoryScores: scores,
);

void main() {
  test('opposing categories are explicit even when composite is positive', () {
    final reading = AdvisoryReading(opinion());
    expect(reading.hasConflict, isTrue);
    expect(reading.headline, '신호가 엇갈립니다');
    expect(reading.isPartial, isTrue);
  });
  test(
    'hold takes priority over category directions; missing is not neutral',
    () {
      expect(AdvisoryReading(opinion(hold: true)).headline, '판단을 보류합니다');
      expect(AdvisoryReading.stanceLabel(null), '확인 불가');
      expect(AdvisoryReading.stanceLabel(0), '중립');
    },
  );
  testWidgets(
    'returning to the unconfirmed-order link reopens audit after switching review sections',
    (t) async {
      const location = '/dashboard?section=orders&filter=unconfirmed';
      final router = createTradeRouter(initialLocation: location);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (_) async => const SecuritySettings(
                appLockEnabled: false,
                screenProtectionEnabled: false,
              ),
            ),
            ...accountIdentityFixture(
              clock: () => DateTime.utc(2026, 12, 28, 16),
              scope: liveScope,
            ),
            activeBrokerRepositoryProvider.overrideWith((_) async => null),
            brokerObservationProvider.overrideWith((_) async => null),
            recentCancellationsProvider.overrideWith((_) async => []),
            orderCashReservationsProvider.overrideWith((_) async => {}),
            bigloopDialHistoryProvider.overrideWith((_) async => []),
            bigloopPlanHistoryProvider.overrideWith((_) async => []),
            trackedOrdersProvider.overrideWith((_) async => []),
            legacyOrderReviewProvider.overrideWith((_) async => null),
          ],
          child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('실행을 확인하기'), findsOneWidget);
      expect(find.text('접수 미확인 주문이 없습니다.'), findsOneWidget);
      await t.tap(find.text('결정 이력'));
      await t.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.toString(),
        '/dashboard',
      );
      expect(find.text('결정을 돌아보기'), findsOneWidget);
      router.go(location);
      await t.pumpAndSettle();
      expect(find.text('접수 미확인 주문이 없습니다.'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      router.dispose();
    },
  );

  testWidgets(
    'detail has one header, returns to tabs, and blocks duplicate pushes',
    (tester) async {
      final router = GoRouter(
        initialLocation: '/test',
        routes: [
          StatefulShellRoute.indexedStack(
            builder: (context, state, shell) => AppShell(shell: shell),
            branches: [
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/test',
                    builder: (context, state) => Consumer(
                      builder: (context, ref, _) => Center(
                        child: TextButton(
                          onPressed: () =>
                              openStrategyDetail(context, ref, 'unknown'),
                          child: const Text('전략 열기'),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => const SecuritySettings(
                appLockEnabled: false,
                screenProtectionEnabled: false,
              ),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final button = tester.widget<TextButton>(
        find.widgetWithText(TextButton, '전략 열기'),
      );
      button.onPressed!();
      button.onPressed!();
      await tester.pumpAndSettle();
      expect(find.byType(StrategyDetailScreen), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('전략 열기'), findsOneWidget);
    },
  );

  testWidgets(
    'market loading, error and retry complete one visible state cycle',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(null),
            selectedIndicatorStatusesProvider.overrideWith(
              (ref) async => [
                IndicatorStatus.unavailable(
                  family: IndicatorFamily.trendTemplate,
                  title: '추세 템플릿',
                  subtitle: '추세',
                  reason: '미연결',
                ),
              ],
            ),
            macroDashboardProvider.overrideWith(
              (ref) async => MacroDashboardSnapshot(
                statuses: [
                  MacroIndicatorStatus.unavailable(
                    id: MacroIndicatorId.values.first,
                    title: '거시 근거',
                    subtitle: '거시',
                    reason: '미연결',
                  ),
                ],
                fetchedAt: DateTime(2026),
                sourceLabel: 'fixture',
              ),
            ),
            bigloopAdvisoryProvider.overrideWith((ref) async {
              attempts++;
              if (attempts == 1) throw StateError('offline');
              return opinion(hold: true);
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(body: MarketReadingTab(onInspectIndicators: () {})),
          ),
        ),
      );
      expect(find.text('시장 근거 확인 중'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('시장 해석을 불러오지 못했습니다'), findsOneWidget);
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.bySemanticsLabel('판단을 보류합니다'), findsOneWidget);
    },
  );

  testWidgets('five destinations preserve router IDs and group old routes', (
    tester,
  ) async {
    int? selected;
    for (final branch in [0, 1, 2, 3, 4, 5, 6]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: AppBottomNav(
              currentIndex: branch,
              onTap: (i) => selected = i,
            ),
          ),
        ),
      );
      expect(find.byType(NavigationDestination), findsNWidgets(5));
      final expectedBranch = branch == 2
          ? 3
          : branch == 6
          ? 5
          : branch;
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        primaryBranchIndices.indexOf(expectedBranch),
      );
    }
    await tester.tap(find.text('전략'));
    expect(selected, 4);
    await tester.tap(find.text('기록'));
    expect(selected, 1);
  });
  testWidgets(
    'reading fits narrow large text, exposes missing data and caveats',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            selectedIndicatorStatusesProvider.overrideWith(
              (ref) async => [
                IndicatorStatus.unavailable(
                  family: IndicatorFamily.trendTemplate,
                  title: '추세 템플릿',
                  subtitle: '추세',
                  reason: '미연결',
                ),
              ],
            ),
            macroDashboardProvider.overrideWith(
              (ref) async => MacroDashboardSnapshot(
                statuses: [
                  MacroIndicatorStatus.unavailable(
                    id: MacroIndicatorId.values.first,
                    title: '거시 근거',
                    subtitle: '거시',
                    reason: '미연결',
                  ),
                ],
                fetchedAt: DateTime(2026),
                sourceLabel: 'fixture',
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
                child: ListView(
                  children: [MarketReadingCard(opinion: opinion(hold: true))],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('판단을 보류합니다'), findsOneWidget);
      expect(find.text('확인 불가'), findsNWidgets(2));
      await tester.scrollUntilVisible(find.text('근거와 제한 보기'), 200);
      await Scrollable.ensureVisible(
        tester.element(find.text('근거와 제한 보기')),
        alignment: .45,
      );
      await tester.pumpAndSettle();
      expect(find.text('근거와 제한 보기').hitTestable(), findsOneWidget);
      await tester.tap(find.text('근거와 제한 보기'));
      await tester.pumpAndSettle();
      expect(find.textContaining('예측 적중률이 아닙니다'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
