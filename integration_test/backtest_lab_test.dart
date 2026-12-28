import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/backtest_data_preflight.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';
import 'package:trade_bot/data/backtest/backtest_run_history_store.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/backtest/backtest_timeline.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/verification/backtest_lab_card.dart';
import 'package:trade_bot/providers/backtest_lab_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_v2_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

import '../test/support/fake_path_provider.dart';

class _NoHttp extends HttpOverrides {
  int attempts = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('Backtest QA is offline');
  }
}

DongpaPriceData _prices() {
  final now = nowEt();
  final end = latestCompletedBacktestSession(now);
  final prices = <(String, double)>[];
  final qqq = <(String, double)>[];
  final first = shiftCivilDate(end, -730);
  double signal(int index) => 120 + index * .06 + 14 * math.sin(index / 19);
  // V2 requires an existing 14-week RSI at the first strategy week.
  final warmup = <(String, double)>[];
  for (
    var day = shiftCivilDate(first, -1);
    warmup.length < 130;
    day = shiftCivilDate(day, -1)
  ) {
    if (!UsEquityBacktestCalendar.isTradingDay(day)) continue;
    warmup.add((dateDash(day), signal(-warmup.length - 1)));
  }
  qqq.addAll(warmup.reversed);
  for (var day = first; !day.isAfter(end); day = shiftCivilDate(day, 1)) {
    if (!UsEquityBacktestCalendar.isTradingDay(day)) continue;
    final i = prices.length;
    prices.add((
      dateDash(day),
      45 + i * .024 + 8 * math.sin(i / 12) + 2 * math.cos(i * .52),
    ));
    qqq.add((dateDash(day), signal(i)));
  }
  return DongpaPriceData(
    prices: prices,
    rsiPrices: qqq,
    symbolPrices: {'SOXL': prices},
    fetchedAt: now.toUtc().toIso8601String(),
    sourceVersion: 'synthetic',
  );
}

