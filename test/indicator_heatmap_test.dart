import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/indicator_usage.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/presentation/indicators/indicators_tab.dart';
import 'package:trade_bot/presentation/macro/macro_tab.dart';
import 'package:trade_bot/presentation/indicators/signal_explorer.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';

final _statuses = [
  IndicatorStatus.available(
    family: IndicatorFamily.macd,
    title: 'MACD',
    subtitle: '추세',
    state: IndicatorSignalState.buy,
  ),
  IndicatorStatus.unavailable(
    family: IndicatorFamily.relativeStrength,
    title: 'RS',
    subtitle: '상대강도',
    reason: '비교 데이터 없음',
  ),
  IndicatorStatus.available(
    family: IndicatorFamily.adxDmi,
    title: 'ADX / DMI',
    subtitle: '추세 강도',
    state: IndicatorSignalState.caution,
  ),
];
final _macro = MacroDashboardSnapshot(
  fetchedAt: DateTime(2026, 11, 12),
  sourceLabel: '오프라인 테스트',
  statuses: [
    MacroIndicatorStatus(
      id: MacroIndicatorId.financialConditions,
      title: '금융환경',
      subtitle: '금리·자금',
      state: MacroSignalState.supportive,
      valueLabel: '-0.45',
      updatedAt: DateTime(2026, 11, 10),
      detailLines: const ['금융환경 관측값'],
    ),
    MacroIndicatorStatus.unavailable(
      id: MacroIndicatorId.creditRisk,
      title: '신용위험',
      subtitle: '스프레드',
      reason: '미관측',
    ),
  ],
);

Widget _app({bool macro = false}) => ProviderScope(
  overrides: [
    selectedIndicatorStatusesProvider.overrideWith((ref) async => _statuses),
    macroDashboardProvider.overrideWith((ref) async => _macro),
  ],
  child: MaterialApp(
    home: Scaffold(body: macro ? const MacroTab() : const IndicatorsTab()),
  ),
);

void main() {
  for (final width in [320.0, 390.0]) {
    for (final macro in [false, true]) {
      testWidgets('heatmap shows four columns at ${width}dp, macro=$macro', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(Size(width, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              selectedIndicatorStatusesProvider.overrideWith(
                (ref) async => [
                  for (final family in starterIndicators)
                    IndicatorStatus.available(
                      family: family,
                      title: family.name,
                      subtitle: '',
                      state: IndicatorSignalState.buy,
                    ),
                ],
              ),
              macroDashboardProvider.overrideWith(
                (ref) async => MacroDashboardSnapshot(
                  fetchedAt: DateTime(2026, 11, 12),
                  sourceLabel: '오프라인 테스트',
                  statuses: [
                    for (final id in starterMacroIndicators)
                      MacroIndicatorStatus(
                        id: id,
                        title: id.name,
                        subtitle: '',
                        state: MacroSignalState.verySupportive,
                        valueLabel: '-0.45',
                        updatedAt: DateTime(2026, 11, 10),
                        detailLines: const ['테스트 관측값'],
                      ),
                  ],
                ),
              ),
              signalViewModeProvider(
                macro ? 'macro' : 'symbol',
              ).overrideWith((ref) => SignalViewMode.heatmap),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: macro ? const MacroTab() : const IndicatorsTab(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tiles = find.byType(SignalHeatmapTile);
        await tester.ensureVisible(tiles.first);
        await tester.pumpAndSettle();
        final rects = [for (var i = 0; i < 5; i++) tester.getRect(tiles.at(i))];
        for (var i = 1; i < 4; i++) {
          expect(rects[i].top, closeTo(rects[0].top, .1));
          expect(rects[i].left, greaterThan(rects[i - 1].right));
        }
        expect(rects[4].top, greaterThan(rects[0].bottom));
        expect(rects[4].left, closeTo(rects[0].left, .1));
        expect(rects.first.width, greaterThanOrEqualTo(48));
        expect(rects[3].right, lessThanOrEqualTo(width - 16));
        expect(tester.takeException(), isNull);
        await tester.tap(tiles.first);
        await tester.pumpAndSettle();
        expect(
          macro
              ? find.text('데이터·판정 기준')
              : find.byKey(const ValueKey('indicator-current-reading')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'stock indicators can switch heatmap and list without losing search',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('히트맵'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('signal-search')),
        'ADX',
      );
      await tester.pumpAndSettle();
      expect(find.text('전체 3개에서 검색 · 1개 결과'), findsOneWidget);
      await tester.tap(find.text('목록'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsNothing);
      expect(find.text('전체 3개에서 검색 · 1개 결과'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('indicator-cell-adxDmi')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'macro heatmap keeps observed values, missing state and detail route',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_app(macro: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('히트맵'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('확인 불가'), findsOneWidget);
      expect(find.text('-0.45'), findsOneWidget);
      final cell = find.byKey(const ValueKey('macro-cell-financialConditions'));
      await tester.ensureVisible(cell);
      await tester.tap(cell);
      await tester.pumpAndSettle();
      expect(find.text('데이터·판정 기준'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'view choice survives data refresh and is separate for macro and symbol',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          selectedIndicatorStatusesProvider.overrideWith(
            (ref) async => _statuses,
          ),
          macroDashboardProvider.overrideWith((ref) async => _macro),
        ],
      );
      addTearDown(container.dispose);
      Widget page(Widget body) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: Scaffold(body: body)),
      );
      await tester.pumpWidget(page(const IndicatorsTab()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('히트맵'));
      await tester.pumpAndSettle();
      container.invalidate(selectedIndicatorStatusesProvider);
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsOneWidget);
      await tester.pumpWidget(page(const MacroTab()));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsNothing);
      await tester.pumpWidget(page(const IndicatorsTab()));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsOneWidget);
    },
  );

  for (final dark in [false, true]) {
    testWidgets('heatmap remains usable at 320dp and 2x text, dark=$dark', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            macroDashboardProvider.overrideWith((ref) async => _macro),
            signalViewModeProvider(
              'macro',
            ).overrideWith((ref) => SignalViewMode.heatmap),
          ],
          child: MaterialApp(
            theme: dark ? AppTheme.dark : ThemeData.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const Scaffold(body: MacroTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cell = find.byKey(const ValueKey('macro-cell-financialConditions'));
      await tester.scrollUntilVisible(
        cell,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('signal-explorer-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(cell);
      await tester.pumpAndSettle();
      final size = tester.getSize(cell);
      expect(size.width, greaterThan(250));
      expect(
        find.descendant(of: cell, matching: find.text('우호적')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cell, matching: find.text('-0.45')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(cell);
      await tester.pumpAndSettle();
      expect(find.text('데이터·판정 기준'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('heatmap exposes a labelled actionable missing-data tile', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('히트맵'));
    await tester.pumpAndSettle();
    final tile = find.byKey(const ValueKey('indicator-cell-relativeStrength'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(tile),
      matchesSemantics(
        label: '시장 대비 강도, RS, 확인 불가',
        hint: '지표 상세 보기',
        isButton: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('indicator-current-reading')),
      findsOneWidget,
    );
  });
}
