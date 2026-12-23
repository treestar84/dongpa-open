import '../dongpa/dongpa_config.dart';
import '../indicators/indicator_models.dart';
import '../macro/macro_models.dart';
import 'regime_models.dart';

/// 거시·종목 지표를 stance/weight로 변환하고 레짐 레벨·조정 제안을 산출하는
/// 매핑 정책. 전부 결정론적(사용자 편집 가능, JSON 저장). 기본값은 전부 disabled.
///
/// 가중 배수(지표별)와 레벨 경계·제안 배수는 인스턴스 필드로 조정 가능하고,
/// state→stance·state→기본가중 테이블은 구조적 규칙이라 static 상수로 고정한다.
class RegimePolicy {
  const RegimePolicy({
    this.enabled = false,
    this.confirmDays = 3,
    this.macroIndicatorWeights = const {},
    this.indicatorFamilyWeights = const {},
    this.riskOnThreshold = 0.5,
    this.constructiveThreshold = 0.2,
    this.defensiveThreshold = -0.2,
    this.riskOffThreshold = -0.5,
    this.seedSplitDeltaRiskOff = 1,
    this.seedSplitDeltaDefensive = 1,
    this.buyRateMultiplierRiskOff = 0.8,
    this.buyRateMultiplierRiskOn = 1.1,
    this.holdDaysMultiplierRiskOff = 0.7,
  });

  /// 큰 루프 제안 활성 여부. false면 [proposal]은 항상 null (report도 안 함).
  final bool enabled;

  /// 히스테리시스: 새 레벨이 연속 며칠 유지돼야 확정되는지.
  final int confirmDays;

  /// 지표별(거시) 가중 배수 override. 없으면 [defaultMacroIndicatorWeights].
  final Map<MacroIndicatorId, double> macroIndicatorWeights;

  /// 지표별(종목) 가중 배수 override. 없으면 [defaultIndicatorFamilyWeights].
  final Map<IndicatorFamily, double> indicatorFamilyWeights;

  // netScore(−1..1) 5단계 경계.
  final double riskOnThreshold;
  final double constructiveThreshold;
  final double defensiveThreshold;
  final double riskOffThreshold;

  // 레벨→제안 조정폭.
  final int seedSplitDeltaRiskOff;
  final int seedSplitDeltaDefensive;
  final double buyRateMultiplierRiskOff;
  final double buyRateMultiplierRiskOn;
  final double holdDaysMultiplierRiskOff;

  // clamp 범위 (불변조건 §6-3: override 화이트리스트 + 허용범위 강제).
  static const int seedSplitMin = 3;
  static const int seedSplitMax = 12;
  static const double buyRateMin = 0.01;
  static const double buyRateMax = 0.10;
  static const int holdDaysMin = 3;
  static const int holdDaysMax = 60;

  factory RegimePolicy.defaults() => const RegimePolicy();

  RegimePolicy copyWith({
    bool? enabled,
    int? confirmDays,
    Map<MacroIndicatorId, double>? macroIndicatorWeights,
    Map<IndicatorFamily, double>? indicatorFamilyWeights,
    double? riskOnThreshold,
    double? constructiveThreshold,
    double? defensiveThreshold,
    double? riskOffThreshold,
    int? seedSplitDeltaRiskOff,
    int? seedSplitDeltaDefensive,
    double? buyRateMultiplierRiskOff,
    double? buyRateMultiplierRiskOn,
    double? holdDaysMultiplierRiskOff,
  }) => RegimePolicy(
    enabled: enabled ?? this.enabled,
    confirmDays: confirmDays ?? this.confirmDays,
    macroIndicatorWeights: macroIndicatorWeights ?? this.macroIndicatorWeights,
    indicatorFamilyWeights:
        indicatorFamilyWeights ?? this.indicatorFamilyWeights,
    riskOnThreshold: riskOnThreshold ?? this.riskOnThreshold,
    constructiveThreshold: constructiveThreshold ?? this.constructiveThreshold,
    defensiveThreshold: defensiveThreshold ?? this.defensiveThreshold,
    riskOffThreshold: riskOffThreshold ?? this.riskOffThreshold,
    seedSplitDeltaRiskOff:
        seedSplitDeltaRiskOff ?? this.seedSplitDeltaRiskOff,
    seedSplitDeltaDefensive:
        seedSplitDeltaDefensive ?? this.seedSplitDeltaDefensive,
    buyRateMultiplierRiskOff:
        buyRateMultiplierRiskOff ?? this.buyRateMultiplierRiskOff,
    buyRateMultiplierRiskOn:
        buyRateMultiplierRiskOn ?? this.buyRateMultiplierRiskOn,
    holdDaysMultiplierRiskOff:
        holdDaysMultiplierRiskOff ?? this.holdDaysMultiplierRiskOff,
  );

