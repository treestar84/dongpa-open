import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';

DailyPerformance reviewDay(
  String date, {
  double assets = 10000,
  double dd = 0,
  double realized = 20,
  double cash = 5000,
  int qty = 25,
  double unrealized = 10,
}) => DailyPerformance(
  date: date,
  priceDate: date,
  phase: PerformancePhase.afterClose,
  totalAssets: assets,
  cashBalance: cash,
  holdingQty: qty,
  realizedPnlToDate: realized,
  unrealizedPnl: unrealized,
  drawdownRate: dd,
);

AllocationPlan reviewPlan(
  int index, {
  AllocationVerdict verdict = AllocationVerdict.approved,
  DateTime? decision,
  double weight = .6,
  List<String> reasons = const [],
}) => AllocationPlan(
  planId: 'private-plan-$index',
  asOf: DateTime.utc(2026, 12, 1, 22),
  decidedAt: decision,
  dialValue: 30,
  sigmaTarget: .06,
  drawdownFactor: 1,
  totalCapital: 10000,
  allocations: [
    PlannedAllocation(
      strategyId: 'dongpa_soxl',
      targetWeight: weight,
      targetNotional: 6000,
      currentNotional: 4000,
      withinBand: false,
      action: AllocationAction.increase,
    ),
  ],
  rationale: reasons,
  instrumentWeights: {'SOXL': weight},
  archivedMarketDecision: 'private-archive',
  verdict: verdict,
  inputsHash: 'private-hash',
);
