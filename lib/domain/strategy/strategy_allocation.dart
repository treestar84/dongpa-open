import '../dongpa_v2/dongpa_v2_config.dart';

const strategyRunModes = [
  'preview_only',
  'paper_enabled',
  'mock_eligible',
  'operating',
];

class StrategyAllocation {
  const StrategyAllocation({
    required this.strategyId,
    required this.enabled,
    required this.maxNotional,
    required this.maxSingleOrderNotional,
    required this.notes,
  });

  final String strategyId;
  final bool enabled;
  final double maxNotional;
  final double maxSingleOrderNotional;
  final List<String> notes;

  factory StrategyAllocation.fromJson(Map<String, dynamic> json) {
    return StrategyAllocation(
      strategyId: json['strategy_id'] as String? ?? '',
      enabled: json['enabled'] as bool? ?? false,
      maxNotional: (json['max_notional'] as num?)?.toDouble() ?? 0,
      maxSingleOrderNotional:
          (json['max_single_order_notional'] as num?)?.toDouble() ?? 0,
      notes:
          (json['notes'] as List<dynamic>?)?.whereType<String>().toList(
            growable: false,
          ) ??
          const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'strategy_id': strategyId,
    'enabled': enabled,
    'max_notional': maxNotional,
    'max_single_order_notional': maxSingleOrderNotional,
    'notes': notes,
  };

  StrategyAllocation copyWith({
    bool? enabled,
    double? maxNotional,
    double? maxSingleOrderNotional,
  }) {
    return StrategyAllocation(
      strategyId: strategyId,
      enabled: enabled ?? this.enabled,
      maxNotional: maxNotional ?? this.maxNotional,
      maxSingleOrderNotional:
          maxSingleOrderNotional ?? this.maxSingleOrderNotional,
      notes: notes,
    );
  }
}

class StrategyRunState {
  const StrategyRunState({
    required this.strategyId,
    required this.mode,
    required this.notes,
  });

  final String strategyId;
  final String mode;
  final List<String> notes;

  factory StrategyRunState.fromJson(Map<String, dynamic> json) {
    final rawMode = json['mode'] as String? ?? 'preview_only';
    return StrategyRunState(
      strategyId: json['strategy_id'] as String? ?? '',
      mode: strategyRunModes.contains(rawMode) ? rawMode : 'preview_only',
      notes:
          (json['notes'] as List<dynamic>?)?.whereType<String>().toList(
            growable: false,
          ) ??
          const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'strategy_id': strategyId,
    'mode': mode,
    'notes': notes,
  };

  StrategyRunState copyWith({String? mode}) {
    return StrategyRunState(
      strategyId: strategyId,
      mode: mode ?? this.mode,
      notes: notes,
    );
  }
}

/// 주어진 전략의 현재 실행 모드. run states가 아직 없거나(null/빈 리스트)
/// 해당 전략이 없으면 preview_only로 fail-safe(신규 기능 off).
String strategyRunModeOf(List<StrategyRunState>? states, String strategyId) {
  if (strategyId == dongpaV2StrategyId) return 'preview_only';
  if (states == null) return 'preview_only';
  for (final s in states) {
    if (s.strategyId == strategyId) return s.mode;
  }
  return 'preview_only';
}

class FormulaRoutePolicy {
  const FormulaRoutePolicy({
    required this.enabled,
    required this.allowPaperRoute,
    required this.allowKisMockRoute,
    required this.allowLiveRoute,
    required this.blockers,
  });

  final bool enabled;
  final bool allowPaperRoute;
  final bool allowKisMockRoute;
  final bool allowLiveRoute;
  final List<String> blockers;

  factory FormulaRoutePolicy.fromJson(Map<String, dynamic> json) {
    final enabled = json['enabled'] as bool? ?? false;
    final allowPaperRoute = json['allow_paper_route'] as bool? ?? false;
    final allowKisMockRoute = json['allow_kis_mock_route'] as bool? ?? false;
    return FormulaRoutePolicy(
      enabled: enabled,
      allowPaperRoute: enabled && allowPaperRoute,
      allowKisMockRoute: enabled && allowKisMockRoute,
      allowLiveRoute: false,
      blockers:
          (json['blockers'] as List<dynamic>?)?.whereType<String>().toList(
            growable: false,
          ) ??
          (enabled ? const [] : const ['formula_route_policy_disabled']),
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'allow_paper_route': allowPaperRoute,
    'allow_kis_mock_route': allowKisMockRoute,
    'allow_live_route': false,
    'blockers': blockers,
  };

  FormulaRoutePolicy copyWith({
    bool? enabled,
    bool? allowPaperRoute,
    bool? allowKisMockRoute,
  }) {
    final nextEnabled = enabled ?? this.enabled;
    final nextPaper = nextEnabled && (allowPaperRoute ?? this.allowPaperRoute);
    final nextMock =
        nextEnabled && (allowKisMockRoute ?? this.allowKisMockRoute);
    return FormulaRoutePolicy(
      enabled: nextEnabled,
      allowPaperRoute: nextPaper,
      allowKisMockRoute: nextMock,
      allowLiveRoute: false,
      blockers: nextEnabled
          ? const []
          : const ['formula_route_policy_disabled'],
    );
  }
}

String strategyLabel(String strategyId) => switch (strategyId) {
  'dongpa_soxl' => '동파법 SOXL',
  dongpaV2StrategyId => '동파 V2 SOXL',
  'breakout_soxl' => '돌파매매 SOXL',
  'dongpa_tqqq' => '동파법 TQQQ',
  'legacy_accumulation' => '누적 매수',
  'bond_sgov' => '채권/현금 전환(SGOV)',
  'bond_ief' => '중기국채 전환(IEF)',
  'gold_gld' => '금 전환(GLD)',
  _ => strategyId,
};

String strategyRunModeLabel(String mode) => switch (mode) {
  'operating' => '동파법으로 운용중',
  'paper_enabled' => '가상 지갑 연습',
  'mock_eligible' => '모의 연동 가능',
  _ => '계획 미리보기',
};

/// V2는 별도 승인 전까지 allocation 자체도 0/disabled로 고정한다. 저장 파일을
/// 외부에서 수정하거나 이전 UI가 비정상 값을 넘겨도 주문 라우팅 조건이 열리지
/// 않는다.
StrategyAllocation enforceStrategyAllocationSafety(
  StrategyAllocation allocation,
) {
  if (allocation.strategyId != dongpaV2StrategyId) return allocation;
  return StrategyAllocation(
    strategyId: allocation.strategyId,
    enabled: false,
    maxNotional: 0,
    maxSingleOrderNotional: 0,
    notes: allocation.notes,
  );
}

/// V2 실행 모드는 저장·로드 양쪽에서 preview_only로 수렴한다.
StrategyRunState enforceStrategyRunStateSafety(StrategyRunState state) {
  if (state.strategyId != dongpaV2StrategyId) return state;
  return StrategyRunState(
    strategyId: state.strategyId,
    mode: 'preview_only',
    notes: state.notes,
  );
}
