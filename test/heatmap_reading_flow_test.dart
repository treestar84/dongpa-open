import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/indicator_usage.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/presentation/indicators/indicators_tab.dart';
import 'package:trade_bot/presentation/indicators/signal_explorer.dart';
import 'package:trade_bot/presentation/macro/macro_tab.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/widgets/monthly_pnl_heatmap.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const font = String.fromEnvironment('HEATMAP_PREVIEW_FONT');
  const directory = String.fromEnvironment('HEATMAP_PREVIEW_DIR');
  setUpAll(() async {
    if (font.isEmpty) return;
    await (FontLoader('Preview')..addFont(
          Future.value(ByteData.sublistView(File(font).readAsBytesSync())),
        ))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final view in ['symbol', 'macro', 'calendar']) {
    testWidgets('$view 읽기와 상세 확인', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 820);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      final theme = AppTheme.dark;
      const stock = [
        ('Trend Template', IndicatorSignalState.strongBuy),
        ('RS', IndicatorSignalState.healthy),
        ('MACD', IndicatorSignalState.caution),
        ('RSI / StochRSI', IndicatorSignalState.neutral),
        ('Bollinger Bands', IndicatorSignalState.danger),
        ('OBV', null),
      ];
      const macro = [
        ('NFCI', '-0.45', MacroSignalState.supportive),
        ('HY OAS', '3.28%p', MacroSignalState.stable),
        ('VIX', '22.1', MacroSignalState.caution),
        ('경기 사이클', '둔화', MacroSignalState.risk),
        ('10Y–2Y', '+0.34%p', MacroSignalState.neutral),
        ('경제 일정', '', null),
      ];
      final snapshotDay = DateTime(2026, 11, 30);
      final calendar = {
        for (final entry in {
          3: 110,
          4: -60,
          5: 0,
          6: 40,
          10: -120,
          11: 8,
          12: 0,
          13: 90,
          16: -20,
          17: 40,
          18: 0,
          19: -70,
          20: 15,
          23: 95,
          24: -30,
          25: 0,
          27: -8,
          30: 70,
        }.entries)
          DateTime(2026, 11, entry.key): entry.value.toDouble(),
      };
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            signalViewModeProvider(
              view,
            ).overrideWith((ref) => SignalViewMode.heatmap),
            selectedIndicatorStatusesProvider.overrideWith(
              (ref) async => [
                for (final (i, family) in starterIndicators.indexed)
                  if (stock[i].$2 case final state?)
                    IndicatorStatus.available(
                      family: family,
                      title: stock[i].$1,
                      subtitle: '',
                      state: state,
                    )
                  else
                    IndicatorStatus.unavailable(
                      family: family,
                      title: stock[i].$1,
                      subtitle: '',
                      reason: '관측값 없음',
                    ),
              ],
            ),
            macroDashboardProvider.overrideWith(
              (ref) async => MacroDashboardSnapshot(
                fetchedAt: snapshotDay,
                sourceLabel: '모의 기록',
                statuses: [
                  for (final (i, id) in starterMacroIndicators.indexed)
                    if (macro[i].$3 case final state?)
                      MacroIndicatorStatus(
                        id: id,
                        title: macro[i].$1,
                        subtitle: '',
                        state: state,
                        valueLabel: macro[i].$2,
                        updatedAt: snapshotDay,
                        detailLines: const ['모의 관측값'],
                      )
                    else
                      MacroIndicatorStatus.unavailable(
                        id: id,
                        title: macro[i].$1,
                        subtitle: '',
                        reason: '관측값 없음',
                      ),
                ],
              ),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: font.isEmpty
                ? theme
                : theme.copyWith(
                    textTheme: theme.textTheme.apply(fontFamily: 'Preview'),
                    appBarTheme: theme.appBarTheme.copyWith(
                      titleTextStyle: theme.textTheme.titleLarge!.copyWith(
                        fontFamily: 'Preview',
                      ),
                    ),
                  ),
            home: RepaintBoundary(
              key: boundary,
              child: Scaffold(
                appBar: AppBar(
                  title: Text(switch (view) {
                    'symbol' => '시장 · 종목 지표',
                    'macro' => '시장 · 거시 지표',
                    _ => '계좌 · 성과',
                  }),
                ),
                body: switch (view) {
                  'symbol' => const IndicatorsTab(),
                  'macro' => const MacroTab(),
                  _ => Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '동파 전략 계산 손익 캘린더',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontFamily: font.isEmpty ? null : 'Preview',
                          ),
                        ),
                        const SizedBox(height: 8),
                        MonthlyPnlHeatmap(dailyPnl: calendar),
                      ],
                    ),
                  ),
                },
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      if (view != 'calendar') {
        final first = find.byType(SignalHeatmapTile).first;
        await Scrollable.ensureVisible(t.element(first), alignment: .25);
        await t.pumpAndSettle();
      }
      expect(t.takeException(), isNull);
      if (directory.isNotEmpty) {
        final box =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await t.runAsync(() async {
          final frame = await box.toImage(pixelRatio: 2);
          final png = await frame.toByteData(format: ui.ImageByteFormat.png);
          await Directory(directory).create(recursive: true);
          await File(
            '$directory/$view.png',
          ).writeAsBytes(png!.buffer.asUint8List());
          frame.dispose();
        });
      }
      if (view == 'calendar') {
        await t.tap(find.byKey(const ValueKey('heatmap-cell-2026-11-05')));
        await t.pump();
        expect(find.textContaining('11월 5일'), findsOneWidget);
      } else {
        final missing = find.byType(SignalHeatmapTile).last;
        await t.ensureVisible(missing);
        await t.tap(missing);
        await t.pumpAndSettle();
        expect(
          view == 'macro'
              ? find.text('데이터·판정 기준')
              : find.byKey(const ValueKey('indicator-current-reading')),
          findsOneWidget,
        );
      }
      expect(t.takeException(), isNull);
    });
  }
}
