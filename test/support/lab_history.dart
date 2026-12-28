import 'package:trade_bot/data/backtest/backtest_run_history_store.dart';
import 'package:trade_bot/domain/backtest/backtest_data_contract.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/backtest/benchmark.dart';
import 'lab_trades.dart';

BacktestRunHistoryEntry saved(
  String id, {
  DateTime? at,
  BacktestStrategy strategy = BacktestStrategy.dongpa,
  int schema = 3,
  int first = 2,
  int last = 13,
  int anchor = 1,
  int sessions = 10,
  String symbol = 'SOXL',
  String engine = 'backtest-engine-v4',
  String? digest,
  bool noRange = false,
  bool noSource = false,
  bool noCost = false,
  double fee = 2,
  double? recorded,
  double rate = .04,
  int parts = 5,
  Map<String, dynamic>? full = const {'seed_split': 5},
  String? brokerScope,
  String? configHash,
}) => BacktestRunHistoryEntry(
  id: id,
  executedAt: at ?? DateTime.utc(2026, 7, 14, 1),
  strategy: strategy,
  symbol: symbol,
  startDate: march(first),
  endDate: march(last),
  slippageBps: fee,
  configSnapshot: {'seedSplit': parts, 'initialCapital': 10000},
  configHash: configHash,
  engineConfigSnapshot: full,
  schemaVersion: schema,
  coverage: noRange
      ? null
      : BacktestDataCoverage(
          requestedStart: march(first),
          requestedEnd: march(last),
          availableStart: march(-12),
          availableEnd: march(16),
          effectiveStart: march(first),
          effectiveEnd: march(last),
          baselineDate: march(anchor),
          engineInputBarCount: sessions + 1,
          warmupBarCount: 1,
          resultBarCount: sessions,
          largestGapCalendarDays: 3,
          issues: const [
            BacktestDataIssue(
              code: 'TEST',
              severity: BacktestIssueSeverity.warning,
              message: '합성 시세',
            ),
          ],
        ),
  provenance: noSource
      ? null
      : BacktestDataProvenance(
          source: 'cache',
          sourceVersion: 'demo-v1',
          fetchedAtUtc: DateTime.utc(2026, 4, 1),
          marketDataSha256: digest ?? ('a' * 64),
          engineVersion: engine,
        ),
  costModel: noCost
      ? null
      : BacktestCostModelSnapshot(
          model: 'commissionSurchargePerSide',
          baseCommissionRate: .0007,
          extraCostPerSideBps: recorded ?? fee,
          effectiveCommissionRate: .0007 + fee / 10000,
          secFeeRate: 0,
          valueSource: 'manual',
          calibrationBrokerScope: brokerScope,
        ),
  stats: BacktestStats(
    totalReturnRate: rate,
    cagr: rate,
    sharpe: 1,
    sortino: 2,
    calmar: 3,
    maxDrawdownRate: .07,
    maxDrawdownDays: 2,
    sqn: 1,
    meanProfitPValue: .4,
    profitFactor: 2,
    winRate: .5,
    maxConsecutiveWins: 1,
    maxConsecutiveLosses: 1,
    tradeCount: 2,
    annualVolatility: .14,
    winCount: 1,
    lossCount: 1,
  ),
  benchmark: const BenchmarkStats(
    totalReturnRate: .02,
    cagr: .02,
    maxDrawdownRate: .1,
  ),
);
