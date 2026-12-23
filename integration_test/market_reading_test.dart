import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/presentation/indicators/market_signals_tab.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';

import 'market_sample.dart';

class _NoHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Offline test forbids network requests');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  HttpOverrides.global = _NoHttp();

  testWidgets(
    'Inspect an observation, filter macro risks and inspect a source',
    (t) async {
      final overrides = sampleMarketOverrides();
      await t.pumpWidget(
        ProviderScope(
          overrides: overrides,
          child: MaterialApp(
            theme: AppTheme.dark,
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              appBar: AppBar(title: const Text('동파  /  합성 예시 · 주문 없음')),
              body: const MarketSignalsTab(),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        await t.pump();
        await t.pumpAndSettle(const Duration(milliseconds: 100));
      }

      Future<void> frame(String name) async {
        if (const bool.fromEnvironment('CAPTURE_OPERATING_UX')) {
          debugPrint('DONGPA_UX_FRAME $name');
          await t.runAsync(
            () => Future<void>.delayed(const Duration(seconds: 3)),
          );
        }
      }

      final list = find.byKey(const PageStorageKey('market-reading'));
      final scroll = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      Future<void> reveal(String id, {double alignment = 0}) async {
        final item = find.byKey(ValueKey(id));
        if (item.evaluate().isEmpty) {
          await t.scrollUntilVisible(item, 260, scrollable: scroll);
        }
        await Scrollable.ensureVisible(t.element(item), alignment: alignment);
        await settle();
      }

      await settle();
      expect(find.textContaining(RegExp(r'^유효 지표 \d+/40개')), findsOneWidget);
      await frame('18-reading');
      await reveal('price-comparison-card');
      final previous = find.byKey(const ValueKey('comparison-previous'));
      if (previous.hitTestable().evaluate().isEmpty) {
        await Scrollable.ensureVisible(t.element(previous), alignment: .85);
      }
      await settle();
      await t.tap(previous);
      await settle();
      expect(find.text('2026-11-11'), findsOneWidget);
      await frame('19-comparison');
      await t.tap(find.byKey(const ValueKey('comparison-reset')));
      await settle();
      expect(find.text('2026-11-12'), findsOneWidget);
      await reveal('macro-pulse');
      expect(find.text('변동성 VIX'), findsOneWidget);
      await frame('20-pulse');
      final filter = find.byKey(const ValueKey('pulse-filter-attention'));
      await t.ensureVisible(filter);
      await settle();
      await t.tap(filter);
      await settle();
      expect(t.widget<FilterChip>(filter).selected, isTrue);
      expect(find.byKey(const ValueKey('pulse-creditRisk')), findsNothing);
      final risk = find.byKey(const ValueKey('pulse-capexCycle'));
      await t.ensureVisible(risk);
      await settle();
      await t.tap(risk);
      await settle();
      expect(find.text('데이터·판정 기준'), findsOneWidget);
      Navigator.of(t.element(find.text('데이터·판정 기준'))).pop();
      await settle();
      final symbols = find.byKey(const ValueKey('market-tab-symbol'));
      await t.ensureVisible(symbols);
      await settle();
      await t.tap(symbols);
      await settle();
      final heatmap = find.text('히트맵');
      await t.ensureVisible(heatmap);
      await settle();
      await t.tap(heatmap);
      await settle();
      final results = find.byKey(const ValueKey('signal-view-toggle'));
      await Scrollable.ensureVisible(t.element(results), alignment: .16);
      await settle();
      expect(find.byType(SliverGrid), findsOneWidget);
      await frame('21-heatmap');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await settle();
    },
  );
}
