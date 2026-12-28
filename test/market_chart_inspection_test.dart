import 'dart:async';
import 'package:candlesticks/candlesticks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_bar_inspector.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

List<MarketChartBar> _example() => [
  sampleBar(7, close: 105, volume: 12789),
  sampleBar(3, close: 100, open: 98),
  sampleBar(4, close: 96),
];

void main() {
  Finder key(String value) => find.byKey(ValueKey('market-$value'));
  late ProviderContainer scope;
  late StateProvider<SampleQuotes> origin;
  late SampleQuotes quotes;
  Future<void> mount(
    WidgetTester t, {
    List<MarketChartBar>? data,
    Set<IndicatorFamily> applied = const {},
    bool reduced = false,
  }) async {
    final feed = TapeFeed(offline: true);
    addTearDown(feed.dispose);
    quotes = SampleQuotes([
      exampleRow(nas, 103),
      exampleRow(ams, 102),
    ], bars: data ?? _example());
    origin = StateProvider((_) => quotes);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          marketQuoteRepositoryProvider.overrideWith(
            (ref) => ref.watch(origin),
          ),
          selectedMarketSymbolProvider.overrideWith((_) => nas),
          marketSectionProvider.overrideWith((_) => MarketSection.chart),
          marketRealtimeClientProvider.overrideWithValue(feed),
          appliedChartIndicatorsProvider.overrideWith((_) => applied),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: const Scaffold(body: MarketTab()),
        ),
      ),
    );
    await t.pumpAndSettle();
    scope = ProviderScope.containerOf(
      t.element(find.byType(MarketTab)),
      listen: false,
    );
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> search(WidgetTester t, String text) async {
    await t.enterText(key('bar-date'), text);
    await t.pump();
    await tap(t, key('bar-find'));
  }

  testWidgets('조회 범위는 날짜순이며 첫 시가 대비 등락과 개별 종가 등락의 기준을 구분한다', (t) async {
    await mount(t);
    expect(find.text('일봉 · 2025-01-03 – 2025-01-07 · 3개 봉'), findsOneWidget);
    expect(find.text('+7.14%'), findsOneWidget);
    await tap(t, key('chart-inspect'));
    expect(find.text('2025-01-07 · USD'), findsOneWidget);
    expect(find.text('직전 봉 대비 +9.38%'), findsOneWidget);
    expect(find.text('12789주'), findsOneWidget);
    expect(t.widget<IconButton>(key('bar-next')).onPressed, isNull);
    await tap(t, key('bar-previous'));
    expect(find.text('2025-01-04 · USD'), findsOneWidget);
    expect(find.text('직전 봉 대비 -4.00%'), findsOneWidget);
    await tap(t, key('bar-previous'));
    expect(t.widget<IconButton>(key('bar-previous')).onPressed, isNull);
    expect(find.text('조회 범위의 첫 봉 · 직전 종가 없음'), findsOneWidget);
    await tap(t, key('bar-next'));
    expect(find.text('2025-01-04 · USD'), findsOneWidget);
    await tap(t, key('bar-latest'));
    expect(find.text('2025-01-07 · USD'), findsOneWidget);
    await search(t, ' 2025-01-03 ');
    expect(find.text('2025-01-03 · USD'), findsOneWidget);
    await search(t, '20250104');
    expect(find.text('2025-01-04 · USD'), findsOneWidget);
    for (final query in [
      '20250106',
      '2025-02-29',
      '2025-2-1',
      '2025--01--07',
      '',
      'INVALID',
    ]) {
      await search(t, query);
      expect(key('bar-reading'), findsNothing);
      expect(t.takeException(), isNull);
    }
    await tap(t, key('bar-latest'));
    expect(find.text('2025-01-07 · USD'), findsOneWidget);
    await t.enterText(key('bar-date'), '20250104');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(find.text('2025-01-04 · USD'), findsOneWidget);
    expect(t.testTextInput.isVisible, isFalse);
    await tap(t, key('chart-sheet-close'));
    expect(quotes.chartCount, 1);
    expect(quotes.watchCount, 1);
  });

  for (final inspect in [true, false]) {
    for (final reason in ['종목', '구간', '조회처', '재연결', '오류', '새로고침']) {
      testWidgets(
        '${inspect ? '가격 탐색' : '확대'} 중 $reason 변경 시 기존 조회를 보류하고 새 조회와 섞지 않는다',
        (t) async {
          await mount(t);
          await tap(
            t,
            inspect ? key('chart-inspect') : find.byTooltip('캔들 차트 크게 보기'),
          );
          expect(key('chart-sheet-content'), findsOneWidget);
          expect(find.text('EX · 1D'), findsOneWidget);
          final hold = Completer<List<MarketChartBar>>();
          final newer = SampleQuotes(quotes.rows, bars: _example());
          quotes.chart = (_, _) => hold.future;
          newer.chart = (_, _) => hold.future;
          Future<void>? refresh;
          switch (reason) {
            case '종목':
              scope.read(selectedMarketSymbolProvider.notifier).state = ams;
            case '구간':
              scope.read(selectedMarketChartIntervalProvider.notifier).state =
                  MarketChartInterval.oneWeek;
            case '조회처':
              scope.read(origin.notifier).state = newer;
            case '재연결':
              // Re-resolve the same repository instance as on source recovery.
              // Invalidating just the overridden synchronous getter would return
              // the same object and leave the connection unchanged.
              scope.invalidate(resolvedMarketSourceProvider);
            case '오류':
              scope.invalidate(selectedMarketChartBarsProvider);
            case '새로고침':
              refresh = scope.read(marketRefreshProvider)();
          }
          await t.pump();
          await t.pump();
          expect(key('chart-sheet-content'), findsNothing);
          expect(key('bar-reading'), findsNothing);
          expect(find.text('EX · 1D'), findsNothing);
          expect(find.byType(Candlesticks), findsNothing);
          expect(find.textContaining('닫은 뒤 새 자료'), findsOneWidget);
          if (reason == '오류') {
            hold.completeError(const KisApiError('PRIVATE_DIAGNOSTIC'));
          } else {
            // Even a new completion containing the very same objects cannot
            // revive a sheet bound to an earlier fetch.
            hold.complete(quotes.bars);
          }
          await t.pumpAndSettle();
          if (refresh != null) await refresh;
          expect(key('chart-sheet-content'), findsNothing);
          expect(find.textContaining('닫은 뒤 새 자료'), findsOneWidget);
          expect(find.textContaining('PRIVATE_DIAGNOSTIC'), findsNothing);
          await tap(t, key('chart-sheet-close'));
          if (reason == '오류') {
            expect(key('chart-inspect'), findsNothing);
            quotes.chart = null;
            expect(
              t.getSize(key('chart-retry')).shortestSide,
              greaterThanOrEqualTo(48),
            );
            await tap(t, key('chart-retry'));
          }
          expect(find.byType(Candlesticks), findsOneWidget);
          await tap(t, key('chart-inspect'));
          expect(key('bar-reading'), findsOneWidget);
          expect(t.takeException(), isNull);
        },
      );
    }
  }
  testWidgets('대체 거래소 가격은 출처를 병기하고 원래 거래소의 모든 지표 표시를 보류한다', (t) async {
    final alt = [
      for (int i = 0; i < 44; i++)
        MarketChartBar(
          time: DateTime.utc(2026, 1, i + 1),
          open: 100,
          high: 102,
          low: 99,
          close: 101,
          volume: 1000,
          source: (
            requested: nas.listing,
            exchange: 'AMS',
            interval: MarketChartInterval.oneDay,
          ),
        ),
    ];
    await mount(
      t,
      data: alt,
      applied: {IndicatorFamily.bollingerBands, IndicatorFamily.macd},
    );
    expect(find.textContaining('요청 NAS · 대체 조회 AMS'), findsOneWidget);
    expect(key('chart-indicator-panels'), findsNothing);
    expect(key('chart-indicator-layer'), findsNothing);
    expect(find.text('MA5'), findsNothing);
    expect(find.text('MA20'), findsNothing);
    await tap(t, key('chart-inspect'));
    expect(
      find.descendant(
        of: key('chart-sheet-content'),
        matching: find.textContaining('대체 조회 AMS'),
      ),
      findsOneWidget,
    );
    expect(key('bar-reading'), findsOneWidget);
    await tap(t, key('chart-sheet-close'));
    await tap(t, find.byTooltip('캔들 차트 크게 보기'));
    expect(
      find.descendant(
        of: key('chart-sheet-content'),
        matching: find.textContaining('대체 조회 AMS'),
      ),
      findsOneWidget,
    );
    expect(key('chart-indicator-panels'), findsNothing);
    expect(key('chart-indicator-layer'), findsNothing);
  });
  for (final count in [2, 20]) {
    testWidgets('전 구간 같은 가격과 0주 거래량도 탐색할 수 있다 · $count봉', (t) async {
      await mount(
        t,
        data: [
          for (int day = 1; day <= count; day++)
            sampleBar(
              day,
              open: 100,
              high: 100,
              low: 100,
              close: 100,
              volume: 0,
            ),
        ],
      );
      expect(t.takeException(), isNull);
      await tap(t, key('chart-inspect'));
      expect(find.text('직전 봉 대비 0.00%'), findsOneWidget);
      expect(find.text('0주'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('큰 거래량과 소수 가격을 날짜 이동과 시간대에 무관하게 읽는다', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 540));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await mount(
      t,
      reduced: true,
      data: [
        for (final d in [3, 4, 7, 8, 9])
          MarketChartBar(
            time: DateTime.utc(2026, 1, d, 22, 30),
            open: 1.01,
            high: 1.021,
            low: 0.91,
            close: 1.0199,
            volume: 9223372036854775807,
          ),
      ],
    );
    expect(find.textContaining('2026-01-03 – 2026-01-09'), findsOneWidget);
    expect(find.textContaining('-9.2'), findsNothing);
    await tap(t, key('chart-inspect'));
    await search(t, '20260104');
    expect(find.text('2026-01-04 · USD'), findsOneWidget);
    expect(find.text('9223372036854775807주'), findsOneWidget);
    expect(find.text('1.0199'), findsOneWidget);
    await search(t, '2026-01-05');
    expect(key('bar-reading'), findsNothing);
    await tap(t, key('bar-latest'));
    expect(find.text('2026-01-09 · USD'), findsOneWidget);
    await tap(t, key('chart-sheet-close'));
    expect(t.takeException(), isNull);
  });

  test('봉 비율은 소수점 반올림과 상승 부호를 일관되게 표시한다', () {
    expect(barChangePercent(96, 105), '+9.38%');
    expect(barChangePercent(100, 96), '-4.00%');
    expect(barChangePercent(3, 4), '+33.33%');
    expect(barChangePercent(0.1, 0.3), '+200.00%');
    expect(barChangePercent(2, 2), '0.00%');
  });
}
