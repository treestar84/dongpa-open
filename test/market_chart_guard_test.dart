import 'dart:async';

import 'package:candlesticks/candlesticks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_market_repository.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

Map<String, dynamic> _raw(
  int day, {
  double high = 104,
  String volume = '120',
}) => {
  'xymd': '202512${day.toString().padLeft(2, "0")}',
  'open': '100',
  'high': '$high',
  'low': '91',
  'clos': '103',
  'tvol': volume,
};

class _Client implements KisMarketClient {
  _Client(this.pages);
  final List<List<dynamic>> pages;
  final exchanges = <String>[];
  @override
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  }) async {
    exchanges.add(params['EXCD']!);
    return {'output2': pages.isEmpty ? [] : pages.removeAt(0)};
  }

  KisMarketRepository get repository => KisMarketRepository(
    client: this,
    rateLimiter: FixedIntervalMarketRateLimiter(interval: Duration.zero),
    now: () => DateTime.utc(2025, 12, 24),
  );
}

void main() {
  test('주 거래소와 다른 거래소로 받은 일봉을 한 시계열에 섞지 않는다', () async {
    final client = _Client([
      [_raw(23), _raw(24)],
      [],
      [_raw(21), _raw(22)],
    ]);
    final bars = await client.repository.getDailyChartBars(nas, minimumBars: 4);
    expect(bars.map((b) => b.time.day), [23, 24]);
  });
  for (final (label, bad) in <(String, Object)>[
    ('중복', _raw(21)),
    ('고가와 종가', _raw(22, high: 101)),
    ('음수 거래량', _raw(22, volume: '-1')),
    ('거래량 누락', _raw(22, volume: '')),
    ('거래량 손상', _raw(22, volume: '1.1')),
    ('잘못된 날짜', {..._raw(22), 'xymd': '20250229'}),
    ('잘못된 소수점', {..._raw(22), 'low': 'NaN'}),
    ('행 형식', 42),
  ]) {
    test('KIS 차트 $label · 일부만 정상인 페이지를 표시하지 않는다', () async {
      final client = _Client([
        [_raw(21), bad],
        [_raw(21), _raw(23)],
      ]);
      await expectLater(
        client.repository.getChartBars(nas, MarketChartInterval.oneDay),
        throwsFormatException,
      );
      expect(client.exchanges, ['NAS']);
    });
  }
  for (final (label, bad) in [
    ('거래일 중복', sampleBar(1)),
    ('저가', sampleBar(2, low: 101)),
    ('고가', sampleBar(2, high: 102)),
    ('시가 0', sampleBar(2, open: 0)),
    ('종가 무한대', sampleBar(2, close: double.infinity)),
    ('거래량', sampleBar(2, volume: -7)),
  ]) {
    test('직접 전달한 차트의 $label 오류도 차단한다', () async {
      final c = ProviderContainer(
        overrides: [
          marketQuoteRepositoryProvider.overrideWithValue(
            SampleQuotes([], bars: [sampleBar(1), bad]),
          ),
        ],
      );
      addTearDown(c.dispose);
      await expectLater(
        c.read(selectedMarketChartBarsProvider.future),
        throwsFormatException,
      );
    });
  }
  final button = find.byWidgetPredicate(
    (w) => w is IconButton && w.tooltip == '캔들 차트 크게 보기',
  );
  Future<ProviderContainer> mount(
    WidgetTester t,
    SampleQuotes quotes, {
    Set<IndicatorFamily>? overlays,
  }) async {
    final feed = TapeFeed(offline: true);
    addTearDown(feed.dispose);
    await t.pumpWidget(
      marketHost(
        quotes: quotes,
        feed: feed,
        section: MarketSection.chart,
        applied: overlays ?? const {},
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    return ProviderScope.containerOf(
      t.element(find.byType(MarketTab)),
      listen: false,
    );
  }

  testWidgets('거래소 교체 직후에는 이전 종가·차트·확대 경로가 남지 않는다', (t) async {
    final next = Completer<List<MarketChartBar>>();
    final quotes = SampleQuotes(
      [exampleRow(nas, 102), exampleRow(ams, 104)],
      bars: [sampleBar(1), sampleBar(2)],
    );
    final c = await mount(t, quotes);
    expect(find.byType(Candlesticks), findsOneWidget);
    expect(t.widget<IconButton>(button).onPressed, isNotNull);
    quotes.chart = (_, _) => next.future;
    c.read(selectedMarketSymbolProvider.notifier).state = ams;
    await t.pump();
    expect(find.byType(Candlesticks), findsNothing);
    expect(t.widget<IconButton>(button).onPressed, isNull);
    next.complete([sampleBar(6), sampleBar(7, close: 107)]);
    await t.pumpAndSettle();
    final chart = t.widget<Candlesticks>(find.byType(Candlesticks));
    expect(chart.candles.first.close, 107);
  });
  testWidgets('봉 하나는 가격을 확인할 수 있고 캔들 생성이나 확대를 시도하지 않는다', (t) async {
    await mount(t, SampleQuotes([exampleRow(nas, 103)], bars: [sampleBar(1)]));
    expect(t.takeException(), isNull);
    expect(find.byType(Candlesticks), findsNothing);
    expect(t.widget<IconButton>(button).onPressed, isNull);
    expect(find.textContaining('103'), findsWidgets);
  });
  for (final n in [2, 4, 5, 19, 20]) {
    testWidgets('$n개 봉에서 이동평균에 필요한 구간이 모였을 때만 표시한다', (t) async {
      await t.binding.setSurfaceSize(const Size(1080, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await mount(
        t,
        SampleQuotes([
          exampleRow(nas, 103),
        ], bars: List.generate(n, (i) => sampleBar(1 + i))),
      );
      expect(find.text('MA5'), n >= 5 ? findsOneWidget : findsNothing);
      expect(find.text('MA20'), n >= 20 ? findsOneWidget : findsNothing);
      expect(t.takeException(), isNull);
    });
  }
  for (final all in [false, true]) {
    testWidgets('320×540dp 두 배 글자, 하단 지표와 확대 화면 · 지표 전체 $all', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 540));
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(() => t.binding.setSurfaceSize(null));
      await mount(
        t,
        SampleQuotes(
          [exampleRow(nas, 103)],
          bars: List.generate(
            260,
            (i) => sampleBar(i + 1, close: 100 + (i % 4).toDouble()),
          ),
        ),
        overlays: all
            ? IndicatorFamily.values.toSet()
            : {IndicatorFamily.macd, IndicatorFamily.rsiStochRsi},
      );
      expect(t.takeException(), isNull);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.byTooltip('차트 닫기'), findsOneWidget);
      expect(find.byType(Candlesticks), findsWidgets);
      expect(t.takeException(), isNull);
      await t.tap(find.byTooltip('차트 닫기'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
