/// 큰루프의 위험 예산과 배분 계획 데이터 모델.
/// 배분 계산은 allocation_policy.dart, 낙폭 제한은 drawdown_gate.dart에 있다.
library;

import 'drawdown_gate.dart';

/// 공격성 다이얼. **사람 전용 쓰기**(REQ-002) — 도메인·데이터 계층은 읽기 전용
/// 의존만 갖고, 쓰기 provider는 설정/운용 UI 계층에만 존재해야 한다(정적 검사 대상).
class AggressivenessDial {
  const AggressivenessDial({
    required this.value,
    required this.updatedAt,
    required this.updatedBy,
  });

  /// 0~100. 로드 시 clamp된 값만 보관한다(원본 이상치는 [parse]의
  /// [DialParseResult.wasClamped]로만 알 수 있다).
  final int value;
  final DateTime updatedAt;

  /// 쓴 주체. 로드 시 'user'가 아니면 [parse]/[fromJson]이 거부한다(REQ-002).
  final String updatedBy;

  Map<String, dynamic> toJson() => {
    'value': value,
    'updated_at': updatedAt.toIso8601String(),
    'updated_by': updatedBy,
  };

  /// REQ-001/002: value는 0~100 clamp, updatedBy가 'user'가 아니면 로드 자체를
  /// 거부(격리)한다. clamp 발생 여부는 [DialParseResult.wasClamped]로 노출된다.
  static DialParseResult parse(Map<String, dynamic> json) {
    final updatedBy = json['updated_by'] as String?;
    if (updatedBy != 'user') {
      throw FormatException(
        'AggressivenessDial.updatedBy는 "user"만 허용된다 (got: $updatedBy)',
      );
    }
    final raw = (json['value'] as num?)?.toInt() ?? 30;
    final clamped = raw.clamp(0, 100);
    return DialParseResult(
      dial: AggressivenessDial(
        value: clamped,
        updatedAt: _parseTs(json['updated_at']),
        updatedBy: updatedBy!,
      ),
      wasClamped: clamped != raw,
    );
  }

  /// [parse]의 편의 래퍼. clamp 발생 여부가 필요하면 [parse]를 직접 쓴다.
  factory AggressivenessDial.fromJson(Map<String, dynamic> json) =>
      parse(json).dial;
}

/// [AggressivenessDial.parse] 결과. clamp가 실제로 발생했는지 호출자가 알 수
/// 있게 하기 위한 값 객체.
class DialParseResult {
  const DialParseResult({required this.dial, required this.wasClamped});

  final AggressivenessDial dial;
  final bool wasClamped;
}

/// 다이얼 변경 1건의 이력(운용 탭 "최근 의사결정" 타임라인용, append-only).
/// [AggressivenessDial]은 현재값 1건만 덮어쓰므로, 언제 몇→몇으로 바꿨는지는
/// 이 레코드로 별도 보존한다.
class DialChangeRecord {
  const DialChangeRecord({
    required this.value,
    required this.previousValue,
    required this.updatedAt,
    required this.updatedBy,
  });

  final int value;
  final int previousValue;
  final DateTime updatedAt;
  final String updatedBy;

  Map<String, dynamic> toJson() => {
    'value': value,
    'previous_value': previousValue,
    'updated_at': updatedAt.toIso8601String(),
    'updated_by': updatedBy,
  };

  factory DialChangeRecord.fromJson(Map<String, dynamic> json) {
    return DialChangeRecord(
      value: (json['value'] as num).toInt(),
      previousValue: (json['previous_value'] as num).toInt(),
      updatedAt: _parseTs(json['updated_at']),
      updatedBy: json['updated_by'] as String? ?? 'user',
    );
  }
}

/// 위험 루프(risk loop) 1건의 리스크 예산. **위험 루프만** 대상이다 —
/// bond_sgov는 예산이 아니라 잔여+플로어로 결정된다(§5.2, REQ-003).
class RiskBudget {
  const RiskBudget({
    required this.strategyId,
    required this.budget,
    this.tiltEnabled = false,
  });

