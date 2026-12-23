/// 승인된 AllocationPlan을 전략 자본 배분(StrategyAllocation)에 반영하는 순수
/// 헬퍼(§8.3). I/O 없음 — 저장은 호출자(provider/store) 몫이다.
library;

import '../strategy/strategy_allocation.dart';
import '../dongpa_v2/dongpa_v2_config.dart' show dongpaV2StrategyId;
import 'bigloop_models.dart';

/// 각 [PlannedAllocation.targetNotional]을 해당 strategyId의
/// [StrategyAllocation.maxNotional]에 반영한다. maxSingleOrderNotional은 기존
/// defaultAllocations 비율(1/10)을 따른다. **enabled는 바꾸지 않는다** — 활성화는
/// 사다리 절차다(REQ-016). dongpa_v2_soxl은 enforceStrategyAllocationSafety가
/// 0으로 강제하므로 건드리지 않는다. 목록에 없는 전략(bond_sgov 등)은 새
/// StrategyAllocation을 추가한다(enabled: false).
List<StrategyAllocation> applyPlanToAllocations(
  AllocationPlan plan,
  List<StrategyAllocation> current,
) {
  final byId = {for (final a in current) a.strategyId: a};
  final result = <StrategyAllocation>[...current];

  for (final planned in plan.allocations) {
    if (planned.strategyId == dongpaV2StrategyId) continue;

    final existing = byId[planned.strategyId];
    if (existing == null) {
      final added = StrategyAllocation(
        strategyId: planned.strategyId,
        enabled: false,
        maxNotional: planned.targetNotional,
        maxSingleOrderNotional: planned.targetNotional / 10,
        notes: const ['bigloop allocation'],
      );
      byId[planned.strategyId] = added;
      result.add(added);
      continue;
    }

    final updated = existing.copyWith(
      maxNotional: planned.targetNotional,
      maxSingleOrderNotional: planned.targetNotional / 10,
    );
    byId[planned.strategyId] = updated;
    final index = result.indexWhere((a) => a.strategyId == planned.strategyId);
    result[index] = updated;
  }

  return result;
}
