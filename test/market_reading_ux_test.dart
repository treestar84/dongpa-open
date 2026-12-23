import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/advisory_adapter.dart';
import 'package:trade_bot/domain/bigloop/advisory_scorecard.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/domain/market/observation_age.dart';
import 'package:trade_bot/domain/market/price_comparison.dart';
import 'package:trade_bot/presentation/indicators/market_pulse.dart';
import 'package:trade_bot/presentation/indicators/market_signals_tab.dart';
import 'package:trade_bot/presentation/indicators/price_comparison_card.dart';
import 'package:trade_bot/presentation/market/market_watch_view.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

import '../integration_test/market_sample.dart';
import 'fixtures/market_fixtures.dart';

MarketChartBar _bar(int day, double price, {int hour = 0}) => MarketChartBar(
  time: DateTime.utc(2026, 11, day, hour),
  open: price,
  low: price,
  high: price,
  close: price,
  volume: 1,
);

Widget _app(Widget body, {List<Override>? overrides, double scale = 1}) =>
    ProviderScope(
      overrides: overrides ?? sampleMarketOverrides(),
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: body,
            ),
          ),
        ),
      ),
    );

void main() {
  test(
    'comparison uses exactly N shared daily intervals, sorted without filling gaps',
    () {
      final aligned = PriceComparison.align(
        [_bar(4, 110), _bar(2, 100), _bar(3, 101), _bar(4, 110), _bar(6, 111)],
        [_bar(1, 102), _bar(2, 200, hour: 12), _bar(4, 190), _bar(5, 201)],
      );
      expect(aligned.observations, 2);
      expect(aligned.hasDifferentEndDates, isTrue);
      final points = aligned.window(1);
      expect(points.first.primary, 0);
      expect(points.first.benchmark, 0);
      expect(points.last.date, DateTime.utc(2026, 11, 4));
      expect(points.last.primary, closeTo(10, 1e-8));
      expect(points.last.benchmark, closeTo(-5, 1e-8));
      expect(aligned.omittedSince(points.first.date), 3);
      expect(aligned.window(0), isEmpty);
      expect(aligned.window(2), isEmpty);
    },
  );

  test(
    'conflicting duplicates and invalid closes cannot become a baseline',
    () {
      final comparison = PriceComparison.align(
        [
          _bar(1, 100),
          _bar(2, 100),
          _bar(2, 120),
          _bar(2, 100),
          _bar(3, 0),
          _bar(4, double.nan),
          _bar(5, double.infinity),
          _bar(6, 102),
        ],
        [for (var day = 1; day <= 6; day++) _bar(day, 70)],
      );
      expect(comparison.observations, 2);
      expect(comparison.window(1).last.primary, closeTo(2, 1e-8));
      expect(comparison.window(5), isEmpty);
      expect(comparison.omittedSince(DateTime.utc(2026)), 4);
      expect(PriceComparison.align([], []).lastDate, isNull);
    },
  );

  test(
    'missing whole sources keep a 40-input denominator and put the report on hold',
    () {
      final snapshot = sampleMacro();
      final inputs = marketReadingInputs(
        indicators: [],
        macro: snapshot,
        asOf: sampleNow,
      );
      expect(inputs, hasLength(40));
      expect(inputs.where((i) => i.isValid), isNotEmpty);
      final opinion = computeAdvisoryOpinion(
        inputs: inputs,
        regimeLevel: 'neutral',
        asOf: sampleNow,
      );
      expect(opinion.inputCount, 40);
      expect(opinion.validCount, lessThanOrEqualTo(19));
      expect(opinion.recommendedDial, isNull);
      expect(opinion.topEvidence, isEmpty);
      final aged = marketReadingInputs(
        indicators: [],
        macro: snapshot,
        asOf: DateTime.utc(2027, 4),
      );
      expect(aged.where((e) => e.isValid), isEmpty);
    },
  );

  test(
    'observation age is based on source cadence and the dates of both securities',
    () {
      final day = DateTime.utc(2026, 11, 6);
      expect(observationAge(day, sampleNow), ObservationAge.old);
      expect(observationAge(day, sampleNow, limit: 21), ObservationAge.current);
      expect(observationAge(null, sampleNow), ObservationAge.undated);
      expect(
        observationAge(sampleNow.add(const Duration(days: 1)), sampleNow),
        ObservationAge.future,
      );
      expect(macroAgeLimit(MacroIndicatorId.volatility), 7);
      expect(macroAgeLimit(MacroIndicatorId.creditRisk), 7);
      expect(macroAgeLimit(MacroIndicatorId.financialConditions), 21);
      expect(macroAgeLimit(MacroIndicatorId.semiconductorCycle), 93);
      final context = IndicatorDataContext(
        priceAsOf: sampleNow,
        benchmarkSymbol: 'QQQ',
        benchmarkAsOf: day,
        benchmarkFailed: false,
        barCount: 300,
      );
      IndicatorStatus status(IndicatorFamily family) =>
          IndicatorStatus.available(
            family: family,
            title: 'A',
            subtitle: 'B',
            state: IndicatorSignalState.healthy,
          ).withDataContext(context);
      expect(
        indicatorAge(status(IndicatorFamily.relativeStrength), sampleNow),
        ObservationAge.old,
      );
      expect(
        indicatorAge(status(IndicatorFamily.trendTemplate), sampleNow),
        ObservationAge.old,
      );
      expect(
        indicatorAge(status(IndicatorFamily.macd), sampleNow),
        ObservationAge.current,
      );
    },
  );

  test('unusable quote fields must not become gainers or unchanged quotes', () {
    MarketQuote parse(String price, String previous, String delta) =>
        MarketQuote.fromKisPriceStrings(
          symbol: marketFixtureSymbols.first,
          price: price,
          previousClose: previous,
          changeRate: delta,
          volume: '100',
          fetchedAt: sampleNow,
        );
    for (final q in [
      parse('12', '', '-1'),
      parse('NaN', '4', '0'),
      parse('8', '12', 'Infinity'),
      parse('0', '0', '0'),
      parse('8', '9', '1'),
    ]) {
      expect(q.direction, MarketPriceDirection.unavailable);
    }
  });

  testWidgets(
    'chart inspection by tap and button uses the same cursor and resets on range change',
    (t) async {
      await t.pumpWidget(
        _app(const SingleChildScrollView(child: PriceComparisonCard())),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('공통 종가 21개'), findsOneWidget);
      final previous = find.byKey(const ValueKey('comparison-previous'));
      final next = find.byKey(const ValueKey('comparison-next'));
      final plot = find.byKey(const ValueKey('comparison-plot'));
      expect(t.getSize(previous).shortestSide, greaterThanOrEqualTo(48));
      await t.tap(previous);
      await t.pumpAndSettle();
      expect(find.text('2026-11-11'), findsOneWidget);
      expect(
        t.getSemantics(plot).getSemanticsData().value,
        contains('2026-11-11'),
      );
      await t.tap(next);
      await t.pumpAndSettle();
      expect(find.text('2026-11-12'), findsOneWidget);
      await t.tapAt(t.getTopLeft(plot) + const Offset(4, 20));
      await t.pumpAndSettle();
      expect(t.widget<IconButton>(previous).onPressed, isNull);
      expect(find.text('0.00%'), findsNWidgets(2));
      await t.tap(find.byKey(const ValueKey('comparison-window-60')));
      await t.pumpAndSettle();
      expect(find.textContaining('공통 종가 61개'), findsOneWidget);
      expect(t.widget<IconButton>(next).onPressed, isNull);
    },
  );

  testWidgets(
    'disconnected example is opt-in and never changes real indicator inputs',
    (t) async {
      await t.pumpWidget(
        _app(
          const SingleChildScrollView(child: PriceComparisonCard()),
          overrides: [marketQuoteRepositoryProvider.overrideWithValue(null)],
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('comparison-plot')), findsNothing);
      await t.tap(find.byKey(const ValueKey('toggle-comparison-example')));
      await t.pumpAndSettle();
      expect(find.textContaining('합성 예시 · 판단과 주문에서 제외'), findsOneWidget);
      final scope = ProviderScope.containerOf(
        t.element(find.byType(PriceComparisonCard)),
      );
      expect(scope.read(selectedMarketPairProvider).asData?.value, isNull);
      final statuses = await scope.read(
        selectedIndicatorStatusesProvider.future,
      );
      expect(
        statuses.every(
          (s) => s.availability == IndicatorAvailability.unavailable,
        ),
        isTrue,
      );
    },
  );

  testWidgets('a connected series error never shows sample prices', (t) async {
    await t.pumpWidget(
      _app(
        const SingleChildScrollView(child: PriceComparisonCard()),
        overrides: [
          marketQuoteRepositoryProvider.overrideWithValue(SampleMarket()),
          selectedMarketPairProvider.overrideWith(
            (_) async => throw StateError('failed'),
          ),
        ],
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('일봉 다시 조회'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('toggle-comparison-example')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('comparison-plot')), findsNothing);
  });

  testWidgets(
    'stale macro data is never shown as neutral or as a current value',
    (t) async {
      await t.pumpWidget(
        _app(
          const SingleChildScrollView(child: MarketPulse()),
          overrides: [
            dongpaNowProvider.overrideWithValue(DateTime.utc(2027, 4)),
            macroDashboardProvider.overrideWith((_) async => sampleMacro()),
          ],
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('미확인 6'), findsOneWidget);
      expect(find.text('주의·위험 0'), findsOneWidget);
      expect(find.text('기준일 경과'), findsNWidgets(6));
      expect(find.text('0.83'), findsNothing);
      await t.tap(find.byKey(const ValueKey('pulse-filter-attention')));
      await t.pumpAndSettle();
      expect(find.textContaining('필터 해제'), findsOneWidget);
      await t.tap(find.textContaining('필터 해제'));
      await t.pumpAndSettle();
      expect(find.text('기준일 경과'), findsNWidgets(6));
    },
  );

  testWidgets(
    'advance/decline counts respect the search and omit stale and demo quotes',
    (t) async {
      await t.pumpWidget(
        _app(
          WatchView(onOpenDetail: () {}),
          overrides: [
            marketDataModeProvider.overrideWithValue(
              const MarketDataMode(isDemo: false, label: '시세'),
            ),
            marketWatchSnapshotProvider.overrideWith(
              (_) async => marketFixtureWatchItems(),
            ),
          ],
        ),
      );
      await t.pumpAndSettle();
      for (final x in ['상승 1', '하락 1', '보합 1', '미확인 2']) {
        expect(find.text(x), findsOneWidget);
      }
      await t.tap(find.text('하락 1'));
      await t.pumpAndSettle();
      expect(find.text('QQQ'), findsOneWidget);
      expect(find.text('SOXL'), findsNothing);
      await t.enterText(find.byType(TextField), 'qqq');
      await t.pumpAndSettle();
      expect(find.text('보합 1'), findsOneWidget);
      expect(find.text('미확인 0'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'unknown');
      await t.pumpAndSettle();
      await t.tap(find.textContaining('검색과 필터 해제'));
      await t.pumpAndSettle();
      expect(find.text('상승 1'), findsOneWidget);
    },
  );

  for (final (size, scale) in [
    (const Size(320, 720), 2.0),
    (const Size(375, 812), 1.0),
    (const Size(820, 420), 1.35),
    (const Size(1024, 768), 1.0),
  ]) {
    testWidgets(
      'market reading, chart and pulse fit $size and $scale× text with reduced motion',
      (t) async {
        await t.binding.setSurfaceSize(size);
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(_app(const MarketSignalsTab(), scale: scale));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        for (final id in ['reading', 'symbol', 'macro', 'quote']) {
          final tab = find.byKey(ValueKey('market-tab-$id'));
          expect(tab.hitTestable(), findsOneWidget);
          expect(t.getRect(tab).right, lessThanOrEqualTo(size.width));
        }
        final list = find.byKey(const PageStorageKey('market-reading'));
        final scroll = find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first;
        for (final key in [
          'comparison-plot',
          'comparison-previous',
          'pulse-creditRisk',
        ]) {
          final item = find.byKey(ValueKey(key));
          await t.scrollUntilVisible(
            item,
            260,
            scrollable: scroll,
            maxScrolls: 36,
          );
          await t.ensureVisible(item);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }
      },
    );
  }
}
