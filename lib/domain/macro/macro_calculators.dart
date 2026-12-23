import 'dart:math' as math;

import '../compact_card_decision.dart';
import '../market/market_models.dart';
import 'macro_models.dart';

const macroFredSeriesIds = [
  'NFCI',
  'BAMLH0A0HYM2',
  'T10Y3M',
  'DFII10',
  'T10YIE',
  'T5YIE',
  'VIXCLS',
  'WALCL',
  'RRPONTSYD',
  'CFNAI',
  'CFNAIMA3',
  'DTWEXBGS',
  'UMCSENT',
  'ICSA',
  'SAHMREALTIME',
  'M2SL',
  'IPG3344S',
  'NEWORDER',
];

/// `_growthCycle`이 판정에 실제로 쓰는 CFNAIMA3 유효 시계열(원계열이 없으면
/// CFNAI로 합성)을 그대로 노출한다. 판정 사다리·계산 로직은 건드리지 않고,
/// 프레젠테이션 레이어가 같은 시계열을 차트로 그릴 수 있게 하는 통로다.
MacroSeries? growthCycleEffectiveSeries(
  MacroSeries? cfnaiMa3Series,
  MacroSeries? cfnaiSeries,
) {
  return _cfnaiEffectiveMa3Series(cfnaiMa3Series, cfnaiSeries);
}

List<MacroIndicatorStatus> calculateMacroStatuses({
  required Map<String, MacroSeries> fredSeries,
  required Map<String, List<MarketChartBar>> etfBars,
  DateTime? now,
  List<MacroCalendarEvent> calendarEvents = const [],
  MacroPutCallRatioSnapshot? putCallRatio,
}) {
  final currentTime = now ?? DateTime.now().toUtc();
  return [
    _financialConditions(fredSeries['NFCI']),
    _creditRisk(fredSeries['BAMLH0A0HYM2']),
    _yieldCurve(fredSeries['T10Y3M']),
    _realYield(fredSeries['DFII10']),
    _inflationExpectations(fredSeries['T10YIE'], fredSeries['T5YIE']),
    _volatility(fredSeries['VIXCLS']),
    _fedLiquidity(fredSeries['WALCL'], fredSeries['RRPONTSYD']),
    _growthCycle(fredSeries['CFNAI'], fredSeries['CFNAIMA3']),
    _dollarPressure(fredSeries['DTWEXBGS']),
    _marketBreadth(etfBars),
    _economicCalendarRisk(calendarEvents, currentTime),
    _putCallRatio(putCallRatio),
    _consumerExpectationStress(fredSeries['UMCSENT']),
    _sectorRelativeStrength(etfBars),
    _laborMomentum(fredSeries['ICSA']),
    _sahmRule(fredSeries['SAHMREALTIME']),
    _moneySupply(fredSeries['M2SL']),
    _semiconductorCycle(fredSeries['IPG3344S']),
    _capexCycle(fredSeries['NEWORDER']),
  ];
}

MacroIndicatorStatus _financialConditions(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.financialConditions,
      '금융환경',
      'Chicago Fed NFCI',
      'FRED NFCI 데이터가 없습니다.',
    );
  }
  final value = point.value;
  if (!value.isFinite) {
    return _unavailable(
      MacroIndicatorId.financialConditions,
      '금융환경',
      'Chicago Fed NFCI',
      'FRED NFCI 데이터가 비정상입니다.',
    );
  }
  final nfciSeries = series!;
  final previous30 = _valueDaysAgoFinite(nfciSeries, 30);
  final previous90 = _valueDaysAgoFinite(nfciSeries, 90);
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final minimum365 = _rollingMinimum(nfciSeries, 365);
  final maximum365 = _rollingMaximum(nfciSeries, 365);
  final range365 = minimum365 == null || maximum365 == null
      ? null
      : maximum365 - minimum365;
  final observationCount365 = _rollingObservationCount(nfciSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    nfciSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.0
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final tighteningDays = _consecutiveDaysAbove(nfciSeries, 0.3);
  final riskDays = _consecutiveDaysAbove(nfciSeries, 0.7);
  final stressDays = _consecutiveDaysAbove(nfciSeries, 1.2);
  final phase = _financialConditionsPhase(value: value, change30: change30);
  final averageDistance = 0.0 - value;
  final riskDistance = 0.7 - value;
  final hasUsableRange = range365 != null && range365 > 0;
  final stressWatch =
      value > 0.7 ||
          (change30 != null && change30 >= 0.3) ||
          tighteningDays >= 30 ||
          (hasUsableRange && rangePosition >= 0.8)
      ? 1.0
      : 0.0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final stressIntensityScore = _nfciStressIntensityScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    tighteningDays: tighteningDays,
    riskDays: riskDays,
    stressDays: stressDays,
  );
  final easingImpulseScore = _nfciEasingImpulseScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    tighteningDays: tighteningDays,
    riskDays: riskDays,
    stressDays: stressDays,
    stressIntensityScore: stressIntensityScore,
  );
  final hasEasingMomentum =
      (change30 != null && change30 <= -0.10) ||
      (change90 != null && change90 <= -0.35);
  final hadElevatedPriorConditions =
      (previous30 != null && previous30 >= 0.3) ||
      (previous90 != null && previous90 >= 0.3);
  final easingTransitionEvidence =
      hasEasingMomentum && hadElevatedPriorConditions ? 1.0 : 0.0;
  final easingSignal = easingImpulseScore >= 65 && easingTransitionEvidence == 1
      ? 1.0
      : 0.0;
  final state = value <= -0.7
      ? MacroSignalState.verySupportive
      : value <= -0.3
      ? MacroSignalState.supportive
      : value <= 0
      ? MacroSignalState.stable
      : value <= 0.3
      ? MacroSignalState.neutral
      : value <= 0.7
      ? MacroSignalState.caution
      : value <= 1.2
      ? MacroSignalState.risk
      : MacroSignalState.stress;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.financialConditions,
    title: '금융환경',
    subtitle: '대출·신용·시장 자금 여건',
    state: state,
    valueLabel: value.toStringAsFixed(2),
    updatedAt: point.date,
    metrics: {
      'nfci': value,
      'nfciPrevious30': ?previous30,
      'nfciPrevious90': ?previous90,
      'nfciChange30': ?change30,
      'nfciChange90': ?change90,
      'nfciMinimum365': ?minimum365,
      'nfciMaximum365': ?maximum365,
      'nfciRange365': ?range365,
      'nfciObservationCount365': observationCount365.toDouble(),
      'nfciFiniteObservationCount365': finiteObservationCount365.toDouble(),
      'nfciFiniteObservationRatio365': ?finiteObservationRatio365,
      'nfciRangePosition': rangePosition,
      'nfciTighteningDays': tighteningDays.toDouble(),
      'nfciRiskDays': riskDays.toDouble(),
      'nfciStressDays': stressDays.toDouble(),
      'nfciPhase': phase,
      'nfciAverageDistance': averageDistance,
      'nfciRiskDistance': riskDistance,
      'nfciStressWatch': stressWatch,
      'nfciQualityScore': qualityScore,
      'nfciStressIntensityScore': stressIntensityScore,
      'nfciEasingImpulseScore': easingImpulseScore,
      'nfciEasingTransitionEvidence': easingTransitionEvidence,
      'nfciEasingSignal': easingSignal,
      'verySupportiveThreshold': -0.7,
      'supportiveThreshold': -0.3,
      'stableThreshold': 0,
      'cautionThreshold': 0.3,
      'riskThreshold': 0.7,
      'stressThreshold': 1.2,
    },
    detailLines: [
      'NFCI는 0보다 낮을수록 돈 빌리기와 시장 자금 조달이 쉬운 편입니다.',
      tighteningDays > 0
          ? '긴축 구간은 $tighteningDays일째이며, 30일 변화와 1년 범위 위치로 스트레스 확산 속도를 확인합니다.'
          : easingSignal == 1
          ? '금융환경 완화 전환 점수가 ${easingImpulseScore.toStringAsFixed(0)}점입니다. NFCI 레벨, 30/90일 하락, 1년 범위 하단 복귀와 긴축 해소 여부를 함께 확인합니다.'
          : '현재 긴축 구간은 아니며, 30일 변화와 1년 범위 위치로 금융환경 악화 전환을 감시합니다.',
    ],
  );
}

double _nfciStressIntensityScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required int tighteningDays,
  required int riskDays,
  required int stressDays,
}) {
  final levelScore = (value / 1.2).clamp(0.0, 1.0) * 35.0;
  final change30Score = ((change30 ?? 0.0) / 0.6).clamp(0.0, 1.0) * 20.0;
  final change90Score = ((change90 ?? 0.0) / 1.0).clamp(0.0, 1.0) * 10.0;
  final rangeScore = rangePosition.clamp(0.0, 1.0) * 15.0;
  final tighteningPersistenceScore =
      (tighteningDays / 30.0).clamp(0.0, 1.0) * 8.0;
  final riskPersistenceScore = (riskDays / 10.0).clamp(0.0, 1.0) * 7.0;
  final stressPersistenceScore = (stressDays / 5.0).clamp(0.0, 1.0) * 5.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          tighteningPersistenceScore +
          riskPersistenceScore +
          stressPersistenceScore)
      .clamp(0.0, 100.0);
}

double _nfciEasingImpulseScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required int tighteningDays,
  required int riskDays,
  required int stressDays,
  required double stressIntensityScore,
}) {
  final levelScore = ((0.0 - value) / 0.7).clamp(0.0, 1.0) * 22.0;
  final change30Score = (-(change30 ?? 0.0) / 0.3).clamp(0.0, 1.0) * 18.0;
  final change90Score = (-(change90 ?? 0.0) / 0.7).clamp(0.0, 1.0) * 14.0;
  final rangeLowerScore =
      ((0.45 - rangePosition) / 0.45).clamp(0.0, 1.0) * 14.0;
  final tighteningClearScore = tighteningDays == 0 ? 10.0 : 0.0;
  final riskClearScore = riskDays == 0 ? 7.0 : 0.0;
  final stressClearScore = stressDays == 0 ? 5.0 : 0.0;
  final stressReliefScore =
      ((35.0 - stressIntensityScore) / 35.0).clamp(0.0, 1.0) * 10.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeLowerScore +
          tighteningClearScore +
          riskClearScore +
          stressClearScore +
          stressReliefScore)
      .clamp(0.0, 100.0);
}

double _financialConditionsPhase({
  required double value,
  required double? change30,
}) {
  if (change30 == null) return 0;
  if (value > 0.3 && change30 >= 0.3) return -2;
  if (change30 > 0) return -1;
  if (value <= 0 && change30 <= -0.3) return 2;
  if (change30 < 0) return 1;
  return 0;
}

MacroIndicatorStatus _creditRisk(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.creditRisk,
      '신용위험',
      'High Yield OAS',
      'FRED 하이일드 스프레드 데이터가 없습니다.',
    );
  }
  final value = point.value;
  if (!value.isFinite) {
    return _unavailable(
      MacroIndicatorId.creditRisk,
      '신용위험',
      'High Yield OAS',
      'FRED 하이일드 스프레드 데이터가 비정상입니다.',
    );
  }
  final creditSeries = series!;
  final previous30 = _valueDaysAgoFinite(creditSeries, 30);
  final previous90 = _valueDaysAgoFinite(creditSeries, 90);
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final minimum365 = _rollingMinimum(creditSeries, 365);
  final maximum365 = _rollingMaximum(creditSeries, 365);
  final range365 = minimum365 == null || maximum365 == null
      ? null
      : maximum365 - minimum365;
  final observationCount365 = _rollingObservationCount(creditSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    creditSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.0
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final stressDays = _consecutiveDaysAtOrAbove(creditSeries, 5.5);
  final riskDays = _consecutiveDaysAtOrAbove(creditSeries, 7.0);
  final peakProfile30 = _creditPeakProfile(creditSeries, 30);
  final phase = _creditSpreadPhase(change30);
  final riskDistance = 7.0 - value;
  final hasUsableRange = range365 != null && range365 > 0;
  final stressWatch =
      value >= 7.0 ||
          (change30 != null && change30 >= 0.75) ||
          (hasUsableRange && rangePosition >= 0.8)
      ? 1.0
      : 0.0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final stressIntensityScore = _creditStressIntensityScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    stressDays: stressDays,
    riskDays: riskDays,
  );
  final reliefConfirmationScore = _creditReliefConfirmationScore(
    value: value,
    peakProfile: peakProfile30,
    change30: change30,
    change90: change90,
    stressDays: stressDays,
    riskDays: riskDays,
  );
  final reliefSignal = reliefConfirmationScore >= 65 ? 1.0 : 0.0;
  final state = value < 3.0
      ? MacroSignalState.verySupportive
      : value < 3.8
      ? MacroSignalState.supportive
      : value < 4.6
      ? MacroSignalState.stable
      : value < 5.5
      ? MacroSignalState.neutral
      : value < 7.0
      ? MacroSignalState.caution
      : value < 9.0
      ? MacroSignalState.risk
      : MacroSignalState.stress;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.creditRisk,
    title: '신용위험',
    subtitle: '위험채권 스프레드',
    state: state,
    valueLabel: '${value.toStringAsFixed(2)}%',
    updatedAt: point.date,
    metrics: {
      'highYieldOas': value,
      'highYieldOasPrevious30': ?previous30,
      'highYieldOasPrevious90': ?previous90,
      'highYieldOasChange30': ?change30,
      'highYieldOasChange90': ?change90,
      'highYieldOasMinimum365': ?minimum365,
      'highYieldOasMaximum365': ?maximum365,
      'highYieldOasRange365': ?range365,
      'highYieldOasObservationCount365': observationCount365.toDouble(),
      'highYieldOasFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'highYieldOasFiniteObservationRatio365': ?finiteObservationRatio365,
      'highYieldOasRangePosition': rangePosition,
      'highYieldOasStressDays': stressDays.toDouble(),
      'highYieldOasRiskDays': riskDays.toDouble(),
      'highYieldOasPeak30': ?peakProfile30?.peak,
      'highYieldOasDaysSincePeak30': ?peakProfile30?.daysSincePeak.toDouble(),
      'highYieldOasPeakDrawdownPct': ?peakProfile30?.drawdownPct,
      'highYieldOasReliefConfirmationScore': reliefConfirmationScore,
      'highYieldOasReliefSignal': reliefSignal,
      'highYieldOasPhase': phase,
      'highYieldOasRiskDistance': riskDistance,
      'highYieldOasStressWatch': stressWatch,
      'highYieldOasQualityScore': qualityScore,
      'highYieldOasStressIntensityScore': stressIntensityScore,
      'verySupportiveThreshold': 3.0,
      'supportiveThreshold': 3.8,
      'stableThreshold': 4.6,
      'neutralThreshold': 5.5,
      'cautionThreshold': 7.0,
      'creditRiskThreshold': 7.0,
      'stressThreshold': 9.0,
    },
    detailLines: [
      '하이일드 스프레드는 위험한 회사들이 돈을 빌릴 때 추가로 내는 비용입니다.',
      stressDays > 0
          ? '주의 구간은 $stressDays일째 이어지고 있으며, 30일 변화와 1년 범위 위치로 확산 속도를 확인합니다.'
          : reliefSignal == 1
          ? '현재 주의 구간은 아니며, 최근 30일 피크 대비 축소폭으로 신용 스트레스 완화 확인을 봅니다.'
          : '현재 주의 구간은 아니며, 30일 변화와 1년 범위 위치로 신용 스트레스 전환을 감시합니다.',
    ],
  );
}

int _consecutiveDaysAtOrAbove(MacroSeries series, double threshold) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || !sorted.last.value.isFinite) return 0;
  if (sorted.last.value < threshold) return 0;
  var firstStress = sorted.last;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite || point.value < threshold) break;
    firstStress = point;
  }
  return sorted.last.date.difference(firstStress.date).inDays + 1;
}

int _consecutiveDaysAbove(MacroSeries series, double threshold) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || !sorted.last.value.isFinite) return 0;
  if (sorted.last.value <= threshold) return 0;
  var firstAbove = sorted.last;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite || point.value <= threshold) break;
    firstAbove = point;
  }
  return sorted.last.date.difference(firstAbove.date).inDays + 1;
}

int _consecutiveDaysBelow(MacroSeries series, double threshold) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || !sorted.last.value.isFinite) return 0;
  if (sorted.last.value >= threshold) return 0;
  var firstBelow = sorted.last;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite || point.value >= threshold) break;
    firstBelow = point;
  }
  return sorted.last.date.difference(firstBelow.date).inDays + 1;
}

int _consecutiveDaysInRange(
  MacroSeries series, {
  required double low,
  required double high,
}) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || !sorted.last.value.isFinite) return 0;
  if (sorted.last.value < low || sorted.last.value > high) return 0;
  var firstInRange = sorted.last;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite || point.value < low || point.value > high) break;
    firstInRange = point;
  }
  return sorted.last.date.difference(firstInRange.date).inDays + 1;
}

double _creditSpreadPhase(double? change30) {
  if (change30 == null) return 0;
  if (change30 >= 0.75) return -2;
  if (change30 > 0) return -1;
  if (change30 <= -0.75) return 2;
  if (change30 < 0) return 1;
  return 0;
}

double _creditStressIntensityScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required int stressDays,
  required int riskDays,
}) {
  final levelScore = ((value - 3.0) / 6.0).clamp(0.0, 1.0) * 40.0;
  final change30Score = ((change30 ?? 0.0) / 1.5).clamp(0.0, 1.0) * 20.0;
  final change90Score = ((change90 ?? 0.0) / 3.0).clamp(0.0, 1.0) * 10.0;
  final rangeScore = rangePosition.clamp(0.0, 1.0) * 15.0;
  final stressPersistenceScore = (stressDays / 30.0).clamp(0.0, 1.0) * 10.0;
  final riskPersistenceScore = (riskDays / 10.0).clamp(0.0, 1.0) * 5.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          stressPersistenceScore +
          riskPersistenceScore)
      .clamp(0.0, 100.0);
}

final class _CreditPeakProfile {
  const _CreditPeakProfile({
    required this.peak,
    required this.daysSincePeak,
    required this.drawdownPct,
  });

  final double peak;
  final int daysSincePeak;
  final double drawdownPct;
}

_CreditPeakProfile? _creditPeakProfile(MacroSeries series, int days) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final cutoff = sorted.last.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var peak = window.first.value;
  var peakPoint = window.first;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    if (point.value >= peak) {
      peak = point.value;
      peakPoint = point;
    }
  }

  final latest = window.last.value;
  final drawdownPct = peak == 0 ? 0.0 : ((latest / peak) - 1.0) * 100.0;
  return _CreditPeakProfile(
    peak: peak,
    daysSincePeak: window.last.date.difference(peakPoint.date).inDays,
    drawdownPct: drawdownPct,
  );
}

double _creditReliefConfirmationScore({
  required double value,
  required _CreditPeakProfile? peakProfile,
  required double? change30,
  required double? change90,
  required int stressDays,
  required int riskDays,
}) {
  if (peakProfile == null) return 0.0;
  if (peakProfile.peak < 5.5) return 0.0;
  final peakScore = ((peakProfile.peak - 5.5) / 3.5).clamp(0.0, 1.0) * 18.0;
  final drawdownScore =
      (-peakProfile.drawdownPct / 35.0).clamp(0.0, 1.0) * 28.0;
  final change30Score = (-(change30 ?? 0.0) / 2.0).clamp(0.0, 1.0) * 18.0;
  final change90Score = (-(change90 ?? 0.0) / 3.5).clamp(0.0, 1.0) * 12.0;
  final timeScore = (peakProfile.daysSincePeak / 10.0).clamp(0.0, 1.0) * 10.0;
  final levelClearScore = value < 5.5
      ? 8.0
      : value < 7.0
      ? 4.0
      : 0.0;
  final stressClearScore = stressDays == 0 ? 4.0 : 0.0;
  final riskClearScore = riskDays == 0 ? 2.0 : 0.0;
  return (peakScore +
          drawdownScore +
          change30Score +
          change90Score +
          timeScore +
          levelClearScore +
          stressClearScore +
          riskClearScore)
      .clamp(0.0, 100.0);
}

