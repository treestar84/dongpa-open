import '../compact_card_decision.dart';
import '../market/market_models.dart';
import 'indicator_calculator_support.dart';
import 'indicator_models.dart';

IndicatorStatus smartMoneyConceptStatus(List<MarketChartBar> bars) {
  const family = IndicatorFamily.smartMoneyConcept;
  const swingLength = 5;
  const internalLength = 2;
  const requiredBars = swingLength * 4 + 1;
  if (bars.length < requiredBars) {
    return indicatorUnavailable(family, '차트 데이터 부족: $requiredBars개 필요');
  }
  if (!_hasFiniteSmcBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final structure = _smcStructure(
    swing: _smcLayer(bars, length: swingLength),
    internal: _smcLayer(bars, length: internalLength),
  );
  final fairValueGap = _latestOpenFairValueGap(bars);
  final equalLiquidity = _equalLiquidity(structure.swing, bars);
  final previousLevels = _previousHighLowLevels(bars);
  final previousLevelSweep = _previousLevelSweepProfile(
    latest: bars.last,
    levels: previousLevels,
  );
  final latest = bars.last.close;
  final zone = _premiumDiscountZone(
    latest,
    high: structure.swing.lastHigh?.price,
    low: structure.swing.lastLow?.price,
  );
  final derived = _smcDerivedMetrics(
    latest,
    structure: structure,
    fairValueGap: fairValueGap,
    equalLiquidity: equalLiquidity,
    previousLevelSweep: previousLevelSweep,
    zone: zone,
  );
  if (!structure.hasStructure) {
    final metrics = <String, double>{
      'close': latest,
      'smcEvent': 0.0,
      'smcDirection': 0.0,
      'smcSwingLength': swingLength.toDouble(),
      'smcInternalEvent': 0.0,
      'smcInternalDirection': 0.0,
      'smcInternalLength': internalLength.toDouble(),
      'fairValueGapDirection': ?fairValueGap?.direction.toDouble(),
      'fairValueGapLow': ?fairValueGap?.low,
      'fairValueGapHigh': ?fairValueGap?.high,
      ...derived.metrics,
      ...previousLevels.metrics,
      ...previousLevelSweep.metrics,
    };
    return _smcAvailable(
      family,
      IndicatorSignalState.neutral,
      value: latest,
      metrics: metrics,
      reason: '스윙 구조 대기',
    );
  }
  final state = _smcState(structure);
  final metrics = <String, double>{
    'close': latest,
    'smcEvent': structure.swing.event.toDouble(),
    'smcDirection': structure.swing.direction.toDouble(),
    'smcSwingLength': swingLength.toDouble(),
    'smcSwingHigh': ?structure.swing.lastHigh?.price,
    'smcSwingLow': ?structure.swing.lastLow?.price,
    'smcInternalEvent': structure.internal.event.toDouble(),
    'smcInternalDirection': structure.internal.direction.toDouble(),
    'smcInternalLength': internalLength.toDouble(),
    'smcInternalHigh': ?structure.internal.lastHigh?.price,
    'smcInternalLow': ?structure.internal.lastLow?.price,
    'orderBlockLow': ?structure.swing.orderBlock?.low,
    'orderBlockHigh': ?structure.swing.orderBlock?.high,
    'orderBlockIndex': ?structure.swing.orderBlock?.index.toDouble(),
    'orderBlockDirection': ?structure.swing.orderBlock?.direction.toDouble(),
    'orderBlockInvalidated': structure.swing.orderBlockInvalidated ? 1.0 : 0.0,
    'internalOrderBlockLow': ?structure.internal.orderBlock?.low,
    'internalOrderBlockHigh': ?structure.internal.orderBlock?.high,
    'internalOrderBlockIndex': ?structure.internal.orderBlock?.index.toDouble(),
    'internalOrderBlockDirection': ?structure.internal.orderBlock?.direction
        .toDouble(),
    'internalOrderBlockInvalidated': structure.internal.orderBlockInvalidated
        ? 1.0
        : 0.0,
    'fairValueGapDirection': ?fairValueGap?.direction.toDouble(),
    'fairValueGapLow': ?fairValueGap?.low,
    'fairValueGapHigh': ?fairValueGap?.high,
    'fairValueGapIndex': ?fairValueGap?.index.toDouble(),
    'equalHighActive': equalLiquidity.equalHigh == null ? 0.0 : 1.0,
    'equalHighLevel': ?equalLiquidity.equalHigh,
    'equalLowActive': equalLiquidity.equalLow == null ? 0.0 : 1.0,
    'equalLowLevel': ?equalLiquidity.equalLow,
    'premiumDiscountPosition': ?zone?.position,
    'premiumDiscountZone': ?zone?.zone.toDouble(),
    ...derived.metrics,
    ...previousLevels.metrics,
    ...previousLevelSweep.metrics,
  };
  return _smcAvailable(
    family,
    state,
    value: latest,
    metrics: metrics,
    reason: _smcReason(structure, fairValueGap: fairValueGap, zone: zone),
  );
}

IndicatorStatus _smcAvailable(
  IndicatorFamily family,
  IndicatorSignalState state, {
  required String reason,
  required double value,
  required Map<String, double> metrics,
}) {
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: value,
    metrics: metrics,
    reason: reason,
    detailLines: [reason],
    compactDecision: _smcCompactDecision(state: state, metrics: metrics),
  );
}

CompactCardDecision _smcCompactDecision({
  required IndicatorSignalState state,
  required Map<String, double> metrics,
}) {
  return CompactCardDecision.available(
    stateOrScore: state.label,
    primaryValue:
        '구조 ${_smcStructureStateLabel(metrics['smcSwingStructureState'])} / ${_smcBosChochStateLabel(metrics['smcBosChochState'])}',
    confirmationValue:
        'EQ Sweep ${_smcSweepStateLabel(metrics['smcLiquiditySweepState'])} / PD/PW/PM ${_smcPreviousLevelSweepLabel(metrics['smcPreviousLevelSweepState'])} / FVG ${_smcDirectionStateLabel(metrics['smcFairValueGapState'])} / OB ${_smcDirectionStateLabel(metrics['smcOrderBlockProxyState'])}',
    blockerRiskValue:
        '신뢰 ${_smcCompactScore(metrics['smcConfidenceScore'])} / 위험 ${_smcCompactScore(metrics['smcExecutionRiskScore'])}',
  );
}

String _smcStructureStateLabel(double? value) {
  return switch (value?.toInt()) {
    1 => '상승',
    -1 => '하락',
    _ => '대기',
  };
}

String _smcBosChochStateLabel(double? value) {
  return switch (value?.toInt()) {
    1 => 'BOS 상방',
    2 => 'CHOCH 상방',
    -1 => 'BOS 하방',
    -2 => 'CHOCH 하방',
    _ => '이벤트 없음',
  };
}

String _smcSweepStateLabel(double? value) {
  return switch (value?.toInt()) {
    2 => '강함',
    1 => '확인',
    _ => '없음',
  };
}

String _smcPreviousLevelSweepLabel(double? value) {
  return switch (value?.toInt()) {
    2 => '상하단',
    1 => '상단',
    -1 => '하단',
    _ => '없음',
  };
}

String _smcDirectionStateLabel(double? value) {
  return switch (value?.toInt()) {
    1 => '상승',
    -1 => '하락',
    _ => '없음',
  };
}

String _smcCompactScore(double? value) {
  if (value == null || !value.isFinite) return '없음';
  return '${value.toStringAsFixed(1)}점';
}

bool _hasFiniteSmcBars(List<MarketChartBar> bars) {
  return bars.every(
    (bar) =>
        bar.open.isFinite &&
        bar.open > 0 &&
        bar.high.isFinite &&
        bar.high > 0 &&
        bar.low.isFinite &&
        bar.low > 0 &&
        bar.close.isFinite &&
        bar.close > 0 &&
        bar.high >= bar.low &&
        bar.open >= bar.low &&
        bar.open <= bar.high &&
        bar.close >= bar.low &&
        bar.close <= bar.high,
  );
}