  // --- 거시 지표 매핑 (구조적 규칙, static) ---

  /// MacroSignalState 7단계 → stance.
  /// verySupportive/supportive→bull, stable/neutral→neutral, caution/risk/stress→bear.
  static RegimeStance macroStance(MacroSignalState s) => switch (s) {
    MacroSignalState.verySupportive || MacroSignalState.supportive =>
      RegimeStance.bull,
    MacroSignalState.stable || MacroSignalState.neutral => RegimeStance.neutral,
    MacroSignalState.caution ||
    MacroSignalState.risk ||
    MacroSignalState.stress => RegimeStance.bear,
  };

  /// 상태 강도별 기본 가중(0..1).
  static double macroBaseWeight(MacroSignalState s) => switch (s) {
    MacroSignalState.verySupportive => 1.0,
    MacroSignalState.supportive => 0.7,
    MacroSignalState.stable => 0.3,
    MacroSignalState.neutral => 0.2,
    MacroSignalState.caution => 0.5,
    MacroSignalState.risk => 0.8,
    MacroSignalState.stress => 1.0,
  };

  /// 지표별 신뢰도 배수 기본 테이블. 성장/금융환경/변동성/브레드스를 우대.
  static const Map<MacroIndicatorId, double> defaultMacroIndicatorWeights = {
    MacroIndicatorId.financialConditions: 1.2,
    MacroIndicatorId.creditRisk: 1.1,
    MacroIndicatorId.yieldCurve: 1.0,
    MacroIndicatorId.realYield: 0.9,
    MacroIndicatorId.inflationExpectations: 0.9,
    MacroIndicatorId.volatility: 1.1,
    MacroIndicatorId.fedLiquidity: 1.0,
    MacroIndicatorId.growthCycle: 1.3,
    MacroIndicatorId.dollarPressure: 0.8,
    MacroIndicatorId.marketBreadth: 1.1,
    MacroIndicatorId.economicCalendarRisk: 0.6,
    MacroIndicatorId.putCallRatio: 0.8,
    MacroIndicatorId.consumerExpectationStress: 0.8,
    MacroIndicatorId.sectorRelativeStrength: 0.9,
  };

  double macroWeight(MacroIndicatorId id, MacroSignalState state) {
    final base = macroBaseWeight(state);
    final mult =
        macroIndicatorWeights[id] ?? defaultMacroIndicatorWeights[id] ?? 1.0;
    return (base * mult).clamp(0.0, 1.0);
  }

  // --- 종목 지표 매핑 (구조적 규칙, static) ---

  /// IndicatorSignalState → stance.
  /// strongBuy/buy→bull, healthy/neutral→neutral, caution/danger/avoid→bear.
  static RegimeStance indicatorStance(IndicatorSignalState s) => switch (s) {
    IndicatorSignalState.strongBuy || IndicatorSignalState.buy =>
      RegimeStance.bull,
    IndicatorSignalState.healthy || IndicatorSignalState.neutral =>
      RegimeStance.neutral,
    IndicatorSignalState.caution ||
    IndicatorSignalState.danger ||
    IndicatorSignalState.avoid => RegimeStance.bear,
  };

  static double indicatorBaseWeight(IndicatorSignalState s) => switch (s) {
    IndicatorSignalState.strongBuy => 1.0,
    IndicatorSignalState.buy => 0.7,
    IndicatorSignalState.healthy => 0.3,
    IndicatorSignalState.neutral => 0.2,
    IndicatorSignalState.caution => 0.5,
    IndicatorSignalState.danger => 0.8,
    IndicatorSignalState.avoid => 1.0,
  };

  /// 대표 추세 지표(Trend Template/Mansfield RS/SuperTrend)를 우대하고,
  /// 오실레이터(RSI/BB)류는 낮춘다.
  static const Map<IndicatorFamily, double> defaultIndicatorFamilyWeights = {
    IndicatorFamily.trendTemplate: 1.5,
    IndicatorFamily.mansfieldRelativeStrength: 1.3,
    IndicatorFamily.superTrend: 1.2,
    IndicatorFamily.relativeStrength: 1.0,
    IndicatorFamily.macd: 1.0,
    IndicatorFamily.squeezeMomentum: 1.0,
    IndicatorFamily.ichimokuCloud: 1.0,
    IndicatorFamily.adxDmi: 0.8,
    IndicatorFamily.smartMoneyConcept: 0.8,
    IndicatorFamily.overlays: 0.8,
    IndicatorFamily.anchoredVwap: 0.8,
    IndicatorFamily.trendlineBreaks: 0.8,
    IndicatorFamily.onBalanceVolume: 0.6,
    IndicatorFamily.volumeProfile: 0.6,
    IndicatorFamily.bollingerBands: 0.5,
    IndicatorFamily.rsiStochRsi: 0.5,
  };