MacroIndicatorStatus _yieldCurve(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.yieldCurve,
      '수익률 곡선',
      '10Y-3M 국채금리',
      'FRED 수익률 곡선 데이터가 없습니다.',
    );
  }
  final value = point.value;
  if (!value.isFinite) {
    return _unavailable(
      MacroIndicatorId.yieldCurve,
      '수익률 곡선',
      '10Y-3M 국채금리',
      'FRED 수익률 곡선 데이터가 비정상입니다.',
    );
  }
  final yieldSeries = series!;
  final previous30 = _valueDaysAgoFinite(yieldSeries, 30);
  final previous90 = _valueDaysAgoFinite(yieldSeries, 90);
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final inversionDays = _consecutiveDaysBelowZero(yieldSeries);
  final minimum90 = _rollingMinimum(yieldSeries, 90);
  final maximum90 = _rollingMaximum(yieldSeries, 90);
  final range90 = minimum90 == null || maximum90 == null
      ? null
      : maximum90 - minimum90;
  final troughProfile90 = _yieldCurveTroughProfile(yieldSeries, 90);
  final observationCount365 = _rollingObservationCount(yieldSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    yieldSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final inversionLow = value < 0
      ? _currentNegativeRunMinimum(yieldSeries)
      : null;
  final phase = _yieldCurvePhase(value: value, change30: change30);
  final recessionWatch = value < 0 && (inversionDays >= 30 || value <= -0.5)
      ? 1.0
      : 0.0;
  final hasUsableRange = range90 != null && range90 > 0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final recessionPressureScore = _yieldCurveRecessionPressureScore(
    value: value,
    change30: change30,
    change90: change90,
    inversionDays: inversionDays,
    inversionLow: inversionLow,
  );
  final steepeningConfirmationScore = _yieldCurveSteepeningConfirmationScore(
    value: value,
    troughProfile: troughProfile90,
    change30: change30,
    change90: change90,
    inversionDays: inversionDays,
  );
  final zeroRecoverySignal = value >= 0 && (troughProfile90?.trough ?? 0.0) < 0
      ? 1.0
      : 0.0;
  final state = value >= 1.2
      ? MacroSignalState.verySupportive
      : value >= 0.5
      ? MacroSignalState.supportive
      : value >= 0
      ? MacroSignalState.stable
      : value >= -0.5
      ? MacroSignalState.caution
      : value >= -1.2
      ? MacroSignalState.risk
      : MacroSignalState.stress;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.yieldCurve,
    title: '수익률 곡선',
    subtitle: '10년물 - 3개월물',
    state: state,
    valueLabel: '${value.toStringAsFixed(2)}%p',
    updatedAt: point.date,
    metrics: {
      'yieldCurveSpread': value,
      'yieldCurvePrevious30': ?previous30,
      'yieldCurvePrevious90': ?previous90,
      'yieldCurveChange30': ?change30,
      'yieldCurveChange90': ?change90,
      'yieldCurveZeroDistance': value,
      'yieldCurveInversionDays': inversionDays.toDouble(),
      'yieldCurveMinimum90': ?minimum90,
      'yieldCurveMaximum90': ?maximum90,
      'yieldCurveRange90': ?range90,
      'yieldCurveTrough90': ?troughProfile90?.trough,
      'yieldCurveDaysSinceTrough90': ?troughProfile90?.daysSinceTrough
          .toDouble(),
      'yieldCurveTroughRecovery': ?troughProfile90 == null
          ? null
          : value - troughProfile90.trough,
      'yieldCurveObservationCount365': observationCount365.toDouble(),
      'yieldCurveFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'yieldCurveFiniteObservationRatio365': ?finiteObservationRatio365,
      'yieldCurveInversionLow': ?inversionLow,
      'yieldCurvePhase': phase,
      'yieldCurveRecessionWatch': recessionWatch,
      'yieldCurveQualityScore': qualityScore,
      'yieldCurveRecessionPressureScore': recessionPressureScore,
      'yieldCurveSteepeningConfirmationScore': steepeningConfirmationScore,
      'yieldCurveZeroRecoverySignal': zeroRecoverySignal,
      'steepThreshold': 1.2,
      'supportiveThreshold': 0.5,
      'inversionThreshold': 0.0,
      'cautionThreshold': -0.5,
      'recessionRiskThreshold': -1.2,
    },
    detailLines: [
      '장기금리가 단기금리보다 충분히 높으면 정상적인 경기 확장 구조에 가깝습니다.',
      value < 0
          ? '현재 역전은 $inversionDays일째이며, 깊어질수록 경기 둔화와 정책 부담을 더 크게 봅니다.'
          : zeroRecoverySignal == 1
          ? '현재 0선 위로 회복했으며, 90일 저점 이후 스티프닝 확인 점수로 역전 해소의 질을 봅니다.'
          : '현재 0선 위에 있어 역전 상태는 아니며, 30일 변화로 스티프닝 여부를 확인합니다.',
    ],
  );
}

int _consecutiveDaysBelowZero(MacroSeries series) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || sorted.last.value >= 0) return 0;
  var firstNegative = sorted.last;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite || point.value >= 0) break;
    firstNegative = point;
  }
  return sorted.last.date.difference(firstNegative.date).inDays + 1;
}

double? _currentNegativeRunMinimum(MacroSeries series) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || sorted.last.value >= 0) return null;
  var minimum = sorted.last.value;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final value = sorted[index].value;
    if (!value.isFinite || value >= 0) break;
    if (value < minimum) minimum = value;
  }
  return minimum;
}

MacroDataPoint? _latestSortedPoint(MacroSeries series) {
  final sorted = _sortedMacroPoints(series);
  return sorted.isEmpty ? null : sorted.last;
}

double? _valueDaysAgoFinite(MacroSeries series, int days) {
  return _pointDaysAgoFiniteFromDate(
    series,
    days: days,
    referenceDate: null,
  )?.value;
}

MacroDataPoint? _pointDaysAgoFiniteFromDate(
  MacroSeries series, {
  required int days,
  required DateTime? referenceDate,
}) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite &&
          (referenceDate == null || !point.date.isAfter(referenceDate)))
        point,
  ];
  if (sorted.isEmpty) return null;
  final cutoff = sorted.last.date.subtract(Duration(days: days));
  for (var index = sorted.length - 1; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.date.isAfter(cutoff)) return point;
  }
  return sorted.first;
}

double? _finiteValueOnDate(MacroSeries series, DateTime date) {
  for (final point in _sortedMacroPoints(series)) {
    if (point.date == date && point.value.isFinite) return point.value;
  }
  return null;
}

double? _rollingMinimum(MacroSeries series, int days) {
  final values = _rollingValues(series, days);
  if (values.isEmpty) return null;
  return values.reduce((left, right) => left < right ? left : right);
}

double? _rollingMaximum(MacroSeries series, int days) {
  final values = _rollingValues(series, days);
  if (values.isEmpty) return null;
  return values.reduce((left, right) => left > right ? left : right);
}

double? _rollingAverage(MacroSeries series, int days) {
  final values = _rollingValues(series, days);
  if (values.isEmpty) return null;
  return _average(values);
}

double? _rollingStandardDeviation(MacroSeries series, int days) {
  final values = _rollingValues(series, days);
  if (values.length < 2) return null;
  final mean = _average(values);
  var sumSquared = 0.0;
  for (final value in values) {
    final distance = value - mean;
    sumSquared += distance * distance;
  }
  return math.sqrt(sumSquared / values.length);
}

double? _rollingPercentile(MacroSeries series, int days, double value) {
  final values = _rollingValues(series, days);
  if (values.length < 2) return null;
  final belowOrEqual = values.where((item) => item <= value).length;
  return belowOrEqual / values.length;
}

List<double> _rollingValues(MacroSeries series, int days) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty) return const [];
  final cutoff = sorted.last.date.subtract(Duration(days: days));
  return [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff) && point.value.isFinite) point.value,
  ];
}

int _rollingObservationCount(MacroSeries series, int days) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty) return 0;
  final cutoff = sorted.last.date.subtract(Duration(days: days));
  return sorted.where((point) => !point.date.isBefore(cutoff)).length;
}

int _rollingFiniteObservationCount(MacroSeries series, int days) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty) return 0;
  final cutoff = sorted.last.date.subtract(Duration(days: days));
  return sorted
      .where((point) => !point.date.isBefore(cutoff) && point.value.isFinite)
      .length;
}

double _macroDataQualityScore({
  required int finiteCount,
  required int totalCount,
  required bool hasPrevious30,
  required bool hasPrevious90,
  required bool hasUsableRange,
}) {
  if (totalCount == 0 || finiteCount == 0) return 0;
  final finiteRatio = finiteCount / totalCount;
  var score = 100.0;
  score -= (1.0 - finiteRatio) * 30.0;
  if (finiteCount < 12) {
    score -= 18.0;
  } else if (finiteCount < 26) {
    score -= 8.0;
  }
  if (!hasPrevious30) score -= 10.0;
  if (!hasPrevious90) score -= 10.0;
  if (!hasUsableRange) score -= 14.0;
  return score.clamp(0.0, 100.0);
}

List<MacroDataPoint> _sortedMacroPoints(MacroSeries series) {
  return [...series.points]
    ..sort((left, right) => left.date.compareTo(right.date));
}

double _yieldCurvePhase({required double value, required double? change30}) {
  if (change30 == null) return 0;
  if (value < 0 && change30 < 0) return -2;
  if (value < 0 && change30 > 0) return -1;
  if (value >= 0 && change30 > 0) return 2;
  if (value >= 0 && change30 < 0) return 1;
  return 0;
}

double _yieldCurveRecessionPressureScore({
  required double value,
  required double? change30,
  required double? change90,
  required int inversionDays,
  required double? inversionLow,
}) {
  final depthScore = ((-value) / 1.2).clamp(0.0, 1.0) * 38.0;
  final persistenceScore = (inversionDays / 90.0).clamp(0.0, 1.0) * 25.0;
  final change30Score = (-(change30 ?? 0.0) / 0.75).clamp(0.0, 1.0) * 15.0;
  final change90Score = (-(change90 ?? 0.0) / 1.25).clamp(0.0, 1.0) * 10.0;
  final lowScore = (-(inversionLow ?? value) / 1.2).clamp(0.0, 1.0) * 12.0;
  return (depthScore +
          persistenceScore +
          change30Score +
          change90Score +
          lowScore)
      .clamp(0.0, 100.0);
}

final class _YieldCurveTroughProfile {
  const _YieldCurveTroughProfile({
    required this.trough,
    required this.daysSinceTrough,
  });

  final double trough;
  final int daysSinceTrough;
}

_YieldCurveTroughProfile? _yieldCurveTroughProfile(
  MacroSeries series,
  int days,
) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final cutoff = sorted.last.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var trough = window.first.value;
  var troughPoint = window.first;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    if (point.value <= trough) {
      trough = point.value;
      troughPoint = point;
    }
  }

  return _YieldCurveTroughProfile(
    trough: trough,
    daysSinceTrough: window.last.date.difference(troughPoint.date).inDays,
  );
}

double _yieldCurveSteepeningConfirmationScore({
  required double value,
  required _YieldCurveTroughProfile? troughProfile,
  required double? change30,
  required double? change90,
  required int inversionDays,
}) {
  if (troughProfile == null || troughProfile.trough >= 0) return 0.0;
  final troughDepthScore = (-troughProfile.trough / 1.2).clamp(0.0, 1.0) * 18.0;
  final recoveryScore =
      ((value - troughProfile.trough) / 1.2).clamp(0.0, 1.0) * 24.0;
  final change30Score = ((change30 ?? 0.0) / 0.75).clamp(0.0, 1.0) * 18.0;
  final change90Score = ((change90 ?? 0.0) / 1.25).clamp(0.0, 1.0) * 12.0;
  final timeScore =
      (troughProfile.daysSinceTrough / 20.0).clamp(0.0, 1.0) * 10.0;
  final zeroRecoveryScore = value >= 0
      ? 10.0
      : value >= -0.5
      ? 4.0
      : 0.0;
  final inversionClearScore = inversionDays == 0 ? 8.0 : 0.0;
  return (troughDepthScore +
          recoveryScore +
          change30Score +
          change90Score +
          timeScore +
          zeroRecoveryScore +
          inversionClearScore)
      .clamp(0.0, 100.0);
}

MacroIndicatorStatus _realYield(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.realYield,
      '실질금리',
      '10년 TIPS 금리',
      'FRED 실질금리 데이터가 없습니다.',
    );
  }
  final value = point.value;
  if (!value.isFinite) {
    return _unavailable(
      MacroIndicatorId.realYield,
      '실질금리',
      '10년 TIPS 금리',
      'FRED 실질금리 데이터가 비정상입니다.',
    );
  }
  final realYieldSeries = series!;
  final previous30 = _valueDaysAgoFinite(realYieldSeries, 30);
  final previous90 = _valueDaysAgoFinite(realYieldSeries, 90);
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final minimum365 = _rollingMinimum(realYieldSeries, 365);
  final maximum365 = _rollingMaximum(realYieldSeries, 365);
  final range365 = minimum365 == null || maximum365 == null
      ? null
      : maximum365 - minimum365;
  final peakProfile90 = _realYieldPeakProfile(realYieldSeries, 90);
  final observationCount365 = _rollingObservationCount(realYieldSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    realYieldSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.0
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final pressureDays = _consecutiveDaysAtOrAbove(realYieldSeries, 2.6);
  final riskDays = _consecutiveDaysAtOrAbove(realYieldSeries, 3.1);
  final phase = _realYieldPhase(change30);
  final burdenDistance = 2.6 - value;
  final hasUsableRange = range365 != null && range365 > 0;
  final discountRateWatch =
      value >= 2.6 ||
          (change30 != null && change30 >= 0.35) ||
          (hasUsableRange && rangePosition >= 0.8)
      ? 1.0
      : 0.0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final discountRatePressureScore = _realYieldDiscountRatePressureScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    pressureDays: pressureDays,
    riskDays: riskDays,
  );
  final reliefConfirmationScore = _realYieldReliefConfirmationScore(
    value: value,
    peakProfile: peakProfile90,
    change30: change30,
    change90: change90,
    pressureDays: pressureDays,
    riskDays: riskDays,
  );
  final reliefSignal = reliefConfirmationScore >= 65 ? 1.0 : 0.0;
  final state = value < 0.5
      ? MacroSignalState.verySupportive
      : value < 1.0
      ? MacroSignalState.supportive
      : value < 1.6
      ? MacroSignalState.stable
      : value < 2.1
      ? MacroSignalState.neutral
      : value < 2.6
      ? MacroSignalState.caution
      : value < 3.1
      ? MacroSignalState.risk
      : MacroSignalState.stress;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.realYield,
    title: '실질금리',
    subtitle: '물가를 뺀 금리 부담',
    state: state,
    valueLabel: '${value.toStringAsFixed(2)}%',
    updatedAt: point.date,
    metrics: {
      'realYield': value,
      'realYieldPrevious30': ?previous30,
      'realYieldPrevious90': ?previous90,
      'realYieldChange30': ?change30,
      'realYieldChange90': ?change90,
      'realYieldMinimum365': ?minimum365,
      'realYieldMaximum365': ?maximum365,
      'realYieldRange365': ?range365,
      'realYieldPeak90': ?peakProfile90?.peak,
      'realYieldDaysSincePeak90': ?peakProfile90?.daysSincePeak.toDouble(),
      'realYieldPeakDrawdownPct': ?peakProfile90?.drawdownPct,
      'realYieldObservationCount365': observationCount365.toDouble(),
      'realYieldFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'realYieldFiniteObservationRatio365': ?finiteObservationRatio365,
      'realYieldRangePosition': rangePosition,
      'realYieldPressureDays': pressureDays.toDouble(),
      'realYieldRiskDays': riskDays.toDouble(),
      'realYieldPhase': phase,
      'realYieldBurdenDistance': burdenDistance,
      'realYieldDiscountRateWatch': discountRateWatch,
      'realYieldQualityScore': qualityScore,
      'realYieldDiscountRatePressureScore': discountRatePressureScore,
      'realYieldReliefConfirmationScore': reliefConfirmationScore,
      'realYieldReliefSignal': reliefSignal,
      'verySupportiveThreshold': 0.5,
      'supportiveThreshold': 1.0,
      'stableThreshold': 1.6,
      'neutralThreshold': 2.1,
      'cautionThreshold': 2.6,
      'riskThreshold': 3.1,
    },
    detailLines: [
      '실질금리가 높아질수록 성장주와 레버리지 ETF에는 부담이 커집니다.',
      pressureDays > 0
          ? '할인율 부담 구간은 $pressureDays일째 이어지고 있으며, 30일 변화와 1년 범위 위치로 압력의 속도를 확인합니다.'
          : reliefSignal == 1
          ? '최근 90일 실질금리 고점 이후 ${peakProfile90?.daysSincePeak ?? 0}일이 지나며 완화 확인 점수가 ${reliefConfirmationScore.toStringAsFixed(0)}점입니다. 고점 대비 하락폭과 30/90일 변화로 할인율 부담 완화를 확인합니다.'
          : '현재 부담 구간은 아니며, 30일 변화와 1년 범위 위치로 성장주 할인율 압력 전환을 감시합니다.',
    ],
  );
}

double _realYieldPhase(double? change30) {
  if (change30 == null) return 0;
  if (change30 >= 0.35) return -2;
  if (change30 > 0) return -1;
  if (change30 <= -0.35) return 2;
  if (change30 < 0) return 1;
  return 0;
}

double _realYieldDiscountRatePressureScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required int pressureDays,
  required int riskDays,
}) {
  final levelScore = ((value - 1.0) / 2.1).clamp(0.0, 1.0) * 35.0;
  final change30Score = ((change30 ?? 0.0) / 0.7).clamp(0.0, 1.0) * 20.0;
  final change90Score = ((change90 ?? 0.0) / 1.2).clamp(0.0, 1.0) * 12.0;
  final rangeScore = rangePosition.clamp(0.0, 1.0) * 15.0;
  final pressurePersistenceScore = (pressureDays / 30.0).clamp(0.0, 1.0) * 12.0;
  final riskPersistenceScore = (riskDays / 10.0).clamp(0.0, 1.0) * 6.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          pressurePersistenceScore +
          riskPersistenceScore)
      .clamp(0.0, 100.0);
}

final class _RealYieldPeakProfile {
  const _RealYieldPeakProfile({
    required this.peak,
    required this.daysSincePeak,
    required this.drawdownPct,
  });

  final double peak;
  final int daysSincePeak;
  final double drawdownPct;
}

_RealYieldPeakProfile? _realYieldPeakProfile(MacroSeries series, int days) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final cutoff = sorted.last.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var peak = window.first.value;
  var peakPoint = window.first;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    if (point.value >= peak) {
      peak = point.value;
      peakPoint = point;
    }
  }

  final latest = window.last.value;
  final drawdownPct = peak == 0 ? 0.0 : ((latest / peak) - 1.0) * 100.0;
  return _RealYieldPeakProfile(
    peak: peak,
    daysSincePeak: window.last.date.difference(peakPoint.date).inDays,
    drawdownPct: drawdownPct,
  );
}

double _realYieldReliefConfirmationScore({
  required double value,
  required _RealYieldPeakProfile? peakProfile,
  required double? change30,
  required double? change90,
  required int pressureDays,
  required int riskDays,
}) {
  if (peakProfile == null) return 0.0;
  if (peakProfile.peak < 2.6 || peakProfile.daysSincePeak == 0) return 0.0;
  final peakScore = ((peakProfile.peak - 2.1) / 1.0).clamp(0.0, 1.0) * 16.0;
  final drawdownScore =
      (-peakProfile.drawdownPct / 35.0).clamp(0.0, 1.0) * 26.0;
  final change30Score = (-(change30 ?? 0.0) / 0.9).clamp(0.0, 1.0) * 20.0;
  final change90Score = (-(change90 ?? 0.0) / 1.2).clamp(0.0, 1.0) * 10.0;
  final timeScore = (peakProfile.daysSincePeak / 15.0).clamp(0.0, 1.0) * 10.0;
  final levelClearScore = value < 2.1
      ? 12.0
      : value < 2.6
      ? 6.0
      : 0.0;
  final pressureClearScore = pressureDays == 0 ? 4.0 : 0.0;
  final riskClearScore = riskDays == 0 ? 2.0 : 0.0;
  return (peakScore +
          drawdownScore +
          change30Score +
          change90Score +
          timeScore +
          levelClearScore +
          pressureClearScore +
          riskClearScore)
      .clamp(0.0, 100.0);
}