_SmcDerivedMetrics _smcDerivedMetrics(
  double close, {
  required _SmcStructure structure,
  required _FairValueGap? fairValueGap,
  required _EqualLiquidity equalLiquidity,
  required _PreviousLevelSweepProfile previousLevelSweep,
  required _PremiumDiscountZone? zone,
}) {
  final swingBreakLevel = _smcBreakLevel(structure.swing);
  final swingBreakDistance = _smcBreakDistance(close, structure.swing);
  final internalBreakLevel = _smcBreakLevel(structure.internal);
  final internalBreakDistance = _smcBreakDistance(close, structure.internal);
  final orderBlock = structure.swing.orderBlock;
  final orderBlockPositionPercent = orderBlock == null
      ? null
      : _rangePositionPercent(
          close,
          low: orderBlock.low,
          high: orderBlock.high,
        );
  final orderBlockDistance = orderBlock == null
      ? null
      : _rangeSignedDistance(close, low: orderBlock.low, high: orderBlock.high);
  final orderBlockDistancePct = orderBlockDistance == null || close <= 0
      ? null
      : orderBlockDistance / close * 100;
  final orderBlockMitigationState = _smcOrderBlockMitigationState(
    close: close,
    orderBlock: orderBlock,
    invalidated: structure.swing.orderBlockInvalidated,
    positionPercent: orderBlockPositionPercent,
  );
  final fvgWidth = fairValueGap == null
      ? null
      : fairValueGap.high - fairValueGap.low;
  final fvgMidpoint = fairValueGap == null
      ? null
      : (fairValueGap.low + fairValueGap.high) / 2;
  final fvgFillPercent = fairValueGap == null
      ? null
      : _fairValueGapFillPercent(close, fairValueGap);
  final fvgDistance = fairValueGap == null
      ? null
      : _rangeSignedDistance(
          close,
          low: fairValueGap.low,
          high: fairValueGap.high,
        );
  final fvgDistancePct = fvgDistance == null || close <= 0
      ? null
      : fvgDistance / close * 100;
  final fvgMitigationState = _smcFairValueGapMitigationState(
    close: close,
    fairValueGap: fairValueGap,
    fillPercent: fvgFillPercent,
  );
  final nearestLiquidityDistance = _nearestSmcLiquidityDistance(
    close,
    equalLiquidity,
  );
  final nearestLiquiditySide = _nearestSmcLiquiditySide(close, equalLiquidity);
  final nearestLiquidityDistancePct =
      nearestLiquidityDistance == null || close <= 0
      ? null
      : (nearestLiquidityDistance / close) * 100;
  final alignment = _smcStructureAlignment(structure);
  final confluenceComponents = _smcConfluenceComponents(
    structure: structure,
    fairValueGap: fairValueGap,
    equalLiquidity: equalLiquidity,
    previousLevelSweep: previousLevelSweep,
    zone: zone,
    alignment: alignment,
  );
  final executionRiskComponents = _smcExecutionRiskComponents(
    structure: structure,
    fairValueGap: fairValueGap,
    equalLiquidityDistance: nearestLiquidityDistance,
    previousLevelSweep: previousLevelSweep,
    zone: zone,
    alignment: alignment,
    orderBlockPositionPercent: orderBlockPositionPercent,
    fairValueGapFillPercent: fvgFillPercent,
  );
  final liquiditySweepComponents = _smcLiquiditySweepComponents(
    structure: structure,
    equalLiquidity: equalLiquidity,
    nearestLiquiditySide: nearestLiquiditySide,
    nearestLiquidityDistancePct: nearestLiquidityDistancePct,
    zone: zone,
    alignment: alignment,
  );
  final score = _sumScoreComponents(confluenceComponents);
  final executionRisk = _sumScoreComponents(executionRiskComponents);
  final liquiditySweepScore = _sumScoreComponents(liquiditySweepComponents);
  final confidenceComponents = _smcConfidenceComponents(
    confluenceScore: score,
    executionRiskScore: executionRisk,
    liquiditySweepScore: liquiditySweepScore,
    hasStructure: structure.hasStructure,
  );
  final confidenceScore = _sumScoreComponents(confidenceComponents);
  return _SmcDerivedMetrics({
    'smcSwingStructureState': structure.swing.direction.toDouble(),
    'smcBosChochState': _smcBosChochState(structure).toDouble(),
    'smcLiquiditySweepState': _smcLiquiditySweepState(
      liquiditySweepScore,
    ).toDouble(),
    'smcFairValueGapState': (fairValueGap?.direction ?? 0).toDouble(),
    'smcOrderBlockProxyState': _smcOrderBlockProxyState(
      structure.swing,
    ).toDouble(),
    'smcInvalidationLevel': ?_smcInvalidationLevel(structure.swing),
    'smcConfidenceScore': confidenceScore,
    ...confidenceComponents,
    'smcStructureAlignment': alignment.toDouble(),
    'smcSwingBreakLevel': ?swingBreakLevel,
    'smcSwingBreakDistance': ?swingBreakDistance,
    'smcInternalBreakLevel': ?internalBreakLevel,
    'smcInternalBreakDistance': ?internalBreakDistance,
    if (orderBlock != null) ...{
      'orderBlockWidth': orderBlock.high - orderBlock.low,
      'orderBlockMidpoint': (orderBlock.low + orderBlock.high) / 2,
      'orderBlockDistance': ?orderBlockDistance,
      'orderBlockDistancePct': ?orderBlockDistancePct,
      'orderBlockPositionPercent': ?orderBlockPositionPercent,
      'orderBlockMitigationState': orderBlockMitigationState.toDouble(),
    },
    'fairValueGapWidth': ?fvgWidth,
    'fairValueGapMidpoint': ?fvgMidpoint,
    if (fairValueGap != null) ...{
      'fairValueGapDistance': ?fvgDistance,
      'fairValueGapDistancePct': ?fvgDistancePct,
      'fairValueGapFillPercent': ?fvgFillPercent,
      'fairValueGapMitigationState': fvgMitigationState.toDouble(),
    },
    'equalLiquidityDistance': ?nearestLiquidityDistance,
    'equalLiquidityDistancePct': ?nearestLiquidityDistancePct,
    'smcNearestLiquiditySide': ?nearestLiquiditySide?.toDouble(),
    'smcPreviousLevelSweepState': previousLevelSweep.state.toDouble(),
    'smcPreviousLevelSweepScore': previousLevelSweep.score,
    'smcPreviousLevelSweepRisk': previousLevelSweep.risk,
    'smcPreviousLevelNearestDistance': ?previousLevelSweep.nearestDistance,
    'smcPreviousLevelNearestDistancePct':
        ?previousLevelSweep.nearestDistancePct,
    'smcConfluenceScore': score,
    ...confluenceComponents,
    'smcExecutionRiskScore': executionRisk,
    ...executionRiskComponents,
    'smcLiquiditySweepScore': liquiditySweepScore,
    ...liquiditySweepComponents,
  });
}

int _smcBosChochState(_SmcStructure structure) {
  if (structure.swing.event != 0) return structure.swing.event;
  return structure.internal.event;
}

int _smcLiquiditySweepState(double liquiditySweepScore) {
  if (liquiditySweepScore >= 70) return 2;
  if (liquiditySweepScore > 0) return 1;
  return 0;
}

int _smcOrderBlockProxyState(_SmcLayer layer) {
  final orderBlock = layer.orderBlock;
  if (orderBlock == null || layer.orderBlockInvalidated) return 0;
  return orderBlock.direction;
}

double? _smcInvalidationLevel(_SmcLayer layer) {
  final orderBlock = layer.orderBlock;
  if (orderBlock == null) return null;
  return orderBlock.direction > 0 ? orderBlock.low : orderBlock.high;
}

Map<String, double> _smcConfidenceComponents({
  required double confluenceScore,
  required double executionRiskScore,
  required double liquiditySweepScore,
  required bool hasStructure,
}) {
  if (!hasStructure) {
    return const {
      'smcConfidenceConfluenceComponent': 0.0,
      'smcConfidenceRiskComponent': 0.0,
      'smcConfidenceLiquidityComponent': 0.0,
    };
  }
  return {
    'smcConfidenceConfluenceComponent': confluenceScore * 0.60,
    'smcConfidenceRiskComponent': (100 - executionRiskScore) * 0.30,
    'smcConfidenceLiquidityComponent': liquiditySweepScore * 0.10,
  };
}

double? _smcBreakLevel(_SmcLayer layer) {
  return layer.event > 0
      ? layer.lastHigh?.price
      : layer.event < 0
      ? layer.lastLow?.price
      : null;
}

double? _smcBreakDistance(double close, _SmcLayer layer) {
  final level = _smcBreakLevel(layer);
  if (level == null) return null;
  return layer.event > 0 ? close - level : level - close;
}

double _rangeSignedDistance(
  double close, {
  required double low,
  required double high,
}) {
  if (close < low) return close - low;
  if (close > high) return close - high;
  return 0;
}

double? _rangePositionPercent(
  double close, {
  required double low,
  required double high,
}) {
  final width = high - low;
  if (width <= 0) return null;
  return (close - low) / width * 100;
}

double? _fairValueGapFillPercent(double close, _FairValueGap gap) {
  final width = gap.high - gap.low;
  if (width <= 0) return null;
  if (gap.direction == 1) {
    if (close >= gap.high) return 0;
    if (close <= gap.low) return 100;
    return (gap.high - close) / width * 100;
  }
  if (close <= gap.low) return 0;
  if (close >= gap.high) return 100;
  return (close - gap.low) / width * 100;
}

int _smcOrderBlockMitigationState({
  required double close,
  required _OrderBlock? orderBlock,
  required bool invalidated,
  required double? positionPercent,
}) {
  if (orderBlock == null) return 0;
  if (invalidated) return -2;
  if (close >= orderBlock.low && close <= orderBlock.high) return 2;
  final position = positionPercent;
  if (position == null) return 1;
  if (position < -50 || position > 150) return -1;
  return 1;
}

int _smcFairValueGapMitigationState({
  required double close,
  required _FairValueGap? fairValueGap,
  required double? fillPercent,
}) {
  if (fairValueGap == null) return 0;
  if (fillPercent != null && fillPercent >= 80) return -1;
  if (close >= fairValueGap.low && close <= fairValueGap.high) return 2;
  return 1;
}

double? _nearestSmcLiquidityDistance(
  double close,
  _EqualLiquidity equalLiquidity,
) {
  final distances = [
    if (equalLiquidity.equalHigh != null)
      (close - equalLiquidity.equalHigh!).abs(),
    if (equalLiquidity.equalLow != null)
      (close - equalLiquidity.equalLow!).abs(),
  ];
  if (distances.isEmpty) return null;
  return distances.reduce((value, item) => value < item ? value : item);
}

int? _nearestSmcLiquiditySide(double close, _EqualLiquidity equalLiquidity) {
  final equalHigh = equalLiquidity.equalHigh;
  final equalLow = equalLiquidity.equalLow;
  if (equalHigh == null && equalLow == null) return null;
  if (equalHigh == null) return -1;
  if (equalLow == null) return 1;
  final highDistance = (close - equalHigh).abs();
  final lowDistance = (close - equalLow).abs();
  return highDistance <= lowDistance ? 1 : -1;
}

int _smcStructureAlignment(_SmcStructure structure) {
  if (structure.swing.direction == 0 || structure.internal.direction == 0) {
    return 0;
  }
  if (structure.swing.direction == structure.internal.direction) {
    return structure.swing.direction > 0 ? 1 : -1;
  }
  return 2;
}