  double indicatorWeight(IndicatorFamily family, IndicatorSignalState state) {
    final base = indicatorBaseWeight(state);
    final mult =
        indicatorFamilyWeights[family] ??
        defaultIndicatorFamilyWeights[family] ??
        1.0;
    return (base * mult).clamp(0.0, 1.0);
  }

  // --- 레벨 경계 + 히스테리시스 ---

  /// netScore(−1..1)로부터 원시 레벨.
  RegimeLevel levelForNetScore(double net) {
    if (net >= riskOnThreshold) return RegimeLevel.riskOn;
    if (net >= constructiveThreshold) return RegimeLevel.constructive;
    if (net > defensiveThreshold) return RegimeLevel.neutral;
    if (net > riskOffThreshold) return RegimeLevel.defensive;
    return RegimeLevel.riskOff;
  }

  /// 일자별 원시(raw) 레벨 이력(과거→현재 오름차순)으로부터 현재 확정 레벨을
  /// 재생한다. 비어 있으면 null. 첫 관측일은 즉시 확정(부트스트랩)하고, 이후에는
  /// 직전 확정과 다른 raw가 [confirmDays] 연속 유지될 때만 확정을 전환한다 —
  /// [resolveLevel]의 히스테리시스 규율을 이력 전체에 적용한 결과다.
  RegimeLevel? confirmedLevelFor(List<RegimeLevel> rawByDayAscending) {
    RegimeLevel? confirmed;
    RegimeLevel? runLevel;
    var runLength = 0;
    for (final raw in rawByDayAscending) {
      if (raw == runLevel) {
        runLength++;
      } else {
        runLevel = raw;
        runLength = 1;
      }
      if (confirmed == null) {
        confirmed = raw;
      } else if (raw != confirmed && runLength >= confirmDays) {
        confirmed = raw;
      }
    }
    return confirmed;
  }

  /// 히스테리시스 적용. [consecutiveDays]는 직전까지 [raw]가 (직전 확정과 다른 채로)
  /// 연속 유지된 일수. 오늘을 포함하면 confirmDays 도달 시 [raw]로 확정한다.
  RegimeLevel resolveLevel({
    required RegimeLevel raw,
    RegimeLevel? previousConfirmed,
    required int consecutiveDays,
  }) {
    if (previousConfirmed == null) return raw;
    if (raw == previousConfirmed) return previousConfirmed;
    if (consecutiveDays + 1 >= confirmDays) return raw;
    return previousConfirmed;
  }

  // --- 레벨 → override 제안 ---

  /// 레벨→조정 제안. 변경 없으면(neutral/constructive 등) null.
  /// riskOff의 seedSplit+1은 RiskGate의 주당 1스텝 스로틀과 정합하도록 맞춘 값이다
  /// (과거 +2는 게이트에서 항상 seed_split_step 위반으로 거부됐다 — H3 수정).
  DongpaParamOverride? proposal(RegimeDecision d, DongpaConfig base) {
    if (!enabled) return null;

    int? seedSplit;
    double? aggressiveBuyRate;
    int? safeHoldDays;
    int? aggressiveHoldDays;

    switch (d.level) {
      case RegimeLevel.riskOff:
        seedSplit = _clampSeedSplit(base.seedSplit + seedSplitDeltaRiskOff);
        aggressiveBuyRate = _clampBuyRate(
          base.aggressiveBuyRate * buyRateMultiplierRiskOff,
        );
        safeHoldDays = _clampHoldDays(
          (base.safeHoldDays * holdDaysMultiplierRiskOff).round(),
        );
        aggressiveHoldDays = _clampHoldDays(
          (base.aggressiveHoldDays * holdDaysMultiplierRiskOff).round(),
        );
      case RegimeLevel.defensive:
        seedSplit = _clampSeedSplit(base.seedSplit + seedSplitDeltaDefensive);
      case RegimeLevel.neutral:
      case RegimeLevel.constructive:
        break;
      case RegimeLevel.riskOn:
        aggressiveBuyRate = _clampBuyRate(
          base.aggressiveBuyRate * buyRateMultiplierRiskOn,
        );
    }

    // 기준값과 동일한 필드는 조정이 아니므로 제거.
    if (seedSplit == base.seedSplit) seedSplit = null;
    if (aggressiveBuyRate != null &&
        (aggressiveBuyRate - base.aggressiveBuyRate).abs() < 1e-9) {
      aggressiveBuyRate = null;
    }
    if (safeHoldDays == base.safeHoldDays) safeHoldDays = null;
    if (aggressiveHoldDays == base.aggressiveHoldDays) aggressiveHoldDays = null;

    final override = DongpaParamOverride(
      seedSplit: seedSplit,
      aggressiveBuyRate: aggressiveBuyRate,
      safeHoldDays: safeHoldDays,
      aggressiveHoldDays: aggressiveHoldDays,
      basis: d,
    );
    return override.isEmpty ? null : override;
  }

