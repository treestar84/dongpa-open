import '../bigloop/bigloop_store.dart';
import '../policy/account_policy_documents.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';
import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../domain/strategy/kis_self_trade_guard.dart';
import '../../domain/strategy/strategy_allocation.dart';

export '../../domain/strategy/kis_self_trade_guard.dart'
    show KisSelfTradeGuardSettings;
export '../../domain/strategy/strategy_allocation.dart';

/// [brokerScope]는 BrokerId.storageKey('kis' | 'kiwoom')다. 기본값(null)은
/// 기존 KIS 파일을 그대로 사용해 리팩터 이전 데이터를 100% 보존한다 — 계좌
/// 전환 시 [dongpaProvider]가 selectedBrokerProvider를 관찰해 새 스코프의
/// 인스턴스를 만들어 넘긴다.
class StrategySettingsStore {
  const StrategySettingsStore({this.brokerScope, this.documents});

  final AccountPolicyDocuments? documents;

  final String? brokerScope;

  Future<List<StrategyAllocation>> loadAllocations({
    required double totalCapital,
  }) async {
    final path = await AppPaths.strategyAllocationsFile(
      brokerScope: brokerScope,
    );
    final policyAllocations = await BigLoopStore(
      brokerScope: brokerScope,
      documents: documents,
    ).loadPolicyAllocations();
    if (policyAllocations != null) {
      final merged = _mergeAllocations(policyAllocations, totalCapital);
      if (await documents?.isScoped ?? false) {
        final saved = policyAllocations.map((a) => a.strategyId).toSet();
        return [
          for (final a in merged)
            saved.contains(a.strategyId)
                ? a
                : StrategyAllocation(
                    strategyId: a.strategyId,
                    enabled: false,
                    maxNotional: 0,
                    maxSingleOrderNotional: 0,
                    notes: const ['이 계좌의 배분을 확인하고 저장하세요.'],
                  ),
        ];
      }
      return merged;
    }
    final raw = await JsonStore.readList(path);
    if (raw == null) return defaultAllocations(totalCapital);
    final loaded = raw
        .whereType<Map<String, dynamic>>()
        .map(StrategyAllocation.fromJson)
        .where((item) => item.strategyId.isNotEmpty)
        .toList(growable: false);
    return _mergeAllocations(loaded, totalCapital);
  }

  Future<void> saveAllocations(List<StrategyAllocation> allocations) =>
      BigLoopStore(
        brokerScope: brokerScope,
        documents: documents,
      ).savePolicyAllocations(allocations);

  Future<List<StrategyRunState>> loadRunStates() async {
    final path = await AppPaths.strategyRunStatesFile(brokerScope: brokerScope);
    final scoped = await documents?.isScoped ?? false;
    final raw = scoped
        ? ((await documents!.read('run_states'))?['states'] as List?)
        : await JsonStore.readListStrict(path);
    if (raw == null) return defaultRunStates();
    final ids = <String>{};
    if (raw.any(
      (r) =>
          r is! Map<String, dynamic> ||
          r['strategy_id'] is! String ||
          (r['strategy_id'] as String).isEmpty ||
          !ids.add(r['strategy_id']) ||
          !strategyRunModes.contains(r['mode']),
    )) {
      throw const FormatException('운용 모드 설정이 손상되었습니다.');
    }
    final loaded = raw
        .whereType<Map<String, dynamic>>()
        .map(StrategyRunState.fromJson)
        .where((item) => item.strategyId.isNotEmpty)
        .toList(growable: false);
    return _mergeRunStates(loaded);
  }

  Future<void> saveRunStates(List<StrategyRunState> states) async {
    final ids = <String>{};
    if (states.any(
      (s) =>
          s.strategyId.isEmpty ||
          !ids.add(s.strategyId) ||
          !strategyRunModes.contains(s.mode),
    )) {
      throw const FormatException('중복 또는 손상된 운용 모드를 저장할 수 없습니다.');
    }
    final path = await AppPaths.strategyRunStatesFile(brokerScope: brokerScope);
    if (await documents?.isScoped ?? false) {
      await documents!.write('run_states', {
        'states': states
            .map(enforceStrategyRunStateSafety)
            .map((s) => s.toJson())
            .toList(),
      });
      return;
    }
    await JsonStore.write(
      path,
      states
          .map(enforceStrategyRunStateSafety)
          .map((item) => item.toJson())
          .toList(),
    );
  }

  Future<FormulaRoutePolicy> loadFormulaRoutePolicy() async {
    final path = await AppPaths.formulaRoutePolicyFile(
      brokerScope: brokerScope,
    );
    final raw = await JsonStore.read(path);
    if (raw == null) return defaultFormulaRoutePolicy();
    return FormulaRoutePolicy.fromJson(raw);
  }