  final String strategyId;
  final double budget;
  final bool tiltEnabled;

  Map<String, dynamic> toJson() => {
    'strategy_id': strategyId,
    'budget': budget,
    'tilt_enabled': tiltEnabled,
  };

  factory RiskBudget.fromJson(Map<String, dynamic> json) => RiskBudget(
    strategyId: json['strategy_id'] as String? ?? '',
    budget: (json['budget'] as num?)?.toDouble() ?? 0.0,
    tiltEnabled: json['tilt_enabled'] as bool? ?? false,
  );
}

/// AllocationPlan의 승인 상태.
enum AllocationVerdict { proposed, approved, rejected, expired }

/// 개별 전략 배분에 대한 제안 액션.
enum AllocationAction { increase, decrease, hold, enroll, retire }

/// 전략 1건에 대한 배분 제안 라인(§4).
class PlannedAllocation {
  const PlannedAllocation({
    required this.strategyId,
    required this.targetWeight,
    required this.targetNotional,
    required this.currentNotional,
    required this.withinBand,
    required this.action,
  });

  final String strategyId;
  final double targetWeight;
  final double targetNotional;
  final double currentNotional;

  /// |targetWeight − currentWeight| ≤ 0.05 이면 true(§5.4).
  final bool withinBand;
  final AllocationAction action;

  Map<String, dynamic> toJson() => {
    'strategy_id': strategyId,
    'target_weight': targetWeight,
    'target_notional': targetNotional,
    'current_notional': currentNotional,
    'within_band': withinBand,
    'action': action.name,
  };

  factory PlannedAllocation.fromJson(Map<String, dynamic> json) =>
      PlannedAllocation(
        strategyId: json['strategy_id'] as String? ?? '',
        targetWeight: (json['target_weight'] as num?)?.toDouble() ?? 0.0,
        targetNotional: (json['target_notional'] as num?)?.toDouble() ?? 0.0,
        currentNotional: (json['current_notional'] as num?)?.toDouble() ?? 0.0,
        withinBand: json['within_band'] as bool? ?? false,
        action: _actionByName(json['action'] as String?),
      );
}

/// 다이얼·예산·시장 상태로부터 산출된 배분 제안 1건(§4·§8). computeAllocationPlan의
/// 순수 출력이며, 승인 여부는 [verdict]/[decidedAt]에만 반영된다(도메인은 저장 안 함).
class AllocationPlan {
  AllocationPlan({
    required this.planId,
    required this.asOf,
    required this.dialValue,
    required this.sigmaTarget,
    required this.drawdownFactor,
    required this.totalCapital,
    required List<PlannedAllocation> allocations,
    required List<String> rationale,
    Map<String, double> instrumentWeights = const {},
    this.archivedMarketDecision,
    required this.verdict,
    this.decidedAt,
    required this.inputsHash,
  }) : allocations = List.unmodifiable(allocations),
       rationale = List.unmodifiable(rationale),
       instrumentWeights = Map.unmodifiable(instrumentWeights);

  final String planId;
  final DateTime asOf;
  final int dialValue;
  final double sigmaTarget;
  final double drawdownFactor;

  /// 계좌 총자산 스냅샷(계산 시점 고정, §8.3).
  final double totalCapital;
  final List<PlannedAllocation> allocations;

  /// 사람이 읽는 한국어 근거 문장 목록.
  final List<String> rationale;
  final Map<String, double> instrumentWeights;
  final String? archivedMarketDecision;
  final AllocationVerdict verdict;
  final DateTime? decidedAt;

  /// 입력 전체의 canonical JSON sha256. 같은 입력 → 같은 값(REQ-004 결정론).
  final String inputsHash;

