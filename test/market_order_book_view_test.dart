import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

void main() {
  test('연결된 저장소에 기본 데모 호가와 체결을 붙이지 않는다', () async {
    final c = ProviderContainer(
      overrides: [
        marketQuoteRepositoryProvider.overrideWithValue(
          SampleQuotes([exampleRow(nas, 102)]),
        ),
      ],
    );
    addTearDown(c.dispose);
    final stream = c.read(marketRealtimeClientProvider);
    final got = await stream.watchSymbol(defaultMarketSymbols.first).toList();
    expect(got.single, isA<MarketRealtimeUnavailableEvent>());
    expect(c.read(marketRealtimeIsDemoProvider), isFalse);
  });
  test('실시간 예시가 있는 종목은 그 종목·거래소·기준 가격에 해당하는 값만 사용한다', () async {
    final c = ProviderContainer(
      overrides: [marketQuoteRepositoryProvider.overrideWithValue(null)],
    );
    addTearDown(c.dispose);
    final stream = c.read(marketRealtimeClientProvider);
    final rows = await c.read(marketWatchSnapshotProvider.future);
    var books = 0;
    for (final row in rows) {
      final got = await stream.watchSymbol(row.symbol).toList();
      for (final event in got) {
        expect(event.symbol.realtimeKey, row.symbol.realtimeKey);
        if (event is MarketDepthSnapshotEvent) {
          books++;
          final quote = row.quote.price;
          expect(
            event.levels.every((e) => (e.price - quote).abs() < 1),
            isTrue,
            reason: row.symbol.symbol,
          );
        }
        if (event is MarketTradeTickEvent) {
          expect((event.tick.price - row.quote.price).abs(), lessThan(1));
        }
      }
    }
    expect(books, greaterThan(0));
    const wrong = MarketSymbol(
      symbol: 'SOXL',
      name: 'Wrong venue',
      exchange: 'NASD',
    );
    final wrongData = await stream.watchSymbol(wrong).toList();
    expect(wrongData.single, isA<MarketRealtimeUnavailableEvent>());
  });

  Future<TapeFeed> mount(WidgetTester t) async {
    final feed = TapeFeed();
    addTearDown(feed.dispose);
    await t.pumpWidget(
      marketHost(
        quotes: SampleQuotes([exampleRow(nas, 102.5)]),
        feed: feed,
        section: MarketSection.current,
      ),
    );
    await t.pump(const Duration(milliseconds: 90));
    await t.pump();
    return feed;
  }

  testWidgets('호가가 없는 동안 현재가로 임의 호가와 잔량을 만들지 않는다', (t) async {
    final feed = await mount(t);
    expect(find.text('102.50'), findsOneWidget);
    for (final marker in ['매수', '매도', '900', '102.70']) {
      expect(find.text(marker), findsNothing);
    }
    feed.stream.add(
      const MarketRealtimeUnavailableEvent(
        symbol: nas,
        reason: 'UNTRUSTED_MESSAGE',
      ),
    );
    await t.pump();
    expect(find.textContaining('UNTRUSTED_MESSAGE'), findsNothing);
    expect(find.text('900'), findsNothing);
  });

  testWidgets('같은 거래소의 변화를 반영하고 잘못된 새 호가는 이전 가격도 가린다', (t) async {
    final feed = await mount(t);
    feed.stream.add(levelOne);
    await t.pumpAndSettle();
    expect(find.text('44.30'), findsOneWidget);
    feed.stream.add(const MarketDepthSnapshotEvent(symbol: ams, levels: []));
    await t.pumpAndSettle();
    expect(find.text('44.30'), findsOneWidget);
    feed.stream.add(
      const MarketDepthSnapshotEvent(symbol: nas, levels: [ask, ask, bid]),
    );
    await t.pumpAndSettle();
    expect(find.text('44.30'), findsNothing);
    feed.stream.add(levelOne);
    await t.pumpAndSettle();
    expect(find.text('44.30'), findsOneWidget);
    feed.stream.add(
      const MarketRealtimeUnavailableEvent(symbol: nas, reason: 'HIDDEN'),
    );
    await t.pumpAndSettle();
    expect(find.text('44.30'), findsNothing);
    expect(find.textContaining('HIDDEN'), findsNothing);
  });

  testWidgets('320dp·글자 두 배에서 현재가와 호가가 영역을 넘지 않는다', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 640));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => t.binding.setSurfaceSize(null));
    final feed = await mount(t);
    feed.stream.add(levelOne);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
