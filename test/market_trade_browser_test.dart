import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/domain/market/market_trade_summary.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

void main() {
  test('체결 200건씩 500묶음의 필터와 금액을 백만분의 1달러 정수 합계로 대조한다', () {
    final random = Random(20261228);
    const directions = [null, ...MarketPriceDirection.values];
    for (var round = 0; round < 500; round++) {
      final direction = directions[round % directions.length];
      final minimum = round.isEven ? 1 : 1 + random.nextInt(10000);
      final ticks = <MarketTradeTick>[];
      final accepted = <MarketTradeTick>[];
      var units = BigInt.zero;
      var micros = BigInt.zero;
      for (int i = 0; i < 200; i++) {
        final category = MarketPriceDirection
            .values[random.nextInt(MarketPriceDirection.values.length)];
        final quantity = i % 47 == 0
            ? 9223372036854775807
            : random.nextInt(10001);
        final price = i % 31 == 0 ? 0 : 1 + random.nextInt(500000000);
        final tick = exampleTick(
          quantity,
          price: price / 1000000,
          direction: category,
        ).tick;
        ticks.add(tick);
        if (price > 0 &&
            quantity >= minimum &&
            (direction == null || category == direction)) {
          accepted.add(tick);
          units += BigInt.from(quantity);
          micros += BigInt.from(quantity) * BigInt.from(price);
        }
      }
      final result = MarketTradeSummary.of(
        ticks,
        direction: direction,
        minimumQuantity: minimum,
      );
      expect(result.trades, orderedEquals(accepted), reason: '묶음 $round');
      expect(result.quantity, units, reason: '묶음 $round');
      expect(
        result.notional * Decimal.fromInt(1000000),
        Decimal.fromBigInt(micros),
        reason: '묶음 $round',
      );
    }
  });

  test('최대 수량·미세 가격과 미확인 방향을 잃지 않고 같은 필터 범위로 합산한다', () {
    const big = 9223372036854775807;
    final trades = [
      exampleTick(big, price: 0.1).tick,
      exampleTick(big, price: 0.2).tick,
      exampleTick(
        3,
        price: 1e-7,
        direction: MarketPriceDirection.unavailable,
      ).tick,
      exampleTick(-1, price: 0.9).tick,
      exampleTick(7, price: double.nan).tick,
    ];
    final a = MarketTradeSummary.of(trades);
    expect(a.quantity, BigInt.parse('18446744073709551617'));
    expect(a.notional, Decimal.parse('2767011611056432742.1000003'));
    expect(a.trades, hasLength(3));
    expect(a.trades.clear, throwsUnsupportedError);
    final b = MarketTradeSummary.of(trades, minimumQuantity: big);
    expect(b.quantity, BigInt.parse('18446744073709551614'));
    expect(b.notional, Decimal.parse('2767011611056432742.1'));
    expect(
      MarketTradeSummary.of(
        trades,
        direction: MarketPriceDirection.flat,
      ).trades,
      isEmpty,
    );
    expect(
      MarketTradeSummary.of(
        trades,
        direction: MarketPriceDirection.unavailable,
      ).notional,
      Decimal.parse('0.0000003'),
    );
  });

  late TapeFeed feed;
  late ProviderContainer scope;
  late StateProvider<MarketQuoteRepository> source;
  Finder key(String s) => find.byKey(ValueKey('market-tape-$s'));
  Finder row(int index, String text) =>
      find.descendant(of: key('row-$index'), matching: find.text(text));
  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  SampleQuotes quotes() =>
      SampleQuotes([exampleRow(nas, 107), exampleRow(ams, 106)]);
  Future<void> mount(WidgetTester t) async {
    source = StateProvider((_) => quotes());
    feed = TapeFeed();
    addTearDown(feed.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          selectedMarketSymbolProvider.overrideWith((_) => nas),
          marketSectionProvider.overrideWith((_) => MarketSection.trades),
          marketQuoteRepositoryProvider.overrideWith(
            (ref) => ref.watch(source),
          ),
          marketRealtimeClientProvider.overrideWithValue(feed),
        ],
        child: const MaterialApp(home: Scaffold(body: MarketTab())),
      ),
    );
    await t.pumpAndSettle();
    scope = ProviderScope.containerOf(
      t.element(find.byType(MarketTab)),
      listen: false,
    );
    expect(find.text('수신한 체결이 없습니다.'), findsOneWidget);
  }

  testWidgets('필터와 일자 전환, 미확인 방향, 정확한 수량과 금액을 한 화면에 반영한다', (t) async {
    await mount(t);
    feed.stream
      ..add(exampleTick(3, price: 0.23))
      ..add(exampleTick(5, price: 0.1, direction: MarketPriceDirection.flat))
      ..add(exampleTick(8, price: 0.25, direction: MarketPriceDirection.down))
      ..add(
        exampleTick(
          12,
          price: 0.125,
          time: DateTime.utc(2026, 6, 3, 15),
          direction: MarketPriceDirection.unavailable,
        ),
      );
    await t.pumpAndSettle();
    expect(row(0, '2026.06.04 00:00:00 KST'), findsOneWidget);
    expect(row(1, '2026.06.03 22:30:00 KST'), findsOneWidget);
    expect(find.text('선택 범위 4건 · 합계 28주'), findsOneWidget);
    expect(find.text('거래대금 4.69 USD'), findsOneWidget);
    for (final (direction, qty, total) in [
      ('flat', 5, '0.5'),
      ('unavailable', 12, '1.5'),
      ('up', 3, '0.69'),
      ('down', 8, '2'),
    ]) {
      await tap(t, key('filter-$direction'));
      expect(find.text('선택 범위 1건 · 합계 $qty주'), findsOneWidget);
      expect(find.text('거래대금 $total USD'), findsOneWidget);
      expect(row(0, '$qty'), findsOneWidget);
      expect(key('row-1'), findsNothing);
    }
    await tap(t, key('filter-all'));
    await t.enterText(key('minimum'), '6');
    await t.pumpAndSettle();
    expect(find.text('선택 범위 2건 · 합계 20주'), findsOneWidget);
    expect(find.text('거래대금 3.5 USD'), findsOneWidget);
    for (final input in [
      '0',
      '+3',
      'abc',
      '-1',
      '5.5',
      '9223372036854775808',
    ]) {
      await t.enterText(key('minimum'), input);
      await t.pumpAndSettle();
      expect(find.textContaining('유효한 정수'), findsOneWidget);
      expect(key('summary'), findsNothing);
      expect(key('row-0'), findsNothing);
    }
    await tap(t, key('reset'));
    expect(find.text('선택 범위 4건 · 합계 28주'), findsOneWidget);
    expect(feed.subscriptions, hasLength(1));
  });

  testWidgets('페이지를 읽는 동안 230건이 더 도착해도 순서 고정, 호가는 별도 갱신, 복귀는 최근 200건', (
    t,
  ) async {
    await mount(t);
    for (var i = 1; i <= 45; i++) {
      feed.stream.add(exampleTick(i));
    }
    await t.pumpAndSettle();
    expect(row(0, '45'), findsOneWidget);
    await tap(t, key('next'));
    expect(row(0, '25'), findsOneWidget);
    expect(row(19, '6'), findsOneWidget);
    for (var i = 46; i <= 275; i++) {
      feed.stream.add(exampleTick(i));
    }
    feed.stream.add(levelOne);
    await t.pumpAndSettle();
    expect(row(0, '25'), findsOneWidget);
    expect(find.text('정지 중 · 새 체결 230건'), findsOneWidget);
    final frame = scope.read(selectedMarketRealtimeTapeProvider).requireValue;
    expect(frame.received, 275);
    expect(frame.newest.length, 200);
    expect(frame.newest.last.quantity, 76);
    await tap(t, key('next'));
    expect(row(4, '1'), findsOneWidget);
    expect(key('row-5'), findsNothing);
    await tap(t, key('previous'));
    expect(row(0, '25'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('market-section-current')));
    expect(find.text('44.30'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('market-section-trades')));
    expect(row(0, '25'), findsOneWidget);
    await tap(t, key('pause'));
    expect(row(0, '275'), findsOneWidget);
    expect(key('pending'), findsNothing);
    expect(find.text('선택 범위 200건 · 합계 35100주'), findsOneWidget);
    expect(feed.subscriptions, hasLength(1));
  });

  for (final reset in ['오류', '중단', '조회처', '선택', '재구독', '갱신']) {
    testWidgets('정지 상태에서 $reset 발생 시 이전 체결과 필터·페이지 폐기', (t) async {
      await mount(t);
      for (int i = 1; i <= 26; i++) {
        feed.stream.add(exampleTick(i));
      }
      await t.pumpAndSettle();
      await t.enterText(key('minimum'), '6');
      await t.pumpAndSettle();
      await tap(t, key('next'));
      expect(row(0, '6'), findsOneWidget);
      expect(key('pending'), findsOneWidget);
      switch (reset) {
        case '오류':
          feed.stream.addError(StateError('PRIVATE_STREAM'));
        case '중단':
          feed.stream.add(
            const MarketRealtimeUnavailableEvent(
              symbol: nas,
              reason: 'PRIVATE_STREAM',
            ),
          );
        case '조회처':
          scope.read(source.notifier).state = quotes();
        case '선택':
          scope.read(selectedMarketSymbolProvider.notifier).state = ams;
        case '재구독':
          scope.invalidate(selectedMarketRealtimeTapeProvider);
        case '갱신':
          final done = scope.read(marketRefreshProvider)();
          await t.pump();
          await done;
      }
      if (reset != '오류' && reset != '중단') {
        await t.pumpAndSettle();
        expect(key('pending'), findsNothing);
        expect(key('row-0'), findsNothing);
      }
      // Error and immediate reconnect can share the same rendered frame.
      feed.stream.add(exampleTick(2, symbol: reset == '선택' ? ams : nas));
      await t.pumpAndSettle();
      expect(find.textContaining('PRIVATE_STREAM'), findsNothing);
      expect(key('pending'), findsNothing);
      expect(key('next'), findsNothing);
      expect(key('reset'), findsNothing);
      expect(row(0, '2'), findsOneWidget);
      expect(find.text('선택 범위 1건 · 합계 2주'), findsOneWidget);
    });
  }
  testWidgets('정지 중 오류와 재시도에서 이전 값을 숨기며 스트림이 회복되면 표시한다', (t) async {
    await mount(t);
    feed.stream.add(exampleTick(10));
    await t.pumpAndSettle();
    await tap(t, key('pause'));
    feed.stream.addError(StateError('SENSITIVE_DETAIL'));
    await t.pumpAndSettle();
    expect(key('row-0'), findsNothing);
    expect(key('summary'), findsNothing);
    expect(find.textContaining('SENSITIVE_DETAIL'), findsNothing);
    await tap(t, key('retry'));
    feed.stream.add(exampleTick(12));
    await t.pumpAndSettle();
    expect(row(0, '12'), findsOneWidget);
    expect(feed.subscriptions, hasLength(2));
  });
  testWidgets('320dp 글자 두 배에서 큰 수량과 필터·정지·복귀를 사용한다', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 540));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await mount(t);
    feed.stream.add(exampleTick(9223372036854775807, price: 0.0000001));
    await t.pumpAndSettle();
    await tap(t, key('pause'));
    await tap(t, key('filter-down'));
    expect(find.text('조건에 맞는 체결이 없습니다.'), findsOneWidget);
    await tap(t, key('reset'));
    await t.ensureVisible(key('row-0'));
    await t.pumpAndSettle();
    expect(row(0, '9223372036854775807'), findsOneWidget);
    await tap(t, key('pause'));
    expect(t.takeException(), isNull);
  });
}