DongpaV2Settings _v2Fixture(DongpaPriceData input) {
  final base = DongpaV2Settings.standardDefault;
  return DongpaV2Settings(
    startDate: base.startDate,
    initialCapital: base.initialCapital,
    periods: base.periods,
    adjustments: [
      for (final (offset, type, amount) in [
        (150, DongpaV2AdjustmentType.seedIncrease, 2000.0),
        (100, DongpaV2AdjustmentType.manualWithdrawal, 50.0),
      ])
        DongpaV2CashAdjustment(
          id: 'synthetic-$offset',
          date: DateTime.parse(input.prices[input.prices.length - offset].$1),
          type: type,
          amount: amount,
          createdAt: DateTime.utc(2026, 1, 1),
        ),
    ],
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  final originalHttp = HttpOverrides.current;
  final offline = _NoHttp();
  HttpOverrides.global = offline;
  tearDownAll(() => HttpOverrides.global = originalHttp);
  testWidgets('Inspect a synthetic price path and recompute costs on device', (
    t,
  ) async {
    var requests = 0;
    final scratch = await Directory.systemTemp.createTemp('lab-qa-');
    final originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = FakePathProviderPlatform(scratch);
    addTearDown(() async {
      PathProviderPlatform.instance = originalPaths;
      await scratch.delete(recursive: true);
    });
    const history = BacktestRunHistoryStore();
    final input = _prices();
    var source = input.copyWith(
      prices: [
        input.prices.first,
        ('SYNTHETIC-PRIVATE', 42.0),
        ...input.prices.skip(2),
      ],
    );
    final file = File(await AppPaths.backtestRunHistoryFile());
    expect(file.parent.absolute.path, scratch.absolute.path);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaPriceDataProvider.overrideWith((_) async => source),
          dongpaEffectiveConfigProvider.overrideWith(
            (_) async => DongpaConfig.defaultConfig,
          ),
          dongpaV2SettingsProvider.overrideWith((_) async => _v2Fixture(input)),
          breakoutConfigProvider.overrideWith(
            (_) async => BreakoutConfig.defaultConfig,
          ),
          backtestRunHistoryStoreProvider.overrideWithValue(history),
          backtestPriceServiceProvider.overrideWithValue(
            BacktestPriceService(
              client: MockClient((_) async {
                requests++;
                throw StateError('Unexpected price request');
              }),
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
      expect(finder, findsOneWidget);
      await Scrollable.ensureVisible(t.element(finder), alignment: align);
      await settle();
    }

    Future<void> tap(Finder finder) async {
      await show(finder, .5);
      await t.tap(finder);
      await settle();
    }

    Finder control(String name) => find.byKey(ValueKey(name));
    Future<void> waitFor(Finder finder, {bool visible = true}) async {
      for (var i = 0; i < 120 && finder.evaluate().isNotEmpty != visible; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await settle();
      expect(finder, visible ? findsOneWidget : findsNothing);
    }

    Future<void> enter(Finder field, String value) async {
      await show(field, .3);
      await t.enterText(field, value);
      FocusManager.instance.primaryFocus?.unfocus();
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
    final scope = ProviderScope.containerOf(
      t.element(find.byType(BacktestLabCard)),
      listen: false,
    );
    await tap(key('run-button'));
    await waitFor(key('error-message'));
    expect(find.textContaining('일봉 2번째 행'), findsOneWidget);
    expect(find.textContaining('SYNTHETIC-PRIVATE'), findsNothing);
    expect(key('preflight'), findsNothing);
    expect(scope.read(backtestLabResultProvider), isNull);
    expect(await file.exists(), isFalse);

    source = input;
    scope.invalidate(dongpaPriceDataProvider);
    await tap(key('run-button'));
    await waitFor(key('preflight'));
    expect(key('error-message'), findsNothing);
    debugPrint('LAB_QA invalid row blocked with no history, retry prepared');
    await show(key('run-button'), .92);
    await frame('24-input');
    await tap(key('run-button'));
    await waitFor(key('result-basis'));
    expect(key('benchmark-unavailable'), findsNothing);
    expect(key('cash-statement'), findsOneWidget);
    final base = scope.read(backtestLabResultProvider)!;
    final trades = base.series.trades;
    final timeline = BacktestTimeline(base);
    expect((await history.load()).single.executedAt.isUtc, isTrue);
    final firstBytes = await file.readAsBytes();
    debugPrint(
      'LAB_QA baseline days=${timeline.days.length} '
      'episodes=${timeline.episodes.length} trades=${trades.length}',
    );
    await tap(key('stress-button'));
    await waitFor(key('stress-result'));
    await tap(key('stress-all'));
    await waitFor(key('stress-result-50'));
    expect(find.text('완료 4 / 4'), findsOneWidget);
    expect(scope.read(backtestLabResultProvider), same(base));
    expect(await file.readAsBytes(), orderedEquals(firstBytes));
    await show(key('result-basis'), .025);
    await frame('25-result');
    await show(key('equity-chart'), .18);
    await frame('26-drawdown');

    await tap(find.text('기간별 성과와 낙폭'));
    await tap(control('lab-period-previous'));
    await tap(find.text('연도별'));
    await tap(find.text('낙폭 구간'));
    final episode = timeline.episodes[timeline.deepestIndex!];
    // Compare every peak/trough pair independently of the timeline's linear
    // scan. The performance path includes the initial balance as point zero.
    final path = base.performanceSeries.equity;
    var depth = 0.0;
    var trough = 0;
    for (var i = 1; i < path.length; i++) {
      for (var j = 0; j < i; j++) {
        final loss = 1 - path[i].equity / path[j].equity;
        if (loss > depth) {
          depth = loss;
          trough = i;
        }
      }
    }
    expect(episode.depth, closeTo(depth, 1e-12));
    final day = dateDash(path[trough].date);
    expect(dateDash(timeline.days[episode.troughIndex].date), day);
    await tap(find.text('저점 거래일 보기'));
    expect(
      find.descendant(of: key('timeline'), matching: find.text(day)),
      findsOneWidget,
    );
    await tap(find.text('기간별 성과와 낙폭'));
    debugPrint('LAB_QA four trials unchanged, trough=$day');

    await tap(find.text('트레이드 목록'));
    expect(trades, hasLength(greaterThan(20)));
    await tap(control('lab-trade-page-next'));
    final first = trades.first;
    await enter(
      control('lab-trade-query'),
      '${first.tag} ${dateCompact(first.entryDate)} ${first.qty}주',
    );
    await tap(find.textContaining('#1 · ${first.tag}'));
    expect(find.text('진입 단가'), findsOneWidget);
    await tap(find.text('트레이드 목록'));
    await tap(find.text('범위 다시 점검하기'));
    await enter(key('slippage-field'), '7');
    await tap(key('run-button'));
    await waitFor(key('preflight'));
    await tap(key('run-button'));
    await waitFor(key('result-basis'));
    final records = await history.load();
    expect(records, hasLength(2));
    final recent = records.first;
    final oldest = records.last;
    expect(recent.executedAt.isAfter(oldest.executedAt), isTrue);
    await tap(find.text('실행 기록'));
    Finder row(String id) => key('history-row-$id');
    Finder box(String id) =>
        find.descendant(of: row(id), matching: find.byType(Checkbox));
    final query = control('lab-history-query');
    await waitFor(find.text('전체 2건 중 2건 표시'));
    await enter(query, oldest.id);
    expect(find.text('전체 2건 중 1건 표시'), findsOneWidget);
    expect(row(recent.id), findsNothing);
    await tap(box(oldest.id));
    await tap(find.byTooltip('기록 검색 지우기'));
    expect(t.widget<TextField>(query).controller!.text, isEmpty);
    await waitFor(find.text('전체 2건 중 2건 표시'));
    expect(t.widget<Checkbox>(box(oldest.id)).value, isTrue);
    await tap(box(recent.id));
    await tap(key('history-compare-button'));
    expect(key('compare-dialog'), findsOneWidget);
    expect(key('comparison-warning'), findsNothing);
    await tap(find.text('닫기'));
    debugPrint('LAB_QA trade lookup and two saved cost variants compared');

    final bytes = await file.readAsBytes();
    final rows = jsonDecode(utf8.decode(bytes)) as List;
    final damaged = jsonEncode([
      ...rows,
      {'id': 'damaged'},
    ]);
    await file.writeAsString(damaged, flush: true);
    final reload = control('lab-history-reload');
    final readonly = control('lab-history-readonly');
    final remove = key('history-delete-${oldest.id}');
    await tap(reload);
    await waitFor(readonly);
    expect(t.widget<IconButton>(remove).onPressed, isNull);
    await expectLater(
      history.delete(oldest.id, expected: oldest),
      throwsA(isA<StorageError>()),
    );
    expect(await file.readAsString(), damaged);
    await file.writeAsString('[{', flush: true);
    await tap(reload);
    await waitFor(remove, visible: false);
    expect(await File('${file.path}.corrupt').readAsString(), '[{');
    await tap(reload);
    expect(readonly, findsOneWidget);
    expect(await file.exists(), isFalse);
    await file.writeAsBytes(bytes, flush: true);
    await tap(reload);
    await waitFor(readonly, visible: false);
    await tap(remove);
    await waitFor(row(oldest.id), visible: false);
    expect((await history.load()).single.id, recent.id);
    await tap(find.text('실행 기록'));
    debugPrint('LAB_QA readonly, quarantine, restore, one deletion');

    for (final (label, kind) in [
      ('동파 V2', BacktestStrategy.dongpaV2),
      ('돌파', BacktestStrategy.breakout),
    ]) {
      await tap(find.text(label));
      expect(scope.read(backtestLabResultProvider), isNull);
      expect(key('stress-result-50'), findsNothing);
      expect(control('lab-trade-query'), findsNothing);
      await tap(key('run-button'));
      await waitFor(key('preflight'));
      await tap(key('run-button'));
      await waitFor(key('result-basis'));
      final result = scope.read(backtestLabResultProvider)!;
      expect(result.scenario.strategy, kind);
      expect(result.review.comparable, isTrue);
      expect((await history.load()).first.strategy, kind);
      if (kind == BacktestStrategy.dongpaV2) {
        final cash = result.review.cash!;
        expect(cash.deposits, 2000);
        expect(cash.withdrawals, greaterThanOrEqualTo(50));
        expect(cash.movements.length, greaterThan(1));
        expect(
          cash.profit,
          closeTo(
            result.series.equity.last.equity -
                result.series.equity.first.equity -
                result.cumulativeContributions +
                result.cumulativeWithdrawals,
            1e-8,
          ),
        );
        await tap(find.text('입출금이 있었던 날'));
        await tap(control('cash-day-previous'));
        expect(find.text('거래 후 출금'), findsOneWidget);
        await tap(find.text('입출금이 있었던 날'));
        debugPrint('LAB_QA V2 cash movements=${cash.movements.length}');
      }
    }
    await tap(find.text('실행 기록'));
    final strategies = await history.load();
    expect(strategies.map((e) => e.strategy).toSet(), {
      BacktestStrategy.dongpa,
      BacktestStrategy.dongpaV2,
      BacktestStrategy.breakout,
    });
    for (final entry in strategies) {
      await tap(box(entry.id));
    }
    expect(control('lab-history-reason-strategy'), findsOneWidget);
    await tap(key('history-compare-button'));
    expect(key('comparison-warning'), findsOneWidget);
    expect(control('lab-history-dialog-reason-strategy'), findsOneWidget);
    await tap(find.text('닫기'));
    expect(requests, 0);
    expect(offline.attempts, 0);
    debugPrint('LAB_QA three strategies separated, HTTP=0');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
