import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/market/market_pins.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

const stock = MarketSymbol(symbol: 'COM', name: '비교용 산업재', exchange: 'NYSE');
const missing = MarketSymbol(symbol: 'NIL', name: '전력망', exchange: 'AMEX');

void main() {
  Finder key(String id) => find.byKey(ValueKey('market-$id'));
  final search = key('symbol-search-field');
  late SampleQuotes quotes;
  late TapeFeed feed;
  setUp(() {
    quotes = SampleQuotes([
      exampleRow(nas, 102),
      exampleRow(ams, 94),
      exampleRow(stock, 100),
      exampleRow(
        missing,
        0,
        status: MarketDataStatus.unavailable,
        message: 'PRIVATE_DETAIL',
      ),
    ]);
    feed = TapeFeed(offline: true);
  });
  tearDown(() async => feed.dispose());
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<ProviderContainer> mount(WidgetTester t) async {
    await t.pumpWidget(marketHost(quotes: quotes, feed: feed));
    await t.pumpAndSettle();
    return ProviderScope.containerOf(
      t.element(find.byType(MarketTab)),
      listen: false,
    );
  }

  testWidgets('이름이 같은 다른 거래소에 별표한 뒤 현재가에서 해제한다', (t) async {
    final c = await mount(t);
    final amsPin = key('pin-DAMSEX');
    expect(t.getSize(amsPin).shortestSide, greaterThanOrEqualTo(48));
    await tap(t, amsPin);
    expect(c.read(selectedMarketSymbolProvider), nas);
    await tap(t, key('starred-only'));
    expect(find.text('EX'), findsOneWidget);
    expect(find.text(nas.name), findsNothing);
    expect(find.text(ams.name), findsOneWidget);
    await tap(t, find.text('EX'));
    expect(c.read(selectedMarketSymbolProvider), ams);
    await tap(t, amsPin);
    await tap(t, key('section-watch'));
    expect(find.text('결과 없음 · 검색과 필터 해제'), findsOneWidget);
    await tap(t, find.text('결과 없음 · 검색과 필터 해제'));
    expect(find.text('EX'), findsNWidgets(2));
    expect(quotes.watchCount, 1);
  });
  testWidgets('거래소와 이름을 검색하고 표시 범위 안의 방향을 센다', (t) async {
    await mount(t);
    await t.enterText(search, '  AmEx ');
    await t.pumpAndSettle();
    expect(find.text(ams.name), findsOneWidget);
    expect(find.text(nas.name), findsNothing);
    expect(find.text('하락 1'), findsOneWidget);
    expect(find.text('미확인 1'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('watch-down')));
    expect(find.text('NIL'), findsNothing);
    await t.enterText(search, '산업재');
    await t.pumpAndSettle();
    expect(find.text('COM'), findsOneWidget);
    expect(find.text('보합 1'), findsOneWidget);
    expect(quotes.watchCount, 1);
  });
  testWidgets('비교에서 같은 티커의 서로 다른 거래소, 세 종목 제한, 미확인과 원본 변경을 구분한다', (t) async {
    final c = await mount(t);
    await tap(t, key('compare-open'));
    for (final id in ['DNASEX', 'DAMSEX', 'DAMSNIL']) {
      await tap(t, key('compare-toggle-$id'));
    }
    expect(key('comparison-DNASEX'), findsOneWidget);
    expect(key('comparison-DAMSEX'), findsOneWidget);
    expect(key('comparison-DAMSNIL'), findsOneWidget);
    expect(find.textContaining('PRIVATE_DETAIL'), findsNothing);
    expect(
      t.widget<FilterChip>(key('compare-toggle-DNYSCOM')).onSelected,
      isNull,
    );
    final panel = key('comparison-DAMSEX');
    expect(
      find.descendant(of: panel, matching: find.textContaining('94')),
      findsWidgets,
    );
    expect(
      find.descendant(of: panel, matching: find.textContaining('KST')),
      findsWidgets,
    );
    expect(quotes.watchCount, 1);
    quotes.rows = [
      exampleRow(nas, 111),
      exampleRow(stock, 102),
      exampleRow(missing, 90),
    ];
    c.invalidate(marketWatchSnapshotProvider);
    await t.pumpAndSettle();
    expect(key('comparison-DAMSEX'), findsNothing);
    expect(
      find.descendant(
        of: key('comparison-DNASEX'),
        matching: find.textContaining('111'),
      ),
      findsWidgets,
    );
    await tap(t, key('compare-reset'));
    expect(key('comparison-DNASEX'), findsNothing);
    expect(quotes.watchCount, 2);
    await tap(t, key('compare-close'));
    expect(t.takeException(), isNull);
  });

  testWidgets('비교 창을 연 채 갱신·실패한 동안에는 이전 시세와 원문을 지운다', (t) async {
    final c = await mount(t);
    await tap(t, key('compare-open'));
    await tap(t, key('compare-toggle-DNASEX'));
    await tap(t, key('compare-toggle-DAMSEX'));
    final hold = Completer<List<MarketWatchItem>>();
    quotes.watch = () => hold.future;
    c.invalidate(marketWatchSnapshotProvider);
    await t.pump();
    await t.pump();
    expect(key('comparison-DNASEX'), findsNothing);
    expect(find.text('시세 갱신 중'), findsOneWidget);
    hold.completeError(StateError('PRIVATE_DETAIL'));
    await t.pumpAndSettle();
    expect(key('comparison-DAMSEX'), findsNothing);
    expect(find.textContaining('PRIVATE_DETAIL'), findsNothing);
    quotes.watch = null;
    await tap(t, find.text('조회 실패 · 다시 시도'));
    expect(key('comparison-DAMSEX'), findsOneWidget);
    expect(quotes.watchCount, 3);
  });

  testWidgets('320dp 글자 두 배에서 검색, 비교와 필터를 조작한다', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 600));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await mount(t);
    await tap(t, key('compare-open'));
    for (final id in ['DNASEX', 'DAMSEX', 'DAMSNIL']) {
      await tap(t, key('compare-toggle-$id'));
    }
    expect(key('comparison-DNASEX'), findsOneWidget);
    await tap(t, key('compare-close'));
    await tap(t, key('starred-only'));
    await tap(t, find.text('결과 없음 · 검색과 필터 해제'));
    expect(t.takeException(), isNull);
  });

  testWidgets('고정은 한 앱 세션에만 남고 다른 거래소·세션으로 복사되지 않는다', (t) async {
    final c = await mount(t);
    await tap(t, key('pin-DNASEX'));
    final another = ProviderContainer();
    addTearDown(another.dispose);
    expect(c.read(marketPinsProvider), {nas.listing});
    expect(another.read(marketPinsProvider), isEmpty);
    expect(c.read(marketPinsProvider).clear, throwsUnsupportedError);
    await tap(t, key('starred-only'));
    expect(find.text(nas.name), findsOneWidget);
    expect(find.text(ams.name), findsNothing);
    expect(quotes.watchCount, 1);
  });
  test('동률 96개를 다른 정렬 뒤에 다시 정렬해도 등록순을 유지하고 미확인을 뒤로 보낸다', () async {
    final ties = [
      for (var i = 95; i >= 0; i--)
        exampleRow(
          MarketSymbol(symbol: 'N$i', name: 'tie', exchange: 'NAS'),
          94,
        ),
    ];
    final raw = [exampleRow(missing, 0), ...ties, exampleRow(ams, 101)];
    final repo = SampleQuotes(raw);
    final c = ProviderContainer(
      overrides: [marketQuoteRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(c.dispose);
    await c.read(marketWatchSnapshotProvider.future);
    for (final mode in MarketSortMode.values) {
      c.read(marketSortModeProvider.notifier).state = mode;
      final ordered = c.read(sortedMarketWatchRowsProvider).requireValue;
      expect(ordered.clear, throwsUnsupportedError);
      if (mode == MarketSortMode.price || mode == MarketSortMode.changeRate) {
        expect(ordered.first.symbol, ams);
        expect(ordered.last.symbol, missing);
        expect(
          ordered.skip(1).take(ties.length).map((e) => e.symbol),
          ties.map((e) => e.symbol),
        );
      }
    }
    expect(raw.first.symbol, missing);
    expect(repo.watchCount, 1);
  });
  testWidgets('닫은 뒤 필터를 바꿔도 비교가 유지되며 없는 종목은 선택 수에서도 제거된다', (t) async {
    final c = await mount(t);
    await tap(t, key('compare-open'));
    for (final id in ['DNASEX', 'DAMSEX', 'DNYSCOM']) {
      await tap(t, key('compare-toggle-$id'));
    }
    await tap(t, key('compare-close'));
    await t.enterText(search, '기술');
    await t.pumpAndSettle();
    expect(find.text(ams.name), findsNothing);
    await tap(t, key('compare-open'));
    expect(find.text('종목 비교 · 3/3'), findsOneWidget);
    expect(key('comparison-DAMSEX'), findsOneWidget);
    expect(key('comparison-DNYSCOM'), findsOneWidget);
    await tap(t, key('compare-close'));
    quotes.rows = [
      exampleRow(nas, 99),
      exampleRow(stock, 111),
      exampleRow(missing, 88),
    ];
    c.invalidate(marketWatchSnapshotProvider);
    await t.pumpAndSettle();
    await tap(t, key('compare-open'));
    expect(find.text('종목 비교 · 2/3'), findsOneWidget);
    expect(key('comparison-DAMSEX'), findsNothing);
    expect(key('comparison-DNYSCOM'), findsOneWidget);
    await tap(t, key('compare-toggle-DAMSNIL'));
    expect(find.text('종목 비교 · 3/3'), findsOneWidget);
    expect(quotes.watchCount, 2);
  });

  testWidgets('비교 중 거래량 0주와 미제공을 구별하고 한 종목만 해제할 수 있다', (t) async {
    quotes.rows = [
      exampleRow(nas, 112, volume: 0),
      MarketWatchItem(
        symbol: ams,
        quote: MarketQuote.fromKisPriceStrings(
          symbol: ams,
          price: '99',
          previousClose: '100',
          changeRate: '-1',
          volume: '',
          fetchedAt: stamp,
        ),
      ),
      exampleRow(stock, 102),
    ];
    final c = await mount(t);
    await tap(t, key('compare-open'));
    for (final id in ['DNASEX', 'DAMSEX', 'DNYSCOM']) {
      await tap(t, key('compare-toggle-$id'));
    }
    expect(
      find.descendant(
        of: key('comparison-DNASEX'),
        matching: find.text('거래량 0주'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: key('comparison-DAMSEX'),
        matching: find.text('거래량 미확인'),
      ),
      findsOneWidget,
    );
    await tap(t, key('compare-toggle-DNASEX'));
    expect(key('comparison-DNASEX'), findsNothing);
    expect(key('comparison-DAMSEX'), findsOneWidget);
    expect(key('comparison-DNYSCOM'), findsOneWidget);
    expect(quotes.watchCount, 1);
    quotes.rows = [];
    c.invalidate(marketWatchSnapshotProvider);
    await t.pumpAndSettle();
    expect(key('comparison-DAMSEX'), findsNothing);
    expect(key('comparison-DNYSCOM'), findsNothing);
    expect(find.text('비교할 관심 종목이 없습니다.'), findsOneWidget);
    expect(quotes.watchCount, 2);
    await tap(t, key('compare-close'));
    expect(t.takeException(), isNull);
  });
}
