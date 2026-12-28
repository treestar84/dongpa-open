import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_data_contract.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/presentation/verification/backtest_cost_trials.dart';
import 'package:trade_bot/providers/backtest_lab_provider.dart';

import 'support/lab_results.dart';
import 'support/lab_trades.dart';

class _ManualRunner implements BacktestLabRunner {
  final calls = <double>[];
  final sources = <PreparedBacktestRun>[];
  final replies = <Completer<BacktestStats>>[];
  @override
  Future<BacktestStats> stressCosts(
    PreparedBacktestRun prepared, {
    double additionalBps = costStressBps,
  }) {
    calls.add(additionalBps);
    sources.add(prepared);
    final next = Completer<BacktestStats>();
    replies.add(next);
    return next.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Only stressCosts is allowed.');
}

typedef _Pair = ({PreparedBacktestRun run, BacktestRunResult result});

_Pair _pair(double bps, {double? stamp}) {
  final source = resultOf(path([point(1, 100), point(2, 96), point(3, 104)]));
  final scenario = BacktestScenario(
    strategy: BacktestStrategy.dongpa,
    startDate: march(2),
    endDate: march(3),
    extraCostPerSideBps: bps,
  );
  final cost = BacktestCostModelSnapshot(
    model: 'test',
    baseCommissionRate: 0,
    extraCostPerSideBps: stamp ?? bps,
    effectiveCommissionRate: bps / 10000,
    secFeeRate: 0,
    valueSource: 'manual',
  );
  final run = PreparedBacktestRun(
    scenario: scenario,
    prices: const [],
    weekModes: const [],
    observedClosedWeekdays: const {},
    simulationEnd: march(3),
    initialCapital: 100,
    coverage: BacktestDataCoverage(
      requestedStart: march(2),
      requestedEnd: march(3),
      availableStart: march(1),
      availableEnd: march(3),
      effectiveStart: march(2),
      effectiveEnd: march(3),
      baselineDate: march(1),
      engineInputBarCount: 3,
      warmupBarCount: 1,
      resultBarCount: 2,
      largestGapCalendarDays: 1,
    ),
    provenance: const BacktestDataProvenance(
      source: 'local',
      sourceVersion: 'test',
      fetchedAtUtc: null,
      marketDataSha256: 'fixture',
      engineVersion: 'test',
    ),
    costModel: cost,
  );
  return (
    run: run,
    result: BacktestRunResult(
      scenario: scenario,
      series: source.series,
      stats: source.stats,
      benchmark: source.benchmark,
      benchmarkEquity: source.benchmarkEquity,
      monteCarlo: null,
      elapsed: Duration.zero,
      costModel: cost,
      coverage: run.coverage,
    ),
  );
}

BacktestStats stats(double ending) => computeStatsFromSeries(
  BacktestSeries(
    equity: [point(1, 100), point(2, 93), point(3, ending)],
    trades: [trade(exit: 3, soldAt: 42, pnl: 4, days: 1)],
    barsInPosition: 1,
    cashBlockedBuys: 2,
  ),
);
Finder key(String name) => find.byKey(ValueKey(name));
Finder stress(String name) => key('backtest-lab-stress-$name');

class _Harness {
  _Harness(this.t) {
    addTearDown(scope.dispose);
  }
  final WidgetTester t;
  final runner = _ManualRunner();
  late final scope = ProviderContainer(
    overrides: [backtestLabRunnerProvider.overrideWithValue(runner)],
  );
  Future<void> show(_Pair input) async {
    scope.read(backtestLabResultProvider.notifier).state = input.result;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: BacktestCostTrials(
                  prepared: input.run,
                  result: input.result,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> reply(double ending) async {
    runner.replies.last.complete(stats(ending));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }
}

void main() {
  testWidgets('320dp 2배 글꼴 · 누른 뒤 한 건씩 진행하고 중간 실패만 다시 확인한다', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final h = _Harness(t), source = _pair(2);
    final runner = h.runner;
    await h.show(source);
    expect(runner.calls, isEmpty);
    await h.tap(stress('all'));
    expect(runner.calls, [5]);
    expect(key('lab-trial-5-running'), findsOneWidget);
    expect(key('lab-trial-50-waiting'), findsOneWidget);
    await h.tap(stress('all'));
    await h.tap(stress('button'));
    expect(runner.calls, [5]);
    await h.reply(103.8);
    expect(runner.calls, [5, 10]);
    runner.replies.last.completeError(StateError('private-test-path'));
    await t.pumpAndSettle();
    expect(key('lab-trial-10-failed'), findsOneWidget);
    expect(find.textContaining('private-test-path'), findsNothing);
    expect(runner.calls, [5, 10, 25]);
    await h.reply(100);
    await h.reply(96);
    expect(runner.calls, [5, 10, 25, 50]);
    expect(stress('result-5'), findsOneWidget);
    expect(stress('result-25'), findsOneWidget);
    expect(stress('result-50'), findsOneWidget);
    expect(find.text('완료 3 / 4 · 실패 1'), findsOneWidget);
    expect(find.text('기준 대비 -8.00%p'), findsOneWidget);
    await h.tap(key('lab-trial-retry-10'));
    await h.reply(103.6);
    expect(runner.calls, [5, 10, 25, 50, 10]);
    expect(runner.sources.every((p) => identical(p, source.run)), isTrue);
    expect(stress('result'), findsOneWidget);
    expect(find.text('완료 4 / 4'), findsOneWidget);
    expect(find.text('+10 → 12bp'), findsOneWidget);
    expect(find.text('기준 대비 -0.40%p'), findsOneWidget);
    await h.tap(find.text('+10 → 12bp'));
    expect(find.text('-7.00%'), findsOneWidget);
    expect(find.text('0 → 2건'), findsOneWidget);
    expect(find.text('0 → 1건'), findsOneWidget);
    expect(h.scope.read(backtestLabResultProvider), same(source.result));
    expect(source.run.costModel.extraCostPerSideBps, 2);
    await h.tap(stress('button'));
    expect(stress('result-5'), findsNothing);
    expect(stress('result'), findsNothing);
    await h.reply(103.2);
    expect(find.text('완료 1 / 1'), findsOneWidget);
    expect(find.text('+3.20%'), findsOneWidget);
  });

  testWidgets('중지 직후 결과를 버리고 다음 단계나 중복 실행을 막으며 완료한 단계는 유지한다', (t) async {
    final h = _Harness(t);
    await h.show(_pair(7));
    await h.tap(stress('all'));
    await h.reply(102);
    await h.tap(stress('stop'));
    expect(key('lab-trial-10-stopped'), findsOneWidget);
    expect(key('lab-trial-25-stopped'), findsOneWidget);
    expect(key('lab-trial-50-stopped'), findsOneWidget);
    expect(stress('result-5'), findsOneWidget);
    await h.tap(stress('button'));
    expect(h.runner.calls, [5, 10]);
    await h.reply(112);
    expect(h.runner.calls, [5, 10]);
    expect(find.text('+12.00%'), findsNothing);
    expect(stress('result'), findsNothing);
    expect(find.textContaining('비교 중지됨'), findsOneWidget);
    await h.tap(key('lab-trial-retry-25'));
    await h.reply(101);
    expect(h.runner.calls, [5, 10, 25]);
    expect(stress('result-5'), findsOneWidget);
    expect(stress('result-25'), findsOneWidget);
    expect(key('lab-trial-10-stopped'), findsOneWidget);
  });

  testWidgets('마지막 50bp를 중지해도 앞선 세 결과는 남고 늦은 예외는 반영하지 않는다', (t) async {
    final h = _Harness(t);
    await h.show(_pair(0));
    await h.tap(stress('all'));
    for (final value in [103.0, 102.0, 101.0]) {
      await h.reply(value);
    }
    expect(h.runner.calls, [5, 10, 25, 50]);
    await h.tap(stress('stop'));
    h.runner.replies.last.completeError(StateError('late failure'));
    await t.pumpAndSettle();
    expect(stress('result-5'), findsOneWidget);
    expect(stress('result'), findsOneWidget);
    expect(stress('result-25'), findsOneWidget);
    expect(key('lab-trial-50-stopped'), findsOneWidget);
    expect(key('lab-trial-50-failed'), findsNothing);
    expect(find.textContaining('완료 3 / 4'), findsOneWidget);
    await h.tap(key('lab-trial-retry-50'));
    await h.reply(97);
    expect(find.text('완료 4 / 4'), findsOneWidget);
    expect(find.text('-3.00%'), findsOneWidget);
  });

  for (final action in ['replace', 'edit', 'dispose', 'new run']) {
    testWidgets('늦은 비용 비교 응답은 무시한다 · $action', (t) async {
      final h = _Harness(t);
      await h.show(_pair(7));
      await h.tap(stress('all'));
      switch (action) {
        case 'replace':
          await h.show(_pair(3));
        case 'edit':
          h.scope.read(backtestLabResultProvider.notifier).state = null;
        case 'dispose':
          await t.pumpWidget(const SizedBox.shrink());
        case 'new run':
          h.scope.read(backtestActivityProvider).begin();
      }
      await h.reply(123);
      expect(h.runner.calls, [5]);
      expect(find.text('+23.00%'), findsNothing);
      expect(stress('result-5'), findsNothing);
      if (action == 'replace') {
        expect(stress('progress'), findsNothing);
        await h.tap(stress('button'));
        await h.reply(104);
        expect(find.text('+10 → 13bp'), findsOneWidget);
      }
    });
  }

  testWidgets('합계 1,000bp 조건은 진행하고 나머지는 건너뛴다', (t) async {
    final h = _Harness(t);
    await h.show(_pair(995));
    expect(stress('button'), findsNothing);
    await h.tap(stress('all'));
    await h.reply(100);
    expect(h.runner.calls, [5]);
    expect(find.text('+5 → 1000bp'), findsOneWidget);
    expect(find.text('완료 1 / 4 · 한도 초과 3'), findsOneWidget);
    expect(key('lab-trial-10-overLimit'), findsOneWidget);
    await h.show(_pair(996));
    expect(stress('all'), findsNothing);
    expect(find.textContaining('추가할 수 있는 조건이 없습니다.'), findsOneWidget);
    await h.show(_pair(2, stamp: 3));
    expect(stress('button'), findsNothing);
    expect(stress('all'), findsNothing);
    expect(find.textContaining('실행 조건과 비용 기준이 일치하지 않아'), findsOneWidget);
    expect(h.runner.calls, [5]);
  });
}
