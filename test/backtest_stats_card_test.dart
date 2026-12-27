import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/presentation/operations/backtest_stats_card.dart';
import 'package:trade_bot/providers/backtest_provider.dart';

BacktestStats _stats({int tradeCount = 8, int blocked = 0}) => BacktestStats(
  totalReturnRate: 0.1234,
  cagr: 0.15,
  sharpe: 1.2,
  sortino: 1.5,
  calmar: 2.1,
  maxDrawdownRate: 0.08,
  maxDrawdownDays: 12,
  sqn: 2.34,
  meanProfitPValue: 0.01,
  profitFactor: 1.8,
  winRate: 0.6,
  maxConsecutiveWins: 4,
  maxConsecutiveLosses: 2,
  tradeCount: tradeCount,
  cashBlockedBuys: blocked,
);

SimRow _row(int day, {double? realized, required double assets}) => SimRow(
  date: DateTime(2026, 1, day),
  tradingDay: day,
  season: 1,
  mode: DongpaMode.safe,
  seedAmount: 1000,
  buyOrderPrice: 40,
  closePrice: 41,
  realizedPnl: realized,
  holdingQty: 1,
  evaluationAmount: 41,
  cashBalance: 9000,
  totalAssets: assets,
  capital: 10000,
  isRenewed: false,
);

Future<void> _pump(
  WidgetTester tester, {
  required BacktestStats stats,
  List<DailyPerformance> history = const [],
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongpaBacktestStatsProvider.overrideWith((ref) async => stats),
        dailyPerformanceHistoryProvider.overrideWith((ref) async => history),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: BacktestStatsCard())),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('card is hidden when there are no trades', (tester) async {
    await _pump(tester, stats: _stats(tradeCount: 0));
    expect(find.byKey(const ValueKey('backtest-stats-card')), findsNothing);
    expect(find.text('성과 통계'), findsNothing);
  });

  testWidgets('시드가 부족해 매수를 못하면 빈 성과표 대신 이유를 표시한다', (tester) async {
    await _pump(tester, stats: _stats(tradeCount: 0, blocked: 4));
    expect(find.textContaining('한도 부족으로 매수 4건 제외'), findsOneWidget);
    expect(find.text('총수익률'), findsNothing);
  });

  testWidgets('card shows 4 summary metrics when trades exist', (tester) async {
    await _pump(tester, stats: _stats());
    expect(find.byKey(const ValueKey('backtest-stats-card')), findsOneWidget);
    expect(find.text('총수익률'), findsOneWidget);
    expect(find.text('Calmar'), findsOneWidget);
    expect(find.text('SQN'), findsOneWidget);
    expect(find.text('최대낙폭'), findsOneWidget);
    expect(find.text('12.34%'), findsOneWidget);
    expect(find.textContaining('동파 V1 설정의 모의 성과'), findsOneWidget);
    expect(find.text('산출 제외'), findsNWidgets(2));
    expect(find.text('2.34'), findsNothing);
  });

  testWidgets('tapping card opens full stats + snapshot modal', (tester) async {
    await _pump(
      tester,
      stats: _stats(),
      history: const [
        DailyPerformance(
          date: '2026-01-05',
          totalAssets: 10100,
          cashBalance: 9000,
          holdingQty: 1,
          realizedPnlToDate: 100,
          unrealizedPnl: 0,
          drawdownRate: -0.01,
        ),
      ],
    );

    await tester.tap(find.byKey(const ValueKey('backtest-stats-card')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('backtest-stats-detail-title')),
      findsOneWidget,
    );
    expect(find.text('CAGR'), findsNothing);
    expect(find.text('Sharpe'), findsOneWidget);
    expect(find.text('Sortino'), findsOneWidget);
    expect(find.text('일별 성과 스냅샷'), findsOneWidget);
    expect(find.text('2026-01-05'), findsOneWidget);
  });

  test(
    'dongpaBacktestStatsProvider computes stats from replay SimRows',
    () async {
      final container = ProviderContainer(
        overrides: [
          dongpaSimRowsProvider.overrideWith(
            (ref) async => [
              _row(
                1,
                assets: 9900,
              ), // Include day-one costs in the return and drawdown.
              _row(2, realized: 50, assets: 10050),
              _row(3, realized: -20, assets: 10030),
              _row(4, realized: 80, assets: 10110),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);

      final stats = await container.read(dongpaBacktestStatsProvider.future);
      expect(stats.tradeCount, 3);
      expect(stats.maxDrawdownRate, closeTo(.01, 1e-9));
      expect(stats.winRate, closeTo(2 / 3, 1e-9));
      expect(stats.totalReturnRate, closeTo((10110 - 10000) / 10000, 1e-9));
    },
  );

  test(
    'dongpaBacktestStatsProvider returns empty stats for empty price data',
    () async {
      final container = ProviderContainer(
        overrides: [
          dongpaSimRowsProvider.overrideWith((ref) async => const <SimRow>[]),
        ],
      );
      addTearDown(container.dispose);

      final stats = await container.read(dongpaBacktestStatsProvider.future);
      expect(stats.tradeCount, 0);
    },
  );
}
