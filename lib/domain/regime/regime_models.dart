/// 큰 루프(거시·종목지표 → 동파 파라미터 조정 제안)의 결정론 도메인 모델.
///
/// 거시·종목 지표 상태를 가중치 테이블로 stance/weight화해 강세/약세 논거를
/// 순수 함수로 대조한다.
///
/// 이 파일은 순수 데이터 모델만 담는다. 매핑 규칙은 [RegimePolicy], 평가 로직은
/// regime_bridge.dart, 승인 게이트는 risk_gate.dart 참조.
library;

/// 강세/약세/중립 논거의 방향.
enum RegimeStance { bull, bear, neutral }

/// 거시·종목 종합 레짐 5단계. riskOff(가장 방어적) → riskOn(가장 공격적).
enum RegimeLevel { riskOff, defensive, neutral, constructive, riskOn }

/// 강세/약세 논거 1건. 거시 지표 1종 또는 종목 지표 1종이 하나의 증거가 된다.
class RegimeEvidence {
  const RegimeEvidence({
    required this.sourceId,
    required this.stance,
    required this.weight,
    required this.rationale,
  });

  /// 출처 식별자. ex) 'macro.growthCycle', 'indicator.trendTemplate'
  final String sourceId;

  /// 이 증거가 지지하는 방향.
  final RegimeStance stance;

  /// 0..1 신뢰도 가중. bullScore/bearScore 가중합에 그대로 사용된다.
  final double weight;

  /// UI 표시용 근거 문구 (거시/지표 탭 라벨 재사용).
  final String rationale;

  Map<String, dynamic> toJson() => {
    'source_id': sourceId,
    'stance': stance.name,
    'weight': weight,
    'rationale': rationale,
  };

  factory RegimeEvidence.fromJson(Map<String, dynamic> j) => RegimeEvidence(
    sourceId: j['source_id'] as String? ?? '',
    stance: _stanceByName(j['stance'] as String?),
    weight: (j['weight'] as num?)?.toDouble() ?? 0.0,
    rationale: j['rationale'] as String? ?? '',
  );
}

/// 논거 대치 결과(합의). 감사로그·UI 드릴다운의 단일 진실 소스.
class RegimeDecision {
  RegimeDecision({
    required this.level,
    required this.bullScore,
    required this.bearScore,
    required List<RegimeEvidence> topBull,
    required List<RegimeEvidence> topBear,
    required this.asOf,
    required this.dataAsOf,
  }) : topBull = List.unmodifiable(topBull),
       topBear = List.unmodifiable(topBear);

  final RegimeLevel level;
  final double bullScore;
  final double bearScore;

  /// 각 방향 상위 3건 (UI 드릴다운용).
  final List<RegimeEvidence> topBull;
  final List<RegimeEvidence> topBear;

  /// 평가를 수행한 시점.
  final DateTime asOf;

  /// 룩어헤드 방지: 사용한 데이터의 최신 시점. [asOf]보다 미래일 수 없다.
  final DateTime dataAsOf;

  /// netScore = (bull−bear)/(bull+bear), −1..1. 합이 0이면 0.
  double get netScore {
    final total = bullScore + bearScore;
    if (total <= 0) return 0.0;
    return (bullScore - bearScore) / total;
  }

  Map<String, dynamic> toJson() => {
    'level': level.name,
    'bull_score': bullScore,
    'bear_score': bearScore,
    'top_bull': topBull.map((e) => e.toJson()).toList(),
    'top_bear': topBear.map((e) => e.toJson()).toList(),
    'as_of': asOf.toIso8601String(),
    'data_as_of': dataAsOf.toIso8601String(),
  };

  factory RegimeDecision.fromJson(Map<String, dynamic> j) => RegimeDecision(
    level: _levelByName(j['level'] as String?),
    bullScore: (j['bull_score'] as num?)?.toDouble() ?? 0.0,
    bearScore: (j['bear_score'] as num?)?.toDouble() ?? 0.0,
    topBull: _evidenceList(j['top_bull']),
    topBear: _evidenceList(j['top_bear']),
    asOf: _parseTs(j['as_of']),
    dataAsOf: _parseTs(j['data_as_of']),
  );
}

/// 동파 파라미터 조정 제안. **화이트리스트 = 이 4개 필드뿐**이다.
///
/// startDate/initialCapital/수수료류는 구조적으로 조정 불가 — 이 클래스에 해당 필드가
/// 아예 없다는 사실이 곧 화이트리스트 강제다(불변조건 §6-3). [basis]는 감사로그로 직행한다.
class DongpaParamOverride {
  const DongpaParamOverride({
    this.seedSplit,
    this.aggressiveBuyRate,
    this.safeHoldDays,
    this.aggressiveHoldDays,
    required this.basis,
  });

  final int? seedSplit;
  final double? aggressiveBuyRate;
  final int? safeHoldDays;
  final int? aggressiveHoldDays;

  /// 이 제안의 근거가 된 레짐 결정.
  final RegimeDecision basis;

  /// 조정 필드가 하나도 없으면 true (변경 없음 = 적용 불필요).
  bool get isEmpty =>
      seedSplit == null &&
      aggressiveBuyRate == null &&
      safeHoldDays == null &&
      aggressiveHoldDays == null;

  Map<String, dynamic> toJson() => {
    'seed_split': seedSplit,
    'aggressive_buy_rate': aggressiveBuyRate,
    'safe_hold_days': safeHoldDays,
    'aggressive_hold_days': aggressiveHoldDays,
    'basis': basis.toJson(),
  };

  factory DongpaParamOverride.fromJson(Map<String, dynamic> j) =>
      DongpaParamOverride(
        seedSplit: (j['seed_split'] as num?)?.toInt(),
        aggressiveBuyRate: (j['aggressive_buy_rate'] as num?)?.toDouble(),
        safeHoldDays: (j['safe_hold_days'] as num?)?.toInt(),
        aggressiveHoldDays: (j['aggressive_hold_days'] as num?)?.toInt(),
        basis: RegimeDecision.fromJson(
          (j['basis'] as Map?)?.cast<String, dynamic>() ?? const {},
        ),
      );
}

RegimeStance _stanceByName(String? name) {
  if (name == null) return RegimeStance.neutral;
  for (final v in RegimeStance.values) {
    if (v.name == name) return v;
  }
  return RegimeStance.neutral;
}

RegimeLevel _levelByName(String? name) {
  if (name == null) return RegimeLevel.neutral;
  for (final v in RegimeLevel.values) {
    if (v.name == name) return v;
  }
  return RegimeLevel.neutral;
}

List<RegimeEvidence> _evidenceList(Object? raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((m) => RegimeEvidence.fromJson(m.cast<String, dynamic>()))
      .toList(growable: false);
}

DateTime _parseTs(Object? raw) {
  if (raw is String) {
    return DateTime.tryParse(raw) ?? DateTime.fromMillisecondsSinceEpoch(0);
  }
  return DateTime.fromMillisecondsSinceEpoch(0);
}