MacroIndicatorStatus _inflationExpectations(
  MacroSeries? series,
  MacroSeries? fiveYearSeries,
) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.inflationExpectations,
      '기대물가',
      '10년 Breakeven',
      'FRED 기대인플레이션 데이터가 없습니다.',
    );
  }
  final value = point.value;
  if (!value.isFinite) {
    return _unavailable(
      MacroIndicatorId.inflationExpectations,
      '기대물가',
      '10년 Breakeven',
      'FRED 기대인플레이션 데이터가 비정상입니다.',
    );
  }
  final inflationSeries = series!;
  final previous30Point = _pointDaysAgoFiniteFromDate(
    inflationSeries,
    days: 30,
    referenceDate: point.date,
  );
  final previous90Point = _pointDaysAgoFiniteFromDate(
    inflationSeries,
    days: 90,
    referenceDate: point.date,
  );
  final previous5 = _valueDaysAgoFinite(inflationSeries, 5);
  final previous20 = _valueDaysAgoFinite(inflationSeries, 20);
  final previous30 = previous30Point?.value;
  final previous90 = previous90Point?.value;
  final change5 = previous5 == null ? null : value - previous5;
  final change20 = previous20 == null ? null : value - previous20;
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final minimum365 = _rollingMinimum(inflationSeries, 365);
  final maximum365 = _rollingMaximum(inflationSeries, 365);
  final peakProfile365 = _breakeven10yPeakProfile(inflationSeries, 365);
  final range365 = minimum365 == null || maximum365 == null
      ? null
      : maximum365 - minimum365;
  final observationCount365 = _rollingObservationCount(inflationSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    inflationSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.0
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final anchoredDays = _consecutiveDaysInRange(
    inflationSeries,
    low: 1.7,
    high: 2.4,
  );
  final overheatingDays = _consecutiveDaysAbove(inflationSeries, 2.7);
  final deflationDays = _consecutiveDaysBelow(inflationSeries, 1.2);
  final phase = _inflationExpectationPhase(value: value, change30: change30);
  final upperBandDistance = 2.4 - value;
  final lowerBandDistance = value - 1.7;
  final fiveYearValue = fiveYearSeries == null
      ? null
      : _finiteValueOnDate(fiveYearSeries, point.date);
  final fiveYearLagMetric = fiveYearValue == null ? null : 0.0;
  final fiveYearPrevious30 =
      fiveYearSeries == null || previous30Point == null || fiveYearValue == null
      ? null
      : _finiteValueOnDate(fiveYearSeries, previous30Point.date);
  final fiveYearPrevious90 =
      fiveYearSeries == null || previous90Point == null || fiveYearValue == null
      ? null
      : _finiteValueOnDate(fiveYearSeries, previous90Point.date);
  final fiveYearChange30 = fiveYearValue == null || fiveYearPrevious30 == null
      ? null
      : fiveYearValue - fiveYearPrevious30;
  final fiveYearChange90 = fiveYearValue == null || fiveYearPrevious90 == null
      ? null
      : fiveYearValue - fiveYearPrevious90;
  final fiveYearTenYearSpread = fiveYearValue == null
      ? null
      : fiveYearValue - value;
  final fiveYearTenYearSpreadPrevious30 =
      fiveYearPrevious30 == null || previous30 == null
      ? null
      : fiveYearPrevious30 - previous30;
  final fiveYearTenYearSpreadPrevious90 =
      fiveYearPrevious90 == null || previous90 == null
      ? null
      : fiveYearPrevious90 - previous90;
  final fiveYearTenYearSpreadChange30 =
      fiveYearTenYearSpread == null || fiveYearTenYearSpreadPrevious30 == null
      ? null
      : fiveYearTenYearSpread - fiveYearTenYearSpreadPrevious30;
  final fiveYearTenYearSpreadChange90 =
      fiveYearTenYearSpread == null || fiveYearTenYearSpreadPrevious90 == null
      ? null
      : fiveYearTenYearSpread - fiveYearTenYearSpreadPrevious90;
  final fiveYearObservationCount365 = fiveYearSeries == null
      ? 0
      : _rollingObservationCount(fiveYearSeries, 365);
  final fiveYearFiniteObservationCount365 = fiveYearSeries == null
      ? 0
      : _rollingFiniteObservationCount(fiveYearSeries, 365);
  final fiveYearFiniteObservationRatio365 = fiveYearObservationCount365 == 0
      ? null
      : fiveYearFiniteObservationCount365 / fiveYearObservationCount365;
  final fiveYearMinimum365 = fiveYearSeries == null
      ? null
      : _rollingMinimum(fiveYearSeries, 365);
  final fiveYearMaximum365 = fiveYearSeries == null
      ? null
      : _rollingMaximum(fiveYearSeries, 365);
  final fiveYearHasUsableRange =
      fiveYearMinimum365 != null &&
      fiveYearMaximum365 != null &&
      fiveYearMaximum365 > fiveYearMinimum365;
  final fiveYearQualityScore = fiveYearSeries == null
      ? null
      : _macroDataQualityScore(
          finiteCount: fiveYearFiniteObservationCount365,
          totalCount: fiveYearObservationCount365,
          hasPrevious30: fiveYearPrevious30 != null,
          hasPrevious90: fiveYearPrevious90 != null,
          hasUsableRange: fiveYearHasUsableRange,
        );
  final frontEndPremiumProfile = _breakevenFrontEndPremiumProfile(
    fiveYearValue: fiveYearValue,
    tenYearValue: value,
    spread: fiveYearTenYearSpread,
    spreadChange30: fiveYearTenYearSpreadChange30,
    fiveYearChange30: fiveYearChange30,
    tenYearChange30: change30,
  );
  final frontEndPremiumScore = frontEndPremiumProfile?.score;
  final frontEndPremiumSignal = frontEndPremiumScore == null
      ? null
      : frontEndPremiumScore >= 65
      ? 1.0
      : 0.0;
  final hasUsableRange = range365 != null && range365 > 0;
  final inflationWatch =
      value > 2.7 ||
          value < 1.2 ||
          (change30 != null && change30.abs() >= 0.25) ||
          (hasUsableRange && (rangePosition >= 0.8 || rangePosition <= 0.2))
      ? 1.0
      : 0.0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final tailRiskScore = _breakeven10yTailRiskScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    overheatingDays: overheatingDays,
    deflationDays: deflationDays,
  );
  final upsideTailRiskScore = _breakeven10yUpsideTailRiskScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    overheatingDays: overheatingDays,
  );
  final downsideTailRiskScore = _breakeven10yDownsideTailRiskScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    deflationDays: deflationDays,
  );
  final coolingConfirmationScore = _breakeven10yCoolingConfirmationScore(
    value: value,
    peakProfile: peakProfile365,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    overheatingDays: overheatingDays,
    tailRiskScore: tailRiskScore,
    inflationWatch: inflationWatch,
  );
  final reaccelerationProfile = _breakeven10yReaccelerationPressureProfile(
    value: value,
    change5: change5,
    change20: change20,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    upperBandDistance: upperBandDistance,
    overheatingDays: overheatingDays,
    inflationWatch: inflationWatch,
  );
  final reaccelerationPressureScore = reaccelerationProfile.pressureScore;
  final coolingSignal = coolingConfirmationScore >= 65 ? 1.0 : 0.0;
  final reaccelerationSignal = reaccelerationPressureScore >= 65 ? 1.0 : 0.0;
  final state = value >= 1.7 && value <= 2.4
      ? MacroSignalState.supportive
      : value > 2.4 && value <= 2.7
      ? MacroSignalState.neutral
      : value > 2.7 && value <= 3.0
      ? MacroSignalState.caution
      : value > 3.0
      ? MacroSignalState.risk
      : value >= 1.2
      ? MacroSignalState.stable
      : MacroSignalState.caution;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.inflationExpectations,
    title: '기대물가',
    subtitle: '시장이 보는 장기 물가',
    state: state,
    valueLabel: '${value.toStringAsFixed(2)}%',
    updatedAt: point.date,
    metrics: {
      'breakeven10y': value,
      'breakeven10yPrevious5': ?previous5,
      'breakeven10yPrevious20': ?previous20,
      'breakeven10yPrevious30': ?previous30,
      'breakeven10yPrevious90': ?previous90,
      'breakeven10yChange5': ?change5,
      'breakeven10yChange20': ?change20,
      'breakeven10yChange30': ?change30,
      'breakeven10yChange90': ?change90,
      'breakeven10yMinimum365': ?minimum365,
      'breakeven10yMaximum365': ?maximum365,
      'breakeven10yRange365': ?range365,
      'breakeven10yPeak365': ?peakProfile365?.peak,
      'breakeven10yDaysSincePeak365': ?peakProfile365?.daysSincePeak.toDouble(),
      'breakeven10yPeakDrawdown': ?peakProfile365 == null
          ? null
          : value - peakProfile365.peak,
      'breakeven10yObservationCount365': observationCount365.toDouble(),
      'breakeven10yFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'breakeven10yFiniteObservationRatio365': ?finiteObservationRatio365,
      'breakeven10yRangePosition': rangePosition,
      'breakeven10yAnchoredDays': anchoredDays.toDouble(),
      'breakeven10yOverheatingDays': overheatingDays.toDouble(),
      'breakeven10yDeflationDays': deflationDays.toDouble(),
      'breakeven10yPhase': phase,
      'breakeven10yUpperBandDistance': upperBandDistance,
      'breakeven10yLowerBandDistance': lowerBandDistance,
      'breakeven5y': ?fiveYearValue,
      'breakeven5yNearestLagDays': ?fiveYearLagMetric,
      'breakeven5yPrevious30': ?fiveYearPrevious30,
      'breakeven5yPrevious90': ?fiveYearPrevious90,
      'breakeven5yChange30': ?fiveYearChange30,
      'breakeven5yChange90': ?fiveYearChange90,
      'breakeven5yObservationCount365': fiveYearObservationCount365.toDouble(),
      'breakeven5yFiniteObservationCount365': fiveYearFiniteObservationCount365
          .toDouble(),
      'breakeven5yFiniteObservationRatio365':
          ?fiveYearFiniteObservationRatio365,
      'breakeven5yQualityScore': ?fiveYearQualityScore,
      'breakeven5y10ySpread': ?fiveYearTenYearSpread,
      'breakeven5y10ySpreadPrevious30': ?fiveYearTenYearSpreadPrevious30,
      'breakeven5y10ySpreadPrevious90': ?fiveYearTenYearSpreadPrevious90,
      'breakeven5y10ySpreadChange30': ?fiveYearTenYearSpreadChange30,
      'breakeven5y10ySpreadChange90': ?fiveYearTenYearSpreadChange90,
      'breakevenFrontEndPremiumScore': ?frontEndPremiumScore,
      'breakevenFrontEndPremiumLevelScore': ?frontEndPremiumProfile?.levelScore,
      'breakevenFrontEndPremiumCurveScore':
          ?frontEndPremiumProfile?.curvePremiumScore,
      'breakevenFrontEndPremiumSpreadChange30Score':
          ?frontEndPremiumProfile?.spreadChange30Score,
      'breakevenFrontEndPremiumFiveYearChange30Score':
          ?frontEndPremiumProfile?.fiveYearChange30Score,
      'breakevenFrontEndPremiumRelativeMomentumScore':
          ?frontEndPremiumProfile?.relativeMomentumScore,
      'breakevenFrontEndPremiumTenYearAnchorMultiplier':
          ?frontEndPremiumProfile?.tenYearAnchorMultiplier,
      'breakevenFrontEndPremiumSignal': ?frontEndPremiumSignal,
      'breakeven10yInflationWatch': inflationWatch,
      'breakeven10yQualityScore': qualityScore,
      'breakeven10yTailRiskScore': tailRiskScore,
      'breakeven10yUpsideTailRiskScore': upsideTailRiskScore,
      'breakeven10yDownsideTailRiskScore': downsideTailRiskScore,
      'breakeven10yReaccelerationPressureScore': reaccelerationPressureScore,
      'breakeven10yReaccelerationLevelScore': reaccelerationProfile.levelScore,
      'breakeven10yReaccelerationChange5Score':
          reaccelerationProfile.change5Score,
      'breakeven10yReaccelerationChange20Score':
          reaccelerationProfile.change20Score,
      'breakeven10yReaccelerationChange30Score':
          reaccelerationProfile.change30Score,
      'breakeven10yReaccelerationChange90Score':
          reaccelerationProfile.change90Score,
      'breakeven10yReaccelerationUpperBandScore':
          reaccelerationProfile.upperBandScore,
      'breakeven10yReaccelerationRangeUpperScore':
          reaccelerationProfile.rangeUpperScore,
      'breakeven10yReaccelerationOverheatingScore':
          reaccelerationProfile.overheatingScore,
      'breakeven10yReaccelerationWatchScore': reaccelerationProfile.watchScore,
      'breakeven10yReaccelerationSignal': reaccelerationSignal,
      'breakeven10yCoolingConfirmationScore': coolingConfirmationScore,
      'breakeven10yCoolingSignal': coolingSignal,
      'deflationRiskThreshold': 1.2,
      'stableThreshold': 1.2,
      'goldilocksLowThreshold': 1.7,
      'goldilocksHighThreshold': 2.4,
      'neutralThreshold': 2.7,
      'cautionThreshold': 3.0,
    },
    detailLines: [
      '기대물가가 너무 높으면 금리 인하 기대가 약해질 수 있습니다.',
      coolingSignal == 1
          ? '1년 고점 이후 기대물가 냉각 확인 점수가 ${coolingConfirmationScore.toStringAsFixed(0)}점입니다. 고점 대비 하락폭, 30/90일 둔화, 균형 밴드 복귀와 과열 해소 여부를 함께 확인합니다.'
          : reaccelerationSignal == 1
          ? '기대물가 재가속 압력 점수가 ${reaccelerationPressureScore.toStringAsFixed(0)}점입니다. 5/20일 단기 상승, 30/90일 모멘텀, 상단 밴드 근접과 1년 범위 상단 압력을 함께 확인합니다.'
          : frontEndPremiumSignal == 1
          ? '5년 기대물가가 10년보다 빠르게 오르며 전단 프리미엄 점수가 ${frontEndPremiumScore!.toStringAsFixed(0)}점입니다. 단기 물가 충격이 장기 기대보다 먼저 재가격되는지 확인합니다.'
          : anchoredDays > 0
          ? '균형 밴드는 $anchoredDays일째 유지 중이며, 30일 변화와 1년 범위 위치로 재가속 또는 디플레 위험을 확인합니다.'
          : upsideTailRiskScore >= downsideTailRiskScore
          ? '현재 균형 밴드 밖에 있어, 상단 이탈과 기대 인플레 재가속 위험을 먼저 확인합니다.'
          : '현재 균형 밴드 밖에 있어, 하단 이탈과 디플레 기대 심화 위험을 먼저 확인합니다.',
    ],
  );
}

double _inflationExpectationPhase({
  required double value,
  required double? change30,
}) {
  if (change30 == null) return 0;
  if (value > 2.4 && change30 >= 0.25) return -2;
  if (value < 1.7 && change30 <= -0.25) return -1;
  if (value >= 1.7 && value <= 2.4 && change30.abs() < 0.15) return 2;
  if (change30 > 0) return 1;
  if (change30 < 0) return -3;
  return 0;
}

final class _Breakeven10yPeakProfile {
  const _Breakeven10yPeakProfile({
    required this.peak,
    required this.daysSincePeak,
  });

  final double peak;
  final int daysSincePeak;
}

_Breakeven10yPeakProfile? _breakeven10yPeakProfile(
  MacroSeries series,
  int days,
) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final latest = sorted.last;
  final cutoff = latest.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var peakPoint = window.first;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    if (point.value >= peakPoint.value) peakPoint = point;
  }

  return _Breakeven10yPeakProfile(
    peak: peakPoint.value,
    daysSincePeak: latest.date.difference(peakPoint.date).inDays,
  );
}

double _breakeven10yCoolingConfirmationScore({
  required double value,
  required _Breakeven10yPeakProfile? peakProfile,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int overheatingDays,
  required double tailRiskScore,
  required double inflationWatch,
}) {
  if (peakProfile == null || peakProfile.daysSincePeak == 0) return 0.0;
  if (peakProfile.peak <= 2.4 || value < 1.7) return 0.0;
  final drawdownPoints = peakProfile.peak - value;
  final drawdownScore = (drawdownPoints / 0.6).clamp(0.0, 1.0) * 24.0;
  final change30Score = (-(change30 ?? 0.0) / 0.3).clamp(0.0, 1.0) * 18.0;
  final change90Score = (-(change90 ?? 0.0) / 0.5).clamp(0.0, 1.0) * 14.0;
  final bandReturnScore = value >= 1.7 && value <= 2.4
      ? 14.0
      : value < 2.7
      ? ((2.7 - value) / 0.3).clamp(0.0, 1.0) * 8.0
      : 0.0;
  final rangeReturnScore = hasUsableRange
      ? rangePosition <= 0.65 && rangePosition >= 0.25
            ? 8.0
            : rangePosition < 0.25
            ? 4.0
            : ((1.0 - rangePosition) / 0.35).clamp(0.0, 1.0) * 8.0
      : 0.0;
  final timeScore = (peakProfile.daysSincePeak / 45.0).clamp(0.0, 1.0) * 8.0;
  final overheatingClearScore = overheatingDays == 0 ? 8.0 : 0.0;
  final tailRiskClearScore = tailRiskScore < 35 ? 6.0 : 0.0;
  final watchClearScore = inflationWatch == 0 ? 8.0 : 0.0;
  return (drawdownScore +
          change30Score +
          change90Score +
          bandReturnScore +
          rangeReturnScore +
          timeScore +
          overheatingClearScore +
          tailRiskClearScore +
          watchClearScore)
      .clamp(0.0, 100.0);
}

final class _BreakevenFrontEndPremiumProfile {
  const _BreakevenFrontEndPremiumProfile({
    required this.score,
    required this.levelScore,
    required this.curvePremiumScore,
    required this.spreadChange30Score,
    required this.fiveYearChange30Score,
    required this.relativeMomentumScore,
    required this.tenYearAnchorMultiplier,
  });

  final double score;
  final double levelScore;
  final double curvePremiumScore;
  final double spreadChange30Score;
  final double fiveYearChange30Score;
  final double relativeMomentumScore;
  final double tenYearAnchorMultiplier;
}

_BreakevenFrontEndPremiumProfile? _breakevenFrontEndPremiumProfile({
  required double? fiveYearValue,
  required double tenYearValue,
  required double? spread,
  required double? spreadChange30,
  required double? fiveYearChange30,
  required double? tenYearChange30,
}) {
  if (fiveYearValue == null || spread == null) return null;
  final levelScore = ((fiveYearValue - 2.35) / 0.55).clamp(0.0, 1.0) * 100.0;
  final curvePremiumScore = (spread / 0.25).clamp(0.0, 1.0) * 100.0;
  final spreadChange30Score =
      ((spreadChange30 ?? 0.0) / 0.25).clamp(0.0, 1.0) * 100.0;
  final fiveYearChange30Score =
      ((fiveYearChange30 ?? 0.0) / 0.30).clamp(0.0, 1.0) * 100.0;
  final relativeMomentum = (fiveYearChange30 ?? 0.0) - (tenYearChange30 ?? 0.0);
  final relativeMomentumScore =
      (relativeMomentum / 0.25).clamp(0.0, 1.0) * 100.0;
  final tenYearAnchorMultiplier = tenYearValue >= 1.7 && tenYearValue <= 3.0
      ? 1.0
      : tenYearValue > 3.0
      ? 0.85
      : 0.70;
  final score =
      ((levelScore * 0.20) +
          (curvePremiumScore * 0.24) +
          (spreadChange30Score * 0.22) +
          (fiveYearChange30Score * 0.18) +
          (relativeMomentumScore * 0.16)) *
      tenYearAnchorMultiplier;
  return _BreakevenFrontEndPremiumProfile(
    score: score.clamp(0.0, 100.0),
    levelScore: levelScore,
    curvePremiumScore: curvePremiumScore,
    spreadChange30Score: spreadChange30Score,
    fiveYearChange30Score: fiveYearChange30Score,
    relativeMomentumScore: relativeMomentumScore,
    tenYearAnchorMultiplier: tenYearAnchorMultiplier,
  );
}

double _breakeven10yTailRiskScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int overheatingDays,
  required int deflationDays,
}) {
  return math.max(
    _breakeven10yUpsideTailRiskScore(
      value: value,
      change30: change30,
      change90: change90,
      rangePosition: rangePosition,
      hasUsableRange: hasUsableRange,
      overheatingDays: overheatingDays,
    ),
    _breakeven10yDownsideTailRiskScore(
      value: value,
      change30: change30,
      change90: change90,
      rangePosition: rangePosition,
      hasUsableRange: hasUsableRange,
      deflationDays: deflationDays,
    ),
  );
}

double _breakeven10yUpsideTailRiskScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int overheatingDays,
}) {
  if (value <= 2.4 && (change30 ?? 0.0) <= 0) return 0.0;
  final levelScore = ((value - 2.4) / 0.6).clamp(0.0, 1.0) * 30.0;
  final change30Score = ((change30 ?? 0.0) / 0.6).clamp(0.0, 1.0) * 20.0;
  final change90Score = ((change90 ?? 0.0) / 1.0).clamp(0.0, 1.0) * 4.0;
  final rangeScore = hasUsableRange
      ? rangePosition.clamp(0.0, 1.0) * 10.0
      : 0.0;
  final overheatingPersistenceScore =
      (overheatingDays / 30.0).clamp(0.0, 1.0) * 50.0;
  final nearTailScore = value > 2.7 ? 4.0 : 0.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          overheatingPersistenceScore +
          nearTailScore)
      .clamp(0.0, 100.0);
}

double _breakeven10yDownsideTailRiskScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int deflationDays,
}) {
  if (value >= 1.7 && (change30 ?? 0.0) >= 0) return 0.0;
  final levelScore = ((1.7 - value) / 0.7).clamp(0.0, 1.0) * 35.0;
  final change30Score = (-(change30 ?? 0.0) / 0.6).clamp(0.0, 1.0) * 20.0;
  final change90Score = (-(change90 ?? 0.0) / 1.0).clamp(0.0, 1.0) * 4.0;
  final rangeScore = hasUsableRange
      ? (1.0 - rangePosition).clamp(0.0, 1.0) * 15.0
      : 0.0;
  final deflationPersistenceScore =
      (deflationDays / 30.0).clamp(0.0, 1.0) * 100.0;
  final nearTailScore = value < 1.2 ? 2.0 : 0.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          deflationPersistenceScore +
          nearTailScore)
      .clamp(0.0, 100.0);
}

final class _Breakeven10yReaccelerationPressureProfile {
  const _Breakeven10yReaccelerationPressureProfile({
    required this.pressureScore,
    required this.levelScore,
    required this.change5Score,
    required this.change20Score,
    required this.change30Score,
    required this.change90Score,
    required this.upperBandScore,
    required this.rangeUpperScore,
    required this.overheatingScore,
    required this.watchScore,
  });

  final double pressureScore;
  final double levelScore;
  final double change5Score;
  final double change20Score;
  final double change30Score;
  final double change90Score;
  final double upperBandScore;
  final double rangeUpperScore;
  final double overheatingScore;
  final double watchScore;
}