  Future<void> saveFormulaRoutePolicy(FormulaRoutePolicy policy) async {
    final path = await AppPaths.formulaRoutePolicyFile(
      brokerScope: brokerScope,
    );
    await JsonStore.write(path, policy.toJson());
  }

  /// 자전가드 설정(ADR-0008). 파일 없음·손상 JSON은 기본값(전부 OFF)으로
  /// fail-closed — [JsonStore.read]가 손상본을 격리하고 null을 반환한다.
  Future<KisSelfTradeGuardSettings> loadKisSelfTradeGuard() async {
    final path = await AppPaths.kisSelfTradeGuardFile(brokerScope: brokerScope);
    final raw = await JsonStore.read(path);
    if (raw == null) return KisSelfTradeGuardSettings.defaults;
    return KisSelfTradeGuardSettings.fromJson(raw);
  }

  Future<void> saveKisSelfTradeGuard(KisSelfTradeGuardSettings settings) async {
    final path = await AppPaths.kisSelfTradeGuardFile(brokerScope: brokerScope);
    await JsonStore.write(path, settings.toJson());
  }
}

List<StrategyAllocation> defaultAllocations(double totalCapital) => [
  StrategyAllocation(
    strategyId: 'dongpa_soxl',
    enabled: true,
    maxNotional: totalCapital,
    maxSingleOrderNotional: totalCapital / 10,
    notes: const ['실전 주문은 별도 확인이 필요합니다.'],
  ),
  const StrategyAllocation(
    strategyId: dongpaV2StrategyId,
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: ['계산 결과만 볼 수 있습니다.'],
  ),
  const StrategyAllocation(
    strategyId: 'breakout_soxl',
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: ['돌파 신호를 먼저 검토하세요.'],
  ),
  const StrategyAllocation(
    strategyId: 'dongpa_tqqq',
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: ['TQQQ 분할매수 한도'],
  ),
  const StrategyAllocation(
    strategyId: 'legacy_accumulation',
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: ['운용 대상에서 제외된 전략입니다.'],
  ),
  const StrategyAllocation(
    strategyId: 'bond_sgov',
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: ['단기 국채를 현금성 자산으로 봅니다.'],
  ),
  const StrategyAllocation(
    strategyId: 'bond_ief',
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: ['중기 국채 ETF 한도'],
  ),
  const StrategyAllocation(
    strategyId: 'gold_gld',
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: ['금 ETF 한도'],
  ),
];

List<StrategyRunState> defaultRunStates() => const [
  StrategyRunState(
    strategyId: 'dongpa_soxl',
    mode: 'preview_only',
    notes: ['자금 배정과 실행 모드는 따로 저장합니다.'],
  ),
  StrategyRunState(
    strategyId: dongpaV2StrategyId,
    mode: 'preview_only',
    notes: ['계획과 주문 후보만 표시됩니다.'],
  ),
  StrategyRunState(
    strategyId: 'breakout_soxl',
    mode: 'preview_only',
    notes: ['돌파매매 계획 검토용'],
  ),
  StrategyRunState(
    strategyId: 'dongpa_tqqq',
    mode: 'preview_only',
    notes: ['TQQQ 분할매수 계획 검토용'],
  ),
  StrategyRunState(
    strategyId: 'legacy_accumulation',
    mode: 'preview_only',
    notes: ['운용 대상에서 제외된 전략입니다.'],
  ),
  StrategyRunState(
    strategyId: 'bond_sgov',
    mode: 'preview_only',
    notes: ['단기 국채 전환 계획 검토용'],
  ),
  StrategyRunState(
    strategyId: 'bond_ief',
    mode: 'preview_only',
    notes: ['중기 국채 전환 계획 검토용'],
  ),
  StrategyRunState(
    strategyId: 'gold_gld',
    mode: 'preview_only',
    notes: ['금 전환 계획 검토용'],
  ),
];

FormulaRoutePolicy defaultFormulaRoutePolicy() => const FormulaRoutePolicy(
  enabled: false,
  allowPaperRoute: false,
  allowKisMockRoute: false,
  allowLiveRoute: false,
  blockers: ['formula_route_policy_disabled'],
);

List<StrategyAllocation> _mergeAllocations(
  List<StrategyAllocation> loaded,
  double totalCapital,
) {
  final byId = {for (final item in loaded) item.strategyId: item};
  return [
    for (final fallback in defaultAllocations(totalCapital))
      enforceStrategyAllocationSafety(byId[fallback.strategyId] ?? fallback),
  ];
}

List<StrategyRunState> _mergeRunStates(List<StrategyRunState> loaded) {
  final byId = {for (final item in loaded) item.strategyId: item};
  return [
    for (final fallback in defaultRunStates())
      enforceStrategyRunStateSafety(byId[fallback.strategyId] ?? fallback),
  ];
}
