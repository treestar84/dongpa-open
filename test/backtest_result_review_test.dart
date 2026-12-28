import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_data_contract.dart';
import 'package:trade_bot/domain/backtest/backtest_result_review.dart';
import 'package:trade_bot/domain/backtest/backtest_series.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/backtest/benchmark.dart';
import 'package:trade_bot/presentation/verification/backtest_cash_review.dart';

import 'support/lab_results.dart';

void main() {
  final base = point(1, 100);
  final days = [base, point(2, 102), point(3, 98)];
  final source = path(days);
  test('well ordered daily paths and a complete loss remain analyzable', () {
    expect(resultOf(source).hasAlignedBenchmark, isTrue);
    expect(
      resultOf(
        path([base, point(2, 0), point(3, 0)]),
        benchmark: days,
      ).hasAlignedBenchmark,
      isTrue,
    );
  });
  for (final (name, points) in <(String, List<EquityPoint>)>[
    ('repeated session', [base, point(1, 101)]),
    ('same calendar date but different time', [base, point(1, 99, hour: 9)]),
    ('reversed dates', [point(2, 100), point(1, 98)]),
    ('negative value', [base, point(2, -1)]),
    ('zero benchmark', [base, point(2, 0)]),
    ('invalid baseline', [point(1, 0), point(2, 1)]),
    ('non-finite value', [base, point(2, double.nan)]),
    ('ratio overflow', [point(1, 1e-280), point(2, 1e173)]),
  ]) {
    test('identical damaged paths do not establish alignment · $name', () {
      final result = resultOf(
        path(points),
        stats: computeStatsFromSeries(source),
        summary: resultOf(source).benchmark,
      );
      expect(result.hasAlignedBenchmark, isFalse);
    });
  }
  test(
    'a mismatched raw account cannot certify a separately aligned TWR and hold',
    () {
      expect(
        resultOf(
          path([base, point(2, 102), point(4, 98)]),
          performance: source,
        ).hasAlignedBenchmark,
        isFalse,
      );
      expect(
        resultOf(
          path([base, point(2, 110), point(3, 98)]),
          performance: source,
        ).hasAlignedBenchmark,
        isFalse,
      );
    },
  );
  test('cash movements must not be included in time-weighted returns', () {
    final raw = path(
      [base, point(2, 121)],
      flows: [
        BacktestCashFlow(
          date: point(2, 121).date,
          contribution: 20,
          withdrawal: 5,
        ),
      ],
    );
    final benchmark = [base, point(2, 105)];
    expect(
      resultOf(
        raw,
        performance: timeWeightedSeries(raw),
        benchmark: benchmark,
        contributions: 20,
        withdrawals: 5,
      ).hasAlignedBenchmark,
      isTrue,
    );
    expect(
      resultOf(
        raw,
        benchmark: benchmark,
        contributions: 20,
        withdrawals: 5,
      ).hasAlignedBenchmark,
      isFalse,
    );
    expect(
      resultOf(
        raw,
        performance: timeWeightedSeries(raw),
        benchmark: benchmark,
        contributions: 20,
        withdrawals: 4,
      ).hasAlignedBenchmark,
      isFalse,
    );
  });

  test('a missing or damaged holding path leaves the account usable', () {
    for (final held in <List<EquityPoint>>[
      [],
      [base],
      [base, point(2, 102), point(4, 98)],
      [point(1, 99), point(2, 102), point(3, 98)],
      [base, point(2, 0), point(3, 98)],
      [base, point(2, double.infinity), point(3, 98)],
    ]) {
      final review = resultOf(
        source,
        benchmark: held,
        summary: resultOf(source).benchmark,
      ).review;
      expect(review.usable, isTrue);
      expect(review.comparable, isFalse);
      expect(review.benchmarkIssue, isNotNull);
      expect(review.cash!.profit, -2);
    }
    final wrongSummary = resultOf(
      source,
      summary: const BenchmarkStats(
        totalReturnRate: -0.02,
        cagr: 0,
        maxDrawdownRate: 0,
      ),
    );
    expect(wrongSummary.review.benchmarkIssue, BacktestPathIssue.summary);
    final wrongStrategy = resultOf(
      source,
      stats: computeStatsFromSeries(path([base, point(2, 98)])),
    );
    expect(wrongStrategy.review.strategyIssue, BacktestPathIssue.summary);
  });
  test(
    'coverage is checked against observed bars, exclusive of the initial point',
    () {
      BacktestDataCoverage range({
        int first = 2,
        int last = 3,
        int initial = 1,
        int bars = 2,
        bool blocked = false,
      }) => BacktestDataCoverage(
        requestedStart: days[1].date,
        requestedEnd: days.last.date,
        availableStart: base.date,
        availableEnd: days.last.date,
        effectiveStart: point(first, 0).date,
        effectiveEnd: point(last, 0).date,
        baselineDate: point(initial, 0).date,
        engineInputBarCount: 4,
        warmupBarCount: 2,
        resultBarCount: bars,
        largestGapCalendarDays: 1,
        issues: [
          if (blocked)
            const BacktestDataIssue(
              code: 'BLOCKED',
              severity: BacktestIssueSeverity.blocking,
              message: 'test',
            ),
        ],
      );
      expect(resultOf(source, coverage: range()).review.usable, isTrue);
      for (final coverage in [
        range(bars: 3),
        range(first: 3),
        range(last: 4),
        range(initial: 2),
        range(blocked: true),
      ]) {
        expect(
          resultOf(source, coverage: coverage).review.strategyIssue,
          BacktestPathIssue.range,
        );
      }
    },
  );

  test('unmatched or malformed transfers cannot be presented as returns', () {
    for (final flow in [
      BacktestCashFlow(date: base.date, contribution: 10),
      BacktestCashFlow(date: point(4, 0).date, contribution: 10),
      BacktestCashFlow(date: point(2, 0).date, contribution: -5),
      BacktestCashFlow(date: point(2, 0).date, withdrawal: double.nan),
    ]) {
      final review = resultOf(
        path(days, flows: [flow]),
        contributions: flow.contribution,
        withdrawals: flow.withdrawal,
      ).review;
      expect(review.strategyIssue, BacktestPathIssue.cashFlows);
      expect(review.cash, isNull);
    }
  });
  testWidgets(
    'cash bridge groups a trading day and keeps transfers out of gains at 2x',
    (t) async {
      await t.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => t.binding.setSurfaceSize(null));
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final raw = path(
        [base, point(2, 121), point(3, 111)],
        flows: [
          BacktestCashFlow(date: days.last.date, withdrawal: 10),
          BacktestCashFlow(date: days[1].date, contribution: 20),
          BacktestCashFlow(date: days[1].date, withdrawal: 5),
        ],
      );
      final result = resultOf(
        raw,
        performance: timeWeightedSeries(raw),
        benchmark: days,
        contributions: 20,
        withdrawals: 15,
      );
      final cash = result.review.cash!;
      expect(cash.movements, hasLength(2));
      expect(cash.profit, 6);
      expect(cash.balanceChange, 11);
      expect(cash.netDeposit, 5);
      expect(cash.movements.clear, throwsUnsupportedError);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AccountPerformance(result: result, cash: cash),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(r'+$6.00'), findsOneWidget);
      expect(find.text('+5.00%'), findsOneWidget);
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap(find.text('입출금이 있었던 날'));
      expect(find.text('2026-03-03'), findsOneWidget);
      expect(find.text('0.00%'), findsOneWidget);
      await tap(find.byKey(const ValueKey('cash-day-previous')));
      expect(find.text('2026-03-02'), findsOneWidget);
      expect(find.text(r'$120.00'), findsOneWidget);
      expect(find.text(r'$126.00'), findsOneWidget);
      expect(find.text('+5.00%'), findsNWidgets(2));
      await tap(find.byKey(const ValueKey('cash-day-next')));
      expect(find.text('2026-03-03'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
