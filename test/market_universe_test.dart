import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/indicators/indicator_header.dart';
import 'package:trade_bot/presentation/market/market_current_view.dart';
import 'package:trade_bot/presentation/market/market_watch_view.dart';
import 'package:trade_bot/presentation/market/market_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/market_provider.dart';

void main() {
  testWidgets('Korean theme search selects GRID without fabricated quotes', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [marketQuoteRepositoryProvider.overrideWithValue(null)],
    );
    addTearDown(container.dispose);
    Widget page(Widget body) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: body)),
    );
    var opened = false;
    await tester.pumpWidget(page(WatchView(onOpenDetail: () => opened = true)));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('market-symbol-search-field')),
      '전력망',
    );
    await tester.pumpAndSettle();
    expect(find.text('GRID'), findsOneWidget);
    expect(find.text('확인 불가'), findsOneWidget);
    expect(find.text('0'), findsNothing);
    await tester.tap(find.text('GRID'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(container.read(selectedMarketSymbolProvider).symbol, 'GRID');
    await tester.pumpWidget(page(const CurrentView()));
    await tester.pumpAndSettle();
    expect(find.textContaining('GRID · 시세 확인 불가'), findsOneWidget);
    expect(find.textContaining('KIS 연결'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    ('반도체 장비', 'CHIP', 5, '신생 ETF'),
    ('커버드콜', 'QYLD', 4, '총수익'),
    ('ELN', 'JEPI', 2, 'ELN'),
  ]) {
    testWidgets(
      'search ${scenario.$1} selects ${scenario.$2} with reading context',
      (tester) async {
        final container = ProviderContainer(
          overrides: [marketQuoteRepositoryProvider.overrideWithValue(null)],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(body: WatchView(onOpenDetail: () {})),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('market-symbol-search-field')),
          scenario.$1,
        );
        await tester.pumpAndSettle();
        expect(find.text('확인 불가'), findsNWidgets(scenario.$3));
        await tester.tap(find.text(scenario.$2));
        await tester.pumpAndSettle();
        final selected = container.read(selectedMarketSymbolProvider);
        expect(selected.symbol, scenario.$2);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: IndicatorsHeader(
                selectedSymbol: selected,
                symbols: defaultMarketSymbols,
                intervalLabel: '1D',
                modeLabel: '테스트',
                onSymbolChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(scenario.$4), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('income chart context fits a narrow screen with large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          marketQuoteRepositoryProvider.overrideWithValue(null),
          selectedMarketSymbolProvider.overrideWith(
            (ref) =>
                defaultMarketSymbols.singleWhere((s) => s.symbol == 'JEPQ'),
          ),
          marketSectionProvider.overrideWith((ref) => MarketSection.chart),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const Scaffold(body: MarketTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final note = find.byKey(const ValueKey('market-symbol-reading-note'));
    expect(note, findsOneWidget);
    expect(tester.widget<Text>(note).data, contains('총수익'));
    expect(tester.getRect(note).bottom, lessThan(720));
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'expanded indicator selector describes ETFs at 320dp scale=$scale',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        String? chosen;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: IndicatorsHeader(
                selectedSymbol: defaultMarketSymbols.first,
                symbols: defaultMarketSymbols,
                intervalLabel: '1D',
                modeLabel: '테스트',
                onSymbolChanged: (symbol) => chosen = symbol.symbol,
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('indicator-symbol-selector')),
        );
        await tester.pumpAndSettle();
        final option = find.text('반도체 ETF · iShares').last;
        await tester.scrollUntilVisible(
          option,
          150,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(chosen, 'SOXX');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