_Breakeven10yReaccelerationPressureProfile
_breakeven10yReaccelerationPressureProfile({
  required double value,
  required double? change5,
  required double? change20,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required double upperBandDistance,
  required int overheatingDays,
  required double inflationWatch,
}) {
  final levelScore = ((value - 2.4) / 0.6).clamp(0.0, 1.0) * 100.0;
  final change5Score = ((change5 ?? 0.0) / 0.25).clamp(0.0, 1.0) * 100.0;
  final change20Score = ((change20 ?? 0.0) / 0.35).clamp(0.0, 1.0) * 100.0;
  final change30Score = ((change30 ?? 0.0) / 0.35).clamp(0.0, 1.0) * 100.0;
  final change90Score = ((change90 ?? 0.0) / 0.60).clamp(0.0, 1.0) * 100.0;
  final upperBandScore = ((value - 2.1) / 0.90).clamp(0.0, 1.0) * 100.0;
  final rangeUpperScore = hasUsableRange
      ? ((rangePosition - 0.55) / 0.35).clamp(0.0, 1.0) * 100.0
      : 0.0;
  final overheatingScore = (overheatingDays / 20.0).clamp(0.0, 1.0) * 100.0;
  final watchScore = inflationWatch == 1.0 && upperBandDistance <= 0.0
      ? 100.0
      : 0.0;
  final pressureScore =
      (levelScore * 0.15) +
      (change5Score * 0.14) +
      (change20Score * 0.14) +
      (change30Score * 0.14) +
      (change90Score * 0.10) +
      (upperBandScore * 0.12) +
      (rangeUpperScore * 0.08) +
      (overheatingScore * 0.05) +
      (watchScore * 0.08);
  return _Breakeven10yReaccelerationPressureProfile(
    pressureScore: pressureScore.clamp(0.0, 100.0),
    levelScore: levelScore,
    change5Score: change5Score,
    change20Score: change20Score,
    change30Score: change30Score,
    change90Score: change90Score,
    upperBandScore: upperBandScore,
    rangeUpperScore: rangeUpperScore,
    overheatingScore: overheatingScore,
    watchScore: watchScore,
  );
}

MacroIndicatorStatus _volatility(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.volatility,
      '변동성',
      'VIX 위험 회피',
      'FRED VIX 데이터가 없습니다.',
    );
  }
  final vixSeries = series!;
  final value = point.value;
  if (!value.isFinite) {
    return _unavailable(
      MacroIndicatorId.volatility,
      '변동성',
      'VIX 위험 회피',
      'FRED VIX 데이터가 비정상입니다.',
    );
  }
  final previous5 = _pointDaysAgoFiniteFromDate(
    vixSeries,
    days: 5,
    referenceDate: point.date,
  )?.value;
  final previous30 = _pointDaysAgoFiniteFromDate(
    vixSeries,
    days: 30,
    referenceDate: point.date,
  )?.value;
  final previous90 = _pointDaysAgoFiniteFromDate(
    vixSeries,
    days: 90,
    referenceDate: point.date,
  )?.value;
  final change5 = previous5 == null ? null : value - previous5;
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final minimum365 = _rollingMinimum(vixSeries, 365);
  final maximum365 = _rollingMaximum(vixSeries, 365);
  final range365 = minimum365 == null || maximum365 == null
      ? null
      : maximum365 - minimum365;
  final average365 = _rollingAverage(vixSeries, 365);
  final stdDev365 = _rollingStandardDeviation(vixSeries, 365);
  final zScore365 = average365 == null || stdDev365 == null || stdDev365 == 0
      ? null
      : (value - average365) / stdDev365;
  final percentile365 = _rollingPercentile(vixSeries, 365, value);
  final observationCount365 = _rollingObservationCount(vixSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    vixSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.0
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final calmDays = _consecutiveDaysBelow(vixSeries, 17);
  final complacencyDays = _consecutiveDaysBelow(vixSeries, 13);
  final elevatedDays = _consecutiveDaysAtOrAbove(vixSeries, 26);
  final shockDays = _consecutiveDaysAtOrAbove(vixSeries, 32);
  final peakProfile30 = _vixPeakProfile(vixSeries, 30);
  final phase = _volatilityPhase(value: value, change30: change30);
  final elevatedDistance = 26.0 - value;
  final riskDistance = 32.0 - value;
  final hasUsableRange = range365 != null && range365 > 0;
  final volatilityWatch =
      value >= 32 ||
          (change30 != null && change30 >= 6) ||
          elevatedDays >= 10 ||
          (hasUsableRange && rangePosition >= 0.8)
      ? 1.0
      : 0.0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final shockIntensityScore = _vixShockIntensityScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    elevatedDays: elevatedDays,
    shockDays: shockDays,
  );
  final complacencyCompressionScore = _vixComplacencyCompressionScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    calmDays: calmDays,
    complacencyDays: complacencyDays,
  );
  final regimePressureScore = _vixRegimePressureScore(
    zScore: zScore365,
    percentile: percentile365,
    change30: change30,
    shockIntensityScore: shockIntensityScore,
    complacencyCompressionScore: complacencyCompressionScore,
  );
  final reliefConfirmationScore = _vixReliefConfirmationScore(
    value: value,
    peakProfile: peakProfile30,
    change5: change5,
    change30: change30,
    shockDays: shockDays,
  );
  final peakReliefSignal = reliefConfirmationScore >= 65 ? 1.0 : 0.0;
  final state = value < 13
      ? MacroSignalState.verySupportive
      : value < 17
      ? MacroSignalState.supportive
      : value < 21
      ? MacroSignalState.stable
      : value < 26
      ? MacroSignalState.neutral
      : value < 32
      ? MacroSignalState.caution
      : value < 40
      ? MacroSignalState.risk
      : MacroSignalState.stress;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.volatility,
    title: '변동성',
    subtitle: 'VIX 위험 회피',
    state: state,
    valueLabel: value.toStringAsFixed(1),
    updatedAt: point.date,
    metrics: {
      'vix': value,
      'vixChange5': ?change5,
      'vixPrevious30': ?previous30,
      'vixPrevious90': ?previous90,
      'vixChange30': ?change30,
      'vixChange90': ?change90,
      'vixMinimum365': ?minimum365,
      'vixMaximum365': ?maximum365,
      'vixAverage365': ?average365,
      'vixStdDev365': ?stdDev365,
      'vixZScore365': ?zScore365,
      'vixPercentile365': ?percentile365,
      'vixRange365': ?range365,
      'vixObservationCount365': observationCount365.toDouble(),
      'vixFiniteObservationCount365': finiteObservationCount365.toDouble(),
      'vixFiniteObservationRatio365': ?finiteObservationRatio365,
      'vixRangePosition': rangePosition.toDouble(),
      'vixCalmDays': calmDays.toDouble(),
      'vixComplacencyDays': complacencyDays.toDouble(),
      'vixElevatedDays': elevatedDays.toDouble(),
      'vixShockDays': shockDays.toDouble(),
      'vixPeak30': ?peakProfile30?.peak,
      'vixDaysSincePeak30': ?peakProfile30?.daysSincePeak.toDouble(),
      'vixPeakDrawdownPct': ?peakProfile30?.drawdownPct,
      'vixReliefConfirmationScore': reliefConfirmationScore,
      'vixPeakReliefSignal': peakReliefSignal,
      'vixPhase': phase,
      'vixElevatedDistance': elevatedDistance,
      'vixRiskDistance': riskDistance,
      'vixVolatilityWatch': volatilityWatch,
      'vixQualityScore': qualityScore,
      'vixShockIntensityScore': shockIntensityScore,
      'vixComplacencyCompressionScore': complacencyCompressionScore,
      'vixRegimePressureScore': ?regimePressureScore,
      'complacencyThreshold': 13.0,
      'supportiveThreshold': 17.0,
      'stableThreshold': 21.0,
      'neutralThreshold': 26.0,
      'cautionThreshold': 32.0,
      'riskThreshold': 40.0,
    },
    detailLines: [
      'VIX는 S&P 500 옵션시장이 예상하는 단기 흔들림입니다.',
      elevatedDays > 0
          ? '상승 변동성 구간은 $elevatedDays일째이며, 30일 변화, 1년 범위 위치, 정규화 국면압력으로 충격의 속도를 확인합니다.'
          : peakReliefSignal == 1
          ? '최근 VIX 고점 이후 ${peakProfile30?.daysSincePeak ?? 0}일이 지나며 완화 확인 점수가 ${reliefConfirmationScore.toStringAsFixed(0)}점입니다. 고점 대비 하락폭과 5/30일 변화로 정점 통과 여부를 확인합니다.'
          : complacencyDays > 0
          ? '과안도 구간은 $complacencyDays일째이며, 낮은 VIX와 하단 위치가 누적될수록 변동성 재확대 위험과 정규화 국면압력을 함께 감시합니다.'
          : '현재 상승 변동성 구간은 아니며, 30일 변화, 1년 범위 위치, 정규화 국면압력으로 변동성 급등 전환을 감시합니다.',
    ],
  );
}

class _VixPeakProfile {
  const _VixPeakProfile({
    required this.peak,
    required this.daysSincePeak,
    required this.drawdownPct,
  });

  final double peak;
  final int daysSincePeak;
  final double drawdownPct;
}

_VixPeakProfile? _vixPeakProfile(MacroSeries series, int days) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final cutoff = sorted.last.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var peak = window.first.value;
  var peakPoint = window.first;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    final value = point.value;
    if (value >= peak) {
      peak = value;
      peakPoint = point;
    }
  }

  final latest = window.last.value;
  final drawdownPct = peak == 0 ? 0.0 : ((latest / peak) - 1.0) * 100.0;
  return _VixPeakProfile(
    peak: peak,
    daysSincePeak: window.last.date.difference(peakPoint.date).inDays,
    drawdownPct: drawdownPct,
  );
}

double _vixShockIntensityScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int elevatedDays,
  required int shockDays,
}) {
  final levelScore = ((value - 17.0) / 23.0).clamp(0.0, 1.0) * 30.0;
  final change30Score = ((change30 ?? 0.0) / 10.0).clamp(0.0, 1.0) * 20.0;
  final change90Score = ((change90 ?? 0.0) / 16.0).clamp(0.0, 1.0) * 12.0;
  final rangeScore = hasUsableRange
      ? rangePosition.clamp(0.0, 1.0) * 15.0
      : 0.0;
  final elevatedPersistenceScore = (elevatedDays / 20.0).clamp(0.0, 1.0) * 14.0;
  final shockPersistenceScore = (shockDays / 10.0).clamp(0.0, 1.0) * 9.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          elevatedPersistenceScore +
          shockPersistenceScore)
      .clamp(0.0, 100.0);
}

double _vixComplacencyCompressionScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int calmDays,
  required int complacencyDays,
}) {
  final levelScore = ((17.0 - value) / 7.0).clamp(0.0, 1.0) * 25.0;
  final change30Score = (-((change30 ?? 0.0)) / 8.0).clamp(0.0, 1.0) * 20.0;
  final change90Score = (-((change90 ?? 0.0)) / 12.0).clamp(0.0, 1.0) * 12.0;
  final rangeScore = hasUsableRange
      ? (1.0 - rangePosition).clamp(0.0, 1.0) * 15.0
      : 0.0;
  final calmPersistenceScore = (calmDays / 20.0).clamp(0.0, 1.0) * 14.0;
  final complacencyPersistenceScore =
      (complacencyDays / 10.0).clamp(0.0, 1.0) * 14.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          calmPersistenceScore +
          complacencyPersistenceScore)
      .clamp(0.0, 100.0);
}

double _vixReliefConfirmationScore({
  required double value,
  required _VixPeakProfile? peakProfile,
  required double? change5,
  required double? change30,
  required int shockDays,
}) {
  if (peakProfile == null) return 0.0;
  if (peakProfile.peak < 26.0) return 0.0;
  final peakScore = ((peakProfile.peak - 21.0) / 15.0).clamp(0.0, 1.0) * 15.0;
  final drawdownScore =
      (-peakProfile.drawdownPct / 30.0).clamp(0.0, 1.0) * 25.0;
  final change5Score = (-(change5 ?? 0.0) / 8.0).clamp(0.0, 1.0) * 20.0;
  final change30Score = (-(change30 ?? 0.0) / 12.0).clamp(0.0, 1.0) * 15.0;
  final timeScore = (peakProfile.daysSincePeak / 5.0).clamp(0.0, 1.0) * 10.0;
  final levelScore = value < 21
      ? 10.0
      : value < 26
      ? 8.0
      : value < 32
      ? 3.0
      : 0.0;
  final shockClearScore = shockDays == 0 ? 5.0 : 0.0;
  return (peakScore +
          drawdownScore +
          change5Score +
          change30Score +
          timeScore +
          levelScore +
          shockClearScore)
      .clamp(0.0, 100.0);
}

double? _vixRegimePressureScore({
  required double? zScore,
  required double? percentile,
  required double? change30,
  required double shockIntensityScore,
  required double complacencyCompressionScore,
}) {
  if (zScore == null || percentile == null) return null;
  final highZScorePressure = ((zScore + 0.5) / 2.5).clamp(0.0, 1.0);
  final highPercentilePressure = ((percentile - 0.50) / 0.45).clamp(0.0, 1.0);
  final lowPercentileCompression = ((0.20 - percentile) / 0.20).clamp(0.0, 1.0);
  final risingPressure = ((change30 ?? 0.0) / 8.0).clamp(0.0, 1.0);
  final shockPressure = shockIntensityScore / 100.0;
  final complacencyPressure = complacencyCompressionScore / 100.0;
  return ((highZScorePressure * 28.0) +
          (highPercentilePressure * 24.0) +
          (risingPressure * 16.0) +
          (shockPressure * 18.0) +
          (lowPercentileCompression * 8.0) +
          (complacencyPressure * 6.0))
      .clamp(0.0, 100.0);
}

double _volatilityPhase({required double value, required double? change30}) {
  if (change30 == null) return 0;
  if (value >= 26 && change30 >= 6) return -2;
  if (change30 >= 3) return -1;
  if (value < 17 && change30 <= -3) return 2;
  if (change30 <= -3) return 1;
  return 0;
}

MacroIndicatorStatus _fedLiquidity(MacroSeries? walcl, MacroSeries? rrp) {
  final point = walcl == null ? null : _latestSortedPoint(walcl);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.fedLiquidity,
      'Fed 유동성',
      'Fed 자산 흐름',
      'FRED Fed 자산 데이터가 없습니다.',
    );
  }
  if (!point.value.isFinite) {
    return _unavailable(
      MacroIndicatorId.fedLiquidity,
      'Fed 유동성',
      'Fed 자산 흐름',
      'FRED Fed 자산 데이터가 비정상입니다.',
    );
  }
  final walclSeries = walcl!;
  final value = point.value / 1000;
  final previous30 = _millionsToBillions(_valueDaysAgoFinite(walclSeries, 30));
  final previous90 = _millionsToBillions(_valueDaysAgoFinite(walclSeries, 90));
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final change30Pct = previous30 == null || previous30 == 0
      ? null
      : ((value - previous30) / previous30) * 100;
  final change90Pct = previous90 == null || previous90 == 0
      ? null
      : ((value - previous90) / previous90) * 100;
  final balanceMinimum365 = _millionsToBillions(
    _rollingMinimum(walclSeries, 365),
  );
  final balanceMaximum365 = _millionsToBillions(
    _rollingMaximum(walclSeries, 365),
  );
  final troughProfile365 = _fedLiquidityTroughProfile(walclSeries, 365);
  final balanceRange365 = balanceMinimum365 == null || balanceMaximum365 == null
      ? null
      : balanceMaximum365 - balanceMinimum365;
  final observationCount365 = _rollingObservationCount(walclSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    walclSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final balanceRangePosition =
      balanceMinimum365 == null ||
          balanceMaximum365 == null ||
          balanceMaximum365 == balanceMinimum365
      ? 0.0
      : ((value - balanceMinimum365) / (balanceMaximum365 - balanceMinimum365))
            .clamp(0.0, 1.0);
  final rrpPoint = rrp == null
      ? null
      : _latestSortedFinitePointOnOrBefore(rrp, point.date);
  final rrpValue = _millionsToBillions(rrpPoint?.value);
  final netLiquidity = rrpValue == null ? null : value - rrpValue;
  final rrpAbsorptionRatio = rrpValue == null || value == 0
      ? null
      : (rrpValue / value).clamp(0.0, 1.0);
  final netLiquidityCoverageRatio = netLiquidity == null || value == 0
      ? null
      : (netLiquidity / value).clamp(0.0, 1.0);
  final expansionDays = _consecutiveWindowPercentAtOrAbove(
    walclSeries,
    days: 90,
    threshold: 2.0,
  );
  final contractionDays = _consecutiveWindowPercentAtOrBelow(
    walclSeries,
    days: 90,
    threshold: -2.0,
  );
  final stressDays = _consecutiveWindowPercentAtOrBelow(
    walclSeries,
    days: 90,
    threshold: -4.0,
  );
  final phase = _liquidityPhase(change90Pct);
  final neutralDistance = change90Pct == null ? null : change90Pct - (-0.5);
  final stressDistance = change90Pct == null ? null : change90Pct - (-4.0);
  final hasUsableRange = balanceRange365 != null && balanceRange365 > 0;
  final liquidityWatch =
      change90Pct != null &&
          (change90Pct < -4.0 ||
              (change30Pct != null && change30Pct <= -1.5) ||
              contractionDays >= 30 ||
              (hasUsableRange && balanceRangePosition <= 0.2))
      ? 1.0
      : 0.0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final stressIntensityScore = _fedLiquidityStressIntensityScore(
    change30Pct: change30Pct,
    change90Pct: change90Pct,
    balanceRangePosition: balanceRangePosition,
    hasUsableRange: hasUsableRange,
    rrpAbsorptionRatio: rrpAbsorptionRatio,
    contractionDays: contractionDays,
    stressDays: stressDays,
  );
  final bufferScore = _fedLiquidityBufferScore(
    change90Pct: change90Pct,
    balanceRangePosition: balanceRangePosition,
    hasUsableRange: hasUsableRange,
    netLiquidityCoverageRatio: netLiquidityCoverageRatio,
    rrpAbsorptionRatio: rrpAbsorptionRatio,
    expansionDays: expansionDays,
  );
  final reexpansionConfirmationScore =
      _fedLiquidityReexpansionConfirmationScore(
        value: value,
        troughProfile: troughProfile365,
        change30Pct: change30Pct,
        change90Pct: change90Pct,
        balanceRangePosition: balanceRangePosition,
        hasUsableRange: hasUsableRange,
        netLiquidityCoverageRatio: netLiquidityCoverageRatio,
        rrpAbsorptionRatio: rrpAbsorptionRatio,
        expansionDays: expansionDays,
        contractionDays: contractionDays,
      );
  final reexpansionSignal = reexpansionConfirmationScore >= 65 ? 1.0 : 0.0;
  final stateValue = change90Pct ?? 0.0;
  final state = stateValue >= 2.0
      ? MacroSignalState.supportive
      : stateValue >= -0.5
      ? MacroSignalState.stable
      : stateValue >= -2.0
      ? MacroSignalState.neutral
      : stateValue >= -4.0
      ? MacroSignalState.caution
      : MacroSignalState.risk;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.fedLiquidity,
    title: 'Fed 유동성',
    subtitle: '중앙은행 유동성 방향',
    state: state,
    valueLabel: '${stateValue.toStringAsFixed(1)}%/90D',
    updatedAt: point.date,
    metrics: {
      'fedBalanceSheet': value,
      'fedBalanceSheetPrevious30': ?previous30,
      'fedBalanceSheetPrevious90': ?previous90,
      'fedBalanceSheetChange30': ?change30,
      'fedBalanceSheetChange90': ?change90,
      'fedBalanceSheetChange30Pct': ?change30Pct,
      'fedBalanceSheetChange90Pct': ?change90Pct,
      'fedBalanceSheetMinimum365': ?balanceMinimum365,
      'fedBalanceSheetMaximum365': ?balanceMaximum365,
      'fedBalanceSheetRange365': ?balanceRange365,
      'fedBalanceSheetTrough365': ?troughProfile365?.trough,
      'fedBalanceSheetDaysSinceTrough365': ?troughProfile365?.daysSinceTrough
          .toDouble(),
      'fedBalanceSheetTroughRecovery': ?troughProfile365 == null
          ? null
          : value - troughProfile365.trough,
      'fedBalanceSheetTroughRecoveryPct':
          ?troughProfile365 == null || troughProfile365.trough == 0
          ? null
          : ((value - troughProfile365.trough) / troughProfile365.trough) * 100,
      'fedBalanceSheetObservationCount365': observationCount365.toDouble(),
      'fedBalanceSheetFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'fedBalanceSheetFiniteObservationRatio365': ?finiteObservationRatio365,
      'fedBalanceSheetRangePosition': balanceRangePosition,
      'reverseRepo': ?rrpValue,
      'netLiquidity': ?netLiquidity,
      'reverseRepoAbsorptionRatio': ?rrpAbsorptionRatio,
      'netLiquidityCoverageRatio': ?netLiquidityCoverageRatio,
      'fedLiquidityExpansionDays': expansionDays.toDouble(),
      'fedLiquidityContractionDays': contractionDays.toDouble(),
      'fedLiquidityStressDays': stressDays.toDouble(),
      'fedLiquidityPhase': phase,
      'fedLiquidityNeutralDistance': ?neutralDistance,
      'fedLiquidityStressDistance': ?stressDistance,
      'fedLiquidityWatch': liquidityWatch,
      'fedLiquidityQualityScore': qualityScore,
      'fedLiquidityStressIntensityScore': stressIntensityScore,
      'fedLiquidityBufferScore': ?bufferScore,
      'fedLiquidityReexpansionConfirmationScore': reexpansionConfirmationScore,
      'fedLiquidityReexpansionSignal': reexpansionSignal,
      'supportiveThreshold': 2.0,
      'stableThreshold': -0.5,
      'neutralThreshold': -2.0,
      'cautionThreshold': -4.0,
    },
    detailLines: [
      '최근 90일 Fed 자산 흐름으로 유동성 방향을 봅니다.',
      reexpansionSignal == 1
          ? '1년 저점 이후 WALCL 재팽창 확인 점수가 ${reexpansionConfirmationScore.toStringAsFixed(0)}점입니다. 저점 대비 회복, 30/90일 방향, 순유동성 커버와 RRP 흡수율을 함께 확인합니다.'
          : contractionDays > 0
          ? '90일 축소 구간은 $contractionDays일째이며, 30일 변화율과 1년 범위 위치로 긴축 속도를 확인합니다.'
          : bufferScore != null && bufferScore >= 70
          ? '순유동성 완충 점수가 높아 시장에 남는 달러 여력이 우호적이며, RRP 흡수율과 90일 WALCL 방향을 함께 확인합니다.'
          : '현재 90일 축소 구간은 아니며, 30일 변화율과 1년 범위 위치로 유동성 악화 전환을 감시합니다.',
    ],
  );
}

