import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/app.dart';
import 'package:trade_bot/domain/compact_card_decision.dart';
import 'package:trade_bot/domain/indicators/indicator_usage.dart';
import 'package:trade_bot/domain/indicators/indicator_guide.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/presentation/indicators/indicator_status_widgets.dart';
import 'package:trade_bot/presentation/indicators/indicators_tab.dart';
import 'package:trade_bot/presentation/indicators/market_signals_tab.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

import 'fixtures/market_fixtures.dart';

void main() {
  group('IndicatorsTab', () {
    testWidgets('route /indicators renders indicators tab', (tester) async {
      final router = createTradeRouter(initialLocation: '/indicators');
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => SecuritySettings.defaults,
            ),
            marketQuoteRepositoryProvider.overrideWithValue(
              _FakeMarketQuoteRepository(),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('시장'), findsWidgets);
      expect(find.byType(MarketSignalsTab), findsOneWidget);
      expect(find.text('종목 지표'), findsWidgets);
      expect(find.text('거시 지표'), findsWidgets);
      expect(find.byType(IndicatorsTab), findsOneWidget);
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(nav.selectedIndex, 1);
    });

    testWidgets('route /macro opens macro as a subsection under indicators', (
      tester,
    ) async {
      final router = createTradeRouter(initialLocation: '/macro');
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => SecuritySettings.defaults,
            ),
            marketQuoteRepositoryProvider.overrideWithValue(
              _FakeMarketQuoteRepository(),
            ),
            macroDashboardProvider.overrideWith(
              (ref) async => _macroSnapshot(),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(nav.selectedIndex, 1);
      expect(find.text('시장  ›  거시 지표'), findsOneWidget);
      expect(find.text('거시 환경'), findsOneWidget);
      expect(find.text('종목 지표'), findsWidgets);
      expect(find.text('거시 지표'), findsWidgets);
      expect(find.text('거시'), findsNothing);
    });

    testWidgets(
      'starter list explains purpose and search includes all indicators',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(_indicatorApp());
        await tester.pumpAndSettle();
        expect(find.text('6개 표시 · 전체 28개'), findsOneWidget);
        final cell = find.byKey(
          const ValueKey('indicator-cell-relativeStrength'),
        );
        final size = tester.getSize(cell);
        expect(size.width, greaterThan(size.height));
        expect(
          find.text(indicatorUsage(IndicatorFamily.relativeStrength).question),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('signal-search')),
          'ADX',
        );
        await tester.pumpAndSettle();
        expect(find.text('전체 28개에서 검색 · 1개 결과'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('indicator-cell-adxDmi')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('signal-search')),
          '없는 지표',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('일치하는 지표가 없습니다'), findsOneWidget);
        await tester.tap(find.byTooltip('검색 지우기'));
        await tester.pumpAndSettle();
        expect(find.text('6개 표시 · 전체 28개'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'every indicator sheet exposes three guide toggles and starts collapsed',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        for (final entry in defaultIndicatorRegistry) {
          await tester.pumpWidget(_indicatorApp());
          await tester.pumpAndSettle();

          await tester.tap(find.text('전체 지표'));
          await tester.pumpAndSettle();
          final cell = find.byKey(
            ValueKey('indicator-cell-${entry.family.name}'),
          );
          await tester.scrollUntilVisible(
            cell,
            250,
            scrollable: _signalScroll(),
          );
          // 마지막 셀은 스크롤 후에도 중심이 화면 하단 밖에 있어 tap이 빗나갈 수
          // 있으므로 완전히 보이게 한 뒤 탭한다.
          await tester.ensureVisible(cell);
          await tester.pumpAndSettle();
          await tester.tap(cell);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('indicator-current-reading')),
            findsOneWidget,
            reason: entry.family.name,
          );
          expect(
            find.byKey(const ValueKey('indicator-chart-apply-toggle')),
            findsOneWidget,
            reason: entry.family.name,
          );
          expect(
            find.byKey(const ValueKey('indicator-chart-guide-toggle')),
            findsOneWidget,
            reason: entry.family.name,
          );
          expect(
            find.byKey(const ValueKey('indicator-detail-toggle')),
            findsOneWidget,
            reason: entry.family.name,
          );
          expect(
            find.byKey(const ValueKey('indicator-technical-toggle')),
            findsOneWidget,
            reason: entry.family.name,
          );

          // Panels stay collapsed until their toggle is tapped.
          expect(
            find.byKey(const ValueKey('indicator-chart-guide-panel')),
            findsNothing,
            reason: entry.family.name,
          );
          expect(
            find.byKey(const ValueKey('indicator-detailed-explanation')),
            findsNothing,
            reason: entry.family.name,
          );
          expect(
            find.byKey(const ValueKey('indicator-technical-explanation')),
            findsNothing,
            reason: entry.family.name,
          );

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets('indicator detail toggles chart apply state', (tester) async {
      await tester.pumpWidget(_indicatorApp());
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('indicator-cell-bollingerBands')),
        200,
        scrollable: _signalScroll(),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('indicator-cell-bollingerBands')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('indicator-cell-bollingerBands')),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('indicator-chart-apply-toggle'));
      expect(toggle, findsOneWidget);
      expect(
        find.descendant(of: toggle, matching: find.text('차트에 적용')),
        findsOneWidget,
      );

      expect(
        find.byKey(const ValueKey('indicator-chart-applied-badge')),
        findsNothing,
      );

      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: toggle, matching: find.text('차트에서 해제')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('indicator-chart-applied-badge')),
        findsOneWidget,
      );

      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: toggle, matching: find.text('차트에 적용')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('indicator-chart-applied-badge')),
        findsNothing,
      );
    });

    testWidgets('unsupported chart shows reason and cannot be applied', (
      tester,
    ) async {
      await tester.pumpWidget(_indicatorApp());
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('indicator-cell-relativeStrength')),
      );
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('indicator-chart-apply-toggle')),
      );
      expect(button.onPressed, isNull);
      expect(find.textContaining('상대강도 차트는 아직 지원하지 않습니다'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('indicator-chart-applied-badge')),
        findsNothing,
      );
    });

    testWidgets('third lower pane cannot be enabled until another is removed', (
      tester,
    ) async {
      await tester.pumpWidget(
        _indicatorApp(
          appliedIndicators: {
            IndicatorFamily.macd,
            IndicatorFamily.rsiStochRsi,
          },
        ),
      );
      await tester.pumpAndSettle();
      final cell = find.byKey(const ValueKey('indicator-cell-onBalanceVolume'));
      await tester.scrollUntilVisible(cell, 200, scrollable: _signalScroll());
      await tester.ensureVisible(cell);
      await tester.pumpAndSettle();
      await tester.tap(cell);
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('indicator-chart-apply-toggle')),
      );
      expect(button.onPressed, isNull);
      expect(find.textContaining('하단 지표는 2개까지'), findsOneWidget);
    });

    testWidgets(
      'apply and open chart changes market section and daily interval',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              marketQuoteRepositoryProvider.overrideWithValue(
                _FakeMarketQuoteRepository(),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: MarketSignalsTab(
                  initialSection: MarketSignalsSection.symbol,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('signal-search')),
          'MACD',
        );
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        final cell = find.byKey(const ValueKey('indicator-cell-macd'));
        await tester.scrollUntilVisible(cell, 200, scrollable: _signalScroll());
        await tester.ensureVisible(cell);
        await tester.pumpAndSettle();
        await tester.tap(cell);
        await tester.pumpAndSettle();
        final apply = find.byKey(
          const ValueKey('indicator-chart-apply-toggle'),
        );
        await tester.ensureVisible(apply);
        await tester.tap(apply);
        await tester.pumpAndSettle();
        final open = find.byKey(const ValueKey('indicator-open-chart'));
        await tester.ensureVisible(open);
        await tester.tap(open);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('market-chart-visible')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('market-chart-panel-macd')),
          findsOneWidget,
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MarketSignalsTab)),
        );
        expect(
          container.read(selectedMarketChartIntervalProvider),
          MarketChartInterval.oneDay,
        );
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('indicators tab fits narrow mobile width without overflow', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_indicatorApp());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('SOXL'), findsOneWidget);
      expect(find.text('Trend Template'), findsWidgets);
      await tester.tap(find.text('전체 지표'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('SuperTrend'),
        180,
        scrollable: _signalScroll(),
      );
      expect(find.text('SuperTrend'), findsWidgets);
    });

    testWidgets(
      'indicator cell explains purpose at large text size without overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const status = IndicatorStatus(
          family: IndicatorFamily.mansfieldRelativeStrength,
          title: 'Mansfield RS',
          subtitle: '정규화 상대강도',
          availability: IndicatorAvailability.unavailable,
          reason: '정렬된 주봉 데이터 부족: 52주 필요',
          compactDecision: CompactCardDecision(
            stateOrScore: '데이터 없음',
            primaryMetric: CompactCardMetric(label: '주요', value: '데이터 없음'),
            confirmationMetric: CompactCardMetric(label: '확인', value: '확인 불가'),
            blockerRiskMetric: CompactCardMetric(
              label: '리스크',
              value: '정렬된 주봉 데이터 부족: 52주 필요',
            ),
            freshnessAvailabilityLabel: '데이터 없음',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
                child: IndicatorCell(status: status, onTap: () {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Mansfield RS'), findsOneWidget);
        expect(find.text('확인 불가'), findsOneWidget);
        expect(find.textContaining('점수'), findsNothing);
        expect(find.text('정렬된 주봉 데이터 부족: 52주 필요'), findsNothing);
      },
    );

    testWidgets(
      'large text can inspect and apply an indicator on a narrow screen',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              marketQuoteRepositoryProvider.overrideWithValue(
                _FakeMarketQuoteRepository(),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.6)),
                child: child!,
              ),
              home: const Scaffold(body: IndicatorsTab()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final cell = find.byKey(const ValueKey('indicator-cell-macd'));
        await tester.scrollUntilVisible(cell, 200, scrollable: _signalScroll());
        await tester.ensureVisible(cell);
        await tester.pumpAndSettle();
        await tester.tap(cell);
        await tester.pumpAndSettle();
        final apply = find.byKey(
          const ValueKey('indicator-chart-apply-toggle'),
        );
        await tester.ensureVisible(apply);
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('indicator-chart-applied-badge')),
          findsOneWidget,
        );
        final guide = find.byKey(const ValueKey('indicator-technical-toggle'));
        await tester.ensureVisible(guide);
        await tester.tap(guide);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('indicator-technical-explanation')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('empty chart data renders unavailable indicator states', (
      tester,
    ) async {
      await tester.pumpWidget(
        _indicatorApp(repository: _FakeMarketQuoteRepository(empty: true)),
      );
      await tester.pumpAndSettle();

      expect(find.text('확인 불가'), findsWidgets);
      expect(find.textContaining('차트 데이터 부족'), findsWidgets);
      final rsCell = find.byKey(
        const ValueKey('indicator-cell-relativeStrength'),
      );
      expect(
        find.descendant(of: rsCell, matching: find.text('확인 불가')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rsCell, matching: find.textContaining('차트 데이터 부족')),
        findsNothing,
      );
      expect(
        find.descendant(of: rsCell, matching: find.text('확인 불가')),
        findsWidgets,
      );
    });

    testWidgets(
      'indicator cards explain purpose without invented total score and open drilldown',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(_indicatorApp());
        await tester.pumpAndSettle();

        final cell = find.byKey(
          const ValueKey('indicator-cell-relativeStrength'),
        );
        final indicatorCell = tester.widget<IndicatorCell>(
          find.ancestor(of: cell, matching: find.byType(IndicatorCell)),
        );
        final decision = indicatorCell.status.compactDecision;

        expect(
          find.descendant(of: cell, matching: find.text('RS')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: cell,
            matching: find.text(indicatorReadingLabel(indicatorCell.status)),
          ),
          findsWidgets,
        );
        expect(
          find.descendant(of: cell, matching: find.textContaining('점수')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: cell,
            matching: find.text(decision.primaryMetric.label),
          ),
          findsNothing,
        );

        await tester.tap(cell);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('indicator-current-reading')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('indicator-technical-toggle')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'quality and risk remain separate and are not combined into a total score',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(_indicatorApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('전체 지표'));
        await tester.pumpAndSettle();
        for (final family in const [
          IndicatorFamily.anchoredVwap,
          IndicatorFamily.adxDmi,
          IndicatorFamily.onBalanceVolume,
          IndicatorFamily.volumeProfile,
        ]) {
          final cell = find.byKey(ValueKey('indicator-cell-${family.name}'));
          await tester.scrollUntilVisible(
            cell,
            220,
            scrollable: _signalScroll(),
          );
          await tester.pumpAndSettle();

          final indicatorCell = tester.widget<IndicatorCell>(
            find.ancestor(of: cell, matching: find.byType(IndicatorCell)),
          );
          final decision = indicatorCell.status.compactDecision;

          expect(
            decision.confirmationMetric.value,
            contains('점'),
            reason: '${family.name} confirmation score',
          );
          expect(
            decision.blockerRiskMetric.value,
            contains('점'),
            reason: '${family.name} risk score',
          );
          expect(
            find.descendant(of: cell, matching: find.textContaining('점수')),
            findsNothing,
            reason: family.name,
          );
        }
      },
    );

    testWidgets('tapping an indicator cell opens the current reading first', (
      tester,
    ) async {
      await tester.pumpWidget(_indicatorApp());
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('indicator-cell-relativeStrength')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('indicator-current-reading')),
        findsOneWidget,
      );
      expect(find.textContaining('현재 규칙 해석:'), findsOneWidget);
      // Detail and technical bodies are behind toggles, not shown on open.
      expect(find.text('무엇을 보는 지표인가'), findsNothing);
      expect(find.text('수식'), findsNothing);
    });

    testWidgets('detail toggle expands the plain-language guide sections', (
      tester,
    ) async {
      await tester.pumpWidget(_indicatorApp());
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('indicator-cell-relativeStrength')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('indicator-detail-toggle')),
      );
      await tester.tap(find.byKey(const ValueKey('indicator-detail-toggle')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('indicator-detailed-explanation')),
        findsOneWidget,
      );
      expect(find.text('무엇을 보는 지표인가'), findsOneWidget);
      expect(find.text('어떻게 판단하나'), findsOneWidget);
      expect(find.text('주의할 점'), findsOneWidget);
      expect(find.textContaining('기준이 되는 시장'), findsOneWidget);
    });

    testWidgets('chart guide toggle expands mode, elements and thresholds', (
      tester,
    ) async {
      await tester.pumpWidget(_indicatorApp());
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('indicator-cell-relativeStrength')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('indicator-chart-guide-toggle')),
      );
      await tester.tap(
        find.byKey(const ValueKey('indicator-chart-guide-toggle')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('indicator-chart-guide-panel')),
        findsOneWidget,
      );
      expect(find.text('그리기 방식'), findsOneWidget);
      expect(find.text('차트 미지원'), findsOneWidget);
      expect(find.textContaining('벤치마크 미적용 근사'), findsNothing);
      expect(find.text('지표 해석 기준'), findsOneWidget);
    });

    testWidgets('technical toggle expands formula, params and source', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_indicatorApp());
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('indicator-cell-relativeStrength')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('indicator-technical-toggle')),
      );
      await tester.tap(
        find.byKey(const ValueKey('indicator-technical-toggle')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('indicator-technical-explanation')),
        findsOneWidget,
      );
      expect(find.text('수식'), findsOneWidget);
      expect(find.text('파라미터'), findsOneWidget);
      expect(find.text('계산 출처'), findsOneWidget);
      expect(find.text('신뢰도 근거'), findsOneWidget);
      expect(find.textContaining("O'Neil"), findsWidgets);
    });

    testWidgets('symbol selector changes the indicator analysis target', (
      tester,
    ) async {
      final requestedSymbols = <String>[];
      await tester.pumpWidget(
        _indicatorApp(
          repository: _FakeMarketQuoteRepository(
            requestedSymbols: requestedSymbols,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('indicator-symbol-selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('QQQ').last);
      await tester.pumpAndSettle();

      expect(find.text('QQQ'), findsWidgets);
      expect(requestedSymbols, containsAllInOrder(['QQQ', 'SPY']));
    });

    testWidgets('header shows the daily indicator data interval', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => SecuritySettings.defaults,
            ),
            marketQuoteRepositoryProvider.overrideWithValue(
              _FakeMarketQuoteRepository(),
            ),
            selectedMarketChartIntervalProvider.overrideWith(
              (_) => MarketChartInterval.oneMonth,
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: IndicatorsTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1D · KIS 시세'), findsOneWidget);
      expect(find.text('1M · KIS 시세'), findsNothing);
    });

    testWidgets('pull to refresh on indicators tab re-fetches chart data', (
      tester,
    ) async {
      final repository = _FakeMarketQuoteRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith(
              (ref) async => SecuritySettings.defaults,
            ),
            marketQuoteRepositoryProvider.overrideWithValue(repository),
            macroDashboardProvider.overrideWith(
              (ref) async => _macroSnapshot(),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: MarketSignalsTab(
                initialSection: MarketSignalsSection.symbol,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final refreshFinder = find.byType(RefreshIndicator);
      expect(refreshFinder, findsOneWidget);
      final callsBefore = repository.chartBarCalls;

      final refreshWidget = tester.widget<RefreshIndicator>(refreshFinder);
      await refreshWidget.onRefresh();
      await tester.pumpAndSettle();

      expect(repository.chartBarCalls, greaterThan(callsBefore));
    });

    testWidgets('market tabs preserve selection when reduced motion changes', (
      tester,
    ) async {
      final reduced = ValueNotifier(false);
      addTearDown(reduced.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            marketQuoteRepositoryProvider.overrideWithValue(
              _FakeMarketQuoteRepository(),
            ),
            macroDashboardProvider.overrideWith(
              (ref) async => _macroSnapshot(),
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => ValueListenableBuilder<bool>(
              valueListenable: reduced,
              builder: (context, value, _) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: value),
                child: child!,
              ),
            ),
            home: const Scaffold(
              body: MarketSignalsTab(
                initialSection: MarketSignalsSection.symbol,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      reduced.value = true;
      await tester.pumpAndSettle();
      var controller = tester.widget<TabBar>(find.byType(TabBar)).controller!;
      expect(controller.index, 1);
      expect(controller.animationDuration, Duration.zero);
      await tester.tap(find.text('거시 지표'));
      await tester.pumpAndSettle();
      reduced.value = false;
      await tester.pumpAndSettle();
      controller = tester.widget<TabBar>(find.byType(TabBar)).controller!;
      expect(controller.index, 2);
      expect(controller.animationDuration, const Duration(milliseconds: 220));
      expect(tester.takeException(), isNull);
    });

    test('every registered indicator has a guide in the registry', () {
      final registeredFamilies = defaultIndicatorRegistry
          .map((entry) => entry.family)
          .toList();

      expect(registeredFamilies, IndicatorFamily.values);
      expect(
        registeredFamilies.toSet(),
        hasLength(IndicatorFamily.values.length),
      );
      for (final family in IndicatorFamily.values) {
        expect(
          indicatorGuideRegistry.containsKey(family),
          isTrue,
          reason: family.name,
        );
      }
    });
  });
}

MacroDashboardSnapshot _macroSnapshot() {
  return MacroDashboardSnapshot(
    fetchedAt: DateTime.utc(2026, 6, 8, 9),
    sourceLabel: 'FRED API + KIS ETF',
    statuses: [
      MacroIndicatorStatus(
        id: MacroIndicatorId.financialConditions,
        title: '금융환경',
        subtitle: 'Chicago Fed NFCI',
        state: MacroSignalState.supportive,
        valueLabel: '-0.45',
        updatedAt: DateTime.utc(2026, 6, 5),
        detailLines: const ['NFCI는 0보다 낮을수록 우호적입니다.'],
      ),
    ],
  );
}

Widget _indicatorApp({
  _FakeMarketQuoteRepository? repository,
  Set<IndicatorFamily> appliedIndicators = const {},
}) {
  return ProviderScope(
    overrides: [
      securitySettingsProvider.overrideWith(
        (ref) async => SecuritySettings.defaults,
      ),
      marketQuoteRepositoryProvider.overrideWithValue(
        repository ?? _FakeMarketQuoteRepository(),
      ),
      appliedChartIndicatorsProvider.overrideWith((_) => appliedIndicators),
    ],
    child: const MaterialApp(home: Scaffold(body: IndicatorsTab())),
  );
}

final class _FakeMarketQuoteRepository implements MarketQuoteRepository {
  _FakeMarketQuoteRepository({this.empty = false, this.requestedSymbols});

  final bool empty;
  final List<String>? requestedSymbols;
  int chartBarCalls = 0;

  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    chartBarCalls++;
    requestedSymbols?.add(symbol.normalizedSymbol);
    if (empty) return const [];
    return marketFixtureChartBars;
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) {
    return getChartBars(symbol, MarketChartInterval.oneDay);
  }

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(
    List<MarketSymbol> symbols,
  ) async {
    return marketFixtureWatchItems();
  }
}

Finder _signalScroll() => find
    .descendant(
      of: find.byKey(const ValueKey('signal-explorer-scroll')),
      matching: find.byType(Scrollable),
    )
    .first;
