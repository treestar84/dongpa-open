import 'dart:async';
import 'dart:io';

import 'package:candlesticks/candlesticks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/providers/market_provider.dart';

import '../test/support/market_samples.dart';

class _Offline extends HttpOverrides {
  int attempts = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('This synthetic journey does not use HTTP');
  }
}

List<MarketChartBar> _bars(MarketSymbol s, MarketChartInterval interval) => [
  for (int i = 0; i < 44; i++)
    MarketChartBar(
      time: DateTime.utc(2025, 1, i + 1),
      open: 92,
      high: 96,
      low: 90,
      close: 92 + (i % 4).toDouble(),
      volume: 12000 + i,
      source: (
        requested: s.listing,
        exchange: s.quoteExchangeCode,
        interval: interval,
      ),
    ),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final offline = _Offline();
  HttpOverrides.global = offline;
  testWidgets('관심 시세 · 조회처 비교, 호가, 체결 정지·복구, 가격 탐색과 갱신을 오프라인에서 확인한다', (
    t,
  ) async {
    final feed = TapeFeed();
    addTearDown(feed.dispose);
    final quotes = SampleQuotes([
      exampleRow(nas, 102),
      exampleRow(ams, 94),
      exampleRow(
        const MarketSymbol(symbol: 'OPT', name: '합성 종목', exchange: 'NYSE'),
        99,
      ),
    ]);
    quotes.chart = (s, interval) async => _bars(s, interval);
    await t.pumpWidget(
      marketHost(
        quotes: quotes,
        feed: feed,
        applied: {IndicatorFamily.macd, IndicatorFamily.rsiStochRsi},
        overrides: [
          marketDataModeProvider.overrideWithValue(
            const MarketDataMode(isDemo: false, label: '합성 자료'),
          ),
        ],
      ),
    );
    final scope = ProviderScope.containerOf(
      t.element(find.byType(MarketTab)),
      listen: false,
    );

    Finder key(String name) => find.byKey(ValueKey('market-$name'));
    Future<void> settle() async {
      await t.pump();
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
    }

    Future<void> tap(Finder finder) async {
      await t.ensureVisible(finder);
      await settle();
      await t.tap(finder);
      await settle();
    }

    Future<void> section(String name) => tap(key('section-$name'));

    // Search and results are slivers. At large font sizes a previous
    // interaction can leave the next control outside the built range.
    Future<void> revealInList(Finder control, {bool above = false}) async {
      if (control.evaluate().isEmpty) {
        await t.dragUntilVisible(
          control,
          find.byKey(const ValueKey('watchlist-scroll')),
          Offset(0, above ? 160 : -160),
          maxIteration: 12,
        );
        await settle();
      }
      await t.ensureVisible(control);
      await settle();
    }

    await settle();
    expect(quotes.watchCount, 1);
    expect(offline.attempts, 0);
    await tap(key('compare-open'));
    for (final id in ['DNASEX', 'DAMSEX', 'DNYSOPT']) {
      await tap(key('compare-toggle-$id'));
    }
    expect(key('comparison-DNASEX'), findsOneWidget);
    expect(key('comparison-DAMSEX'), findsOneWidget);
    await tap(key('compare-close'));
    final search = key('symbol-search-field');
    await revealInList(search, above: true);
    await t.enterText(search, '전력');
    FocusManager.instance.primaryFocus?.unfocus();
    await settle();
    await tap(key('compare-open'));
    expect(find.text('종목 비교 · 3/3'), findsOneWidget);
    await tap(key('compare-close'));
    final pin = key('pin-DAMSEX');
    await revealInList(pin);
    expect(find.text('EX'), findsOneWidget);
    await tap(pin);
    expect(scope.read(selectedMarketSymbolProvider).listing, nas.listing);
    await revealInList(key('starred-only'), above: true);
    await tap(key('starred-only'));
    await revealInList(pin);
    await tap(find.text('EX'));
    expect(scope.read(selectedMarketSymbolProvider).listing, ams.listing);
    expect(find.text('94'), findsOneWidget);
    expect(find.textContaining('22:30:00 KST'), findsOneWidget);
    expect(quotes.watchCount, 1);
    debugPrint('MARKET_QA compare=3 filter retained pin=AMS watch=1');

    feed.stream.add(
      const MarketDepthSnapshotEvent(
        symbol: ams,
        levels: [
          MarketDepthLevel(
            side: MarketDepthSide.ask,
            level: 1,
            price: 94.05,
            quantity: 87,
          ),
          MarketDepthLevel(
            side: MarketDepthSide.bid,
            level: 1,
            price: 94.03,
            quantity: 52,
          ),
        ],
      ),
    );
    await settle();
    expect(find.textContaining('0.02 USD'), findsOneWidget);
    expect(find.textContaining('매도 87주 · 매수 52주'), findsOneWidget);
    feed.stream.add(levelOne);
    await settle();
    expect(find.text('44.30'), findsNothing);
    expect(find.text('94.05'), findsOneWidget);
    await tap(pin);
    await section('watch');
    final clear = find.text('결과 없음 · 검색과 필터 해제');
    await revealInList(clear);
    await tap(clear);
    await section('trades');
    feed.stream.add(exampleTick(900, symbol: nas));
    for (int n = 1; n <= 245; n++) {
      feed.stream.add(
        exampleTick(
          n,
          symbol: ams,
          price: 94.05,
          direction: n == 245
              ? MarketPriceDirection.unavailable
              : MarketPriceDirection.up,
        ),
      );
    }
    await settle();
    expect(find.text('선택 범위 200건 · 합계 29100주'), findsOneWidget);
    await tap(key('tape-filter-unavailable'));
    expect(find.text('선택 범위 1건 · 합계 245주'), findsOneWidget);
    await tap(key('tape-reset'));
    await tap(key('tape-next'));
    feed.stream.add(exampleTick(246, symbol: ams, price: 94.03));
    await settle();
    expect(find.text('정지 중 · 새 체결 1건'), findsOneWidget);
    expect(find.text('선택 범위 200건 · 합계 29100주'), findsOneWidget);
    await tap(key('tape-pause'));
    expect(find.text('선택 범위 200건 · 합계 29300주'), findsOneWidget);
    await tap(key('tape-pause'));
    feed.stream.add(
      const MarketRealtimeUnavailableEvent(
        symbol: ams,
        reason: 'INTERNAL_DIAGNOSTIC',
      ),
    );
    await settle();
    expect(key('tape-summary'), findsNothing);
    expect(find.textContaining('INTERNAL_DIAGNOSTIC'), findsNothing);
    await tap(key('tape-retry'));
    feed.stream.add(exampleTick(7, symbol: ams, price: 94.01));
    await settle();
    expect(find.text('선택 범위 1건 · 합계 7주'), findsOneWidget);
    debugPrint('MARKET_QA book=0.02 tape=200 pause=1 recovered=7');

    await section('chart');
    expect(find.byType(Candlesticks), findsOneWidget);
    expect(key('chart-panel-macd'), findsOneWidget);
    expect(key('chart-panel-rsiStochRsi'), findsOneWidget);
    await tap(key('chart-inspect'));
    await t.enterText(key('bar-date'), '20250103');
    await tap(key('bar-find'));
    expect(find.text('2025-01-03 · USD'), findsOneWidget);
    expect(find.text('12002주'), findsOneWidget);
    await tap(key('bar-previous'));
    expect(find.text('2025-01-02 · USD'), findsOneWidget);
    await tap(key('bar-latest'));
    expect(find.text('2025-02-13 · USD'), findsOneWidget);
    await tap(key('chart-sheet-close'));
    await tap(find.byTooltip('캔들 차트 크게 보기'));
    expect(key('chart-sheet-content'), findsOneWidget);
    final before = quotes.chartCount;
    final next = Completer<List<MarketChartBar>>();
    quotes.chart = (_, _) => next.future;
    final refresh = scope.read(marketRefreshProvider);
    final a = refresh();
    final b = refresh();
    await t.pump(const Duration(milliseconds: 150));
    await t.pump();
    expect(identical(a, b), isTrue);
    expect(key('chart-sheet-content'), findsNothing);
    expect(find.textContaining('닫은 뒤 새 자료'), findsOneWidget);
    next.complete(_bars(ams, MarketChartInterval.oneDay));
    await settle();
    await Future.wait([a, b]);
    await tap(key('chart-sheet-close'));
    expect(quotes.chartCount, before + 1);
    expect(quotes.watchCount, 2);
    expect(find.byType(Candlesticks), findsOneWidget);
    expect(offline.attempts, 0);
    expect(t.takeException(), isNull);
    debugPrint(
      'MARKET_QA daily=44 panels=2 refresh=1 http=${offline.attempts}',
    );
  });
}
