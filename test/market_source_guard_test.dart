import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_market_repository.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

ProviderContainer _scope(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(MarketTab)), listen: false);

void main() {
  const alias = MarketSymbol(symbol: ' ex ', name: '조회 별칭', exchange: ' ams ');
  const private = 'SYNTHETIC_PRIVATE_DIAGNOSTIC';
  ProviderContainer run(
    List<MarketWatchItem> rows, {
    MarketSymbol symbol = ams,
  }) {
    final scope = ProviderContainer(
      overrides: [
        marketQuoteRepositoryProvider.overrideWithValue(SampleQuotes(rows)),
        selectedMarketSymbolProvider.overrideWith((_) => symbol),
      ],
    );
    addTearDown(scope.dispose);
    return scope;
  }

  test('같은 티커의 NASD와 AMEX를 구별하고 종목과 거래소 표기를 정규화한다', () async {
    final c = run([exampleRow(nas, 102), exampleRow(alias, 104, quoted: ams)]);
    await c.read(marketWatchSnapshotProvider.future);
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 104);
    final detail = await c.read(selectedMarketDetailSnapshotProvider.future);
    expect(detail.symbol.quoteExchangeCode, 'AMS');
    expect(detail.quote?.price, 104);
    c.read(selectedMarketSymbolProvider.notifier).state = nas;
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 102);
    expect(
      (await c.read(selectedMarketDetailSnapshotProvider.future)).quote?.price,
      102,
    );
  });

  for (final (name, rows) in [
    ('원본 행과 시세 충돌', [exampleRow(ams, 101, quoted: nas)]),
    ('같은 거래소의 별칭 중복', [exampleRow(ams, 101), exampleRow(alias, 104)]),
    ('다른 거래소만 수신', [exampleRow(nas, 104)]),
    ('호가와 맞지 않는 등락 방향', [exampleRow(ams, 104, change: -1, rate: -1)]),
    ('데모와 섞인 연결 자료', [exampleRow(ams, 104, status: MarketDataStatus.demo)]),
    ('정상값으로 표시된 무한대', [exampleRow(ams, double.infinity)]),
  ]) {
    test('$name · 상세와 목록 양쪽에서 미확인 처리', () async {
      final c = run(rows);
      await c.read(marketWatchSnapshotProvider.future);
      final value = c.read(selectedMarketQuoteProvider).requireValue;
      expect(
        value?.direction ?? MarketPriceDirection.unavailable,
        MarketPriceDirection.unavailable,
      );
      final detail = await c.read(selectedMarketDetailSnapshotProvider.future);
      expect(detail.status, MarketDataStatus.unavailable);
      expect(detail.symbol.quoteExchangeCode, 'AMS');
      final watch = c.read(sortedMarketWatchRowsProvider).requireValue;
      for (final row in watch.where(
        (e) => e.symbol.quoteExchangeCode == 'AMS',
      )) {
        expect(row.quote.direction, MarketPriceDirection.unavailable);
      }
    });
  }
  test('확인한 하락이 미확인보다 위에 오고, 동률은 원래 순서대로 유지한다', () async {
    final before = [
      exampleRow(ams, 0, status: MarketDataStatus.unavailable),
      exampleRow(nas, 95),
    ];
    final c = run(before);
    await c.read(marketWatchSnapshotProvider.future);
    for (final mode in [MarketSortMode.changeRate, MarketSortMode.price]) {
      c.read(marketSortModeProvider.notifier).state = mode;
      expect(
        c.read(sortedMarketWatchRowsProvider).requireValue.first.symbol,
        nas,
      );
    }
    expect(before.first.symbol, ams);
  });

  testWidgets('새로고침은 실행을 합치고 목록과 차트를 기다리며 실제 구독을 교체한다', (t) async {
    final quotes = SampleQuotes([exampleRow(nas, 102)]);
    final feed = TapeFeed();
    addTearDown(feed.dispose);
    await t.pumpWidget(marketHost(quotes: quotes, feed: feed));
    await t.pump(const Duration(milliseconds: 120));
    final c = _scope(t);
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 102);
    final hold = Completer<List<MarketWatchItem>>();
    final bars = Completer<List<MarketChartBar>>();
    quotes.watch = () => hold.future;
    quotes.chart = (_, _) => bars.future;
    final refresh = t
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh;
    var finished = 0;
    expect(feed.subscriptions, hasLength(1));
    final a = refresh().whenComplete(() => finished++);
    final b = refresh().whenComplete(() => finished++);
    await t.pump();
    await t.pump();
    expect(finished, 0);
    expect(quotes.watchCount, 2);
    expect(quotes.chartCount, 2);
    expect(feed.subscriptions, hasLength(2));
    expect(c.read(selectedMarketQuoteProvider).valueOrNull, isNull);
    expect(find.text('102'), findsNothing);
    hold.complete([exampleRow(nas, 97)]);
    await t.pump();
    expect(finished, 0);
    bars.completeError(const KisApiError(private));
    await t.pump();
    await Future.wait([a, b]);
    await t.pump();
    expect(finished, 2);
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 97);
    await t.tap(find.byKey(const ValueKey('market-section-chart')));
    await t.pump();
    expect(find.textContaining(private), findsNothing);
    expect(t.takeException(), isNull);
  });

  for (final section in [MarketSection.current, MarketSection.watch]) {
    testWidgets('$section · 서버에서 받은 오류 문자열을 그대로 노출하지 않는다', (t) async {
      final quotes = SampleQuotes([
        exampleRow(
          nas,
          0,
          status: MarketDataStatus.unavailable,
          message: private,
        ),
      ]);
      final feed = TapeFeed();
      addTearDown(feed.dispose);
      await t.pumpWidget(
        marketHost(quotes: quotes, feed: feed, section: section),
      );
      await t.pump(const Duration(milliseconds: 90));
      expect(find.textContaining(private), findsNothing);
      final c = _scope(t);
      quotes.watch = () async => throw const KisApiError(private);
      c.invalidate(marketWatchSnapshotProvider);
      await t.pump();
      await t.pump();
      expect(find.textContaining(private), findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  test('같은 시세 조회처를 기다리는 작업의 출발 간격을 직렬화한다', () async {
    const interval = Duration(milliseconds: 35);
    final gate = FixedIntervalMarketRateLimiter(interval: interval);
    final timer = Stopwatch()..start();
    final times = <int>[];
    await Future.wait([
      for (var i = 0; i < 5; i++)
        gate.waitTurn().then((_) => times.add(timer.elapsedMilliseconds)),
    ]);
    for (var i = 1; i < times.length; i++) {
      expect(
        times[i] - times[i - 1],
        greaterThanOrEqualTo(30),
        reason: '$times',
      );
    }
  });
}