double _fedLiquidityStressIntensityScore({
  required double? change30Pct,
  required double? change90Pct,
  required double balanceRangePosition,
  required bool hasUsableRange,
  required double? rrpAbsorptionRatio,
  required int contractionDays,
  required int stressDays,
}) {
  final change90Score = ((-(change90Pct ?? 0.0)) / 6.0).clamp(0.0, 1.0) * 30.0;
  final change30Score = ((-(change30Pct ?? 0.0)) / 2.5).clamp(0.0, 1.0) * 18.0;
  final rangeStress = hasUsableRange ? 1.0 - balanceRangePosition : 0.0;
  final rangeScore = rangeStress.clamp(0.0, 1.0) * 14.0;
  final absorptionScore =
      ((rrpAbsorptionRatio ?? 0.0) / 0.18).clamp(0.0, 1.0) * 12.0;
  final contractionScore = (contractionDays / 30.0).clamp(0.0, 1.0) * 16.0;
  final stressPersistenceScore = (stressDays / 15.0).clamp(0.0, 1.0) * 10.0;
  return (change90Score +
          change30Score +
          rangeScore +
          absorptionScore +
          contractionScore +
          stressPersistenceScore)
      .clamp(0.0, 100.0);
}

double? _fedLiquidityBufferScore({
  required double? change90Pct,
  required double balanceRangePosition,
  required bool hasUsableRange,
  required double? netLiquidityCoverageRatio,
  required double? rrpAbsorptionRatio,
  required int expansionDays,
}) {
  if (netLiquidityCoverageRatio == null) return null;
  final coverageScore =
      (netLiquidityCoverageRatio / 0.95).clamp(0.0, 1.0) * 35.0;
  final changeScore = ((change90Pct ?? 0.0) / 4.0).clamp(0.0, 1.0) * 20.0;
  final rangeScore = hasUsableRange
      ? balanceRangePosition.clamp(0.0, 1.0) * 15.0
      : 0.0;
  final expansionScore = (expansionDays / 30.0).clamp(0.0, 1.0) * 20.0;
  final absorptionReliefScore =
      (1.0 - ((rrpAbsorptionRatio ?? 0.0) / 0.18).clamp(0.0, 1.0)) * 10.0;
  return (coverageScore +
          changeScore +
          rangeScore +
          expansionScore +
          absorptionReliefScore)
      .clamp(0.0, 100.0);
}

final class _FedLiquidityTroughProfile {
  const _FedLiquidityTroughProfile({
    required this.trough,
    required this.daysSinceTrough,
  });

  final double trough;
  final int daysSinceTrough;
}

_FedLiquidityTroughProfile? _fedLiquidityTroughProfile(
  MacroSeries series,
  int days,
) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final latest = sorted.last;
  final cutoff = latest.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var troughPoint = window.first;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    if (point.value <= troughPoint.value) troughPoint = point;
  }

  return _FedLiquidityTroughProfile(
    trough: troughPoint.value / 1000,
    daysSinceTrough: latest.date.difference(troughPoint.date).inDays,
  );
}

double _fedLiquidityReexpansionConfirmationScore({
  required double value,
  required _FedLiquidityTroughProfile? troughProfile,
  required double? change30Pct,
  required double? change90Pct,
  required double balanceRangePosition,
  required bool hasUsableRange,
  required double? netLiquidityCoverageRatio,
  required double? rrpAbsorptionRatio,
  required int expansionDays,
  required int contractionDays,
}) {
  if (troughProfile == null || troughProfile.daysSinceTrough == 0) return 0.0;
  final recoveryPct = troughProfile.trough == 0
      ? 0.0
      : ((value - troughProfile.trough) / troughProfile.trough) * 100.0;
  final recoveryScore = (recoveryPct / 4.0).clamp(0.0, 1.0) * 26.0;
  final change30Score = ((change30Pct ?? 0.0) / 1.5).clamp(0.0, 1.0) * 14.0;
  final change90Score = ((change90Pct ?? 0.0) / 3.0).clamp(0.0, 1.0) * 14.0;
  final rangeScore = hasUsableRange
      ? balanceRangePosition.clamp(0.0, 1.0) * 10.0
      : 0.0;
  final coverageScore =
      ((netLiquidityCoverageRatio ?? 0.0) / 0.95).clamp(0.0, 1.0) * 14.0;
  final absorptionReliefScore =
      (1.0 - ((rrpAbsorptionRatio ?? 0.0) / 0.12).clamp(0.0, 1.0)) * 6.0;
  final timeScore =
      (troughProfile.daysSinceTrough / 45.0).clamp(0.0, 1.0) * 6.0;
  final expansionScore = (expansionDays / 30.0).clamp(0.0, 1.0) * 8.0;
  final contractionClearScore = contractionDays == 0 ? 2.0 : 0.0;
  return (recoveryScore +
          change30Score +
          change90Score +
          rangeScore +
          coverageScore +
          absorptionReliefScore +
          timeScore +
          expansionScore +
          contractionClearScore)
      .clamp(0.0, 100.0);
}

double? _millionsToBillions(double? value) {
  if (value == null) return null;
  return value / 1000;
}

MacroDataPoint? _latestSortedFinitePointOnOrBefore(
  MacroSeries series,
  DateTime date,
) {
  final sorted = _sortedMacroPoints(series);
  for (var index = sorted.length - 1; index >= 0; index -= 1) {
    final point = sorted[index];
    if (point.date.isAfter(date) || !point.value.isFinite) continue;
    return point;
  }
  return null;
}

int _consecutiveWindowPercentAtOrAbove(
  MacroSeries series, {
  required int days,
  required double threshold,
}) {
  return _consecutiveWindowPercent(
    series,
    days: days,
    predicate: (value) => value >= threshold,
  );
}

int _consecutiveWindowPercentAtOrBelow(
  MacroSeries series, {
  required int days,
  required double threshold,
}) {
  return _consecutiveWindowPercent(
    series,
    days: days,
    predicate: (value) => value <= threshold,
  );
}

int _consecutiveWindowPercent(
  MacroSeries series, {
  required int days,
  required bool Function(double value) predicate,
}) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || !sorted.last.value.isFinite) return 0;
  final latestChange = _windowPercentChange(sorted, sorted.length - 1, days);
  if (latestChange == null || !predicate(latestChange)) return 0;
  var first = sorted.last;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite) break;
    final change = _windowPercentChange(sorted, index, days);
    if (change == null || !predicate(change)) break;
    first = point;
  }
  return sorted.last.date.difference(first.date).inDays + 1;
}

double? _windowPercentChange(List<MacroDataPoint> sorted, int index, int days) {
  final current = sorted[index];
  if (!current.value.isFinite) return null;
  final cutoff = current.date.subtract(Duration(days: days));
  for (var previousIndex = index - 1; previousIndex >= 0; previousIndex -= 1) {
    final previous = sorted[previousIndex];
    if (previous.date.isAfter(cutoff) || !previous.value.isFinite) continue;
    if (previous.value == 0) return null;
    return ((current.value - previous.value) / previous.value) * 100;
  }
  return null;
}

double _liquidityPhase(double? change90Pct) {
  if (change90Pct == null) return 0;
  if (change90Pct >= 2.0) return 2;
  if (change90Pct > -0.5) return 1;
  if (change90Pct <= -4.0) return -2;
  if (change90Pct < -2.0) return -1;
  return 0;
}

MacroSeries _cfnaiSyntheticMa3(MacroSeries series) {
  final sorted = _sortedMacroPoints(series);
  final points = <MacroDataPoint>[];
  for (var index = 0; index < sorted.length; index += 1) {
    final windowStart = index - 2 < 0 ? 0 : index - 2;
    final windowSize = index - windowStart + 1;
    var sum = 0.0;
    for (var j = windowStart; j <= index; j += 1) {
      sum += sorted[j].value;
    }
    points.add(
      MacroDataPoint(date: sorted[index].date, value: sum / windowSize),
    );
  }
  return MacroSeries(
    id: '${series.id}_SYNTH_MA3',
    title: series.title,
    points: points,
  );
}

MacroSeries? _cfnaiEffectiveMa3Series(
  MacroSeries? cfnaiMa3,
  MacroSeries? cfnai,
) {
  if (cfnaiMa3 != null) return cfnaiMa3;
  if (cfnai == null) return null;
  final synthetic = _cfnaiSyntheticMa3(cfnai);
  if (synthetic.points.isEmpty) return cfnai;
  return synthetic;
}

MacroIndicatorStatus _growthCycle(
  MacroSeries? cfnaiSeries,
  MacroSeries? cfnaiMa3Series,
) {
  final effectiveSeries = _cfnaiEffectiveMa3Series(cfnaiMa3Series, cfnaiSeries);
  final point = effectiveSeries == null
      ? null
      : _latestSortedPoint(effectiveSeries);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.growthCycle,
      '경기 사이클',
      'CFNAI 경기활동지수',
      'FRED CFNAI 데이터가 없습니다.',
    );
  }
  if (!point.value.isFinite) {
    return _unavailable(
      MacroIndicatorId.growthCycle,
      '경기 사이클',
      'CFNAI 경기활동지수',
      'FRED CFNAI 데이터가 비정상입니다.',
    );
  }
  final ma3Series = effectiveSeries!;
  final value = point.value;
  final previous30 = _valueDaysAgoFinite(ma3Series, 30);
  final previous90 = _valueDaysAgoFinite(ma3Series, 90);
  final change30 = previous30 == null ? null : value - previous30;
  final change90 = previous90 == null ? null : value - previous90;
  final minimum365 = _rollingMinimum(ma3Series, 365);
  final maximum365 = _rollingMaximum(ma3Series, 365);
  final troughProfile365 = _cfnaiTroughProfile(ma3Series, 365);
  final observationCount365 = _rollingObservationCount(ma3Series, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    ma3Series,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final range365 = minimum365 == null || maximum365 == null
      ? null
      : maximum365 - minimum365;
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.0
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final expansionMonths = _consecutiveObservationsAtOrAbove(ma3Series, 0.0);
  final contractionMonths = _consecutiveObservationsBelow(ma3Series, 0.0);
  final recessionRiskMonths = _consecutiveObservationsBelow(ma3Series, -0.70);
  final phase = _growthCyclePhase(value: value, change30: change30);
  final expansionDistance = value - 0.0;
  final recessionRiskDistance = value - (-0.70);
  final hasUsableRange = range365 != null && range365 > 0;
  // 단월 CFNAI 원시값(모멘텀 보조 정보). 상태 판정에는 영향을 주지 않는다.
  final monthlyPoint = cfnaiSeries == null
      ? null
      : _latestSortedPoint(cfnaiSeries);
  final monthlyValue = monthlyPoint != null && monthlyPoint.value.isFinite
      ? monthlyPoint.value
      : null;
  final monthlyPrevious30 = cfnaiSeries == null
      ? null
      : _valueDaysAgoFinite(cfnaiSeries, 30);
  final monthlyChange30 = monthlyValue == null || monthlyPrevious30 == null
      ? null
      : monthlyValue - monthlyPrevious30;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final downturnPressureScore = _cfnaiDownturnPressureScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    contractionMonths: contractionMonths,
    recessionRiskMonths: recessionRiskMonths,
  );
  final expansionMomentumScore = _cfnaiExpansionMomentumScore(
    value: value,
    change30: change30,
    change90: change90,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    expansionMonths: expansionMonths,
  );
  final reaccelerationConfirmationScore =
      _cfnaiReaccelerationConfirmationScore(
        value: value,
        troughProfile: troughProfile365,
        change30: change30,
        change90: change90,
        expansionMonths: expansionMonths,
        contractionMonths: contractionMonths,
      );
  final reaccelerationSignal = reaccelerationConfirmationScore >= 65
      ? 1.0
      : 0.0;
  final growthWatch =
      value < -0.35 ||
          (change30 != null && change30 <= -0.20) ||
          contractionMonths >= 2 ||
          (hasUsableRange && rangePosition <= 0.2)
      ? 1.0
      : 0.0;
  final state = value > 0.70
      ? MacroSignalState.caution
      : value >= 0.30
      ? MacroSignalState.verySupportive
      : value >= 0.10
      ? MacroSignalState.supportive
      : value >= 0.0
      ? MacroSignalState.stable
      : value >= -0.35
      ? MacroSignalState.caution
      : value >= -0.70
      ? MacroSignalState.risk
      : MacroSignalState.stress;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.growthCycle,
    title: '경기 사이클',
    subtitle: 'CFNAI 경기활동지수',
    state: state,
    valueLabel: value.toStringAsFixed(2),
    updatedAt: point.date,
    metrics: {
      'cfnaiMa3': value,
      'cfnaiMa3Previous30': ?previous30,
      'cfnaiMa3Previous90': ?previous90,
      'cfnaiMa3Change30': ?change30,
      'cfnaiMa3Change90': ?change90,
      'cfnaiMa3Minimum365': ?minimum365,
      'cfnaiMa3Maximum365': ?maximum365,
      'cfnaiMa3Range365': ?range365,
      'cfnaiMa3Trough365': ?troughProfile365?.trough,
      'cfnaiMa3ObservationsSinceTrough365': ?troughProfile365
          ?.observationsSinceTrough
          .toDouble(),
      'cfnaiMa3TroughRecovery': ?troughProfile365 == null
          ? null
          : value - troughProfile365.trough,
      'cfnaiMa3ObservationCount365': observationCount365.toDouble(),
      'cfnaiMa3FiniteObservationCount365': finiteObservationCount365.toDouble(),
      'cfnaiMa3FiniteObservationRatio365': ?finiteObservationRatio365,
      'cfnaiMa3RangePosition': rangePosition,
      'cfnaiMa3ExpansionMonths': expansionMonths.toDouble(),
      'cfnaiMa3ContractionMonths': contractionMonths.toDouble(),
      'cfnaiMa3RecessionRiskMonths': recessionRiskMonths.toDouble(),
      'cfnaiMa3Phase': phase,
      'cfnaiMa3ExpansionDistance': expansionDistance,
      'cfnaiMa3RecessionRiskDistance': recessionRiskDistance,
      'cfnaiMa3GrowthWatch': growthWatch,
      'cfnaiMa3QualityScore': qualityScore,
      'cfnaiMa3DownturnPressureScore': downturnPressureScore,
      'cfnaiMa3ExpansionMomentumScore': expansionMomentumScore,
      'cfnaiMa3ReaccelerationConfirmationScore': reaccelerationConfirmationScore,
      'cfnaiMa3ReaccelerationSignal': reaccelerationSignal,
      'cfnaiMonthly': ?monthlyValue,
      'cfnaiMonthlyChange30': ?monthlyChange30,
      'boomThreshold': 0.70,
      'supportiveThreshold': 0.30,
      'expansionThreshold': 0.0,
      'contractionThreshold': -0.35,
      'recessionRiskThreshold': -0.70,
    },
    detailLines: [
      'CFNAI 3개월 평균이 0을 넘으면 추세 이상 성장, 0 아래면 추세 이하 성장으로 해석합니다.',
      expansionMonths > 0
          ? reaccelerationSignal == 1
                ? '경기 확장 구간이 $expansionMonths개월째이며, 1년 저점 이후 재확장 확인 점수가 ${reaccelerationConfirmationScore.toStringAsFixed(0)}점입니다. 0선 회복과 저점 대비 회복폭을 함께 확인합니다.'
                : '경기 확장 구간이 $expansionMonths개월째 이어지고 있으며, 확장탄력 점수와 30/90일 변화로 확산 강도를 확인합니다.'
          : '경기 위축 구간이 $contractionMonths개월째 이어지고 있어, -0.35선 하회와 -0.70선 접근 여부를 함께 확인합니다.',
    ],
  );
}

double _cfnaiDownturnPressureScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int contractionMonths,
  required int recessionRiskMonths,
}) {
  final levelScore = ((0.0 - value) / 0.8).clamp(0.0, 1.0) * 30.0;
  final change30Score = ((-(change30 ?? 0.0)) / 0.4).clamp(0.0, 1.0) * 20.0;
  final change90Score = ((-(change90 ?? 0.0)) / 0.8).clamp(0.0, 1.0) * 12.0;
  final rangeScore = hasUsableRange
      ? (1.0 - rangePosition).clamp(0.0, 1.0) * 14.0
      : 0.0;
  final contractionScore = (contractionMonths / 6.0).clamp(0.0, 1.0) * 14.0;
  final recessionScore = (recessionRiskMonths / 3.0).clamp(0.0, 1.0) * 10.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          contractionScore +
          recessionScore)
      .clamp(0.0, 100.0);
}

double _cfnaiExpansionMomentumScore({
  required double value,
  required double? change30,
  required double? change90,
  required double rangePosition,
  required bool hasUsableRange,
  required int expansionMonths,
}) {
  final levelScore = ((value - 0.0) / 0.8).clamp(0.0, 1.0) * 30.0;
  final change30Score = ((change30 ?? 0.0) / 0.4).clamp(0.0, 1.0) * 20.0;
  final change90Score = ((change90 ?? 0.0) / 0.8).clamp(0.0, 1.0) * 12.0;
  final rangeScore = hasUsableRange
      ? rangePosition.clamp(0.0, 1.0) * 14.0
      : 0.0;
  final expansionScore = (expansionMonths / 6.0).clamp(0.0, 1.0) * 24.0;
  return (levelScore +
          change30Score +
          change90Score +
          rangeScore +
          expansionScore)
      .clamp(0.0, 100.0);
}

final class _CfnaiTroughProfile {
  const _CfnaiTroughProfile({
    required this.trough,
    required this.observationsSinceTrough,
  });

  final double trough;
  final int observationsSinceTrough;
}

_CfnaiTroughProfile? _cfnaiTroughProfile(MacroSeries series, int days) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final cutoff = sorted.last.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var trough = window.first.value;
  var troughIndex = 0;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    if (point.value <= trough) {
      trough = point.value;
      troughIndex = index;
    }
  }

  return _CfnaiTroughProfile(
    trough: trough,
    observationsSinceTrough: window.length - troughIndex - 1,
  );
}

double _cfnaiReaccelerationConfirmationScore({
  required double value,
  required _CfnaiTroughProfile? troughProfile,
  required double? change30,
  required double? change90,
  required int expansionMonths,
  required int contractionMonths,
}) {
  if (troughProfile == null || troughProfile.trough >= 0.0) return 0.0;
  if (troughProfile.observationsSinceTrough == 0) return 0.0;
  final troughDepthScore =
      ((0.0 - troughProfile.trough) / 0.8).clamp(0.0, 1.0) * 18.0;
  final recoveryScore =
      ((value - troughProfile.trough) / 0.8).clamp(0.0, 1.0) * 24.0;
  final change30Score = ((change30 ?? 0.0) / 0.4).clamp(0.0, 1.0) * 16.0;
  final change90Score = ((change90 ?? 0.0) / 0.8).clamp(0.0, 1.0) * 12.0;
  final timeScore =
      (troughProfile.observationsSinceTrough / 3.0).clamp(0.0, 1.0) * 10.0;
  final expansionClearScore = value >= 0.0
      ? 10.0
      : value >= -0.35
      ? 4.0
      : 0.0;
  final expansionPersistenceScore =
      (expansionMonths / 3.0).clamp(0.0, 1.0) * 6.0;
  final contractionClearScore = contractionMonths == 0 ? 4.0 : 0.0;
  return (troughDepthScore +
          recoveryScore +
          change30Score +
          change90Score +
          timeScore +
          expansionClearScore +
          expansionPersistenceScore +
          contractionClearScore)
      .clamp(0.0, 100.0);
}

int _consecutiveObservationsAtOrAbove(MacroSeries series, double threshold) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || !sorted.last.value.isFinite) return 0;
  if (sorted.last.value < threshold) return 0;
  var count = 1;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite || point.value < threshold) break;
    count++;
  }
  return count;
}

int _consecutiveObservationsBelow(MacroSeries series, double threshold) {
  final sorted = _sortedMacroPoints(series);
  if (sorted.isEmpty || !sorted.last.value.isFinite) return 0;
  if (sorted.last.value >= threshold) return 0;
  var count = 1;
  for (var index = sorted.length - 2; index >= 0; index -= 1) {
    final point = sorted[index];
    if (!point.value.isFinite || point.value >= threshold) break;
    count++;
  }
  return count;
}