  static int _clampSeedSplit(int v) => v.clamp(seedSplitMin, seedSplitMax);
  static double _clampBuyRate(double v) => v.clamp(buyRateMin, buyRateMax);
  static int _clampHoldDays(int v) => v.clamp(holdDaysMin, holdDaysMax);

  // --- 직렬화 ---

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'confirm_days': confirmDays,
    'macro_indicator_weights': {
      for (final e in macroIndicatorWeights.entries) e.key.name: e.value,
    },
    'indicator_family_weights': {
      for (final e in indicatorFamilyWeights.entries) e.key.name: e.value,
    },
    'risk_on_threshold': riskOnThreshold,
    'constructive_threshold': constructiveThreshold,
    'defensive_threshold': defensiveThreshold,
    'risk_off_threshold': riskOffThreshold,
    'seed_split_delta_risk_off': seedSplitDeltaRiskOff,
    'seed_split_delta_defensive': seedSplitDeltaDefensive,
    'buy_rate_multiplier_risk_off': buyRateMultiplierRiskOff,
    'buy_rate_multiplier_risk_on': buyRateMultiplierRiskOn,
    'hold_days_multiplier_risk_off': holdDaysMultiplierRiskOff,
  };

  factory RegimePolicy.fromJson(Map<String, dynamic> j) => RegimePolicy(
    enabled: j['enabled'] as bool? ?? false,
    confirmDays: (j['confirm_days'] as num?)?.toInt() ?? 3,
    macroIndicatorWeights: _macroWeightMap(j['macro_indicator_weights']),
    indicatorFamilyWeights: _familyWeightMap(j['indicator_family_weights']),
    riskOnThreshold: (j['risk_on_threshold'] as num?)?.toDouble() ?? 0.5,
    constructiveThreshold:
        (j['constructive_threshold'] as num?)?.toDouble() ?? 0.2,
    defensiveThreshold: (j['defensive_threshold'] as num?)?.toDouble() ?? -0.2,
    riskOffThreshold: (j['risk_off_threshold'] as num?)?.toDouble() ?? -0.5,
    seedSplitDeltaRiskOff:
        (j['seed_split_delta_risk_off'] as num?)?.toInt() ?? 1,
    seedSplitDeltaDefensive:
        (j['seed_split_delta_defensive'] as num?)?.toInt() ?? 1,
    buyRateMultiplierRiskOff:
        (j['buy_rate_multiplier_risk_off'] as num?)?.toDouble() ?? 0.8,
    buyRateMultiplierRiskOn:
        (j['buy_rate_multiplier_risk_on'] as num?)?.toDouble() ?? 1.1,
    holdDaysMultiplierRiskOff:
        (j['hold_days_multiplier_risk_off'] as num?)?.toDouble() ?? 0.7,
  );

  static Map<MacroIndicatorId, double> _macroWeightMap(Object? raw) {
    if (raw is! Map) return const {};
    final out = <MacroIndicatorId, double>{};
    raw.forEach((key, value) {
      final id = _macroIdByName(key as String?);
      final w = (value as num?)?.toDouble();
      if (id != null && w != null) out[id] = w;
    });
    return out;
  }

  static Map<IndicatorFamily, double> _familyWeightMap(Object? raw) {
    if (raw is! Map) return const {};
    final out = <IndicatorFamily, double>{};
    raw.forEach((key, value) {
      final f = _familyByName(key as String?);
      final w = (value as num?)?.toDouble();
      if (f != null && w != null) out[f] = w;
    });
    return out;
  }

  static MacroIndicatorId? _macroIdByName(String? name) {
    if (name == null) return null;
    for (final v in MacroIndicatorId.values) {
      if (v.name == name) return v;
    }
    return null;
  }

  static IndicatorFamily? _familyByName(String? name) {
    if (name == null) return null;
    for (final v in IndicatorFamily.values) {
      if (v.name == name) return v;
    }
    return null;
  }
}