Map<String, double> _smcConfluenceComponents({
  required _SmcStructure structure,
  required _FairValueGap? fairValueGap,
  required _EqualLiquidity equalLiquidity,
  required _PreviousLevelSweepProfile previousLevelSweep,
  required _PremiumDiscountZone? zone,
  required int alignment,
}) {
  final direction = structure.swing.direction != 0
      ? structure.swing.direction
      : structure.internal.direction;
  var zoneScore = 0.0;
  if (zone != null && direction != 0) {
    if ((direction > 0 && zone.zone < 0) || (direction < 0 && zone.zone > 0)) {
      zoneScore = 12.0;
    } else if (zone.zone == 0) {
      zoneScore = 6.0;
    }
  }
  return {
    'smcConfluenceSwingEventScore': structure.swing.event != 0 ? 25.0 : 0.0,
    'smcConfluenceInternalEventScore': structure.internal.event != 0
        ? 12.0
        : 0.0,
    'smcConfluenceAlignmentScore': switch (alignment) {
      1 || -1 => 15.0,
      2 => -10.0,
      _ => 0.0,
    },
    'smcConfluenceOrderBlockScore':
        structure.swing.orderBlock != null &&
            !structure.swing.orderBlockInvalidated
        ? 15.0
        : 0.0,
    'smcConfluenceFairValueGapScore': fairValueGap == null
        ? 0.0
        : fairValueGap.direction == direction
        ? 12.0
        : 6.0,
    'smcConfluenceZoneScore': zoneScore,
    'smcConfluenceEqualLiquidityScore':
        equalLiquidity.equalHigh != null || equalLiquidity.equalLow != null
        ? 9.0
        : 0.0,
    'smcConfluencePreviousLevelSweepScore': previousLevelSweep.score * 0.15,
  };
}

Map<String, double> _smcExecutionRiskComponents({
  required _SmcStructure structure,
  required _FairValueGap? fairValueGap,
  required double? equalLiquidityDistance,
  required _PreviousLevelSweepProfile previousLevelSweep,
  required _PremiumDiscountZone? zone,
  required int alignment,
  required double? orderBlockPositionPercent,
  required double? fairValueGapFillPercent,
}) {
  final direction = structure.swing.direction != 0
      ? structure.swing.direction
      : structure.internal.direction;
  final structureRisk = switch (alignment) {
    2 => 20.0,
    0 => direction == 0 ? 16.0 : 8.0,
    _ => 0.0,
  };
  final eventRisk = switch (structure.swing.event) {
    _smcBullishChoch || _smcBearishChoch => 10.0,
    _smcBullishBos || _smcBearishBos => 0.0,
    _ => switch (structure.internal.event) {
      _smcBullishChoch || _smcBearishChoch => 8.0,
      _smcBullishBos || _smcBearishBos => 3.0,
      _ => 6.0,
    },
  };
  final invalidationRisk = structure.swing.orderBlockInvalidated
      ? 30.0
      : structure.internal.orderBlockInvalidated
      ? 14.0
      : 0.0;
  final orderBlockRisk = _smcOrderBlockRisk(
    structure.swing.orderBlock,
    orderBlockPositionPercent,
  );
  final zoneRisk = _smcZoneExecutionRisk(direction: direction, zone: zone);
  final fvgRisk = _smcFvgExecutionRisk(
    direction: direction,
    fairValueGap: fairValueGap,
    fillPercent: fairValueGapFillPercent,
  );
  final liquidityRisk = equalLiquidityDistance == null
      ? 5.0
      : equalLiquidityDistance <= 0.5
      ? 10.0
      : equalLiquidityDistance <= 1.5
      ? 5.0
      : 0.0;
  return {
    'smcExecutionStructureRisk': structureRisk,
    'smcExecutionEventRisk': eventRisk,
    'smcExecutionInvalidationRisk': invalidationRisk,
    'smcExecutionOrderBlockExtensionRisk': orderBlockRisk,
    'smcExecutionZoneRisk': zoneRisk,
    'smcExecutionFairValueGapRisk': fvgRisk,
    'smcExecutionLiquidityProximityRisk': liquidityRisk,
    'smcExecutionPreviousLevelSweepRisk': previousLevelSweep.risk,
  };
}

Map<String, double> _smcLiquiditySweepComponents({
  required _SmcStructure structure,
  required _EqualLiquidity equalLiquidity,
  required int? nearestLiquiditySide,
  required double? nearestLiquidityDistancePct,
  required _PremiumDiscountZone? zone,
  required int alignment,
}) {
  if (equalLiquidity.equalHigh == null && equalLiquidity.equalLow == null) {
    return const {
      'smcLiquidityDistanceScore': 0.0,
      'smcLiquidityEventScore': 0.0,
      'smcLiquiditySideScore': 0.0,
      'smcLiquidityZoneScore': 0.0,
      'smcLiquidityConflictScore': 0.0,
    };
  }
  final direction = structure.swing.direction != 0
      ? structure.swing.direction
      : structure.internal.direction;
  final distanceScore = nearestLiquidityDistancePct == null
      ? 0.0
      : nearestLiquidityDistancePct <= 0.50
      ? 35.0
      : nearestLiquidityDistancePct <= 1.50
      ? 25.0
      : nearestLiquidityDistancePct <= 3.00
      ? 12.0
      : 0.0;
  final eventScore = switch (structure.swing.event) {
    _smcBullishChoch || _smcBearishChoch => 24.0,
    _smcBullishBos || _smcBearishBos => 16.0,
    _ => switch (structure.internal.event) {
      _smcBullishChoch || _smcBearishChoch => 18.0,
      _smcBullishBos || _smcBearishBos => 10.0,
      _ => 4.0,
    },
  };
  final sideScore = direction == 0 || nearestLiquiditySide == null
      ? 4.0
      : direction == nearestLiquiditySide
      ? 18.0
      : 8.0;
  final zoneScore = zone == null || direction == 0
      ? 0.0
      : zone.zone == 0
      ? 5.0
      : direction == zone.zone
      ? 12.0
      : 2.0;
  final conflictScore = switch (alignment) {
    2 => 11.0,
    0 => 6.0,
    _ => 0.0,
  };
  return {
    'smcLiquidityDistanceScore': distanceScore,
    'smcLiquidityEventScore': eventScore,
    'smcLiquiditySideScore': sideScore,
    'smcLiquidityZoneScore': zoneScore,
    'smcLiquidityConflictScore': conflictScore,
  };
}

double _sumScoreComponents(Map<String, double> components) {
  return components.values
      .fold(0.0, (sum, value) => sum + value)
      .clamp(0.0, 100.0);
}

double _smcOrderBlockRisk(_OrderBlock? orderBlock, double? positionPercent) {
  if (orderBlock == null) return 10.0;
  if (positionPercent == null) return 6.0;
  if (positionPercent >= 0 && positionPercent <= 100) return 0.0;
  final extension = positionPercent < 0
      ? positionPercent.abs()
      : positionPercent - 100.0;
  return (extension / 100.0).clamp(0.0, 1.0) * 16.0;
}

double _smcZoneExecutionRisk({
  required int direction,
  required _PremiumDiscountZone? zone,
}) {
  if (zone == null || direction == 0) return 6.0;
  if (zone.zone == 0) return 4.0;
  if (direction > 0) return zone.zone > 0 ? 14.0 : 0.0;
  return zone.zone < 0 ? 14.0 : 0.0;
}

double _smcFvgExecutionRisk({
  required int direction,
  required _FairValueGap? fairValueGap,
  required double? fillPercent,
}) {
  if (fairValueGap == null) return 6.0;
  final alignmentRisk = direction != 0 && fairValueGap.direction != direction
      ? 8.0
      : 0.0;
  final fillRisk = fillPercent == null
      ? 4.0
      : fillPercent >= 80.0
      ? 10.0
      : fillPercent >= 40.0
      ? 6.0
      : 2.0;
  return alignmentRisk + fillRisk;
}

IndicatorSignalState _smcState(_SmcStructure structure) {
  if (structure.swing.orderBlockInvalidated) {
    return structure.swing.orderBlock?.direction == 1
        ? IndicatorSignalState.danger
        : IndicatorSignalState.buy;
  }
  final swingState = switch (structure.swing.event) {
    _smcBullishBos => IndicatorSignalState.buy,
    _smcBullishChoch => IndicatorSignalState.buy,
    _smcBearishBos => IndicatorSignalState.danger,
    _smcBearishChoch => IndicatorSignalState.danger,
    _ => null,
  };
  if (swingState != null) return swingState;
  if (structure.internal.orderBlockInvalidated) {
    return structure.internal.orderBlock?.direction == 1
        ? IndicatorSignalState.caution
        : IndicatorSignalState.healthy;
  }
  final internalState = switch (structure.internal.event) {
    _smcBullishBos || _smcBullishChoch =>
      structure.swing.direction < 0
          ? IndicatorSignalState.neutral
          : IndicatorSignalState.healthy,
    _smcBearishBos || _smcBearishChoch =>
      structure.swing.direction > 0
          ? IndicatorSignalState.caution
          : IndicatorSignalState.danger,
    _ => null,
  };
  if (internalState != null) return internalState;
  return structure.swing.direction > 0
      ? IndicatorSignalState.healthy
      : structure.swing.direction < 0
      ? IndicatorSignalState.caution
      : structure.internal.direction > 0
      ? IndicatorSignalState.neutral
      : structure.internal.direction < 0
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
}