double _growthCyclePhase({required double value, required double? change30}) {
  if (change30 == null) return 0;
  if (value >= 0.30 && change30 >= 0.10) return 2;
  if (value >= 0.0 && change30 >= 0) return 1;
  if (value < -0.70) return -2;
  if (value < -0.35 || (value < 0.0 && change30 < 0)) return -1;
  if (change30 < 0) return -3;
  return 0;
}

MacroIndicatorStatus _dollarPressure(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.dollarPressure,
      '달러 압력',
      'Broad Dollar Index',
      'FRED 달러 지수 데이터가 없습니다.',
    );
  }
  if (!point.value.isFinite) {
    return _unavailable(
      MacroIndicatorId.dollarPressure,
      '달러 압력',
      'Broad Dollar Index',
      'FRED 달러 지수 데이터가 비정상입니다.',
    );
  }
  final dollarSeries = series!;
  final value = point.value;
  final previous30 = _valueDaysAgoFinite(dollarSeries, 30);
  final previous60 = _valueDaysAgoFinite(dollarSeries, 60);
  final previous90 = _valueDaysAgoFinite(dollarSeries, 90);
  final change30Pct = _percentChange(value, previous30);
  final change60Pct = _percentChange(value, previous60);
  final change90Pct = _percentChange(value, previous90);
  final minimum365 = _rollingMinimum(dollarSeries, 365);
  final maximum365 = _rollingMaximum(dollarSeries, 365);
  final peakProfile365 = _dollarPeakProfile(dollarSeries, 365);
  final observationCount365 = _rollingObservationCount(dollarSeries, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(
    dollarSeries,
    365,
  );
  final finiteObservationRatio365 = observationCount365 == 0
      ? null
      : finiteObservationCount365 / observationCount365;
  final range365 = minimum365 == null || maximum365 == null
      ? null
      : maximum365 - minimum365;
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.0
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final strengthDays = _consecutiveWindowPercentAtOrAbove(
    dollarSeries,
    days: 60,
    threshold: 1.5,
  );
  final riskDays = _consecutiveWindowPercentAtOrAbove(
    dollarSeries,
    days: 60,
    threshold: 4.0,
  );
  final reliefDays = _consecutiveWindowPercentAtOrBelow(
    dollarSeries,
    days: 60,
    threshold: -3.0,
  );
  final phase = _dollarPressurePhase(change60Pct);
  final neutralDistance = change60Pct == null ? null : 1.5 - change60Pct;
  final riskDistance = change60Pct == null ? null : 4.0 - change60Pct;
  final hasUsableRange = range365 != null && range365 > 0;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previous30 != null,
    hasPrevious90: previous90 != null,
    hasUsableRange: hasUsableRange,
  );
  final dollarStressScore = _dollarStressPressureScore(
    change30Pct: change30Pct,
    change60Pct: change60Pct,
    change90Pct: change90Pct,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    strengthDays: strengthDays,
    riskDays: riskDays,
  );
  final dollarReliefScore = _dollarReliefImpulseScore(
    change30Pct: change30Pct,
    change60Pct: change60Pct,
    change90Pct: change90Pct,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    reliefDays: reliefDays,
  );
  final reliefConfirmationScore = _dollarReliefConfirmationScore(
    value: value,
    peakProfile: peakProfile365,
    change30Pct: change30Pct,
    change60Pct: change60Pct,
    change90Pct: change90Pct,
    rangePosition: rangePosition,
    hasUsableRange: hasUsableRange,
    reliefDays: reliefDays,
    strengthDays: strengthDays,
    riskDays: riskDays,
  );
  final reliefSignal = reliefConfirmationScore >= 65 ? 1.0 : 0.0;
  final dollarWatch =
      (change60Pct != null && change60Pct > 4.0) ||
          (change30Pct != null && change30Pct >= 2.0) ||
          riskDays >= 10 ||
          (hasUsableRange && rangePosition >= 0.8)
      ? 1.0
      : 0.0;
  final stateValue = change60Pct;
  final state = stateValue == null
      ? MacroSignalState.neutral
      : stateValue <= -3
      ? MacroSignalState.supportive
      : stateValue <= -1
      ? MacroSignalState.stable
      : stateValue <= 1.5
      ? MacroSignalState.neutral
      : stateValue <= 4
      ? MacroSignalState.caution
      : MacroSignalState.risk;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.dollarPressure,
    title: '달러 압력',
    subtitle: '달러 강세/약세 흐름',
    state: state,
    valueLabel: stateValue == null
        ? '60D 없음'
        : '${stateValue.toStringAsFixed(1)}%/60D',
    updatedAt: point.date,
    metrics: {
      'broadDollarIndex': value,
      'broadDollarPrevious30': ?previous30,
      'broadDollarPrevious60': ?previous60,
      'broadDollarPrevious90': ?previous90,
      'broadDollarChange30Pct': ?change30Pct,
      'broadDollarChange60Pct': ?change60Pct,
      'broadDollarChange90Pct': ?change90Pct,
      'broadDollarMinimum365': ?minimum365,
      'broadDollarMaximum365': ?maximum365,
      'broadDollarRange365': ?range365,
      'broadDollarPeak365': ?peakProfile365?.peak,
      'broadDollarDaysSincePeak365': ?peakProfile365?.daysSincePeak.toDouble(),
      'broadDollarPeakDrawdown': ?peakProfile365 == null
          ? null
          : value - peakProfile365.peak,
      'broadDollarPeakDrawdownPct':
          ?peakProfile365 == null || peakProfile365.peak == 0
          ? null
          : ((value - peakProfile365.peak) / peakProfile365.peak) * 100,
      'broadDollarObservationCount365': observationCount365.toDouble(),
      'broadDollarFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'broadDollarFiniteObservationRatio365': ?finiteObservationRatio365,
      'broadDollarRangePosition': rangePosition,
      'broadDollarStrengthDays': strengthDays.toDouble(),
      'broadDollarRiskDays': riskDays.toDouble(),
      'broadDollarReliefDays': reliefDays.toDouble(),
      'broadDollarPhase': phase,
      'broadDollarNeutralDistance': ?neutralDistance,
      'broadDollarRiskDistance': ?riskDistance,
      'broadDollarWatch': dollarWatch,
      'broadDollarQualityScore': qualityScore,
      'broadDollarStressPressureScore': dollarStressScore,
      'broadDollarReliefImpulseScore': dollarReliefScore,
      'broadDollarReliefConfirmationScore': reliefConfirmationScore,
      'broadDollarReliefSignal': reliefSignal,
      'supportiveThreshold': -3.0,
      'stableThreshold': -1.0,
      'neutralThreshold': 1.5,
      'cautionThreshold': 4.0,
    },
    detailLines: [
      '달러가 빠르게 강해지면 글로벌 유동성과 위험자산에는 부담이 될 수 있습니다.',
      reliefSignal == 1
          ? '1년 고점 이후 달러 완화 확인 점수가 ${reliefConfirmationScore.toStringAsFixed(0)}점입니다. 고점 대비 하락폭, 30/60/90일 약세와 강세 해소 여부를 함께 확인합니다.'
          : strengthDays > 0
          ? '달러 강세 압력은 $strengthDays일째 이어지고 있으며, 30일 변화와 1년 범위 위치로 위험자산 부담을 확인합니다.'
          : reliefDays > 0
          ? '달러 완화 흐름이 $reliefDays일째 이어지고 있으며, 완화탄력 점수와 1년 범위 하단 위치로 위험자산 유동성 순풍을 확인합니다.'
          : '현재 60일 기준 달러 강세 압력은 제한적이며, 1년 범위 상단 접근과 30일 급등 여부를 함께 확인합니다.',
    ],
  );
}

double _dollarStressPressureScore({
  required double? change30Pct,
  required double? change60Pct,
  required double? change90Pct,
  required double rangePosition,
  required bool hasUsableRange,
  required int strengthDays,
  required int riskDays,
}) {
  final change60Score =
      (((change60Pct ?? 0.0) - 1.5) / 4.5).clamp(0.0, 1.0) * 30.0;
  final change30Score =
      (((change30Pct ?? 0.0) - 1.0) / 3.0).clamp(0.0, 1.0) * 18.0;
  final change90Score =
      (((change90Pct ?? 0.0) - 2.0) / 5.0).clamp(0.0, 1.0) * 12.0;
  final rangeScore = hasUsableRange
      ? rangePosition.clamp(0.0, 1.0) * 14.0
      : 0.0;
  final strengthScore = (strengthDays / 20.0).clamp(0.0, 1.0) * 14.0;
  final riskScore = (riskDays / 10.0).clamp(0.0, 1.0) * 12.0;
  return (change60Score +
          change30Score +
          change90Score +
          rangeScore +
          strengthScore +
          riskScore)
      .clamp(0.0, 100.0);
}

double _dollarReliefImpulseScore({
  required double? change30Pct,
  required double? change60Pct,
  required double? change90Pct,
  required double rangePosition,
  required bool hasUsableRange,
  required int reliefDays,
}) {
  final change60Score =
      ((-(change60Pct ?? 0.0) - 1.0) / 5.0).clamp(0.0, 1.0) * 30.0;
  final change30Score =
      ((-(change30Pct ?? 0.0) - 0.5) / 3.0).clamp(0.0, 1.0) * 18.0;
  final change90Score =
      ((-(change90Pct ?? 0.0) - 2.0) / 6.0).clamp(0.0, 1.0) * 14.0;
  final rangeScore = hasUsableRange
      ? (1.0 - rangePosition).clamp(0.0, 1.0) * 16.0
      : 0.0;
  final reliefPersistenceScore = (reliefDays / 20.0).clamp(0.0, 1.0) * 22.0;
  return (change60Score +
          change30Score +
          change90Score +
          rangeScore +
          reliefPersistenceScore)
      .clamp(0.0, 100.0);
}

final class _DollarPeakProfile {
  const _DollarPeakProfile({required this.peak, required this.daysSincePeak});

  final double peak;
  final int daysSincePeak;
}

_DollarPeakProfile? _dollarPeakProfile(MacroSeries series, int days) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;

  final latest = sorted.last;
  final cutoff = latest.date.subtract(Duration(days: days));
  final window = [
    for (final point in sorted)
      if (!point.date.isBefore(cutoff)) point,
  ];
  if (window.isEmpty) return null;

  var peakPoint = window.first;
  for (var index = 1; index < window.length; index += 1) {
    final point = window[index];
    if (point.value >= peakPoint.value) peakPoint = point;
  }

  return _DollarPeakProfile(
    peak: peakPoint.value,
    daysSincePeak: latest.date.difference(peakPoint.date).inDays,
  );
}

double _dollarReliefConfirmationScore({
  required double value,
  required _DollarPeakProfile? peakProfile,
  required double? change30Pct,
  required double? change60Pct,
  required double? change90Pct,
  required double rangePosition,
  required bool hasUsableRange,
  required int reliefDays,
  required int strengthDays,
  required int riskDays,
}) {
  if (peakProfile == null || peakProfile.daysSincePeak == 0) return 0.0;
  final drawdownPct = peakProfile.peak == 0
      ? 0.0
      : ((value - peakProfile.peak) / peakProfile.peak) * 100.0;
  final drawdownScore = ((-drawdownPct) / 5.0).clamp(0.0, 1.0) * 24.0;
  final change30Score = ((-(change30Pct ?? 0.0)) / 3.0).clamp(0.0, 1.0) * 16.0;
  final change60Score = ((-(change60Pct ?? 0.0)) / 4.5).clamp(0.0, 1.0) * 16.0;
  final change90Score = ((-(change90Pct ?? 0.0)) / 6.0).clamp(0.0, 1.0) * 10.0;
  final rangeReliefScore = hasUsableRange
      ? (1.0 - rangePosition).clamp(0.0, 1.0) * 12.0
      : 0.0;
  final timeScore = (peakProfile.daysSincePeak / 45.0).clamp(0.0, 1.0) * 8.0;
  final reliefPersistenceScore = (reliefDays / 20.0).clamp(0.0, 1.0) * 8.0;
  final strengthClearScore = strengthDays == 0 ? 4.0 : 0.0;
  final riskClearScore = riskDays == 0 ? 2.0 : 0.0;
  return (drawdownScore +
          change30Score +
          change60Score +
          change90Score +
          rangeReliefScore +
          timeScore +
          reliefPersistenceScore +
          strengthClearScore +
          riskClearScore)
      .clamp(0.0, 100.0);
}

double _dollarPressurePhase(double? change60Pct) {
  if (change60Pct == null) return 0;
  if (change60Pct <= -3.0) return 2;
  if (change60Pct <= -1.0) return 1;
  if (change60Pct > 4.0) return -2;
  if (change60Pct > 1.5) return -1;
  return 0;
}

double? _percentChange(double value, double? previous) {
  if (previous == null || previous == 0) return null;
  return ((value - previous) / previous) * 100;
}

MacroIndicatorStatus _marketBreadth(Map<String, List<MarketChartBar>> bars) {
  const symbols = ['SPY', 'QQQ', 'IWM', 'HYG'];
  const staleToleranceDays = 7;
  var positive = 0;
  var longTrendPositive = 0;
  var longTrendAvailable = 0;
  var momentumPositive = 0;
  var momentumAvailable = 0;
  var riskAppetitePositive = 0;
  var riskAppetiteAvailable = 0;
  var available = 0;
  DateTime? latestDate;
  final metrics = <String, double>{};
  final candidates = <({String symbol, List<MarketChartBar> sorted})>[];
  for (final symbol in symbols) {
    final series = bars[symbol];
    if (series == null || series.length < 50) continue;
    final sorted = [
      for (final bar in series)
        if (bar.close.isFinite && bar.high.isFinite && bar.low.isFinite) bar,
    ]..sort((a, b) => a.time.compareTo(b.time));
    if (sorted.length < 50) continue;
    candidates.add((symbol: symbol, sorted: sorted));
    latestDate = latestDate == null || sorted.last.time.isAfter(latestDate)
        ? sorted.last.time
        : latestDate;
  }
  for (final candidate in candidates) {
    final symbol = candidate.symbol;
    final sorted = candidate.sorted;
    if (latestDate != null &&
        latestDate.difference(sorted.last.time).inDays > staleToleranceDays) {
      continue;
    }
    available++;
    final latest = sorted.last.close;
    final ma50 = _average(sorted.reversed.take(50).map((bar) => bar.close));
    final ma200 = sorted.length < 200
        ? null
        : _average(sorted.reversed.take(200).map((bar) => bar.close));
    final previous20 = sorted.length <= 20
        ? null
        : sorted[sorted.length - 21].close;
    final change20Pct = _percentChange(latest, previous20);
    final window252 = sorted.length < 252
        ? null
        : sorted.sublist(sorted.length - 252);
    final high252 = window252
        ?.map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
    final low252 = window252
        ?.map((bar) => bar.low)
        .reduce((left, right) => left < right ? left : right);
    final rangePosition = high252 == null || low252 == null
        ? null
        : high252 == low252
        ? null
        : ((latest - low252) / (high252 - low252)).clamp(0.0, 1.0);
    final isAbove = latest >= ma50;
    final isAbove200 = ma200 != null && latest >= ma200;
    final hasPositiveMomentum = change20Pct != null && change20Pct > 0;
    final participationScore = _marketBreadthSymbolParticipationScore(
      isAbove50: isAbove,
      isAbove200: ma200 == null ? null : isAbove200,
      change20Pct: change20Pct,
      rangePosition: rangePosition,
    );
    if (isAbove) positive++;
    if (ma200 != null) {
      longTrendAvailable++;
      if (isAbove200) longTrendPositive++;
    }
    if (change20Pct != null) {
      momentumAvailable++;
      if (hasPositiveMomentum) momentumPositive++;
    }
    if (symbol == 'SPY' || symbol == 'QQQ' || symbol == 'IWM') {
      riskAppetiteAvailable++;
      if (isAbove) riskAppetitePositive++;
    }
    final key = _marketBreadthMetricPrefix(symbol);
    metrics['${key}Close'] = latest;
    metrics['${key}Ma50'] = ma50;
    metrics['${key}ParticipationScore'] = participationScore;
    if (ma200 != null) metrics['${key}Ma200'] = ma200;
    metrics['${key}Above'] = isAbove ? 1.0 : 0.0;
    if (ma200 != null) metrics['${key}Above200'] = isAbove200 ? 1.0 : 0.0;
    if (change20Pct != null) {
      metrics['${key}Change20Pct'] = change20Pct;
    }
    if (high252 != null) metrics['${key}High252'] = high252;
    if (low252 != null) metrics['${key}Low252'] = low252;
    if (rangePosition != null) metrics['${key}RangePosition'] = rangePosition;
  }
  if (available == 0) {
    return _unavailable(
      MacroIndicatorId.marketBreadth,
      '시장 내부건강',
      'ETF 50일선 확인',
      'KIS ETF 차트 데이터가 없습니다.',
    );
  }
  final ratio = positive / available;
  final longTrendRatio = longTrendAvailable == 0
      ? null
      : longTrendPositive / longTrendAvailable;
  final momentumRatio = momentumAvailable == 0
      ? null
      : momentumPositive / momentumAvailable;
  final riskAppetiteRatio = riskAppetiteAvailable == 0
      ? null
      : riskAppetitePositive / riskAppetiteAvailable;
  final creditAbove = metrics['marketBreadthHygAbove'];
  final smallCapsAbove = metrics['marketBreadthIwmAbove'];
  final breadthPhase = _marketBreadthPhase(
    ratio: ratio,
    longTrendRatio: longTrendRatio,
    momentumRatio: momentumRatio,
  );
  final breadthWatch =
      ratio < 0.5 ||
          (longTrendRatio != null && longTrendRatio < 0.5) ||
          (creditAbove != null && creditAbove < 1.0) ||
          (smallCapsAbove != null &&
              smallCapsAbove < 1.0 &&
              riskAppetiteRatio != null &&
              riskAppetiteRatio < 0.75)
      ? 1.0
      : 0.0;
  final qualityScore = _marketBreadthQualityScore(
    available: available,
    longTrendAvailable: longTrendAvailable,
    momentumAvailable: momentumAvailable,
    rangeAvailable: _marketBreadthRangeAvailable(metrics, symbols),
    totalSymbols: symbols.length,
  );
  final fragilityScore = _marketBreadthFragilityScore(
    ratio: ratio,
    longTrendRatio: longTrendRatio,
    momentumRatio: momentumRatio,
    riskAppetiteRatio: riskAppetiteRatio,
    creditAbove: creditAbove,
    smallCapsAbove: smallCapsAbove,
  );
  final participationThrustScore = _marketBreadthParticipationThrustScore(
    ratio: ratio,
    longTrendRatio: longTrendRatio,
    momentumRatio: momentumRatio,
    riskAppetiteRatio: riskAppetiteRatio,
    creditAbove: creditAbove,
    smallCapsAbove: smallCapsAbove,
    qualityScore: qualityScore,
  );
  final leadershipScore = _marketBreadthAverageMetric(metrics, const [
    'marketBreadthSpyParticipationScore',
    'marketBreadthQqqParticipationScore',
  ]);
  final expansionSupportScore = _marketBreadthAverageMetric(metrics, const [
    'marketBreadthIwmParticipationScore',
    'marketBreadthHygParticipationScore',
  ]);
  final leadershipGapScore =
      leadershipScore == null || expansionSupportScore == null
      ? null
      : (leadershipScore - expansionSupportScore).clamp(0.0, 100.0);
  final smallCapMomentumGap = _marketBreadthSpread(
    metrics['marketBreadthSpyChange20Pct'],
    metrics['marketBreadthIwmChange20Pct'],
  );
  final creditMomentumGap = _marketBreadthSpread(
    metrics['marketBreadthSpyChange20Pct'],
    metrics['marketBreadthHygChange20Pct'],
  );
  final smallCapRangeGap = _marketBreadthSpread(
    metrics['marketBreadthSpyRangePosition'],
    metrics['marketBreadthIwmRangePosition'],
  );
  final creditRangeGap = _marketBreadthSpread(
    metrics['marketBreadthSpyRangePosition'],
    metrics['marketBreadthHygRangePosition'],
  );
  final leadershipDivergenceScore = _marketBreadthLeadershipDivergenceScore(
    leadershipGapScore: leadershipGapScore,
    riskAppetiteRatio: riskAppetiteRatio,
    creditAbove: creditAbove,
    smallCapsAbove: smallCapsAbove,
    smallCapMomentumGap: smallCapMomentumGap,
    smallCapRangeGap: smallCapRangeGap,
  );
  final leadershipDivergenceWatch =
      leadershipDivergenceScore >= 40 ||
          ((leadershipGapScore ?? 0) >= 50 && smallCapsAbove == 0)
      ? 1.0
      : 0.0;
  metrics.addAll({
    'marketBreadthPositive': positive.toDouble(),
    'marketBreadthAvailable': available.toDouble(),
    'marketBreadthRatio': ratio,
    'marketBreadthLongTrendPositive': longTrendPositive.toDouble(),
    'marketBreadthLongTrendAvailable': longTrendAvailable.toDouble(),
    'marketBreadthLongTrendRatio': ?longTrendRatio,
    'marketBreadthMomentumPositive': momentumPositive.toDouble(),
    'marketBreadthMomentumAvailable': momentumAvailable.toDouble(),
    'marketBreadthMomentumRatio': ?momentumRatio,
    'marketBreadthRiskAppetitePositive': riskAppetitePositive.toDouble(),
    'marketBreadthRiskAppetiteAvailable': riskAppetiteAvailable.toDouble(),
    'marketBreadthRiskAppetiteRatio': ?riskAppetiteRatio,
    'marketBreadthCreditAbove': ?creditAbove,
    'marketBreadthSmallCapsAbove': ?smallCapsAbove,
    'marketBreadthPhase': breadthPhase,
    'marketBreadthWatch': breadthWatch,
    'marketBreadthQualityScore': qualityScore,
    'marketBreadthFragilityScore': fragilityScore,
    'marketBreadthParticipationThrustScore': participationThrustScore,
    'marketBreadthLeadershipScore': ?leadershipScore,
    'marketBreadthExpansionSupportScore': ?expansionSupportScore,
    'marketBreadthLeadershipGapScore': ?leadershipGapScore,
    'marketBreadthSmallCapMomentumGap': ?smallCapMomentumGap,
    'marketBreadthCreditMomentumGap': ?creditMomentumGap,
    'marketBreadthSmallCapRangeGap': ?smallCapRangeGap,
    'marketBreadthCreditRangeGap': ?creditRangeGap,
    'marketBreadthLeadershipDivergenceScore': leadershipDivergenceScore,
    'marketBreadthLeadershipDivergenceWatch': leadershipDivergenceWatch,
    'verySupportiveThreshold': 1.0,
    'supportiveThreshold': 0.75,
    'stableThreshold': 0.5,
    'cautionThreshold': 0.25,
  });
  final state = ratio >= 1
      ? MacroSignalState.verySupportive
      : ratio >= 0.75
      ? MacroSignalState.supportive
      : ratio >= 0.5
      ? MacroSignalState.stable
      : ratio >= 0.25
      ? MacroSignalState.caution
      : MacroSignalState.risk;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.marketBreadth,
    title: '시장 내부건강',
    subtitle: 'SPY/QQQ/IWM/HYG 50일선',
    state: state,
    valueLabel: '$positive/$available',
    updatedAt: latestDate,
    metrics: metrics,
    detailLines: [
      '주요 위험자산 ETF가 50일 평균선 위에 있는지 확인합니다.',
      breadthWatch == 1.0
          ? '시장 폭 Watch가 켜져 있어, 50일선 폭과 HYG 신용축 및 IWM 소형주 확산 여부를 함께 확인합니다.'
          : leadershipDivergenceWatch == 1.0
          ? '리더십 집중 경고가 켜져 있어, SPY/QQQ 주도와 IWM/HYG 확산 괴리가 줄어드는지 확인합니다.'
          : participationThrustScore >= 70
          ? '참여탄력이 강해 50일선 폭, 장기추세, 모멘텀, 위험선호 축이 함께 확산되는지 확인합니다.'
          : '50일선 폭과 200일선 장기추세, 20일 모멘텀이 함께 유지되는지 확인합니다.',
    ],
  );
}

