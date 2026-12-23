/// 어드바이저리 스코어카드(§7) 입력 어댑터 — 순수 변환 함수.
///
/// [selectedIndicatorStatusesProvider]/[macroDashboardProvider] 등에서 얻은
/// 지표 판정을 [AdvisoryInput] 목록으로 접는다. **report-only 계약(REQ-045)**:
/// 이 파일은 provider·저장소를 일절 import하지 않는다 — 호출자(provider 계층)가
/// 이미 로드한 스냅샷을 인자로 넘긴다.
///
/// stance 접기는 기존 [RegimePolicy.indicatorStance]/[RegimePolicy.macroStance]를
/// 그대로 재사용한다(재발명 금지) — bull→+1, neutral→0, bear→−1.
library;

import '../indicators/indicator_models.dart';
import '../macro/macro_models.dart';
import '../market/observation_age.dart';
import '../regime/regime_models.dart';
import '../regime/regime_policy.dart';
import 'advisory_scorecard.dart';

/// 종목 지표 family → 스코어카드 카테고리(§7.1 표) 분류표.
///
/// 실험 지표 7종(intrabarStrength, barPositionReversal9, barPositionDelta1,
/// high52wRatio, carhartMomentum, returnSkew60, rollingBeta252)은 의도적으로
/// 제외한다 — report-only 실험 지표라 스코어카드에 아직 편입하지 않는다.
const Map<IndicatorFamily, AdvisoryCategory> advisoryCategoryByFamily = {
  // 추세(11)
  IndicatorFamily.trendTemplate: AdvisoryCategory.trend,
  IndicatorFamily.ichimokuCloud: AdvisoryCategory.trend,
  IndicatorFamily.smartMoneyConcept: AdvisoryCategory.trend,
  IndicatorFamily.overlays: AdvisoryCategory.trend,
  IndicatorFamily.anchoredVwap: AdvisoryCategory.trend,
  IndicatorFamily.adxDmi: AdvisoryCategory.trend,
  IndicatorFamily.volumeProfile: AdvisoryCategory.trend,
  IndicatorFamily.superTrend: AdvisoryCategory.trend,
  IndicatorFamily.trendlineBreaks: AdvisoryCategory.trend,
  IndicatorFamily.parabolicSar: AdvisoryCategory.trend,
  IndicatorFamily.hullMovingAverage: AdvisoryCategory.trend,
  // 모멘텀(7)
  IndicatorFamily.relativeStrength: AdvisoryCategory.momentum,
  IndicatorFamily.mansfieldRelativeStrength: AdvisoryCategory.momentum,
  IndicatorFamily.macd: AdvisoryCategory.momentum,
  IndicatorFamily.rsiStochRsi: AdvisoryCategory.momentum,
  IndicatorFamily.onBalanceVolume: AdvisoryCategory.momentum,
  IndicatorFamily.waveTrend: AdvisoryCategory.momentum,
  IndicatorFamily.moneyFlowIndex: AdvisoryCategory.momentum,
  // 변동성(3)
  IndicatorFamily.squeezeMomentum: AdvisoryCategory.volatility,
  IndicatorFamily.bollingerBands: AdvisoryCategory.volatility,
  IndicatorFamily.keltnerChannels: AdvisoryCategory.volatility,
};

int _stanceToInt(RegimeStance stance) => switch (stance) {
  RegimeStance.bull => 1,
  RegimeStance.neutral => 0,
  RegimeStance.bear => -1,
};

/// 종목·거시 지표를 [AdvisoryInput] 목록으로 변환한다.
///
/// 종목: [advisoryCategoryByFamily]에 있는 family만 채택(실험 지표 제외).
/// isValid = availability==available && state!=null.
///
/// 거시: 전 19종을 [AdvisoryCategory.macro]로. isAvailable을 먼저 검사한다 —
/// false면 isValid=false(state가 neutral로 강제 채워지므로 state만 보면 결측이
/// 중립 0점으로 오염된다. regime_bridge.dart의 evaluateRegime이 같은 이유로
/// isAvailable=false 항목을 건너뛴다).
List<AdvisoryInput> buildAdvisoryInputs({
  required List<IndicatorStatus> indicators,
  required MacroDashboardSnapshot macro,
}) {
  final inputs = <AdvisoryInput>[];

  for (final indicator in indicators) {
    final category = advisoryCategoryByFamily[indicator.family];
    if (category == null) continue;
    final isValid =
        indicator.availability == IndicatorAvailability.available &&
        indicator.state != null;
    final stance = isValid
        ? _stanceToInt(RegimePolicy.indicatorStance(indicator.state!))
        : 0;
    inputs.add(
      AdvisoryInput(
        sourceId: 'indicator.${indicator.family.name}',
        category: category,
        stance: stance,
        isValid: isValid,
      ),
    );
  }

  for (final status in macro.statuses) {
    final isValid = status.isAvailable;
    final stance = isValid
        ? _stanceToInt(RegimePolicy.macroStance(status.state))
        : 0;
    inputs.add(
      AdvisoryInput(
        sourceId: 'macro.${status.id.name}',
        category: AdvisoryCategory.macro,
        stance: stance,
        isValid: isValid,
      ),
    );
  }

  return inputs;
}

/// Never shrink the coverage denominator because an entire provider failed.
/// Keep the raw converter above for partial diagnostics and backtests.
List<AdvisoryInput> marketReadingInputs({
  required List<IndicatorStatus> indicators,
  required MacroDashboardSnapshot macro,
  required DateTime asOf,
}) {
  final raw = {
    for (final input in buildAdvisoryInputs(
      indicators: indicators,
      macro: macro,
    ))
      input.sourceId: input,
  };
  final age = {
    for (final s in indicators)
      'indicator.${s.family.name}': indicatorAge(s, asOf),
    for (final s in macro.statuses) 'macro.${s.id.name}': macroAge(s, asOf),
  };
  AdvisoryInput read(String id, AdvisoryCategory category) {
    final input = raw[id];
    if (input != null && age[id] == ObservationAge.current) return input;
    return AdvisoryInput(
      sourceId: id,
      category: category,
      stance: 0,
      isValid: false,
    );
  }

  return [
    for (final entry in advisoryCategoryByFamily.entries)
      read('indicator.${entry.key.name}', entry.value),
    for (final id in MacroIndicatorId.values)
      read('macro.${id.name}', AdvisoryCategory.macro),
  ];
}