String _smcReason(
  _SmcStructure structure, {
  required _FairValueGap? fairValueGap,
  required _PremiumDiscountZone? zone,
}) {
  if (structure.swing.orderBlockInvalidated) {
    final label = structure.swing.orderBlock?.direction == 1
        ? 'Bullish'
        : 'Bearish';
    return 'Swing $label OB 무효화';
  }
  if (structure.internal.orderBlockInvalidated) {
    final label = structure.internal.orderBlock?.direction == 1
        ? 'Bullish'
        : 'Bearish';
    return 'Internal $label OB 무효화 · ${_smcEventLabel(structure.swing, prefix: 'Swing')}';
  }
  final swingLabel = _smcEventLabel(structure.swing, prefix: 'Swing');
  final internalLabel = _smcEventLabel(structure.internal, prefix: 'Internal');
  final eventLabel = switch (structure.swing.event) {
    _smcBullishBos ||
    _smcBullishChoch ||
    _smcBearishBos ||
    _smcBearishChoch => swingLabel,
    _ =>
      structure.internal.event == 0
          ? swingLabel
          : '$internalLabel · $swingLabel',
  };
  final orderBlock = structure.swing.orderBlock;
  final details = <String>[];
  if (orderBlock != null) {
    final blockLabel = orderBlock.direction == 1 ? 'Bullish OB' : 'Bearish OB';
    details.add(
      'Swing $blockLabel ${orderBlock.low.toStringAsFixed(2)}~${orderBlock.high.toStringAsFixed(2)}',
    );
  }
  if (fairValueGap != null) {
    final label = fairValueGap.direction == 1 ? 'Bullish FVG' : 'Bearish FVG';
    details.add(
      '$label ${fairValueGap.low.toStringAsFixed(2)}~${fairValueGap.high.toStringAsFixed(2)}',
    );
  }
  if (zone != null) {
    details.add(zone.label);
  }
  return details.isEmpty ? eventLabel : '$eventLabel · ${details.join(' · ')}';
}

String _smcEventLabel(_SmcLayer layer, {required String prefix}) {
  return switch (layer.event) {
    _smcBullishBos => '$prefix BOS 상방',
    _smcBullishChoch => '$prefix CHOCH 상방',
    _smcBearishBos => '$prefix BOS 하방',
    _smcBearishChoch => '$prefix CHOCH 하방',
    _ =>
      layer.direction > 0
          ? '$prefix 상승 구조 유지'
          : layer.direction < 0
          ? '$prefix 하락 구조 유지'
          : '$prefix 구조 대기',
  };
}

_SmcStructure _smcStructure({
  required _SmcLayer swing,
  required _SmcLayer internal,
}) {
  return _SmcStructure(swing: swing, internal: internal);
}

_SmcLayer _smcLayer(List<MarketChartBar> bars, {required int length}) {
  IndicatorPivot? lastHigh;
  IndicatorPivot? lastLow;
  final highs = <IndicatorPivot>[];
  final lows = <IndicatorPivot>[];
  _OrderBlock? orderBlock;
  var orderBlockInvalidated = false;
  var direction = 0;
  var event = 0;
  var brokenHighIndex = -1;
  var brokenLowIndex = -1;

  for (var index = 0; index < bars.length; index += 1) {
    var currentEvent = 0;
    final pivotIndex = index - length;
    if (pivotIndex >= length) {
      final pivot = _confirmedPivot(bars, pivotIndex, length);
      if (pivot != null) {
        if (pivot.isHigh) {
          lastHigh = pivot;
          highs.add(pivot);
        } else {
          lastLow = pivot;
          lows.add(pivot);
        }
      }
    }

    final close = bars[index].close;
    if (lastHigh != null &&
        lastHigh.index != brokenHighIndex &&
        close > lastHigh.price) {
      currentEvent = direction < 0 ? _smcBullishChoch : _smcBullishBos;
      direction = 1;
      brokenHighIndex = lastHigh.index;
      orderBlock = _latestOrderBlock(
        bars,
        breakIndex: index,
        direction: 1,
        sinceIndex: lastLow?.index,
      );
      orderBlockInvalidated = false;
    } else if (lastLow != null &&
        lastLow.index != brokenLowIndex &&
        close < lastLow.price) {
      currentEvent = direction > 0 ? _smcBearishChoch : _smcBearishBos;
      direction = -1;
      brokenLowIndex = lastLow.index;
      orderBlock = _latestOrderBlock(
        bars,
        breakIndex: index,
        direction: -1,
        sinceIndex: lastHigh?.index,
      );
      orderBlockInvalidated = false;
    }

    if (orderBlock != null) {
      final invalidatedNow = orderBlock.direction == 1
          ? close < orderBlock.low
          : close > orderBlock.high;
      orderBlockInvalidated = orderBlockInvalidated || invalidatedNow;
    }
    event = currentEvent;
  }

  return _SmcLayer(
    lastHigh: lastHigh,
    lastLow: lastLow,
    highs: highs,
    lows: lows,
    orderBlock: orderBlock,
    orderBlockInvalidated: orderBlockInvalidated,
    direction: direction,
    event: event,
  );
}

_OrderBlock? _latestOrderBlock(
  List<MarketChartBar> bars, {
  required int breakIndex,
  required int direction,
  required int? sinceIndex,
}) {
  final start = sinceIndex == null
      ? breakIndex - 20
      : sinceIndex > breakIndex - 20
      ? sinceIndex
      : breakIndex - 20;
  for (var index = breakIndex - 1; index >= 0 && index >= start; index -= 1) {
    final bar = bars[index];
    final isOppositeCandle = direction == 1
        ? bar.close < bar.open
        : bar.close > bar.open;
    if (isOppositeCandle) {
      return _OrderBlock(
        index: index,
        low: bar.low,
        high: bar.high,
        direction: direction,
      );
    }
  }
  return null;
}

_FairValueGap? _latestOpenFairValueGap(List<MarketChartBar> bars) {
  final openGaps = <_FairValueGap>[];
  for (var index = 2; index < bars.length; index += 1) {
    openGaps.removeWhere(
      (gap) => gap.direction == 1
          ? bars[index].low <= gap.low
          : bars[index].high >= gap.high,
    );
    final previous = bars[index - 2];
    final current = bars[index];
    if (current.low > previous.high) {
      openGaps.add(
        _FairValueGap(
          index: index,
          direction: 1,
          low: previous.high,
          high: current.low,
        ),
      );
    } else if (current.high < previous.low) {
      openGaps.add(
        _FairValueGap(
          index: index,
          direction: -1,
          low: current.high,
          high: previous.low,
        ),
      );
    }
  }
  return openGaps.isEmpty ? null : openGaps.last;
}

_EqualLiquidity _equalLiquidity(_SmcLayer layer, List<MarketChartBar> bars) {
  final tolerance = (_latestAtr(bars, 14) ?? averageTrueRange(bars)) * 0.1;
  return _EqualLiquidity(
    equalHigh: _equalLevel(layer.highs, tolerance),
    equalLow: _equalLevel(layer.lows, tolerance),
  );
}

double? _equalLevel(List<IndicatorPivot> pivots, double tolerance) {
  if (pivots.length < 2) return null;
  final previous = pivots[pivots.length - 2];
  final latest = pivots.last;
  if ((latest.price - previous.price).abs() > tolerance) return null;
  return (latest.price + previous.price) / 2;
}

_PremiumDiscountZone? _premiumDiscountZone(
  double close, {
  required double? high,
  required double? low,
}) {
  if (high == null || low == null || high <= low) return null;
  final position = (close - low) / (high - low);
  final zone = position >= 0.55
      ? 1
      : position <= 0.45
      ? -1
      : 0;
  final label = switch (zone) {
    1 => 'Premium zone',
    -1 => 'Discount zone',
    _ => 'Equilibrium zone',
  };
  return _PremiumDiscountZone(position: position, zone: zone, label: label);
}

_PreviousHighLowLevels _previousHighLowLevels(List<MarketChartBar> bars) {
  return _PreviousHighLowLevels(
    previousDaily: _previousDailyHighLow(bars),
    previousWeekly: _previousGroupedHighLow(bars, keyFor: _weekStartKey),
    previousMonthly: _previousGroupedHighLow(
      bars,
      keyFor: (bar) => DateTime.utc(bar.time.year, bar.time.month),
    ),
  );
}

_PreviousLevelSweepProfile _previousLevelSweepProfile({
  required MarketChartBar latest,
  required _PreviousHighLowLevels levels,
}) {
  var highSweep = false;
  var lowSweep = false;
  var score = 0.0;
  var risk = 0.0;
  double? nearestDistance;
  void inspect(_HighLowLevel? level, double weight) {
    if (level == null) return;
    final highDistance = (latest.close - level.high).abs();
    final lowDistance = (latest.close - level.low).abs();
    nearestDistance = nearestDistance == null
        ? (highDistance < lowDistance ? highDistance : lowDistance)
        : minDouble(
            nearestDistance!,
            highDistance < lowDistance ? highDistance : lowDistance,
          );
    if (latest.high > level.high) {
      highSweep = true;
      score += latest.close < level.high ? weight + 8.0 : weight;
      risk += latest.close > level.high ? weight * 0.35 : weight * 0.20;
    }
    if (latest.low < level.low) {
      lowSweep = true;
      score += latest.close > level.low ? weight + 8.0 : weight;
      risk += latest.close < level.low ? weight * 0.35 : weight * 0.20;
    }
  }

  inspect(levels.previousDaily, 18.0);
  inspect(levels.previousWeekly, 22.0);
  inspect(levels.previousMonthly, 25.0);
  final state = highSweep && lowSweep
      ? 2
      : highSweep
      ? 1
      : lowSweep
      ? -1
      : 0;
  return _PreviousLevelSweepProfile(
    state: state,
    score: score.clamp(0.0, 80.0),
    risk: risk.clamp(0.0, 35.0),
    nearestDistance: nearestDistance,
    nearestDistancePct: nearestDistance == null || latest.close <= 0
        ? null
        : nearestDistance! / latest.close * 100,
    dailyHighSweep:
        levels.previousDaily != null &&
        latest.high > levels.previousDaily!.high,
    dailyLowSweep:
        levels.previousDaily != null && latest.low < levels.previousDaily!.low,
    weeklyHighSweep:
        levels.previousWeekly != null &&
        latest.high > levels.previousWeekly!.high,
    weeklyLowSweep:
        levels.previousWeekly != null &&
        latest.low < levels.previousWeekly!.low,
    monthlyHighSweep:
        levels.previousMonthly != null &&
        latest.high > levels.previousMonthly!.high,
    monthlyLowSweep:
        levels.previousMonthly != null &&
        latest.low < levels.previousMonthly!.low,
  );
}