int _marketBreadthRangeAvailable(
  Map<String, double> metrics,
  List<String> symbols,
) {
  var count = 0;
  for (final symbol in symbols) {
    if (metrics.containsKey(
      '${_marketBreadthMetricPrefix(symbol)}RangePosition',
    )) {
      count++;
    }
  }
  return count;
}

double _marketBreadthSymbolParticipationScore({
  required bool isAbove50,
  required bool? isAbove200,
  required double? change20Pct,
  required double? rangePosition,
}) {
  final ma50Score = isAbove50 ? 30.0 : 0.0;
  final ma200Score = isAbove200 == true ? 25.0 : 0.0;
  final momentumScore = change20Pct == null
      ? 0.0
      : ((change20Pct + 1.0) / 5.0).clamp(0.0, 1.0) * 25.0;
  final rangeScore = (rangePosition ?? 0.0).clamp(0.0, 1.0) * 20.0;
  return (ma50Score + ma200Score + momentumScore + rangeScore).clamp(
    0.0,
    100.0,
  );
}

double _marketBreadthQualityScore({
  required int available,
  required int longTrendAvailable,
  required int momentumAvailable,
  required int rangeAvailable,
  required int totalSymbols,
}) {
  if (totalSymbols == 0 || available == 0) return 0;
  final breadthCoverage = available / totalSymbols;
  final longTrendCoverage = longTrendAvailable / totalSymbols;
  final momentumCoverage = momentumAvailable / totalSymbols;
  final rangeCoverage = rangeAvailable / totalSymbols;
  return (breadthCoverage * 40.0 +
          longTrendCoverage * 22.0 +
          momentumCoverage * 20.0 +
          rangeCoverage * 18.0)
      .clamp(0.0, 100.0);
}

double _marketBreadthFragilityScore({
  required double ratio,
  required double? longTrendRatio,
  required double? momentumRatio,
  required double? riskAppetiteRatio,
  required double? creditAbove,
  required double? smallCapsAbove,
}) {
  final breadthScore = (1.0 - ratio).clamp(0.0, 1.0) * 28.0;
  final longTrendScore =
      (1.0 - (longTrendRatio ?? ratio)).clamp(0.0, 1.0) * 20.0;
  final momentumScore = (1.0 - (momentumRatio ?? ratio)).clamp(0.0, 1.0) * 18.0;
  final riskAppetiteScore =
      (1.0 - (riskAppetiteRatio ?? ratio)).clamp(0.0, 1.0) * 14.0;
  final creditScore = creditAbove == null
      ? 0.0
      : creditAbove >= 1.0
      ? 0.0
      : 10.0;
  final smallCapsScore = smallCapsAbove == null
      ? 0.0
      : smallCapsAbove >= 1.0
      ? 0.0
      : 10.0;
  return (breadthScore +
          longTrendScore +
          momentumScore +
          riskAppetiteScore +
          creditScore +
          smallCapsScore)
      .clamp(0.0, 100.0);
}

double _marketBreadthParticipationThrustScore({
  required double ratio,
  required double? longTrendRatio,
  required double? momentumRatio,
  required double? riskAppetiteRatio,
  required double? creditAbove,
  required double? smallCapsAbove,
  required double qualityScore,
}) {
  final breadthScore = ratio.clamp(0.0, 1.0) * 28.0;
  final longTrendScore = (longTrendRatio ?? 0.0).clamp(0.0, 1.0) * 20.0;
  final momentumScore = (momentumRatio ?? 0.0).clamp(0.0, 1.0) * 18.0;
  final riskAppetiteScore = (riskAppetiteRatio ?? 0.0).clamp(0.0, 1.0) * 14.0;
  final creditScore = creditAbove == null
      ? 0.0
      : creditAbove >= 1.0
      ? 10.0
      : 0.0;
  final smallCapsScore = smallCapsAbove == null
      ? 0.0
      : smallCapsAbove >= 1.0
      ? 10.0
      : 0.0;
  final confidence = (qualityScore / 100.0).clamp(0.0, 1.0);
  return ((breadthScore +
              longTrendScore +
              momentumScore +
              riskAppetiteScore +
              creditScore +
              smallCapsScore) *
          confidence)
      .clamp(0.0, 100.0);
}

double? _marketBreadthAverageMetric(
  Map<String, double> metrics,
  List<String> keys,
) {
  var sum = 0.0;
  var count = 0;
  for (final key in keys) {
    final value = metrics[key];
    if (value == null || !value.isFinite) continue;
    sum += value;
    count++;
  }
  return count == 0 ? null : sum / count;
}

double? _marketBreadthSpread(double? lead, double? laggard) {
  if (lead == null || laggard == null) return null;
  return lead - laggard;
}

double _marketBreadthLeadershipDivergenceScore({
  required double? leadershipGapScore,
  required double? riskAppetiteRatio,
  required double? creditAbove,
  required double? smallCapsAbove,
  required double? smallCapMomentumGap,
  required double? smallCapRangeGap,
}) {
  final leadershipGap = (leadershipGapScore ?? 0.0).clamp(0.0, 100.0);
  final riskAppetiteGap = (1.0 - (riskAppetiteRatio ?? 1.0)).clamp(0.0, 1.0);
  final smallCapMomentumRisk =
      ((smallCapMomentumGap ?? 0.0) / 8.0).clamp(0.0, 1.0) * 100.0;
  final smallCapRangeRisk =
      ((smallCapRangeGap ?? 0.0) / 0.75).clamp(0.0, 1.0) * 100.0;
  final creditRisk = creditAbove == null
      ? 0.0
      : creditAbove >= 1.0
      ? 0.0
      : 100.0;
  final smallCapRisk = smallCapsAbove == null
      ? 0.0
      : smallCapsAbove >= 1.0
      ? 0.0
      : 100.0;
  return (leadershipGap * 0.36 +
          smallCapRisk * 0.18 +
          creditRisk * 0.16 +
          riskAppetiteGap * 100.0 * 0.12 +
          smallCapMomentumRisk * 0.10 +
          smallCapRangeRisk * 0.08)
      .clamp(0.0, 100.0);
}

double _marketBreadthPhase({
  required double ratio,
  required double? longTrendRatio,
  required double? momentumRatio,
}) {
  final longTrend = longTrendRatio ?? ratio;
  final momentum = momentumRatio ?? ratio;
  if (ratio >= 0.75 && longTrend >= 0.75 && momentum >= 0.75) {
    return 2;
  }
  if (ratio >= 0.75) return 1;
  if (ratio < 0.25) return -2;
  if (ratio < 0.5 || longTrend < 0.5) return -1;
  return 0;
}

String _marketBreadthMetricPrefix(String symbol) {
  final lower = symbol.toLowerCase();
  return 'marketBreadth${lower[0].toUpperCase()}${lower.substring(1)}';
}

MacroIndicatorStatus _economicCalendarRisk(
  List<MacroCalendarEvent> events,
  DateTime now,
) {
  final today = DateTime.utc(now.year, now.month, now.day);
  final upcoming =
      [
        for (final event in events)
          if (!DateTime.utc(
            event.date.year,
            event.date.month,
            event.date.day,
          ).isBefore(today))
            event,
      ]..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        if (byDate != 0) return byDate;
        return b.importance.compareTo(a.importance);
      });
  if (upcoming.isEmpty) {
    return _unavailable(
      MacroIndicatorId.economicCalendarRisk,
      '경제 캘린더 위험',
      'FOMC/CPI/NFP 이벤트',
      'FRED release calendar에서 향후 주요 이벤트를 찾지 못했습니다.',
    );
  }
  final event = upcoming.first;
  final eventDay = DateTime.utc(
    event.date.year,
    event.date.month,
    event.date.day,
  );
  final daysUntil = eventDay.difference(today).inDays;
  final riskScore = _calendarRiskScore(
    daysUntil: daysUntil,
    importance: event.importance,
  );
  final state = riskScore >= 80
      ? MacroSignalState.risk
      : riskScore >= 55
      ? MacroSignalState.caution
      : riskScore >= 30
      ? MacroSignalState.neutral
      : MacroSignalState.stable;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.economicCalendarRisk,
    title: '경제 캘린더 위험',
    subtitle: 'FRED 주요 발표 일정',
    state: state,
    valueLabel: daysUntil == 0 ? 'D-Day' : 'D-$daysUntil',
    updatedAt: now,
    metrics: {
      'economicCalendarDaysUntil': daysUntil.toDouble(),
      'economicCalendarImportance': event.importance.toDouble(),
      'economicCalendarRiskScore': riskScore,
      'economicCalendarQualityScore': 75,
    },
    compactDecision: CompactCardDecision.available(
      stateOrScore: '${state.score}점 · ${state.label}',
      primaryValue: daysUntil == 0 ? 'D-Day' : 'D-$daysUntil',
      confirmationValue: '품질 75점',
      blockerRiskValue: '위험 ${riskScore.round()}점',
      freshnessAvailabilityLabel: _macroDateLabel(now),
    ),
    detailLines: [
      '가장 가까운 주요 발표: ${event.title}.',
      daysUntil <= 1
          ? '발표가 임박해 포지션 크기와 변동성 확대를 보수적으로 봅니다.'
          : '발표까지 $daysUntil일 남아 있어 이벤트 근접도를 감시합니다.',
    ],
  );
}

double _calendarRiskScore({required int daysUntil, required int importance}) {
  final proximity = daysUntil <= 0
      ? 1.0
      : daysUntil <= 1
      ? 0.9
      : daysUntil <= 3
      ? 0.65
      : daysUntil <= 7
      ? 0.35
      : 0.15;
  final importanceWeight = (importance / 3.0).clamp(0.0, 1.0);
  return (proximity * 75.0 + importanceWeight * 25.0).clamp(0.0, 100.0);
}

MacroIndicatorStatus _putCallRatio(MacroPutCallRatioSnapshot? snapshot) {
  if (snapshot == null || !snapshot.ratio.isFinite) {
    return _unavailable(
      MacroIndicatorId.putCallRatio,
      'Put/Call Ratio',
      'Cboe 옵션 심리',
      'Cboe Put/Call Ratio 데이터를 불러오지 못했습니다.',
    );
  }
  final ratio = snapshot.ratio;
  final riskScore = _putCallRiskScore(ratio);
  final state = ratio >= 1.4
      ? MacroSignalState.stress
      : ratio >= 1.2
      ? MacroSignalState.risk
      : ratio >= 1.05
      ? MacroSignalState.caution
      : ratio <= 0.55
      ? MacroSignalState.caution
      : ratio <= 0.7
      ? MacroSignalState.neutral
      : MacroSignalState.stable;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.putCallRatio,
    title: 'Put/Call Ratio',
    subtitle: 'Cboe 옵션 심리',
    state: state,
    valueLabel: ratio.toStringAsFixed(2),
    updatedAt: snapshot.date,
    metrics: {
      'putCallRatio': ratio,
      'putCallRiskScore': riskScore,
      'putCallQualityScore': 80,
      'putCallSourceConfigured': 1,
    },
    compactDecision: CompactCardDecision.available(
      stateOrScore: '${state.score}점 · ${state.label}',
      primaryValue: ratio.toStringAsFixed(2),
      confirmationValue: '품질 80점',
      blockerRiskValue: '위험 ${riskScore.round()}점',
      freshnessAvailabilityLabel: _macroDateLabel(snapshot.date),
    ),
    detailLines: [
      'Cboe Total Put/Call Ratio로 옵션 방어 수요를 확인합니다.',
      ratio >= 1.2
          ? 'Put 수요가 높아 단기 위험 회피가 강합니다.'
          : ratio <= 0.55
          ? 'Call 쏠림이 강해 과열·안심 심리를 주의합니다.'
          : '옵션 심리는 과도한 방어 또는 과열 구간이 아닙니다.',
    ],
  );
}

double _putCallRiskScore(double ratio) {
  if (ratio >= 1.0) return ((ratio - 1.0) / 0.5).clamp(0.0, 1.0) * 100.0;
  return ((0.7 - ratio) / 0.2).clamp(0.0, 1.0) * 55.0;
}

MacroIndicatorStatus _consumerExpectationStress(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null) {
    return _unavailable(
      MacroIndicatorId.consumerExpectationStress,
      '소비자 기대 스트레스',
      'UMich Consumer Sentiment',
      'FRED UMCSENT 데이터가 없습니다.',
    );
  }
  final value = point.value;
  if (!value.isFinite) {
    return _unavailable(
      MacroIndicatorId.consumerExpectationStress,
      '소비자 기대 스트레스',
      'UMich Consumer Sentiment',
      'FRED UMCSENT 데이터가 비정상입니다.',
    );
  }
  final previous90 = _valueDaysAgoFinite(series!, 90);
  final change90 = previous90 == null ? null : value - previous90;
  final minimum365 = _rollingMinimum(series, 365);
  final maximum365 = _rollingMaximum(series, 365);
  final rangePosition =
      minimum365 == null || maximum365 == null || maximum365 == minimum365
      ? 0.5
      : ((value - minimum365) / (maximum365 - minimum365)).clamp(0.0, 1.0);
  final observationCount = _rollingObservationCount(series, 365);
  final finiteCount = _rollingFiniteObservationCount(series, 365);
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteCount,
    totalCount: observationCount,
    hasPrevious30: true,
    hasPrevious90: previous90 != null,
    hasUsableRange:
        minimum365 != null && maximum365 != null && minimum365 != maximum365,
  );
  final stressScore = _consumerStressScore(
    value: value,
    change90: change90,
    rangePosition: rangePosition,
  );
  final state = value <= 50
      ? MacroSignalState.stress
      : value <= 60
      ? MacroSignalState.risk
      : value <= 70
      ? MacroSignalState.caution
      : value >= 90
      ? MacroSignalState.supportive
      : MacroSignalState.stable;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.consumerExpectationStress,
    title: '소비자 기대 스트레스',
    subtitle: 'UMich 소비자심리',
    state: state,
    valueLabel: value.toStringAsFixed(1),
    updatedAt: point.date,
    metrics: {
      'consumerSentiment': value,
      'consumerSentimentPrevious90': ?previous90,
      'consumerSentimentChange90': ?change90,
      'consumerSentimentMinimum365': ?minimum365,
      'consumerSentimentMaximum365': ?maximum365,
      'consumerSentimentRangePosition': rangePosition,
      'consumerExpectationQualityScore': qualityScore,
      'consumerExpectationStressScore': stressScore,
    },
    detailLines: [
      'UMich 소비자심리 지수로 가계 기대와 지출 심리 압박을 확인합니다.',
      value <= 60
          ? '소비자심리가 낮아 경기 민감 소비와 위험자산 심리에 부담입니다.'
          : '소비자심리가 극단적 스트레스 구간은 아닙니다.',
    ],
  );
}

double _consumerStressScore({
  required double value,
  required double? change90,
  required double rangePosition,
}) {
  final levelScore = ((80.0 - value) / 30.0).clamp(0.0, 1.0) * 55.0;
  final momentumScore = (-(change90 ?? 0.0) / 15.0).clamp(0.0, 1.0) * 25.0;
  final rangeScore = (1.0 - rangePosition).clamp(0.0, 1.0) * 20.0;
  return (levelScore + momentumScore + rangeScore).clamp(0.0, 100.0);
}

MacroIndicatorStatus _sectorRelativeStrength(
  Map<String, List<MarketChartBar>> bars,
) {
  final spy = _sortedUsableBars(bars['SPY']);
  if (spy.length < 21) {
    return _unavailable(
      MacroIndicatorId.sectorRelativeStrength,
      '섹터 상대강도',
      'XL* 섹터 ETF 상대성과',
      'SPY 기준 차트 데이터가 부족합니다.',
    );
  }
  const sectors = {
    'XLK': 'Technology',
    'XLY': 'Consumer Discretionary',
    'XLF': 'Financials',
    'XLV': 'Health Care',
    'XLI': 'Industrials',
    'XLC': 'Communication Services',
    'XLE': 'Energy',
    'XLP': 'Consumer Staples',
    'XLU': 'Utilities',
    'XLB': 'Materials',
    'XLRE': 'Real Estate',
  };
  final spyChange = _barChangePct(spy, 20);
  if (spyChange == null) {
    return _unavailable(
      MacroIndicatorId.sectorRelativeStrength,
      '섹터 상대강도',
      'XL* 섹터 ETF 상대성과',
      'SPY 20일 변화율을 계산할 수 없습니다.',
    );
  }
  var available = 0;
  var outperforming = 0;
  String? leader;
  double? leaderRelative;
  DateTime? latestDate = spy.last.time;
  final metrics = <String, double>{'sectorRelativeSpyChange20Pct': spyChange};
  for (final entry in sectors.entries) {
    final sectorBars = _sortedUsableBars(bars[entry.key]);
    final change = _barChangePct(sectorBars, 20);
    if (change == null) continue;
    available++;
    final relative = change - spyChange;
    if (relative > 0) outperforming++;
    if (leaderRelative == null || relative > leaderRelative) {
      leaderRelative = relative;
      leader = entry.key;
    }
    latestDate = sectorBars.last.time.isAfter(latestDate!)
        ? sectorBars.last.time
        : latestDate;
    final key = entry.key.toLowerCase();
    metrics['sectorRelative${key.toUpperCase()}Change20Pct'] = change;
    metrics['sectorRelative${key.toUpperCase()}Spread20Pct'] = relative;
  }
  if (available == 0) {
    return _unavailable(
      MacroIndicatorId.sectorRelativeStrength,
      '섹터 상대강도',
      'XL* 섹터 ETF 상대성과',
      '섹터 ETF 차트 데이터가 없습니다.',
    );
  }
  final ratio = outperforming / available;
  final qualityScore = (available / sectors.length * 100).clamp(0.0, 100.0);
  final concentrationRisk = ((1.0 - ratio) * 100).clamp(0.0, 100.0);
  metrics.addAll({
    'sectorRelativeAvailable': available.toDouble(),
    'sectorRelativeOutperforming': outperforming.toDouble(),
    'sectorRelativeOutperformRatio': ratio,
    'sectorRelativeQualityScore': qualityScore,
    'sectorRelativeConcentrationRiskScore': concentrationRisk,
    'sectorRelativeLeaderSpread20Pct': ?leaderRelative,
  });
  final state = ratio >= 0.75
      ? MacroSignalState.supportive
      : ratio >= 0.5
      ? MacroSignalState.stable
      : ratio >= 0.25
      ? MacroSignalState.caution
      : MacroSignalState.risk;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.sectorRelativeStrength,
    title: '섹터 상대강도',
    subtitle: 'XL* 섹터 ETF 상대성과',
    state: state,
    valueLabel: '$outperforming/$available',
    updatedAt: latestDate,
    metrics: metrics,
    compactDecision: CompactCardDecision.available(
      stateOrScore: '${state.score}점 · ${state.label}',
      primaryValue: '$outperforming/$available',
      confirmationValue: '품질 ${qualityScore.round()}점',
      blockerRiskValue: '위험 ${concentrationRisk.round()}점',
      freshnessAvailabilityLabel: _macroDateLabel(latestDate),
    ),
    detailLines: [
      '11개 SPDR 섹터 ETF의 20일 상대성과를 SPY와 비교합니다.',
      leader == null
          ? '주도 섹터를 계산할 수 없습니다.'
          : '현재 선도 섹터는 $leader이며 SPY 대비 ${leaderRelative!.toStringAsFixed(1)}%p입니다.',
    ],
  );
}

