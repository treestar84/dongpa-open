import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/backtest_data_preflight.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';
import 'package:trade_bot/data/backtest/backtest_run_history_store.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/verification/backtest_lab_card.dart';
import 'package:trade_bot/providers/backtest_lab_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _NoHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Backtest QA is offline');
}

class _History extends BacktestRunHistoryStore {
  final entries = <BacktestRunHistoryEntry>[];
  @override
  Future<List<BacktestRunHistoryEntry>> load() async => [...entries];

  @override
  Future<List<BacktestRunHistoryEntry>> append(
    BacktestRunHistoryEntry entry, {
    int limit = BacktestRunHistoryStore.maxEntries,
  }) async {
    entries.add(entry);
    return load();
  }
}

DongpaPriceData _prices() {
  final now = nowEt();
  final end = latestCompletedBacktestSession(now);
  final prices = <(String, double)>[];
  final qqq = <(String, double)>[];
  for (
    var day = shiftCivilDate(end, -730);
    !day.isAfter(end);
    day = shiftCivilDate(day, 1)
  ) {
    if (!UsEquityBacktestCalendar.isTradingDay(day)) continue;
    final i = prices.length;
    prices.add((
      dateDash(day),
      45 + i * .024 + 8 * math.sin(i / 12) + 2 * math.cos(i * .52),
    ));
    qqq.add((dateDash(day), 120 + i * .06 + 14 * math.sin(i / 19)));
  }
  return DongpaPriceData(
    prices: prices,
    rsiPrices: qqq,
    symbolPrices: {'SOXL': prices},
    fetchedAt: now.toUtc().toIso8601String(),
    sourceVersion: 'synthetic',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  HttpOverrides.global = _NoHttp();
  testWidgets('Inspect a synthetic price path and recompute costs on device', (
    t,
  ) async {
    final history = _History();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaPriceDataProvider.overrideWith((_) async => _prices()),
          dongpaEffectiveConfigProvider.overrideWith(
            (_) async => DongpaConfig.defaultConfig,
          ),
          breakoutConfigProvider.overrideWith(
            (_) async => BreakoutConfig.defaultConfig,
          ),
          backtestRunHistoryStoreProvider.overrideWithValue(history),
          backtestPriceServiceProvider.overrideWithValue(
            BacktestPriceService(
              client: MockClient(
                (_) async => throw StateError('Unexpected price request'),
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            appBar: AppBar(title: const Text('검증 / 합성 데이터')),
            body: const SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 40),
              child: BacktestLabCard(),
            ),
          ),
        ),
      ),
    );
    Finder key(String suffix) => find.byKey(ValueKey('backtest-lab-$suffix'));
    Future<void> settle() async {
      await t.pump();
      await t.pumpAndSettle(const Duration(milliseconds: 100));
    }

    Future<void> show(Finder finder, double align) async {
      await Scrollable.ensureVisible(t.element(finder), alignment: align);
      await settle();
    }

    Future<void> tap(Finder finder) async {
      await show(finder, .5);
      await t.tap(finder);
      await settle();
    }

    Future<void> frame(String name) async {
      if (const bool.fromEnvironment('CAPTURE_OPERATING_UX')) {
        debugPrint('DONGPA_UX_FRAME $name');
        await t.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 3)),
        );
      }
    }

    await settle();
    await tap(find.text('백테스트 랩'));
    await tap(key('run-button'));
    expect(key('preflight'), findsOneWidget);
    await show(key('run-button'), .92);
    await frame('24-input');
    await tap(key('run-button'));
    expect(key('result-basis'), findsOneWidget);
    expect(key('benchmark-unavailable'), findsNothing);
    expect(history.entries, hasLength(1));
    await tap(key('stress-button'));
    for (var i = 0; i < 50 && key('stress-result').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(key('stress-result'), findsOneWidget);
    expect(history.entries, hasLength(1));
    await show(key('result-basis'), .025);
    await frame('25-result');
    await show(key('equity-chart'), .18);
    await frame('26-drawdown');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
