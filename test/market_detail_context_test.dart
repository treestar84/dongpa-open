import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/data/market/market_tape.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/market_provider.dart';

import 'support/market_samples.dart';

void main() {
  final income = defaultMarketSymbols.singleWhere((s) => s.symbol == 'JEPQ');
  final note = find.byKey(const ValueKey('market-symbol-reading-note'));
  Finder key(String name) => find.byKey(ValueKey('market-$name'));
  late TapeFeed feed;
  late SampleQuotes quotes;

  setUp(() {
    feed = TapeFeed();
    addTearDown(feed.dispose);
    quotes = SampleQuotes(
      [exampleRow(income, 112), exampleRow(nas, 108)],
      bars: [sampleBar(3), sampleBar(4)],
    );
  });

  Future<ProviderContainer> mount(
    WidgetTester t,
    MarketSection section, {
    List<Override> overrides = const [],
  }) async {
    // Space for the quote tab after the outer navigation and app bar.
    await t.binding.setSurfaceSize(const Size(320, 356));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      marketHost(
        quotes: quotes,
        feed: feed,
        section: section,
        symbol: income,
        overrides: overrides,
      ),
    );
    await t.pump();
    await t.pump();
    return ProviderScope.containerOf(
      t.element(find.byType(MarketTab)),
      listen: false,
    );
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    await t.tap(target);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  for (final section in [MarketSection.current, MarketSection.chart]) {
    testWidgets('${section.name} 조회 중·자료 없음·안내 없는 종목 전환을 구별한다', (t) async {
      final watch = Completer<List<MarketWatchItem>>();
      final chart = Completer<List<MarketChartBar>>();
      quotes.watch = () => watch.future;
      quotes.chart = (_, _) => chart.future;
      final c = await mount(t, section);
      expect(t.widget<Text>(note).data, income.observationNote);
      expect(
        find.text(section == MarketSection.current ? '시세 확인 중' : '차트 조회 중'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      watch.complete([]);
      chart.complete([]);
      await t.pumpAndSettle();
      expect(t.widget<Text>(note).data, income.observationNote);
      await Scrollable.ensureVisible(t.element(note), alignment: 1);
      await t.pumpAndSettle();
      final empty = find.textContaining(
        section == MarketSection.current ? '시세 확인 불가' : '차트 데이터 없음',
      );
      if (section == MarketSection.current && empty.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          empty,
          110,
          scrollable: find
              .ancestor(of: note, matching: find.byType(Scrollable))
              .first,
          maxScrolls: 8,
        );
      }
      await t.ensureVisible(empty);
      await t.pumpAndSettle();
      expect(empty.hitTestable(), findsOneWidget);
      c.read(selectedMarketSymbolProvider.notifier).state = nas;
      await t.pumpAndSettle();
      expect(note, findsNothing);
      expect(empty, findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('구독에 다른 종목의 정지 자료가 남아 있어도 현재 종목과 함께 표시하지 않는다', (t) async {
    final c = await mount(
      t,
      MarketSection.trades,
      overrides: [
        // Force a late feed for the original listing even after selection changes.
        selectedMarketRealtimeTapeProvider.overrideWith(
          (_) => watchMarketTape(feed, income),
        ),
      ],
    );
    feed.stream.add(exampleTick(754, symbol: income));
    await t.pumpAndSettle();
    expect(t.widget<Text>(note).data, income.observationNote);
    await tap(t, key('tape-pause'));
    expect(key('tape-pending'), findsOneWidget);
    c.read(selectedMarketSymbolProvider.notifier).state = nas;
    await t.pump();
    feed.stream.add(exampleTick(755, symbol: income));
    await t.pumpAndSettle();
    expect(note, findsNothing);
    expect(key('tape-pending'), findsNothing);
    expect(key('tape-summary'), findsNothing);
    expect(find.textContaining('754주'), findsNothing);
    expect(find.text('체결 수신 대기 중'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('이전 종목의 호가 연결 중단은 새 종목의 수신 상태에 사용하지 않는다', (t) async {
    final c = await mount(
      t,
      MarketSection.current,
      overrides: [
        selectedMarketRealtimeTapeProvider.overrideWith(
          (_) => watchMarketTape(feed, income),
        ),
      ],
    );
    c.read(selectedMarketSymbolProvider.notifier).state = nas;
    feed.stream.add(
      MarketRealtimeUnavailableEvent(symbol: income, reason: 'PRIVATE_INFO'),
    );
    await t.pumpAndSettle();
    expect(note, findsNothing);
    final waiting = find.text('호가 수신 대기 중');
    await t.scrollUntilVisible(
      waiting,
      130,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 12,
    );
    await t.pumpAndSettle();
    expect(waiting, findsOneWidget);
    expect(find.textContaining('호가 연결 중단'), findsNothing);
    expect(find.textContaining('PRIVATE_INFO'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('긴 안내 아래에서 연결 중단을 읽고 다시 연결한다', (t) async {
    await mount(t, MarketSection.trades);
    feed.stream.add(
      MarketRealtimeUnavailableEvent(symbol: income, reason: 'PRIVATE_INFO'),
    );
    await t.pumpAndSettle();
    expect(t.widget<Text>(note).data, income.observationNote);
    expect(find.textContaining('PRIVATE_INFO'), findsNothing);
    await tap(t, key('tape-retry'));
    feed.stream.add(exampleTick(29, symbol: income));
    await t.pumpAndSettle();
    expect(feed.subscriptions, hasLength(2));
    expect(find.text('선택 범위 1건 · 합계 29주'), findsOneWidget);
    expect(t.widget<Text>(note).data, income.observationNote);
  });

  testWidgets('미지원 시세의 체결 설명을 종목 안내와 함께 읽는다', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 356));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          marketQuoteRepositoryProvider.overrideWithValue(quotes),
          selectedMarketSymbolProvider.overrideWith((_) => income),
          marketSectionProvider.overrideWith((_) => MarketSection.trades),
        ],
        child: const MaterialApp(home: Scaffold(body: MarketTab())),
      ),
    );
    await t.pumpAndSettle();
    expect(t.widget<Text>(note).data, income.observationNote);
    final message = find.text('이 조회처는 실시간 체결을 제공하지 않습니다.');
    await t.ensureVisible(message);
    await t.pumpAndSettle();
    expect(message.hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final inspect in [true, false]) {
    testWidgets('긴 종목 안내는 ${inspect ? '가격 탐색' : '확대'} 시트에서 중복되지 않는다', (
      t,
    ) async {
      await mount(t, MarketSection.chart);
      await t.pumpAndSettle();
      expect(t.widget<Text>(note).data, income.observationNote);
      await tap(
        t,
        inspect ? key('chart-inspect') : find.byTooltip('캔들 차트 크게 보기'),
      );
      expect(key('chart-sheet-content'), findsOneWidget);
      expect(note, findsOneWidget);
      await tap(t, key('chart-sheet-close'));
      expect(note, findsOneWidget);
      expect(quotes.chartCount, 1);
    });
  }
}