List<MarketChartBar> _sortedUsableBars(List<MarketChartBar>? bars) {
  if (bars == null) return const [];
  return [
    for (final bar in bars)
      if (bar.close.isFinite && bar.high.isFinite && bar.low.isFinite) bar,
  ]..sort((a, b) => a.time.compareTo(b.time));
}

double? _barChangePct(List<MarketChartBar> bars, int lookback) {
  if (bars.length <= lookback) return null;
  final latest = bars.last.close;
  final previous = bars[bars.length - lookback - 1].close;
  return _percentChange(latest, previous);
}

double _average(Iterable<double> values) {
  var sum = 0.0;
  var count = 0;
  for (final value in values) {
    sum += value;
    count++;
  }
  return count == 0 ? 0 : sum / count;
}

String _macroDateLabel(DateTime? date) {
  if (date == null) return '데이터 없음';
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

// ===========================================================================
// 신규 거시 5종 (P2): laborMomentum / sahmRule / moneySupply /
// semiconductorCycle / capexCycle. 기존 14종 계산은 무변경, 여기에 추가만 한다.
// ===========================================================================

/// UTC 날짜에서 [months] 개월을 뺀 날짜(월말 클램프). 월간/연간비 계산용.
DateTime _subtractMonthsUtc(DateTime date, int months) {
  var year = date.year;
  var month = date.month - months;
  while (month <= 0) {
    month += 12;
    year -= 1;
  }
  final lastDay = DateTime.utc(year, month + 1, 0).day;
  final day = date.day < lastDay ? date.day : lastDay;
  return DateTime.utc(year, month, day);
}

/// 최신 관측일 기준 [months] 개월 전(이하) 가장 가까운 유효값.
double? _valueMonthsAgoFinite(MacroSeries series, int months) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;
  final cutoff = _subtractMonthsUtc(sorted.last.date, months);
  for (var index = sorted.length - 1; index >= 0; index -= 1) {
    if (!sorted[index].date.isAfter(cutoff)) return sorted[index].value;
  }
  return sorted.first.value;
}

/// 최신 관측일 기준 [months] 개월 전(이하) 시점에 실제 관측치가 있을 때만 그 값을
/// 반환한다(_valueMonthsAgoFinite와 달리 최초값으로 폴백하지 않음). YoY 게이트용:
/// 시계열이 그만큼 과거로 뻗어 있지 않으면 null.
double? _finiteValueAtOrBeforeMonths(MacroSeries series, int months) {
  final sorted = [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point,
  ];
  if (sorted.isEmpty) return null;
  final cutoff = _subtractMonthsUtc(sorted.last.date, months);
  double? result;
  for (final point in sorted) {
    if (!point.date.isAfter(cutoff)) {
      result = point.value;
    } else {
      break;
    }
  }
  return result;
}

/// 전년동월비(YoY, %) — 12개월 전 유효값 대비. 12개월 전 관측치가 없으면 null.
double? _yoyPercent(MacroSeries series) {
  final latest = _latestFiniteValue(series);
  final prior = _finiteValueAtOrBeforeMonths(series, 12);
  if (latest == null || prior == null || prior == 0) return null;
  return (latest / prior - 1.0) * 100.0;
}

double? _latestFiniteValue(MacroSeries series) {
  for (final point in _sortedMacroPoints(series).reversed) {
    if (point.value.isFinite) return point.value;
  }
  return null;
}

/// 최신순 유효 관측값 리스트(오름차순 정렬 후 유효값만).
List<double> _finiteValuesAsc(MacroSeries series) {
  return [
    for (final point in _sortedMacroPoints(series))
      if (point.value.isFinite) point.value,
  ];
}

MacroIndicatorStatus _laborMomentum(MacroSeries? series) {
  final values = series == null ? const <double>[] : _finiteValuesAsc(series);
  if (series == null || values.length < 4) {
    return _unavailable(
      MacroIndicatorId.laborMomentum,
      '고용 모멘텀',
      '주간 신규 실업수당청구',
      'FRED ICSA 데이터가 부족합니다(4주 이상 필요).',
    );
  }
  final point = _latestSortedPoint(series)!;
  // 4주 이동평균(주간 노이즈 완화).
  final ma4 = _average(values.sublist(values.length - 4));
  // 8주 급등 감지: 최근 4주 평균 vs 8주 전 4주 평균.
  double? surgePct;
  if (values.length >= 12) {
    final priorMa4 = _average(
      values.sublist(values.length - 12, values.length - 8),
    );
    if (priorMa4 > 0) surgePct = (ma4 / priorMa4 - 1.0) * 100.0;
  }
  var stateIndex = ma4 < 210000
      ? 0
      : ma4 < 225000
      ? 1
      : ma4 < 245000
      ? 2
      : ma4 < 260000
      ? 3
      : ma4 < 280000
      ? 4
      : ma4 < 320000
      ? 5
      : 6;
  final surgeDowngrade = surgePct != null && surgePct >= 15.0;
  if (surgeDowngrade) stateIndex = (stateIndex + 1).clamp(0, 6);
  final state = _macroLadderState(stateIndex);
  final observationCount365 = _rollingObservationCount(series, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(series, 365);
  final minimum365 = _rollingMinimum(series, 365);
  final maximum365 = _rollingMaximum(series, 365);
  final hasUsableRange =
      minimum365 != null && maximum365 != null && maximum365 > minimum365;
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: values.length >= 4,
    hasPrevious90: values.length >= 12,
    hasUsableRange: hasUsableRange,
  );
  final levelScore = ((ma4 - 210000) / (320000 - 210000)).clamp(0.0, 1.0) * 70.0;
  final surgeScore = ((surgePct ?? 0.0) / 15.0).clamp(0.0, 1.0) * 30.0;
  final stressIntensityScore = (levelScore + surgeScore).clamp(0.0, 100.0);
  return MacroIndicatorStatus(
    id: MacroIndicatorId.laborMomentum,
    title: '고용 모멘텀',
    subtitle: '주간 신규 실업수당청구',
    state: state,
    valueLabel: '${(ma4 / 10000).toStringAsFixed(1)}만 건',
    updatedAt: point.date,
    metrics: {
      'initialClaims': values.last,
      'initialClaimsMa4': ma4,
      'initialClaimsSurge8wPct': ?surgePct,
      'laborMomentumSurgeDowngrade': surgeDowngrade ? 1.0 : 0.0,
      'laborMomentumObservationCount365': observationCount365.toDouble(),
      'laborMomentumFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'laborMomentumQualityScore': qualityScore,
      'laborMomentumStressIntensityScore': stressIntensityScore,
      'verySupportiveThreshold': 210000,
      'supportiveThreshold': 225000,
      'stableThreshold': 245000,
      'neutralThreshold': 260000,
      'cautionThreshold': 280000,
      'riskThreshold': 320000,
    },
    detailLines: [
      '주간 신규 실업수당청구의 4주 평균으로 고용시장 냉각 속도를 봅니다.',
      surgeDowngrade
          ? '8주 전 대비 청구가 ${surgePct.toStringAsFixed(0)}% 급등해 한 단계 강등했습니다.'
          : '현재 4주 평균은 ${(ma4 / 10000).toStringAsFixed(1)}만 건이며, 8주 급등(+15%) 여부로 강등을 감시합니다.',
    ],
  );
}

MacroIndicatorStatus _sahmRule(MacroSeries? series) {
  final point = series == null ? null : _latestSortedPoint(series);
  if (point == null || !point.value.isFinite) {
    return _unavailable(
      MacroIndicatorId.sahmRule,
      '삼의 법칙',
      '실업률 침체 신호',
      'FRED SAHMREALTIME 데이터가 없습니다.',
    );
  }
  final value = point.value;
  final stateIndex = value < 0.10
      ? 0
      : value < 0.20
      ? 1
      : value < 0.28
      ? 2
      : value < 0.33
      ? 3
      : value < 0.50
      ? 4
      : value < 0.80
      ? 5
      : 6;
  final state = _macroLadderState(stateIndex);
  final observationCount365 = _rollingObservationCount(series!, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(series, 365);
  final previousMonth = _valueMonthsAgoFinite(series, 1);
  final previousQuarter = _valueMonthsAgoFinite(series, 3);
  final minimum365 = _rollingMinimum(series, 365);
  final maximum365 = _rollingMaximum(series, 365);
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: previousMonth != null,
    hasPrevious90: previousQuarter != null,
    hasUsableRange:
        minimum365 != null && maximum365 != null && maximum365 > minimum365,
  );
  final stressIntensityScore = (value / 1.0).clamp(0.0, 1.0) * 100.0;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.sahmRule,
    title: '삼의 법칙',
    subtitle: '실업률 침체 신호',
    state: state,
    valueLabel: '${value.toStringAsFixed(2)}%p',
    updatedAt: point.date,
    metrics: {
      'sahmRule': value,
      'sahmRulePreviousMonth': ?previousMonth,
      'sahmRulePreviousQuarter': ?previousQuarter,
      'sahmRuleObservationCount365': observationCount365.toDouble(),
      'sahmRuleFiniteObservationCount365': finiteObservationCount365.toDouble(),
      'sahmRuleQualityScore': qualityScore,
      'sahmRuleStressIntensityScore': stressIntensityScore,
      'verySupportiveThreshold': 0.10,
      'supportiveThreshold': 0.20,
      'stableThreshold': 0.28,
      'neutralThreshold': 0.33,
      'cautionThreshold': 0.50,
      'riskThreshold': 0.80,
    },
    detailLines: [
      '삼의 법칙 실시간값은 실업률 3개월 평균이 최근 12개월 최저 대비 얼마나 올랐는지 봅니다.',
      value >= 0.50
          ? '0.50%p를 넘어 과거 침체 개시 신호 구간에 진입했습니다.'
          : '현재 0.50%p 침체 발동선 아래이며, 상승 속도로 경기 둔화를 감시합니다.',
    ],
  );
}

MacroIndicatorStatus _moneySupply(MacroSeries? series) {
  final yoy = series == null ? null : _yoyPercent(series);
  final point = series == null ? null : _latestSortedPoint(series);
  if (series == null || yoy == null || point == null) {
    return _unavailable(
      MacroIndicatorId.moneySupply,
      '통화량',
      'M2 전년비 증가율',
      'FRED M2SL 전년비를 계산할 데이터가 부족합니다(13개월 이상 필요).',
    );
  }
  final stateIndex = yoy > 8.0
      ? 0
      : yoy > 5.0
      ? 1
      : yoy > 2.0
      ? 2
      : yoy > 0.0
      ? 3
      : yoy > -2.0
      ? 4
      : yoy > -4.0
      ? 5
      : 6;
  final state = _macroLadderState(stateIndex);
  final priorYoy = _yoyPercentAt(series, 3);
  final yoyAcceleration = priorYoy == null ? null : yoy - priorYoy;
  final observationCount365 = _rollingObservationCount(series, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(series, 365);
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: _valueMonthsAgoFinite(series, 1) != null,
    hasPrevious90: priorYoy != null,
    hasUsableRange: true,
  );
  final contractionPressureScore = ((5.0 - yoy) / 9.0).clamp(0.0, 1.0) * 100.0;
  return MacroIndicatorStatus(
    id: MacroIndicatorId.moneySupply,
    title: '통화량',
    subtitle: 'M2 전년비 증가율',
    state: state,
    valueLabel: '${yoy.toStringAsFixed(1)}%',
    updatedAt: point.date,
    metrics: {
      'moneySupplyLevel': point.value,
      'moneySupplyYoyPct': yoy,
      'moneySupplyYoyAccelerationPct': ?yoyAcceleration,
      'moneySupplyObservationCount365': observationCount365.toDouble(),
      'moneySupplyFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'moneySupplyQualityScore': qualityScore,
      'moneySupplyContractionPressureScore': contractionPressureScore,
      'verySupportiveThreshold': 8.0,
      'supportiveThreshold': 5.0,
      'stableThreshold': 2.0,
      'neutralThreshold': 0.0,
      'cautionThreshold': -2.0,
      'riskThreshold': -4.0,
    },
    detailLines: [
      'M2 통화량의 전년동월비 증가율로 시중 유동성 방향을 봅니다.',
      yoy < 0
          ? '통화량이 전년 대비 수축(${yoy.toStringAsFixed(1)}%) 중이라 위험자산 유동성에 역풍입니다.'
          : '전년비 ${yoy.toStringAsFixed(1)}% 증가 중이며, 가속·감속을 보조로 확인합니다.',
    ],
  );
}

/// [monthsAgo] 개월 전 시점의 YoY(그 시점 기준 12개월 전 대비)를 재구성한다.
double? _yoyPercentAt(MacroSeries series, int monthsAgo) {
  final current = _finiteValueAtOrBeforeMonths(series, monthsAgo);
  final base = _finiteValueAtOrBeforeMonths(series, monthsAgo + 12);
  if (current == null || base == null || base == 0) return null;
  return (current / base - 1.0) * 100.0;
}

MacroIndicatorStatus _semiconductorCycle(MacroSeries? series) {
  final yoy = series == null ? null : _yoyPercent(series);
  final point = series == null ? null : _latestSortedPoint(series);
  if (series == null || yoy == null || point == null) {
    return _unavailable(
      MacroIndicatorId.semiconductorCycle,
      '반도체 사이클',
      '반도체 산업생산 전년비',
      'FRED IPG3344S 전년비를 계산할 데이터가 부족합니다(13개월 이상 필요).',
    );
  }
  final latest = _latestFiniteValue(series)!;
  final threeMonthsAgo = _valueMonthsAgoFinite(series, 3);
  final momentum3mPct = threeMonthsAgo == null || threeMonthsAgo == 0
      ? null
      : (latest / threeMonthsAgo - 1.0) * 100.0;
  var stateIndex = yoy > 12.0
      ? 0
      : yoy > 6.0
      ? 1
      : yoy > 2.0
      ? 2
      : yoy > -2.0
      ? 3
      : yoy > -6.0
      ? 4
      : yoy > -12.0
      ? 5
      : 6;
  // 3개월 모멘텀 부호로 반단계(한 단계) 보정: 확장 중이면 개선, 위축 중이면 강등.
  if (momentum3mPct != null) {
    if (momentum3mPct >= 1.0) {
      stateIndex = (stateIndex - 1).clamp(0, 6);
    } else if (momentum3mPct <= -1.0) {
      stateIndex = (stateIndex + 1).clamp(0, 6);
    }
  }
  final state = _macroLadderState(stateIndex);
  final observationCount365 = _rollingObservationCount(series, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(series, 365);
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: _valueMonthsAgoFinite(series, 1) != null,
    hasPrevious90: threeMonthsAgo != null,
    hasUsableRange: true,
  );
  final levelScore = ((0.0 - yoy) / 12.0).clamp(0.0, 1.0) * 70.0;
  final momentumScore = (-(momentum3mPct ?? 0.0) / 6.0).clamp(0.0, 1.0) * 30.0;
  final downturnPressureScore = (levelScore + momentumScore).clamp(0.0, 100.0);
  return MacroIndicatorStatus(
    id: MacroIndicatorId.semiconductorCycle,
    title: '반도체 사이클',
    subtitle: '반도체 산업생산 전년비',
    state: state,
    valueLabel: '${yoy.toStringAsFixed(1)}%',
    updatedAt: point.date,
    metrics: {
      'semiconductorProductionLevel': latest,
      'semiconductorCycleYoyPct': yoy,
      'semiconductorCycleMomentum3mPct': ?momentum3mPct,
      'semiconductorCycleObservationCount365': observationCount365.toDouble(),
      'semiconductorCycleFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'semiconductorCycleQualityScore': qualityScore,
      'semiconductorCycleDownturnPressureScore': downturnPressureScore,
      'verySupportiveThreshold': 12.0,
      'supportiveThreshold': 6.0,
      'stableThreshold': 2.0,
      'cautionThreshold': -2.0,
      'riskThreshold': -6.0,
      'stressThreshold': -12.0,
    },
    detailLines: [
      '반도체·부품 산업생산(IPG3344S)의 전년비와 3개월 모멘텀으로 SOXL 직결 업황을 봅니다.',
      yoy < 0
          ? '반도체 생산이 전년비 위축(${yoy.toStringAsFixed(1)}%) 구간이라 다운사이클에 가깝습니다.'
          : '전년비 ${yoy.toStringAsFixed(1)}% 확장 중이며, 3개월 모멘텀 부호로 반단계 보정합니다.',
    ],
  );
}

MacroIndicatorStatus _capexCycle(MacroSeries? series) {
  final yoy = series == null ? null : _yoyPercent(series);
  final point = series == null ? null : _latestSortedPoint(series);
  if (series == null || yoy == null || point == null) {
    return _unavailable(
      MacroIndicatorId.capexCycle,
      '설비투자 사이클',
      '핵심 자본재 신규주문',
      'FRED NEWORDER 전년비를 계산할 데이터가 부족합니다(13개월 이상 필요).',
    );
  }
  final values = _finiteValuesAsc(series);
  // 2개월 연속 MoM 하락 여부.
  var consecutiveDeclines = 0;
  if (values.length >= 3) {
    final declineLatest = values[values.length - 1] < values[values.length - 2];
    final declinePrior = values[values.length - 2] < values[values.length - 3];
    if (declineLatest && declinePrior) consecutiveDeclines = 2;
  }
  var stateIndex = yoy > 10.0
      ? 0
      : yoy > 5.0
      ? 1
      : yoy > 2.0
      ? 2
      : yoy > -1.0
      ? 3
      : yoy > -4.0
      ? 4
      : yoy > -8.0
      ? 5
      : 6;
  final momentumDowngrade = consecutiveDeclines >= 2;
  if (momentumDowngrade) stateIndex = (stateIndex + 1).clamp(0, 6);
  final state = _macroLadderState(stateIndex);
  final observationCount365 = _rollingObservationCount(series, 365);
  final finiteObservationCount365 = _rollingFiniteObservationCount(series, 365);
  final qualityScore = _macroDataQualityScore(
    finiteCount: finiteObservationCount365,
    totalCount: observationCount365,
    hasPrevious30: _valueMonthsAgoFinite(series, 1) != null,
    hasPrevious90: _valueMonthsAgoFinite(series, 3) != null,
    hasUsableRange: true,
  );
  final levelScore = ((0.0 - yoy) / 10.0).clamp(0.0, 1.0) * 80.0;
  final momentumScore = momentumDowngrade ? 20.0 : 0.0;
  final downturnPressureScore = (levelScore + momentumScore).clamp(0.0, 100.0);
  return MacroIndicatorStatus(
    id: MacroIndicatorId.capexCycle,
    title: '설비투자 사이클',
    subtitle: '핵심 자본재 신규주문',
    state: state,
    valueLabel: '${yoy.toStringAsFixed(1)}%',
    updatedAt: point.date,
    metrics: {
      'capexOrdersLevel': values.isEmpty ? point.value : values.last,
      'capexCycleYoyPct': yoy,
      'capexCycleConsecutiveDeclines': consecutiveDeclines.toDouble(),
      'capexCycleMomentumDowngrade': momentumDowngrade ? 1.0 : 0.0,
      'capexCycleObservationCount365': observationCount365.toDouble(),
      'capexCycleFiniteObservationCount365': finiteObservationCount365
          .toDouble(),
      'capexCycleQualityScore': qualityScore,
      'capexCycleDownturnPressureScore': downturnPressureScore,
      'verySupportiveThreshold': 10.0,
      'supportiveThreshold': 5.0,
      'stableThreshold': 2.0,
      'neutralThreshold': -1.0,
      'cautionThreshold': -4.0,
      'riskThreshold': -8.0,
    },
    detailLines: [
      '핵심 자본재 신규주문(NEWORDER)의 전년비로 기업 설비투자 방향을 봅니다.',
      momentumDowngrade
          ? '최근 2개월 연속 전월비 감소로 한 단계 강등했습니다.'
          : yoy < 0
          ? '신규주문이 전년비 감소(${yoy.toStringAsFixed(1)}%)라 설비투자 둔화 신호입니다.'
          : '전년비 ${yoy.toStringAsFixed(1)}% 증가 중이며, 2개월 연속 전월비 하락 시 강등합니다.',
    ],
  );
}

/// 7단계 사다리 인덱스(0=verySupportive … 6=stress)를 상태로 변환.
MacroSignalState _macroLadderState(int index) {
  return switch (index) {
    <= 0 => MacroSignalState.verySupportive,
    1 => MacroSignalState.supportive,
    2 => MacroSignalState.stable,
    3 => MacroSignalState.neutral,
    4 => MacroSignalState.caution,
    5 => MacroSignalState.risk,
    _ => MacroSignalState.stress,
  };
}

MacroIndicatorStatus _unavailable(
  MacroIndicatorId id,
  String title,
  String subtitle,
  String reason,
) {
  return MacroIndicatorStatus.unavailable(
    id: id,
    title: title,
    subtitle: subtitle,
    reason: reason,
  );
}