  Map<String, dynamic> toJson() => {
    'plan_id': planId,
    'as_of': asOf.toIso8601String(),
    'dial_value': dialValue,
    'sigma_target': sigmaTarget,
    'drawdown_factor': drawdownFactor,
    'total_capital': totalCapital,
    'allocations': allocations.map((a) => a.toJson()).toList(),
    'rationale': rationale,
    if (instrumentWeights.isNotEmpty) 'instrument_weights': instrumentWeights,
    if (archivedMarketDecision != null)
      'market_decision_json': archivedMarketDecision,
    'verdict': verdict.name,
    'decided_at': decidedAt?.toIso8601String(),
    'inputs_hash': inputsHash,
  };

  factory AllocationPlan.fromJson(Map<String, dynamic> json) => AllocationPlan(
    planId: json['plan_id'] as String? ?? '',
    asOf: _parseTs(json['as_of']),
    dialValue: (json['dial_value'] as num?)?.toInt() ?? 0,
    sigmaTarget: (json['sigma_target'] as num?)?.toDouble() ?? 0.0,
    drawdownFactor: (json['drawdown_factor'] as num?)?.toDouble() ?? 0.25,
    totalCapital: (json['total_capital'] as num?)?.toDouble() ?? 0.0,
    allocations: _allocationList(json['allocations']),
    rationale: _stringList(json['rationale']),
    archivedMarketDecision: json['market_decision_json'] as String?,
    instrumentWeights:
        (json['instrument_weights'] as Map<String, dynamic>? ?? {}).map(
          (id, weight) => MapEntry(id, (weight as num).toDouble()),
        ),
    verdict: _verdictByName(json['verdict'] as String?),
    decidedAt: json['decided_at'] == null ? null : _parseTs(json['decided_at']),
    inputsHash: json['inputs_hash'] as String? ?? '',
  );

  /// [verdict]/[decidedAt]만 바꾼 사본(그 외 필드는 그대로) — 순수 함수인
  /// plan_lifecycle.dart의 markDecided에서 사용한다.
  AllocationPlan copyWith({AllocationVerdict? verdict, DateTime? decidedAt}) =>
      AllocationPlan(
        planId: planId,
        asOf: asOf,
        dialValue: dialValue,
        sigmaTarget: sigmaTarget,
        drawdownFactor: drawdownFactor,
        totalCapital: totalCapital,
        allocations: allocations,
        rationale: rationale,
        instrumentWeights: instrumentWeights,
        archivedMarketDecision: archivedMarketDecision,
        verdict: verdict ?? this.verdict,
        decidedAt: decidedAt ?? this.decidedAt,
        inputsHash: inputsHash,
      );
}

/// 전략별 성과 이력·틸트 배수(§11, REQ-080~084). 저장은 호출자(store) 몫이다.
class StrategyPerformanceStats {
  const StrategyPerformanceStats({
    required this.strategyId,
    this.dailyReturns = const [],
    this.tiltMultiplier = 1.0,
    this.lastRecordedDate,
  });

  final String strategyId;

  /// rolling 90일 창(performance_stats.dart의 [appendDailyReturn] 규칙을 따름).
  final List<double> dailyReturns;

  /// 마지막으로 평활된 틸트 배수(REQ-082 기본값 1.0 = 중립).
  final double tiltMultiplier;

  /// 같은 운영일 중복 기록을 막기 위한 마지막 기록 날짜(연·월·일만 의미).
  final DateTime? lastRecordedDate;

  Map<String, dynamic> toJson() => {
    'strategy_id': strategyId,
    'daily_returns': dailyReturns,
    'tilt_multiplier': tiltMultiplier,
    'last_recorded_date': lastRecordedDate?.toIso8601String(),
  };

