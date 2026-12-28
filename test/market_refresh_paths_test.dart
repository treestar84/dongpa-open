import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/indicators/market_signals_tab.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/app_shell.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'package:trade_bot/providers/paper_provider.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'support/market_samples.dart';

GoRouter _router(String path) => GoRouter(
  initialLocation: path,
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => AppShell(shell: shell),
      branches: [
        for (final route in [
          '/home',
          '/orders',
          '/market',
          '/insights',
          '/strategy',
          '/account',
          '/settings',
        ])
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: route,
                builder: (_, _) => switch (route) {
                  '/market' => const MarketTab(),
                  '/insights' => const MarketSignalsTab(
                    initialSection: MarketSignalsSection.quotes,
                  ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ],
          ),
      ],
    ),
  ],
);

void main() {
  for (final path in ['/market', '/insights']) {
    testWidgets('$path 상단과 안팎 당김 동작이 진행 중인 하나의 요청을 기다린다', (t) async {
      final router = _router(path);
      addTearDown(router.dispose);
      final quotes = SampleQuotes([exampleRow(nas, 101)]);
      final feed = TapeFeed(offline: true);
      addTearDown(feed.dispose);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (_) async => SecuritySettings.defaults,
            ),
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            activeBrokerRepositoryProvider.overrideWith((_) async => null),
            paperSettleOnEntryProvider.overrideWith((_) async => 0),
            kisConfigProvider.overrideWith((_) async => null),
            kiwoomConfigProvider.overrideWith((_) async => null),
            marketQuoteRepositoryProvider.overrideWithValue(quotes),
            selectedMarketSymbolProvider.overrideWith((_) => nas),
            marketRealtimeClientProvider.overrideWithValue(feed),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(quotes.watchCount, 1);
      expect(quotes.chartCount, 1);
      final scope = ProviderScope.containerOf(
        t.element(find.byType(MarketTab)),
        listen: false,
      );
      final hold = Completer<List<MarketWatchItem>>();
      final bars = Completer<List<MarketChartBar>>();
      quotes.watch = () => hold.future;
      quotes.chart = (_, _) => bars.future;
      await t.tap(find.byTooltip('새로고침'));
      await t.pump();
      expect(quotes.watchCount, 2);
      expect(quotes.chartCount, 2);
      final gestures = t
          .widgetList<RefreshIndicator>(find.byType(RefreshIndicator))
          .toList();
      expect(gestures, hasLength(path == '/market' ? 1 : 2));
      var done = 0;
      final pending = gestures
          .map((g) => g.onRefresh().whenComplete(() => done++))
          .toList();
      await t.pump();
      expect(quotes.watchCount, 2);
      expect(quotes.chartCount, 2);
      expect(feed.subscriptions, hasLength(2));
      expect(scope.read(selectedMarketQuoteProvider).valueOrNull, isNull);
      hold.completeError(const KisApiError('SHOULD_NEVER_RENDER'));
      await t.pump();
      await t.pump();
      expect(done, 0);
      expect(find.textContaining('SHOULD_NEVER_RENDER'), findsNothing);
      bars.complete([sampleBar(1), sampleBar(2)]);
      await t.pumpAndSettle();
      await Future.wait(pending);
      expect(done, gestures.length);
      expect(
        scope.read(selectedMarketChartBarsProvider).requireValue,
        hasLength(2),
      );
      expect(scope.read(selectedMarketQuoteProvider).hasError, isTrue);
      quotes.watch = null;
      quotes.chart = null;
      await t.tap(find.byTooltip('새로고침'));
      await t.pumpAndSettle();
      expect(scope.read(selectedMarketQuoteProvider).requireValue?.price, 101);
      expect(quotes.watchCount, 3);
      expect(quotes.chartCount, 3);
      expect(feed.subscriptions, hasLength(3));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final section in MarketSignalsSection.values.where(
    (v) => v != MarketSignalsSection.quotes,
  )) {
    testWidgets('다른 섹션 $section 을 갱신해도 관심 목록·가격 차트를 추가로 열지 않는다', (t) async {
      final repo = SampleQuotes([exampleRow(nas, 102)]);
      late WidgetRef handle;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(repo),
            marketSignalsSectionProvider.overrideWith((_) => section),
          ],
          child: Consumer(
            builder: (_, ref, _) {
              handle = ref;
              ref.watch(marketWatchSnapshotProvider);
              ref.watch(selectedMarketChartBarsProvider);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await t.pump();
      expect(repo.watchCount, 1);
      expect(repo.chartCount, 1);
      await refreshMarketSignals(handle);
      await t.pump();
      await t.pump();
      expect(repo.watchCount, 1);
      expect(repo.chartCount, 1);
    });
  }

  test('조회처 교체 뒤에 도착한 느린 이전 응답은 목록·차트·상세를 덮지 못한다', () async {
    final a = SampleQuotes(
      [exampleRow(nas, 102)],
      bars: [sampleBar(1), sampleBar(2)],
    );
    final b = SampleQuotes(
      [exampleRow(nas, 91)],
      bars: [sampleBar(4), sampleBar(5)],
    );
    final source = StateProvider<MarketQuoteRepository>((_) => a);
    final c = ProviderContainer(
      overrides: [
        marketQuoteRepositoryProvider.overrideWith((ref) => ref.watch(source)),
        selectedMarketSymbolProvider.overrideWith((_) => nas),
      ],
    );
    addTearDown(c.dispose);
    c.listen(
      selectedMarketDetailSnapshotProvider,
      (_, _) {},
      fireImmediately: true,
    );
    final initial = await c.read(selectedMarketDetailSnapshotProvider.future);
    expect(initial.quote?.price, 102);
    final hold = Completer<List<MarketWatchItem>>();
    final bars = Completer<List<MarketChartBar>>();
    a.watch = () => hold.future;
    a.chart = (_, _) => bars.future;
    final old = c.read(marketRefreshProvider)();
    await c.pump();
    expect(a.watchCount, 2);
    expect(a.chartCount, 2);
    c.read(source.notifier).state = b;
    final current = await c.read(selectedMarketDetailSnapshotProvider.future);
    expect(current.quote?.price, 91);
    expect(current.chartBars.first.time, sampleBar(4).time);
    hold.complete([exampleRow(nas, 145)]);
    bars.complete([sampleBar(7)]);
    await old;
    await c.pump();
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 91);
    expect(
      c.read(selectedMarketChartBarsProvider).requireValue.first.time,
      sampleBar(4).time,
    );
    expect(
      c.read(selectedMarketDetailSnapshotProvider).requireValue.quote?.price,
      91,
    );
    expect(b.watchCount, 1);
    expect(b.chartCount, 1);
  });
}
