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
import 'package:trade_bot/presentation/shell/nav_state.dart';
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

Widget _marketHost(
  GoRouter router,
  SampleQuotes quotes,
  TapeFeed feed, {
  MarketSymbol symbol = nas,
  MarketSection section = MarketSection.watch,
  bool largeText = false,
}) => ProviderScope(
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
    selectedMarketSymbolProvider.overrideWith((_) => symbol),
    marketSectionProvider.overrideWith((_) => section),
    marketRealtimeClientProvider.overrideWithValue(feed),
  ],
  child: MaterialApp.router(
    routerConfig: router,
    builder: !largeText
        ? null
        : (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: child!,
          ),
  ),
);

void main() {
  for (final path in ['/market', '/insights']) {
    for (final section in [
      MarketSection.current,
      MarketSection.trades,
      MarketSection.chart,
    ]) {
      testWidgets('$path 긴 종목 안내와 ${section.name} 조작에 320×540dp 두 배 글자로 접근한다', (
        t,
      ) async {
        await t.binding.setSurfaceSize(const Size(320, 540));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final router = _router(path);
        addTearDown(router.dispose);
        final symbol = defaultMarketSymbols.firstWhere(
          (s) => s.symbol == 'JEPQ',
        );
        final quotes = SampleQuotes(
          [exampleRow(symbol, 101)],
          bars: [sampleBar(1), sampleBar(2)],
        );
        final feed = TapeFeed();
        addTearDown(feed.dispose);
        await t.pumpWidget(
          _marketHost(
            router,
            quotes,
            feed,
            symbol: symbol,
            section: section,
            largeText: true,
          ),
        );
        await t.pumpAndSettle();
        feed.stream.add(exampleTick(25, symbol: symbol));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final note = find.byKey(const ValueKey('market-symbol-reading-note'));
        expect(t.widget<Text>(note).data, symbol.observationNote);
        expect(note.hitTestable(at: const Alignment(0, -.95)), findsOneWidget);
        // The note may be taller than the chart viewport. Read its last
        // line, also bringing the next lazy list item into the built range.
        await Scrollable.ensureVisible(t.element(note), alignment: 1);
        await t.pumpAndSettle();
        expect(note.hitTestable(at: const Alignment(0, .95)), findsOneWidget);
        final action = find.byKey(
          ValueKey(switch (section) {
            MarketSection.current => 'market-pin-${symbol.realtimeKey}',
            MarketSection.trades => 'market-tape-pause',
            MarketSection.chart => 'market-chart-inspect',
            _ => throw StateError('expected a detail section'),
          }),
        );
        if (section == MarketSection.current && action.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            action,
            110,
            scrollable: find
                .ancestor(of: note, matching: find.byType(Scrollable))
                .first,
            maxScrolls: 8,
          );
        }
        await t.ensureVisible(action);
        await t.pumpAndSettle();
        expect(action.hitTestable(), findsOneWidget);
        expect(t.getSize(action).height, greaterThanOrEqualTo(48));
        await t.tap(action);
        await t.pumpAndSettle();
        if (section == MarketSection.current) {
          expect(find.byTooltip('JEPQ · NAS  고정 해제'), findsOneWidget);
        } else if (section == MarketSection.trades) {
          feed.stream.add(exampleTick(33, symbol: symbol));
          await t.pumpAndSettle();
          expect(find.text('정지 중 · 새 체결 1건'), findsOneWidget);
        } else {
          expect(
            find.byKey(const ValueKey('market-bar-reading')),
            findsOneWidget,
          );
        }
        expect(quotes.watchCount, 1);
        expect(quotes.chartCount, 1);
        expect(t.takeException(), isNull);
      });
    }
  }

  for (final section in [MarketSection.current, MarketSection.chart]) {
    testWidgets('긴 안내 뒤 ${section.name} 오류에서 재시도하면 유효 자료로 복구된다', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 540));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final router = _router('/insights');
      addTearDown(router.dispose);
      final symbol = defaultMarketSymbols.firstWhere((s) => s.symbol == 'QYLD');
      final feed = TapeFeed(offline: true);
      addTearDown(feed.dispose);
      final quotes = SampleQuotes(
        [exampleRow(symbol, 102)],
        bars: [sampleBar(1), sampleBar(2)],
      );
      if (section == MarketSection.current) {
        quotes.watch = () async => throw StateError('INTERNAL_DEBUG');
      } else {
        quotes.chart = (_, _) async => throw StateError('INTERNAL_DEBUG');
      }
      await t.pumpWidget(
        _marketHost(
          router,
          quotes,
          feed,
          symbol: symbol,
          section: section,
          largeText: true,
        ),
      );
      await t.pumpAndSettle();
      final note = find.byKey(const ValueKey('market-symbol-reading-note'));
      expect(t.widget<Text>(note).data, symbol.observationNote);
      expect(find.textContaining('INTERNAL_DEBUG'), findsNothing);
      final retry = find.textContaining('다시 시도');
      await t.ensureVisible(retry);
      await t.pumpAndSettle();
      quotes.watch = null;
      quotes.chart = null;
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(retry, findsNothing);
      expect(t.widget<Text>(note).data, symbol.observationNote);
      final restored = section == MarketSection.current
          ? find.text('102')
          : find.byKey(const ValueKey('market-chart-inspect'));
      if (restored.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          restored,
          110,
          scrollable: find
              .ancestor(of: note, matching: find.byType(Scrollable))
              .first,
          maxScrolls: 10,
        );
      }
      await t.ensureVisible(restored);
      await t.pumpAndSettle();
      expect(restored.hitTestable(), findsOneWidget);
      expect(quotes.watchCount, 2);
      expect(quotes.chartCount, 2);
      expect(t.takeException(), isNull);
    });
  }

  for (final path in ['/market', '/insights']) {
    testWidgets('$path 상단과 안팎 당김 동작이 진행 중인 하나의 요청을 기다린다', (t) async {
      final router = _router(path);
      addTearDown(router.dispose);
      final quotes = SampleQuotes([exampleRow(nas, 101)]);
      final feed = TapeFeed(offline: true);
      addTearDown(feed.dispose);
      await t.pumpWidget(_marketHost(router, quotes, feed));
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

  test('열려 있던 첫 차트를 기다리며 기존 체결 구독만 한 번 다시 연다', () async {
    final started = Completer<void>();
    final bars = Completer<List<MarketChartBar>>();
    final quotes = SampleQuotes([exampleRow(nas, 102)])
      ..chart = (_, _) {
        if (!started.isCompleted) started.complete();
        return bars.future;
      };
    final feed = TapeFeed();
    addTearDown(feed.dispose);
    final c = ProviderContainer(
      overrides: [
        selectedMarketSymbolProvider.overrideWith((_) => nas),
        marketQuoteRepositoryProvider.overrideWithValue(quotes),
        marketRealtimeClientProvider.overrideWithValue(feed),
      ],
    );
    addTearDown(c.dispose);
    c.listen(
      selectedMarketRealtimeEventsProvider,
      (_, _) {},
      fireImmediately: true,
    );
    final first = c.read(selectedMarketChartBarsProvider.future);
    await started.future;
    expect(quotes.chartCount, 1);
    expect(feed.subscriptions, [nas]);
    final refresh = c.read(marketRefreshProvider);
    final a = refresh();
    final b = refresh();
    var done = false;
    final joined = a.whenComplete(() => done = true);
    await c.read(marketWatchSnapshotProvider.future);
    await c.pump();
    expect(identical(a, b), isTrue);
    expect(done, isFalse);
    expect(feed.subscriptions, [nas, nas]);
    expect(c.exists(selectedMarketRealtimeTapeProvider), isFalse);
    expect(quotes.watchCount, 1);
    expect(quotes.chartCount, 1);
    final day = sampleBar(3);
    bars.complete([day]);
    await joined;
    expect((await first).single.time, day.time);
    expect(
      c.read(selectedMarketChartBarsProvider).requireValue.single.time,
      day.time,
    );
    expect(quotes.chartCount, 1);
    expect(done, isTrue);
  });
}