  factory StrategyPerformanceStats.fromJson(Map<String, dynamic> json) =>
      StrategyPerformanceStats(
        strategyId: json['strategy_id'] as String? ?? '',
        dailyReturns:
            (json['daily_returns'] as List?)
                ?.whereType<num>()
                .map((n) => n.toDouble())
                .toList(growable: false) ??
            const [],
        tiltMultiplier: (json['tilt_multiplier'] as num?)?.toDouble() ?? 1.0,
        lastRecordedDate: json['last_recorded_date'] == null
            ? null
            : DateTime.tryParse(json['last_recorded_date'] as String),
      );

  StrategyPerformanceStats copyWith({
    List<double>? dailyReturns,
    double? tiltMultiplier,
    DateTime? lastRecordedDate,
  }) => StrategyPerformanceStats(
    strategyId: strategyId,
    dailyReturns: dailyReturns ?? this.dailyReturns,
    tiltMultiplier: tiltMultiplier ?? this.tiltMultiplier,
    lastRecordedDate: lastRecordedDate ?? this.lastRecordedDate,
  );
}

/// DrawdownGate 상태 + "마지막 적용 날짜" 보관 래퍼(§16 P3 실계좌 연동).
/// [DrawdownGateState] 자체는 건드리지 않고 [advanceOncePerDay]가 필요로 하는
/// [lastAdvancedDate]만 나란히 보관한다.
class DrawdownGateRecord {
  const DrawdownGateRecord({required this.state, this.lastAdvancedDate});

  final DrawdownGateState state;
  final DateTime? lastAdvancedDate;

  Map<String, dynamic> toJson() => {
    'state': state.toJson(),
    'last_advanced_date': lastAdvancedDate?.toIso8601String(),
  };

  /// [json]이 레거시 평면 포맷(사전 P3 `bigloop_drawdown_state.json` — `level`
  /// 등을 최상위에 직접 가짐)이면 [lastAdvancedDate] 없이 상태만 감싸 이관한다.
  factory DrawdownGateRecord.fromJson(Map<String, dynamic> json) {
    final rawState = json['state'];
    if (rawState is Map) {
      final rawDate = json['last_advanced_date'];
      DateTime? date;
      if (rawDate != null) {
        if (rawDate is! String ||
            rawDate.length < 10 ||
            DateTime.tryParse(rawDate) == null) {
          throw const FormatException('낙폭 관측 날짜가 손상되었습니다.');
        }
        // This is an operating DATE, not a UTC instant. Preserve the written
        // ET date even when its offset crosses midnight UTC (including DST).
        final prefix = rawDate.substring(0, 10);
        date = DateTime.tryParse(prefix);
        if (date == null || date.toIso8601String().substring(0, 10) != prefix) {
          throw const FormatException('낙폭 관측 날짜가 손상되었습니다.');
        }
      }
      return DrawdownGateRecord(
        state: DrawdownGateState.fromJson(rawState.cast<String, dynamic>()),
        lastAdvancedDate: date,
      );
    }
    return DrawdownGateRecord(state: DrawdownGateState.fromJson(json));
  }
}

AllocationAction _actionByName(String? name) {
  if (name == null) return AllocationAction.hold;
  for (final v in AllocationAction.values) {
    if (v.name == name) return v;
  }
  return AllocationAction.hold;
}

AllocationVerdict _verdictByName(String? name) {
  if (name == null) return AllocationVerdict.proposed;
  for (final v in AllocationVerdict.values) {
    if (v.name == name) return v;
  }
  return AllocationVerdict.proposed;
}

List<PlannedAllocation> _allocationList(Object? raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((m) => PlannedAllocation.fromJson(m.cast<String, dynamic>()))
      .toList(growable: false);
}

List<String> _stringList(Object? raw) {
  if (raw is! List) return const [];
  return raw.whereType<String>().toList(growable: false);
}

DateTime _parseTs(Object? raw) {
  if (raw is String) {
    return DateTime.tryParse(raw) ?? DateTime.fromMillisecondsSinceEpoch(0);
  }
  return DateTime.fromMillisecondsSinceEpoch(0);
}