_HighLowLevel? _previousDailyHighLow(List<MarketChartBar> bars) {
  if (bars.length < 2) return null;
  final previous = bars[bars.length - 2];
  return _HighLowLevel(high: previous.high, low: previous.low);
}

_HighLowLevel? _previousGroupedHighLow(
  List<MarketChartBar> bars, {
  required DateTime Function(MarketChartBar bar) keyFor,
}) {
  if (bars.length < 2) return null;
  final currentKey = keyFor(bars.last);
  DateTime? selectedKey;
  for (var index = bars.length - 2; index >= 0; index -= 1) {
    final key = keyFor(bars[index]);
    if (key.isBefore(currentKey)) {
      selectedKey = key;
      break;
    }
  }
  if (selectedKey == null) return null;
  double? high;
  double? low;
  for (final bar in bars) {
    if (!keyFor(bar).isAtSameMomentAs(selectedKey)) continue;
    high = high == null || bar.high > high ? bar.high : high;
    low = low == null || bar.low < low ? bar.low : low;
  }
  if (high == null || low == null) return null;
  return _HighLowLevel(high: high, low: low);
}

DateTime _weekStartKey(MarketChartBar bar) {
  final date = DateTime.utc(bar.time.year, bar.time.month, bar.time.day);
  return date.subtract(Duration(days: date.weekday - DateTime.monday));
}

double? _latestAtr(List<MarketChartBar> bars, int period) {
  if (bars.length <= period) return null;
  final values = _wilderAtrSeries(bars, period);
  return values.last;
}

const _smcBullishBos = 1;
const _smcBullishChoch = 2;
const _smcBearishBos = -1;
const _smcBearishChoch = -2;

IndicatorStatus trendlineBreakStatus(List<MarketChartBar> bars) {
  const family = IndicatorFamily.trendlineBreaks;
  const length = 14;
  const slopeMultiplier = 1.0;
  if (bars.length < length * 2 + 1) {
    return indicatorUnavailable(family, '차트 데이터 부족: 29개 필요');
  }
  if (!_hasFiniteTrendlineBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final trendlines = _atrSlopeTrendlines(
    bars,
    length: length,
    slopeMultiplier: slopeMultiplier,
  );
  final latest = bars.last.close;
  final upper = trendlines.upper;
  final lower = trendlines.lower;
  final upperBreakMarginAtr = _positiveBreakMarginAtr(
    trendlines.upperBreakMargin,
    trendlines.currentAtr,
  );
  final lowerBreakMarginAtr = _positiveBreakMarginAtr(
    trendlines.lowerBreakMargin == null ? null : -trendlines.lowerBreakMargin!,
    trendlines.currentAtr,
  );
  final upperPivotMaturity = _pivotMaturity(
    trendlines.upperBarsSincePivot,
    length,
  );
  final lowerPivotMaturity = _pivotMaturity(
    trendlines.lowerBarsSincePivot,
    length,
  );
  final nearestDistanceAtr = _nearestTrendlineDistanceAtr(
    trendlines.upperDistance,
    trendlines.lowerDistance,
    trendlines.currentAtr,
  );
  final breakoutQuality = _trendlineBreakoutQuality(
    upperBreakSignal: trendlines.upperBreakSignal,
    lowerBreakSignal: trendlines.lowerBreakSignal,
    confirmedUpperBreakSignal: trendlines.confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: trendlines.confirmedLowerBreakSignal,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
    upperPivotMaturity: upperPivotMaturity,
    lowerPivotMaturity: lowerPivotMaturity,
  );
  final falseBreakRisk = _trendlineFalseBreakRisk(
    upperBreakSignal: trendlines.upperBreakSignal,
    lowerBreakSignal: trendlines.lowerBreakSignal,
    confirmedUpperBreakSignal: trendlines.confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: trendlines.confirmedLowerBreakSignal,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
    upperPivotMaturity: upperPivotMaturity,
    lowerPivotMaturity: lowerPivotMaturity,
    nearestDistanceAtr: nearestDistanceAtr,
  );
  final breakoutQualityComponents = _trendlineBreakoutQualityComponents(
    upperBreakSignal: trendlines.upperBreakSignal,
    lowerBreakSignal: trendlines.lowerBreakSignal,
    confirmedUpperBreakSignal: trendlines.confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: trendlines.confirmedLowerBreakSignal,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
    upperPivotMaturity: upperPivotMaturity,
    lowerPivotMaturity: lowerPivotMaturity,
  );
  final falseBreakRiskComponents = _trendlineFalseBreakRiskComponents(
    upperBreakSignal: trendlines.upperBreakSignal,
    lowerBreakSignal: trendlines.lowerBreakSignal,
    confirmedUpperBreakSignal: trendlines.confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: trendlines.confirmedLowerBreakSignal,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
    upperPivotMaturity: upperPivotMaturity,
    lowerPivotMaturity: lowerPivotMaturity,
    nearestDistanceAtr: nearestDistanceAtr,
  );
  final retestDistanceAtr = _trendlineRetestDistanceAtr(
    position: trendlines.position,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
  );
  final retestReadinessScore = _trendlineRetestReadinessScore(
    position: trendlines.position,
    breakoutQuality: breakoutQuality,
    falseBreakRisk: falseBreakRisk,
    retestDistanceAtr: retestDistanceAtr,
    confirmedUpperBreakSignal: trendlines.confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: trendlines.confirmedLowerBreakSignal,
  );
  final retestReadinessComponents = _trendlineRetestReadinessComponents(
    position: trendlines.position,
    breakoutQuality: breakoutQuality,
    falseBreakRisk: falseBreakRisk,
    retestDistanceAtr: retestDistanceAtr,
    confirmedUpperBreakSignal: trendlines.confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: trendlines.confirmedLowerBreakSignal,
  );
  if (upper == null && lower == null) {
    return indicatorAvailable(
      family,
      IndicatorSignalState.neutral,
      value: latest,
      metrics: {
        'close': latest,
        'previousClose': ?trendlines.previousClose,
        'trendlineCurrentAtr': trendlines.currentAtr,
        'trendlineCurrentAtrSlope': trendlines.currentSlope,
        'trendlineSlope': 0,
        'trendlineNearestDistanceAtr': ?nearestDistanceAtr,
        'trendlineLength': length.toDouble(),
        'trendlineSlopeMultiplier': slopeMultiplier,
        'trendlineBreakoutQualityScore': breakoutQuality,
        'trendlineFalseBreakRiskScore': falseBreakRisk,
        'trendlineBreakoutMarginScore': breakoutQualityComponents.marginScore,
        'trendlinePivotMaturityScore': breakoutQualityComponents.maturityScore,
        'trendlineBreakoutConfirmationScore':
            breakoutQualityComponents.confirmationScore,
        'trendlineFalseBreakMarginRisk': falseBreakRiskComponents.marginRisk,
        'trendlineFalseBreakMaturityRisk':
            falseBreakRiskComponents.maturityRisk,
        'trendlineFalseBreakConfirmationRisk':
            falseBreakRiskComponents.confirmationRisk,
        'trendlineFalseBreakProximityRisk':
            falseBreakRiskComponents.proximityRisk,
        'trendlineFalseBreakBaseRisk':
            falseBreakRiskComponents.breakoutBaseRisk,
        'trendlineRetestDistanceAtr': ?retestDistanceAtr,
        'trendlineRetestReadinessScore': retestReadinessScore,
        'trendlineRetestDistanceScore': retestReadinessComponents.distanceScore,
        'trendlineRetestQualityScore': retestReadinessComponents.qualityScore,
        'trendlineRetestRiskDefenseScore':
            retestReadinessComponents.riskDefenseScore,
        'trendlineRetestConfirmationScore':
            retestReadinessComponents.confirmationScore,
        'trendlineRetestSideScore': retestReadinessComponents.sideScore,
        'trendlineBreakout': 0,
        'trendlineConfirmedBreakout': 0,
        'trendlineBackpaintOffset': length.toDouble(),
      },
      reason: 'ATR 추세선 확정 대기',
    );
  }
  final state = trendlines.upperBreakSignal
      ? IndicatorSignalState.buy
      : trendlines.lowerBreakSignal
      ? IndicatorSignalState.danger
      : trendlines.position > 0
      ? IndicatorSignalState.healthy
      : trendlines.position < 0
      ? IndicatorSignalState.danger
      : IndicatorSignalState.neutral;
  final reason = trendlines.upperBreakSignal
      ? 'ATR 추세선 저항 상향 돌파'
      : trendlines.lowerBreakSignal
      ? 'ATR 추세선 지지 하향 이탈'
      : trendlines.position > 0
      ? 'ATR 추세선 돌파 후 유지'
      : trendlines.position < 0
      ? 'ATR 추세선 이탈 후 유지'
      : 'ATR 추세선 내부 유지';
  return indicatorAvailable(
    family,
    state,
    value: latest,
    metrics: {
      'close': latest,
      'previousClose': ?trendlines.previousClose,
      'trendlineUpper': ?upper,
      'trendlineLower': ?lower,
      'trendlineUpperTrigger': ?trendlines.upperTrigger,
      'trendlineLowerTrigger': ?trendlines.lowerTrigger,
      'trendlineUpperPreviousTrigger': ?trendlines.previousUpperTrigger,
      'trendlineLowerPreviousTrigger': ?trendlines.previousLowerTrigger,
      'trendlineUpperRawLine': ?trendlines.upperRawLine,
      'trendlineLowerRawLine': ?trendlines.lowerRawLine,
      'trendlineUpperAnchor': ?trendlines.upperAnchor,
      'trendlineLowerAnchor': ?trendlines.lowerAnchor,
      'trendlineUpperAnchorIndex': ?trendlines.upperAnchorIndex?.toDouble(),
      'trendlineLowerAnchorIndex': ?trendlines.lowerAnchorIndex?.toDouble(),
      'trendlineUpperBarsSincePivot': ?trendlines.upperBarsSincePivot
          ?.toDouble(),
      'trendlineLowerBarsSincePivot': ?trendlines.lowerBarsSincePivot
          ?.toDouble(),
      'trendlineSourceOffset': length.toDouble(),
      'trendlineSlope': trendlines.latestSlope,
      'trendlineCurrentAtr': trendlines.currentAtr,
      'trendlineCurrentAtrSlope': trendlines.currentSlope,
      'trendlineUpperSlope': trendlines.upperSlope,
      'trendlineLowerSlope': trendlines.lowerSlope,
      'trendlineLength': length.toDouble(),
      'trendlineSlopeMultiplier': slopeMultiplier,
      'trendlinePosition': trendlines.position.toDouble(),
      'trendlineUpperDistance': ?trendlines.upperDistance,
      'trendlineLowerDistance': ?trendlines.lowerDistance,
      'trendlineUpperBreakMargin': ?trendlines.upperBreakMargin,
      'trendlineLowerBreakMargin': ?trendlines.lowerBreakMargin,
      'trendlineUpperBreakMarginAtr': ?upperBreakMarginAtr,
      'trendlineLowerBreakMarginAtr': ?lowerBreakMarginAtr,
      'trendlineNearestDistanceAtr': ?nearestDistanceAtr,
      'trendlineUpperPivotMaturity': ?upperPivotMaturity,
      'trendlineLowerPivotMaturity': ?lowerPivotMaturity,
      'trendlineBreakoutQualityScore': breakoutQuality,
      'trendlineFalseBreakRiskScore': falseBreakRisk,
      'trendlineBreakoutMarginScore': breakoutQualityComponents.marginScore,
      'trendlinePivotMaturityScore': breakoutQualityComponents.maturityScore,
      'trendlineBreakoutConfirmationScore':
          breakoutQualityComponents.confirmationScore,
      'trendlineFalseBreakMarginRisk': falseBreakRiskComponents.marginRisk,
      'trendlineFalseBreakMaturityRisk': falseBreakRiskComponents.maturityRisk,
      'trendlineFalseBreakConfirmationRisk':
          falseBreakRiskComponents.confirmationRisk,
      'trendlineFalseBreakProximityRisk':
          falseBreakRiskComponents.proximityRisk,
      'trendlineFalseBreakBaseRisk': falseBreakRiskComponents.breakoutBaseRisk,
      'trendlineRetestDistanceAtr': ?retestDistanceAtr,
      'trendlineRetestReadinessScore': retestReadinessScore,
      'trendlineRetestDistanceScore': retestReadinessComponents.distanceScore,
      'trendlineRetestQualityScore': retestReadinessComponents.qualityScore,
      'trendlineRetestRiskDefenseScore':
          retestReadinessComponents.riskDefenseScore,
      'trendlineRetestConfirmationScore':
          retestReadinessComponents.confirmationScore,
      'trendlineRetestSideScore': retestReadinessComponents.sideScore,
      'trendlineUpperArmed': trendlines.upperArmed ? 1 : 0,
      'trendlineLowerArmed': trendlines.lowerArmed ? 1 : 0,
      'trendlineBreakout': trendlines.upperBreakSignal
          ? 1
          : trendlines.lowerBreakSignal
          ? -1
          : 0,
      'trendlineConfirmedBreakout': trendlines.confirmedUpperBreakSignal
          ? 1
          : trendlines.confirmedLowerBreakSignal
          ? -1
          : 0,
      'trendlineBackpaintOffset': length.toDouble(),
    },
    reason: reason,
  );
}

bool _hasFiniteTrendlineBars(List<MarketChartBar> bars) {
  return bars.every(
    (bar) =>
        bar.open.isFinite &&
        bar.open > 0 &&
        bar.high.isFinite &&
        bar.high > 0 &&
        bar.low.isFinite &&
        bar.low > 0 &&
        bar.close.isFinite &&
        bar.close > 0 &&
        bar.high >= bar.low &&
        bar.open >= bar.low &&
        bar.open <= bar.high &&
        bar.close >= bar.low &&
        bar.close <= bar.high,
  );
}

_TrendlineSnapshot _atrSlopeTrendlines(
  List<MarketChartBar> bars, {
  required int length,
  required double slopeMultiplier,
}) {
  double? upper;
  double? lower;
  var upperSlope = 0.0;
  var lowerSlope = 0.0;
  var latestSlope = 0.0;
  var upperPosition = 0;
  var lowerPosition = 0;
  var activePosition = 0;
  double? upperAnchor;
  double? lowerAnchor;
  int? upperAnchorIndex;
  int? lowerAnchorIndex;
  var hasUpper = false;
  var hasLower = false;
  var currentSlope = 0.0;
  bool upperBreakSignal = false;
  bool lowerBreakSignal = false;
  bool confirmedUpperBreakSignal = false;
  bool confirmedLowerBreakSignal = false;
  var confirmedUpperArmed = 0;
  var confirmedLowerArmed = 0;
  double? previousUpperTrigger;
  double? previousLowerTrigger;
  double? lastPreviousUpperTrigger;
  double? lastPreviousLowerTrigger;
  final atr = _wilderAtrSeries(bars, length);

  for (var index = 0; index < bars.length; index += 1) {
    final pivotIndex = index - length;
    final pivots = pivotIndex >= length
        ? _confirmedTrendlinePivots(bars, pivotIndex, length)
        : null;
    final highPivot = pivots?.high;
    final lowPivot = pivots?.low;
    final currentAtr = atr[index] ?? 0;
    currentSlope = currentAtr / length * slopeMultiplier;

    if (pivotIndex >= length) {
      if (highPivot != null || lowPivot != null) latestSlope = currentSlope;
      if (highPivot != null) {
        upper = highPivot.price;
        upperAnchor = highPivot.price;
        upperAnchorIndex = highPivot.index;
        upperSlope = currentSlope;
        hasUpper = true;
        upperPosition = 0;
        if (activePosition > 0) activePosition = 0;
      } else if (hasUpper) {
        upper = upper! - upperSlope;
      }
      if (lowPivot != null) {
        lower = lowPivot.price;
        lowerAnchor = lowPivot.price;
        lowerAnchorIndex = lowPivot.index;
        lowerSlope = currentSlope;
        hasLower = true;
        lowerPosition = 0;
        if (activePosition < 0) activePosition = 0;
      } else if (hasLower) {
        lower = lower! + lowerSlope;
      }
    } else if (hasUpper || hasLower) {
      if (hasUpper) upper = upper! - upperSlope;
      if (hasLower) lower = lower! + lowerSlope;
    }

    final upperTrigger = hasUpper ? upper! - upperSlope * length : null;
    final lowerTrigger = hasLower ? lower! + lowerSlope * length : null;
    lastPreviousUpperTrigger = previousUpperTrigger;
    lastPreviousLowerTrigger = previousLowerTrigger;
    final offsetClose = pivotIndex >= 0 ? bars[pivotIndex].close : null;
    confirmedUpperBreakSignal =
        confirmedUpperArmed == 1 &&
        offsetClose != null &&
        upper != null &&
        offsetClose > upper;
    confirmedLowerBreakSignal =
        confirmedLowerArmed == 1 &&
        offsetClose != null &&
        lower != null &&
        offsetClose < lower;
    confirmedUpperArmed =
        offsetClose != null && upper != null && offsetClose > upper
        ? 0
        : highPivot != null
        ? 1
        : confirmedUpperArmed;
    confirmedLowerArmed =
        offsetClose != null && lower != null && offsetClose < lower
        ? 0
        : lowPivot != null
        ? 1
        : confirmedLowerArmed;
    upperBreakSignal =
        index > 0 &&
        previousUpperTrigger != null &&
        upperTrigger != null &&
        bars[index - 1].close <= previousUpperTrigger &&
        bars[index].close > upperTrigger;
    lowerBreakSignal =
        index > 0 &&
        previousLowerTrigger != null &&
        lowerTrigger != null &&
        bars[index - 1].close >= previousLowerTrigger &&
        bars[index].close < lowerTrigger;
    upperPosition = highPivot != null
        ? 0
        : upperTrigger != null && bars[index].close > upperTrigger
        ? 1
        : upperPosition;
    lowerPosition = lowPivot != null
        ? 0
        : lowerTrigger != null && bars[index].close < lowerTrigger
        ? 1
        : lowerPosition;
    if (upperBreakSignal) activePosition = 1;
    if (lowerBreakSignal) activePosition = -1;
    previousUpperTrigger = upperTrigger;
    previousLowerTrigger = lowerTrigger;
  }

  final projectedUpper = hasUpper ? upper! - upperSlope * length : null;
  final projectedLower = hasLower ? lower! + lowerSlope * length : null;
  final latest = bars.last.close;
  final previousClose = bars.length > 1 ? bars[bars.length - 2].close : null;
  return _TrendlineSnapshot(
    upper: projectedUpper,
    lower: projectedLower,
    upperTrigger: projectedUpper,
    lowerTrigger: projectedLower,
    upperRawLine: hasUpper ? upper : null,
    lowerRawLine: hasLower ? lower : null,
    upperAnchor: upperAnchor,
    lowerAnchor: lowerAnchor,
    upperAnchorIndex: upperAnchorIndex,
    lowerAnchorIndex: lowerAnchorIndex,
    upperBarsSincePivot: upperAnchorIndex == null
        ? null
        : bars.length - 1 - upperAnchorIndex,
    lowerBarsSincePivot: lowerAnchorIndex == null
        ? null
        : bars.length - 1 - lowerAnchorIndex,
    latestSlope: latestSlope,
    currentAtr: atr.last ?? 0,
    currentSlope: currentSlope,
    upperSlope: upperSlope,
    lowerSlope: lowerSlope,
    upperBreakSignal: upperBreakSignal,
    lowerBreakSignal: lowerBreakSignal,
    confirmedUpperBreakSignal: confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: confirmedLowerBreakSignal,
    position: activePosition,
    upperDistance: projectedUpper == null ? null : latest - projectedUpper,
    lowerDistance: projectedLower == null ? null : latest - projectedLower,
    previousClose: previousClose,
    previousUpperTrigger: lastPreviousUpperTrigger,
    previousLowerTrigger: lastPreviousLowerTrigger,
    upperBreakMargin: projectedUpper == null ? null : latest - projectedUpper,
    lowerBreakMargin: projectedLower == null ? null : latest - projectedLower,
    upperArmed: hasUpper && upperPosition == 0,
    lowerArmed: hasLower && lowerPosition == 0,
  );
}

double? _positiveBreakMarginAtr(double? margin, double atr) {
  if (margin == null || atr <= 0) return null;
  return margin / atr;
}

double? _pivotMaturity(int? barsSincePivot, int length) {
  if (barsSincePivot == null || length <= 0) return null;
  return barsSincePivot / length;
}

double? _nearestTrendlineDistanceAtr(
  double? upperDistance,
  double? lowerDistance,
  double atr,
) {
  if (atr <= 0) return null;
  final distances = [upperDistance, lowerDistance].nonNulls.toList();
  if (distances.isEmpty) return null;
  final nearest = distances
      .map((value) => value.abs())
      .reduce((value, item) => value < item ? value : item);
  return nearest / atr;
}

double _trendlineBreakoutQuality({
  required bool upperBreakSignal,
  required bool lowerBreakSignal,
  required bool confirmedUpperBreakSignal,
  required bool confirmedLowerBreakSignal,
  required double? upperBreakMarginAtr,
  required double? lowerBreakMarginAtr,
  required double? upperPivotMaturity,
  required double? lowerPivotMaturity,
}) {
  final isUpperBreak = upperBreakSignal;
  final isLowerBreak = lowerBreakSignal;
  if (!isUpperBreak && !isLowerBreak) return 0;
  final components = _trendlineBreakoutQualityComponents(
    upperBreakSignal: upperBreakSignal,
    lowerBreakSignal: lowerBreakSignal,
    confirmedUpperBreakSignal: confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: confirmedLowerBreakSignal,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
    upperPivotMaturity: upperPivotMaturity,
    lowerPivotMaturity: lowerPivotMaturity,
  );
  final score =
      components.marginScore +
      components.maturityScore +
      15 +
      components.confirmationScore;
  return score.clamp(0.0, 100.0);
}

({double marginScore, double maturityScore, double confirmationScore})
_trendlineBreakoutQualityComponents({
  required bool upperBreakSignal,
  required bool lowerBreakSignal,
  required bool confirmedUpperBreakSignal,
  required bool confirmedLowerBreakSignal,
  required double? upperBreakMarginAtr,
  required double? lowerBreakMarginAtr,
  required double? upperPivotMaturity,
  required double? lowerPivotMaturity,
}) {
  final isUpperBreak = upperBreakSignal;
  final isLowerBreak = lowerBreakSignal;
  if (!isUpperBreak && !isLowerBreak) {
    return (marginScore: 0.0, maturityScore: 0.0, confirmationScore: 0.0);
  }
  final marginAtr = isUpperBreak
      ? upperBreakMarginAtr ?? 0
      : lowerBreakMarginAtr ?? 0;
  final maturity = isUpperBreak
      ? upperPivotMaturity ?? 0
      : lowerPivotMaturity ?? 0;
  final confirmedBonus =
      (isUpperBreak && confirmedUpperBreakSignal) ||
          (isLowerBreak && confirmedLowerBreakSignal)
      ? 15.0
      : 0.0;
  return (
    marginScore: marginAtr.clamp(0.0, 2.0) * 35,
    maturityScore: maturity.clamp(0.0, 3.0) * 5,
    confirmationScore: confirmedBonus,
  );
}

double _trendlineFalseBreakRisk({
  required bool upperBreakSignal,
  required bool lowerBreakSignal,
  required bool confirmedUpperBreakSignal,
  required bool confirmedLowerBreakSignal,
  required double? upperBreakMarginAtr,
  required double? lowerBreakMarginAtr,
  required double? upperPivotMaturity,
  required double? lowerPivotMaturity,
  required double? nearestDistanceAtr,
}) {
  final isUpperBreak = upperBreakSignal;
  final isLowerBreak = lowerBreakSignal;
  final hasBreak = isUpperBreak || isLowerBreak;
  if (!hasBreak &&
      nearestDistanceAtr == null &&
      upperPivotMaturity == null &&
      lowerPivotMaturity == null) {
    return 0;
  }
  final components = _trendlineFalseBreakRiskComponents(
    upperBreakSignal: upperBreakSignal,
    lowerBreakSignal: lowerBreakSignal,
    confirmedUpperBreakSignal: confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: confirmedLowerBreakSignal,
    upperBreakMarginAtr: upperBreakMarginAtr,
    lowerBreakMarginAtr: lowerBreakMarginAtr,
    upperPivotMaturity: upperPivotMaturity,
    lowerPivotMaturity: lowerPivotMaturity,
    nearestDistanceAtr: nearestDistanceAtr,
  );
  return (components.marginRisk +
          components.maturityRisk +
          components.confirmationRisk +
          components.proximityRisk +
          components.breakoutBaseRisk)
      .clamp(0.0, 100.0);
}

({
  double marginRisk,
  double maturityRisk,
  double confirmationRisk,
  double proximityRisk,
  double breakoutBaseRisk,
})
_trendlineFalseBreakRiskComponents({
  required bool upperBreakSignal,
  required bool lowerBreakSignal,
  required bool confirmedUpperBreakSignal,
  required bool confirmedLowerBreakSignal,
  required double? upperBreakMarginAtr,
  required double? lowerBreakMarginAtr,
  required double? upperPivotMaturity,
  required double? lowerPivotMaturity,
  required double? nearestDistanceAtr,
}) {
  final isUpperBreak = upperBreakSignal;
  final isLowerBreak = lowerBreakSignal;
  final hasBreak = isUpperBreak || isLowerBreak;
  if (!hasBreak &&
      nearestDistanceAtr == null &&
      upperPivotMaturity == null &&
      lowerPivotMaturity == null) {
    return (
      marginRisk: 0.0,
      maturityRisk: 0.0,
      confirmationRisk: 0.0,
      proximityRisk: 0.0,
      breakoutBaseRisk: 0.0,
    );
  }
  final marginAtr = isUpperBreak
      ? upperBreakMarginAtr
      : isLowerBreak
      ? lowerBreakMarginAtr
      : nearestDistanceAtr;
  final maturity = isUpperBreak
      ? upperPivotMaturity
      : isLowerBreak
      ? lowerPivotMaturity
      : _maxNullable(upperPivotMaturity, lowerPivotMaturity);
  final confirmed =
      (isUpperBreak && confirmedUpperBreakSignal) ||
      (isLowerBreak && confirmedLowerBreakSignal);
  final marginRisk = marginAtr == null
      ? 18.0
      : hasBreak
      ? (1 - (marginAtr.clamp(0.0, 1.5) / 1.5)) * 35
      : marginAtr <= 0.25
      ? 25.0
      : marginAtr <= 0.75
      ? 15.0
      : marginAtr <= 1.25
      ? 8.0
      : 0.0;
  final maturityRisk = maturity == null
      ? 12.0
      : (1 - (maturity.clamp(0.0, 2.5) / 2.5)) * 20;
  final confirmationRisk = hasBreak
      ? confirmed
            ? 0.0
            : 15.0
      : 5.0;
  final proximityRisk = nearestDistanceAtr == null
      ? 8.0
      : (1 - (nearestDistanceAtr.clamp(0.0, 2.0) / 2.0)) * 20;
  final breakoutBaseRisk = hasBreak ? 10.0 : 0.0;
  return (
    marginRisk: marginRisk,
    maturityRisk: maturityRisk,
    confirmationRisk: confirmationRisk,
    proximityRisk: proximityRisk,
    breakoutBaseRisk: breakoutBaseRisk,
  );
}

double? _trendlineRetestDistanceAtr({
  required int position,
  required double? upperBreakMarginAtr,
  required double? lowerBreakMarginAtr,
}) {
  if (position > 0) return upperBreakMarginAtr;
  if (position < 0) return lowerBreakMarginAtr;
  return null;
}

double _trendlineRetestReadinessScore({
  required int position,
  required double breakoutQuality,
  required double falseBreakRisk,
  required double? retestDistanceAtr,
  required bool confirmedUpperBreakSignal,
  required bool confirmedLowerBreakSignal,
}) {
  if (position == 0 || retestDistanceAtr == null || retestDistanceAtr < 0) {
    return 0.0;
  }
  final components = _trendlineRetestReadinessComponents(
    position: position,
    breakoutQuality: breakoutQuality,
    falseBreakRisk: falseBreakRisk,
    retestDistanceAtr: retestDistanceAtr,
    confirmedUpperBreakSignal: confirmedUpperBreakSignal,
    confirmedLowerBreakSignal: confirmedLowerBreakSignal,
  );
  return (components.distanceScore +
          components.qualityScore +
          components.riskDefenseScore +
          components.confirmationScore +
          components.sideScore)
      .clamp(0.0, 100.0);
}

({
  double distanceScore,
  double qualityScore,
  double riskDefenseScore,
  double confirmationScore,
  double sideScore,
})
_trendlineRetestReadinessComponents({
  required int position,
  required double breakoutQuality,
  required double falseBreakRisk,
  required double? retestDistanceAtr,
  required bool confirmedUpperBreakSignal,
  required bool confirmedLowerBreakSignal,
}) {
  if (position == 0 || retestDistanceAtr == null || retestDistanceAtr < 0) {
    return (
      distanceScore: 0.0,
      qualityScore: 0.0,
      riskDefenseScore: 0.0,
      confirmationScore: 0.0,
      sideScore: 0.0,
    );
  }
  final distanceScore = retestDistanceAtr <= 0.25
      ? 30.0
      : retestDistanceAtr <= 0.75
      ? 35.0
      : retestDistanceAtr <= 1.25
      ? 24.0
      : retestDistanceAtr <= 2.0
      ? 12.0
      : 0.0;
  final qualityScore = breakoutQuality.clamp(0.0, 100.0) * 0.25;
  final riskDefense = (100.0 - falseBreakRisk.clamp(0.0, 100.0)) * 0.20;
  final confirmedRetestSide =
      (position > 0 && confirmedUpperBreakSignal) ||
      (position < 0 && confirmedLowerBreakSignal);
  final confirmationScore = confirmedRetestSide ? 10.0 : 0.0;
  final sideScore = position == 1 || position == -1 ? 10.0 : 0.0;
  return (
    distanceScore: distanceScore,
    qualityScore: qualityScore,
    riskDefenseScore: riskDefense,
    confirmationScore: confirmationScore,
    sideScore: sideScore,
  );
}

double? _maxNullable(double? left, double? right) {
  if (left == null) return right;
  if (right == null) return left;
  return left > right ? left : right;
}

({IndicatorPivot? high, IndicatorPivot? low}) _confirmedTrendlinePivots(
  List<MarketChartBar> bars,
  int index,
  int length,
) {
  final bar = bars[index];
  final others = [
    ...bars.sublist(index - length, index),
    ...bars.sublist(index + 1, index + length + 1),
  ];
  final high = others.every((item) => bar.high > item.high)
      ? IndicatorPivot(index, bar.high, true)
      : null;
  final low = others.every((item) => bar.low < item.low)
      ? IndicatorPivot(index, bar.low, false)
      : null;
  return (high: high, low: low);
}

IndicatorPivot? _confirmedPivot(
  List<MarketChartBar> bars,
  int index,
  int length,
) {
  final bar = bars[index];
  final others = [
    ...bars.sublist(index - length, index),
    ...bars.sublist(index + 1, index + length + 1),
  ];
  if (others.every((item) => bar.high > item.high)) {
    return IndicatorPivot(index, bar.high, true);
  }
  if (others.every((item) => bar.low < item.low)) {
    return IndicatorPivot(index, bar.low, false);
  }
  return null;
}

List<double?> _wilderAtrSeries(List<MarketChartBar> bars, int period) {
  final result = List<double?>.filled(bars.length, null);
  final ranges = [
    for (var index = 0; index < bars.length; index += 1)
      index == 0
          ? bars[index].high - bars[index].low
          : maxDouble(
              bars[index].high - bars[index].low,
              maxDouble(
                (bars[index].high - bars[index - 1].close).abs(),
                (bars[index].low - bars[index - 1].close).abs(),
              ),
            ),
  ];
  var atr = average(ranges.take(period).toList());
  result[period - 1] = atr;
  for (var index = period; index < ranges.length; index += 1) {
    atr = ((atr * (period - 1)) + ranges[index]) / period;
    result[index] = atr;
  }
  return result;
}

final class _TrendlineSnapshot {
  const _TrendlineSnapshot({
    required this.upper,
    required this.lower,
    required this.upperTrigger,
    required this.lowerTrigger,
    required this.upperRawLine,
    required this.lowerRawLine,
    required this.upperAnchor,
    required this.lowerAnchor,
    required this.upperAnchorIndex,
    required this.lowerAnchorIndex,
    required this.upperBarsSincePivot,
    required this.lowerBarsSincePivot,
    required this.latestSlope,
    required this.currentAtr,
    required this.currentSlope,
    required this.upperSlope,
    required this.lowerSlope,
    required this.upperBreakSignal,
    required this.lowerBreakSignal,
    required this.confirmedUpperBreakSignal,
    required this.confirmedLowerBreakSignal,
    required this.position,
    required this.upperDistance,
    required this.lowerDistance,
    required this.previousClose,
    required this.previousUpperTrigger,
    required this.previousLowerTrigger,
    required this.upperBreakMargin,
    required this.lowerBreakMargin,
    required this.upperArmed,
    required this.lowerArmed,
  });

  final double? upper;
  final double? lower;
  final double? upperTrigger;
  final double? lowerTrigger;
  final double? upperRawLine;
  final double? lowerRawLine;
  final double? upperAnchor;
  final double? lowerAnchor;
  final int? upperAnchorIndex;
  final int? lowerAnchorIndex;
  final int? upperBarsSincePivot;
  final int? lowerBarsSincePivot;
  final double latestSlope;
  final double currentAtr;
  final double currentSlope;
  final double upperSlope;
  final double lowerSlope;
  final bool upperBreakSignal;
  final bool lowerBreakSignal;
  final bool confirmedUpperBreakSignal;
  final bool confirmedLowerBreakSignal;
  final int position;
  final double? upperDistance;
  final double? lowerDistance;
  final double? previousClose;
  final double? previousUpperTrigger;
  final double? previousLowerTrigger;
  final double? upperBreakMargin;
  final double? lowerBreakMargin;
  final bool upperArmed;
  final bool lowerArmed;
}

final class _SmcStructure {
  const _SmcStructure({required this.swing, required this.internal});

  final _SmcLayer swing;
  final _SmcLayer internal;

  bool get hasStructure => swing.hasStructure || internal.hasStructure;
}

final class _SmcLayer {
  const _SmcLayer({
    required this.lastHigh,
    required this.lastLow,
    required this.highs,
    required this.lows,
    required this.orderBlock,
    required this.orderBlockInvalidated,
    required this.direction,
    required this.event,
  });

  final IndicatorPivot? lastHigh;
  final IndicatorPivot? lastLow;
  final List<IndicatorPivot> highs;
  final List<IndicatorPivot> lows;
  final _OrderBlock? orderBlock;
  final bool orderBlockInvalidated;
  final int direction;
  final int event;

  bool get hasStructure => lastHigh != null || lastLow != null;
}

final class _SmcDerivedMetrics {
  const _SmcDerivedMetrics(this.metrics);

  final Map<String, double> metrics;
}

final class _OrderBlock {
  const _OrderBlock({
    required this.index,
    required this.low,
    required this.high,
    required this.direction,
  });

  final int index;
  final double low;
  final double high;
  final int direction;
}

final class _FairValueGap {
  const _FairValueGap({
    required this.index,
    required this.direction,
    required this.low,
    required this.high,
  });

  final int index;
  final int direction;
  final double low;
  final double high;
}

final class _EqualLiquidity {
  const _EqualLiquidity({required this.equalHigh, required this.equalLow});

  final double? equalHigh;
  final double? equalLow;
}

final class _PremiumDiscountZone {
  const _PremiumDiscountZone({
    required this.position,
    required this.zone,
    required this.label,
  });

  final double position;
  final int zone;
  final String label;
}

final class _PreviousHighLowLevels {
  const _PreviousHighLowLevels({
    required this.previousDaily,
    required this.previousWeekly,
    required this.previousMonthly,
  });

  final _HighLowLevel? previousDaily;
  final _HighLowLevel? previousWeekly;
  final _HighLowLevel? previousMonthly;

  Map<String, double> get metrics {
    return {
      'previousDailyHigh': ?previousDaily?.high,
      'previousDailyLow': ?previousDaily?.low,
      'previousWeeklyHigh': ?previousWeekly?.high,
      'previousWeeklyLow': ?previousWeekly?.low,
      'previousMonthlyHigh': ?previousMonthly?.high,
      'previousMonthlyLow': ?previousMonthly?.low,
    };
  }
}

final class _PreviousLevelSweepProfile {
  const _PreviousLevelSweepProfile({
    required this.state,
    required this.score,
    required this.risk,
    required this.nearestDistance,
    required this.nearestDistancePct,
    required this.dailyHighSweep,
    required this.dailyLowSweep,
    required this.weeklyHighSweep,
    required this.weeklyLowSweep,
    required this.monthlyHighSweep,
    required this.monthlyLowSweep,
  });

  final int state;
  final double score;
  final double risk;
  final double? nearestDistance;
  final double? nearestDistancePct;
  final bool dailyHighSweep;
  final bool dailyLowSweep;
  final bool weeklyHighSweep;
  final bool weeklyLowSweep;
  final bool monthlyHighSweep;
  final bool monthlyLowSweep;

  Map<String, double> get metrics {
    return {
      'previousDailyHighSweep': dailyHighSweep ? 1.0 : 0.0,
      'previousDailyLowSweep': dailyLowSweep ? 1.0 : 0.0,
      'previousWeeklyHighSweep': weeklyHighSweep ? 1.0 : 0.0,
      'previousWeeklyLowSweep': weeklyLowSweep ? 1.0 : 0.0,
      'previousMonthlyHighSweep': monthlyHighSweep ? 1.0 : 0.0,
      'previousMonthlyLowSweep': monthlyLowSweep ? 1.0 : 0.0,
    };
  }
}

final class _HighLowLevel {
  const _HighLowLevel({required this.high, required this.low});

  final double high;
  final double low;
}
