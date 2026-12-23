import 'dart:math' as math;

import '../compact_card_decision.dart';
import '../market/market_models.dart';
import 'indicator_calculator_support.dart';
import 'indicator_models.dart';
import 'indicator_structure_calculators.dart';
import 'relative_strength_calculators.dart';

List<IndicatorStatus> calculateIndicatorStatuses({
  required List<MarketChartBar> bars,
  required List<MarketChartBar> benchmarkBars,
}) {
  final sortedBars = ascendingBars(bars);
  final sortedBenchmark = ascendingBars(benchmarkBars);
  return [
    _relativeStrength(sortedBars, sortedBenchmark),
    _mansfieldRelativeStrength(sortedBars, sortedBenchmark),
    _trendTemplate(sortedBars, sortedBenchmark),
    _squeezeMomentum(sortedBars),
    _macd(sortedBars),
    _rsiStochRsi(sortedBars),
    _bollingerBands(sortedBars),
    _ichimokuCloud(sortedBars),
    smartMoneyConceptStatus(sortedBars),
    _overlays(sortedBars),
    _anchoredVwap(sortedBars),
    _adxDmi(sortedBars),
    _onBalanceVolume(sortedBars),
    _volumeProfile(sortedBars),
    _superTrend(sortedBars),
    trendlineBreakStatus(sortedBars),
    _waveTrend(sortedBars),
    _moneyFlowIndex(sortedBars),
    _keltnerChannels(sortedBars),
    _parabolicSar(sortedBars),
    _hullMovingAverage(sortedBars),
    _intrabarStrength(sortedBars),
    _barPositionReversal9(sortedBars),
    _barPositionDelta1(sortedBars),
    _high52wRatio(sortedBars),
    _carhartMomentum(sortedBars),
    _returnSkew60(sortedBars),
    _rollingBeta252(sortedBars, sortedBenchmark),
  ];
}

IndicatorStatus _rsiStochRsi(List<MarketChartBar> bars) {
  const family = IndicatorFamily.rsiStochRsi;
  const rsiPeriod = 14;
  const stochPeriod = 14;
  const smoothK = 3;
  const smoothD = 3;
  const requiredBars = rsiPeriod + stochPeriod + smoothK + smoothD - 2;
  if (bars.length < requiredBars) {
    return indicatorUnavailable(family, 'RSI/Stoch RSI 차트 데이터 부족: 32개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }

  final closes = bars.map((bar) => bar.close).toList();
  final rsiSnapshot = _wilderRsiSeries(closes, rsiPeriod);
  final rsiSeries = rsiSnapshot.values;
  final stochRawSeries = _stochRsiSeries(
    rsiSeries: rsiSeries,
    period: stochPeriod,
  );
  final kSeries = _smaNullableSeries(stochRawSeries, smoothK);
  final dSeries = _smaNullableSeries(kSeries, smoothD);
  final latestRsi = rsiSeries.last;
  final previousRsi = rsiSeries[rsiSeries.length - 2];
  final latestRaw = stochRawSeries.last;
  final latestK = kSeries.last;
  final latestD = dSeries.last;
  final previousK = kSeries[kSeries.length - 2];
  final previousD = dSeries[dSeries.length - 2];
  if ([
    latestRsi,
    previousRsi,
    latestRaw,
    latestK,
    latestD,
    previousK,
    previousD,
  ].any((value) => value.isNaN || !value.isFinite)) {
    return indicatorUnavailable(family, 'RSI/Stoch RSI 계산 데이터 부족');
  }

  final rsiSlope = latestRsi - previousRsi;
  final kSlope = latestK - previousK;
  final kCrossState = previousK <= previousD && latestK > latestD
      ? 1.0
      : previousK >= previousD && latestK < latestD
      ? -1.0
      : 0.0;
  final rsiZoneState = latestRsi >= 70
      ? 1.0
      : latestRsi <= 30
      ? -1.0
      : 0.0;
  final rsiMidlineState = latestRsi >= 50 ? 1.0 : -1.0;
  final stochZoneState = latestK >= 80
      ? 1.0
      : latestK <= 20
      ? -1.0
      : 0.0;
  final qualityScore = _rsiMomentumQualityScore(
    rsi: latestRsi,
    rsiSlope: rsiSlope,
    k: latestK,
    d: latestD,
    kSlope: kSlope,
    crossState: kCrossState,
  );
  final riskScore = _rsiReversalRiskScore(
    rsi: latestRsi,
    rsiSlope: rsiSlope,
    k: latestK,
    d: latestD,
    kSlope: kSlope,
    crossState: kCrossState,
  );
  final state =
      latestRsi >= 50 && latestRsi < 70 && latestK > latestD && kSlope > 0
      ? IndicatorSignalState.buy
      : latestRsi >= 45 && latestK > latestD
      ? IndicatorSignalState.healthy
      : latestRsi > 75 && latestK < latestD
      ? IndicatorSignalState.caution
      : latestRsi < 30 && latestK < latestD
      ? IndicatorSignalState.danger
      : latestRsi < 45
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final rsiZoneLabel = _rsiZoneLabel(latestRsi);
  final stochLabel = _stochRsiLabel(k: latestK, d: latestD);
  final crossLabel = _stochRsiCrossLabel(kCrossState);
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: latestRsi,
    metrics: {
      'rsiPeriod': rsiPeriod.toDouble(),
      'rsi': latestRsi,
      'rsiPrevious': previousRsi,
      'rsiSlope': rsiSlope,
      'rsiAverageGain': rsiSnapshot.averageGain,
      'rsiAverageLoss': rsiSnapshot.averageLoss,
      'rsiZoneState': rsiZoneState,
      'rsiMidlineState': rsiMidlineState,
      'stochRsiPeriod': stochPeriod.toDouble(),
      'stochRsiSmoothK': smoothK.toDouble(),
      'stochRsiSmoothD': smoothD.toDouble(),
      'stochRsiRaw': latestRaw,
      'stochRsiK': latestK,
      'stochRsiD': latestD,
      'stochRsiPreviousK': previousK,
      'stochRsiPreviousD': previousD,
      'stochRsiKSlope': kSlope,
      'stochRsiKCrossState': kCrossState,
      'stochRsiZoneState': stochZoneState,
      'rsiMomentumQualityScore': qualityScore,
      'rsiReversalRiskScore': riskScore,
    },
    reason:
        'RSI(14) ${latestRsi.toStringAsFixed(2)} / Stoch RSI K ${latestK.toStringAsFixed(2)} D ${latestD.toStringAsFixed(2)} / $rsiZoneLabel / $crossLabel',
    detailLines: [
      'TradingView 기본 구조: RSI = Wilder RMA gain/loss 14',
      'Stoch RSI = (RSI - RSI low14) / (RSI high14 - RSI low14), K/D 3/3',
      'RSI ${latestRsi.toStringAsFixed(3)} / K ${latestK.toStringAsFixed(3)} / D ${latestD.toStringAsFixed(3)}',
      '$rsiZoneLabel / $stochLabel / $crossLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'RSI ${latestRsi.toStringAsFixed(1)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $stochLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $rsiZoneLabel',
    ),
  );
}

IndicatorStatus _bollingerBands(List<MarketChartBar> bars) {
  const family = IndicatorFamily.bollingerBands;
  const period = 20;
  const multiplier = 2.0;
  if (bars.length < period + 1) {
    return indicatorUnavailable(family, 'Bollinger Bands 차트 데이터 부족: 21개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }

  final latest = _bollingerSnapshotAt(
    bars,
    latestIndex: bars.length - 1,
    period: period,
    multiplier: multiplier,
  );
  final previous = _bollingerSnapshotAt(
    bars,
    latestIndex: bars.length - 2,
    period: period,
    multiplier: multiplier,
  );
  if (latest == null || previous == null) {
    return indicatorUnavailable(family, 'Bollinger Bands 계산 데이터 부족');
  }

  final close = bars.last.close;
  final percentBSlope = latest.percentB - previous.percentB;
  final bandwidthSlope = latest.bandwidthPct - previous.bandwidthPct;
  final basisSlope = latest.basis - previous.basis;
  final bandPositionState = close > latest.upper
      ? 1.0
      : close < latest.lower
      ? -1.0
      : 0.0;
  final midlineState = close >= latest.basis ? 1.0 : -1.0;
  final squeezeState = latest.bandwidthPct <= previous.bandwidthPct ? 1.0 : 0.0;
  final qualityScore = _bollingerVolatilityQualityScore(
    percentB: latest.percentB,
    percentBSlope: percentBSlope,
    bandwidthSlope: bandwidthSlope,
    basisSlope: basisSlope,
    bandPositionState: bandPositionState,
  );
  final riskScore = _bollingerMeanReversionRiskScore(
    percentB: latest.percentB,
    percentBSlope: percentBSlope,
    bandwidthSlope: bandwidthSlope,
    bandPositionState: bandPositionState,
  );
  final state = close > latest.upper && bandwidthSlope > 0 && basisSlope > 0
      ? IndicatorSignalState.buy
      : close >= latest.basis && latest.percentB >= 0.5
      ? IndicatorSignalState.healthy
      : close < latest.lower && percentBSlope < 0
      ? IndicatorSignalState.danger
      : close < latest.basis
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final positionLabel = _bollingerPositionLabel(latest.percentB);
  final widthLabel = _bollingerWidthLabel(bandwidthSlope);
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: latest.percentB,
    metrics: {
      'bollingerPeriod': period.toDouble(),
      'bollingerMultiplier': multiplier,
      'bollingerClose': close,
      'bollingerBasis': latest.basis,
      'bollingerUpper': latest.upper,
      'bollingerLower': latest.lower,
      'bollingerStdDev': latest.deviation,
      'bollingerBandwidthPct': latest.bandwidthPct,
      'bollingerPreviousBandwidthPct': previous.bandwidthPct,
      'bollingerBandwidthSlope': bandwidthSlope,
      'bollingerPercentB': latest.percentB,
      'bollingerPreviousPercentB': previous.percentB,
      'bollingerPercentBSlope': percentBSlope,
      'bollingerBasisSlope': basisSlope,
      'bollingerBandPositionState': bandPositionState,
      'bollingerMidlineState': midlineState,
      'bollingerSqueezeState': squeezeState,
      'bollingerVolatilityQualityScore': qualityScore,
      'bollingerMeanReversionRiskScore': riskScore,
    },
    reason:
        'BB(20,2) %B ${latest.percentB.toStringAsFixed(2)} / BandWidth ${latest.bandwidthPct.toStringAsFixed(2)}% / $positionLabel / $widthLabel',
    detailLines: [
      'TradingView 기본 구조: Middle = SMA20, Upper/Lower = SMA20 ± 2σ',
      '%B = (Close - Lower) / (Upper - Lower)',
      'BandWidth = (Upper - Lower) / Middle * 100',
      'Basis ${latest.basis.toStringAsFixed(3)} / Upper ${latest.upper.toStringAsFixed(3)} / Lower ${latest.lower.toStringAsFixed(3)}',
      '$positionLabel / $widthLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '%B ${latest.percentB.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $widthLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $positionLabel',
    ),
  );
}

IndicatorStatus _ichimokuCloud(List<MarketChartBar> bars) {
  const family = IndicatorFamily.ichimokuCloud;
  const conversionPeriod = 9;
  const basePeriod = 26;
  const spanBPeriod = 52;
  const displacement = 26;
  const requiredBars = spanBPeriod + displacement + 1;
  if (bars.length < requiredBars) {
    return indicatorUnavailable(family, 'Ichimoku Cloud 차트 데이터 부족: 79개 필요');
  }
  if (!_hasFiniteOhlcBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }

  final latestIndex = bars.length - 1;
  final latest = _ichimokuSnapshotAt(
    bars,
    latestIndex: latestIndex,
    conversionPeriod: conversionPeriod,
    basePeriod: basePeriod,
    spanBPeriod: spanBPeriod,
    displacement: displacement,
  );
  final previous = _ichimokuSnapshotAt(
    bars,
    latestIndex: latestIndex - 1,
    conversionPeriod: conversionPeriod,
    basePeriod: basePeriod,
    spanBPeriod: spanBPeriod,
    displacement: displacement,
  );
  if (latest == null || previous == null) {
    return indicatorUnavailable(family, 'Ichimoku Cloud 계산 데이터 부족');
  }

  final close = bars[latestIndex].close;
  final priceCloudDistancePct = latest.cloudTop == 0
      ? 0.0
      : (close - latest.cloudTop) / latest.cloudTop * 100;
  final priceBaseDistancePct = latest.base == 0
      ? 0.0
      : (close - latest.base) / latest.base * 100;
  final conversionBaseSpreadPct = latest.base == 0
      ? 0.0
      : (latest.conversion - latest.base) / latest.base * 100;
  final projectedCloudSpreadPct = latest.leadingSpanB == 0
      ? 0.0
      : (latest.leadingSpanA - latest.leadingSpanB) / latest.leadingSpanB * 100;
  final visibleCloudThicknessPct = close == 0
      ? 0.0
      : (latest.cloudTop - latest.cloudBottom).abs() / close * 100;
  final cloudPositionState = close > latest.cloudTop
      ? 1.0
      : close < latest.cloudBottom
      ? -1.0
      : 0.0;
  final projectedCloudState = latest.leadingSpanA > latest.leadingSpanB
      ? 1.0
      : latest.leadingSpanA < latest.leadingSpanB
      ? -1.0
      : 0.0;
  final visibleCloudState = latest.visibleSpanA > latest.visibleSpanB
      ? 1.0
      : latest.visibleSpanA < latest.visibleSpanB
      ? -1.0
      : 0.0;
  final conversionBaseCrossState =
      previous.conversion <= previous.base && latest.conversion > latest.base
      ? 1.0
      : previous.conversion >= previous.base && latest.conversion < latest.base
      ? -1.0
      : 0.0;
  final chikouState = close > latest.laggingComparisonClose
      ? 1.0
      : close < latest.laggingComparisonClose
      ? -1.0
      : 0.0;
  final cloudSlope = latest.cloudTop - previous.cloudTop;
  final qualityScore = _ichimokuTrendQualityScore(
    cloudPositionState: cloudPositionState,
    projectedCloudState: projectedCloudState,
    visibleCloudState: visibleCloudState,
    conversionBaseSpreadPct: conversionBaseSpreadPct,
    priceBaseDistancePct: priceBaseDistancePct,
    chikouState: chikouState,
    cloudSlope: cloudSlope,
  );
  final riskScore = _ichimokuCloudFailureRiskScore(
    cloudPositionState: cloudPositionState,
    projectedCloudState: projectedCloudState,
    conversionBaseSpreadPct: conversionBaseSpreadPct,
    priceBaseDistancePct: priceBaseDistancePct,
    chikouState: chikouState,
    visibleCloudThicknessPct: visibleCloudThicknessPct,
  );
  final state =
      cloudPositionState > 0 &&
          projectedCloudState > 0 &&
          latest.conversion > latest.base &&
          chikouState > 0
      ? IndicatorSignalState.buy
      : cloudPositionState > 0 && latest.conversion >= latest.base
      ? IndicatorSignalState.healthy
      : cloudPositionState < 0 &&
            projectedCloudState < 0 &&
            latest.conversion < latest.base
      ? IndicatorSignalState.danger
      : cloudPositionState < 0
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final cloudLabel = _ichimokuCloudPositionLabel(cloudPositionState);
  final conversionLabel = _ichimokuConversionBaseLabel(
    conversion: latest.conversion,
    base: latest.base,
    crossState: conversionBaseCrossState,
  );
  final kumoLabel = _ichimokuKumoLabel(projectedCloudState);
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: close,
    metrics: {
      'ichimokuConversionPeriod': conversionPeriod.toDouble(),
      'ichimokuBasePeriod': basePeriod.toDouble(),
      'ichimokuSpanBPeriod': spanBPeriod.toDouble(),
      'ichimokuDisplacement': displacement.toDouble(),
      'ichimokuClose': close,
      'ichimokuConversionLine': latest.conversion,
      'ichimokuBaseLine': latest.base,
      'ichimokuLeadingSpanAProjected': latest.leadingSpanA,
      'ichimokuLeadingSpanBProjected': latest.leadingSpanB,
      'ichimokuVisibleSpanA': latest.visibleSpanA,
      'ichimokuVisibleSpanB': latest.visibleSpanB,
      'ichimokuCloudTop': latest.cloudTop,
      'ichimokuCloudBottom': latest.cloudBottom,
      'ichimokuLaggingClose': close,
      'ichimokuLaggingComparisonClose': latest.laggingComparisonClose,
      'ichimokuPriceCloudDistancePct': priceCloudDistancePct,
      'ichimokuPriceBaseDistancePct': priceBaseDistancePct,
      'ichimokuConversionBaseSpreadPct': conversionBaseSpreadPct,
      'ichimokuProjectedCloudSpreadPct': projectedCloudSpreadPct,
      'ichimokuVisibleCloudThicknessPct': visibleCloudThicknessPct,
      'ichimokuCloudPositionState': cloudPositionState,
      'ichimokuProjectedCloudState': projectedCloudState,
      'ichimokuVisibleCloudState': visibleCloudState,
      'ichimokuConversionBaseCrossState': conversionBaseCrossState,
      'ichimokuChikouState': chikouState,
      'ichimokuCloudSlope': cloudSlope,
      'ichimokuTrendQualityScore': qualityScore,
      'ichimokuCloudFailureRiskScore': riskScore,
    },
    reason:
        'Ichimoku(9,26,52) $cloudLabel / $conversionLabel / $kumoLabel / Chikou ${chikouState > 0 ? '확인' : '부담'}',
    detailLines: [
      'TradingView 기본 구조: Conversion 9, Base 26, Leading Span B 52, Displacement 26',
      'Conversion/Base = 기간 고가·저가 중간값, Span A = (Conversion + Base) / 2',
      'Span A/B는 26봉 앞으로, Chikou는 종가를 26봉 뒤로 표시합니다.',
      '현재 구름 Top ${latest.cloudTop.toStringAsFixed(3)} / Bottom ${latest.cloudBottom.toStringAsFixed(3)} / $cloudLabel',
      'Projected Span A ${latest.leadingSpanA.toStringAsFixed(3)} / Span B ${latest.leadingSpanB.toStringAsFixed(3)} / $kumoLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: cloudLabel,
      confirmationValue:
          '${_compactScore('품질', qualityScore)} / $conversionLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $kumoLabel',
    ),
  );
}

IndicatorStatus _macd(List<MarketChartBar> bars) {
  const family = IndicatorFamily.macd;
  const fastPeriod = 12;
  const slowPeriod = 26;
  const signalPeriod = 9;
  const requiredBars = slowPeriod + signalPeriod;
  if (bars.length < requiredBars) {
    return indicatorUnavailable(family, 'MACD 차트 데이터 부족: 35개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }

  final closes = bars.map((bar) => bar.close).toList();
  final fastSeries = _emaSeries(closes, fastPeriod);
  final slowSeries = _emaSeries(closes, slowPeriod);
  final macdSeries = [
    for (var index = 0; index < closes.length; index += 1)
      fastSeries[index] - slowSeries[index],
  ];
  final signalSeries = _emaSeries(macdSeries, signalPeriod);
  final histogramSeries = [
    for (var index = 0; index < closes.length; index += 1)
      macdSeries[index] - signalSeries[index],
  ];
  final latestMacd = macdSeries.last;
  final latestSignal = signalSeries.last;
  final latestHistogram = histogramSeries.last;
  final previousMacd = macdSeries[macdSeries.length - 2];
  final previousSignal = signalSeries[signalSeries.length - 2];
  final previousHistogram = histogramSeries[histogramSeries.length - 2];
  final histogramSlope = latestHistogram - previousHistogram;
  final macdSlope = latestMacd - previousMacd;
  final crossoverState =
      previousMacd <= previousSignal && latestMacd > latestSignal
      ? 1.0
      : previousMacd >= previousSignal && latestMacd < latestSignal
      ? -1.0
      : 0.0;
  final zeroLineState = latestMacd > 0
      ? 1.0
      : latestMacd < 0
      ? -1.0
      : 0.0;
  final histogramState = latestHistogram > 0
      ? 1.0
      : latestHistogram < 0
      ? -1.0
      : 0.0;
  final histogramExpansionState =
      latestHistogram.abs() > previousHistogram.abs() ? 1.0 : 0.0;
  final priceSlope = _linearSlope(
    bars.sublist(bars.length - 10).map((bar) => bar.close).toList(),
  );
  final qualityScore = _macdMomentumQualityScore(
    zeroLineState: zeroLineState,
    histogramState: histogramState,
    crossoverState: crossoverState,
    histogramSlope: histogramSlope,
    priceSlope: priceSlope,
  );
  final riskScore = _macdFalseSignalRiskScore(
    zeroLineState: zeroLineState,
    histogramState: histogramState,
    crossoverState: crossoverState,
    histogramSlope: histogramSlope,
    priceSlope: priceSlope,
  );
  final state =
      latestMacd > latestSignal && latestMacd > 0 && histogramSlope > 0
      ? IndicatorSignalState.strongBuy
      : latestMacd > latestSignal && latestHistogram > 0
      ? IndicatorSignalState.buy
      : latestMacd > latestSignal
      ? IndicatorSignalState.healthy
      : latestMacd < latestSignal && latestMacd < 0 && histogramSlope < 0
      ? IndicatorSignalState.danger
      : latestMacd < latestSignal
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final crossoverLabel = _macdCrossoverLabel(crossoverState);
  final zeroLineLabel = _macdZeroLineLabel(zeroLineState);
  final histogramLabel = _macdHistogramLabel(
    histogramState: histogramState,
    histogramSlope: histogramSlope,
  );
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: latestMacd,
    metrics: {
      'macdFastPeriod': fastPeriod.toDouble(),
      'macdSlowPeriod': slowPeriod.toDouble(),
      'macdSignalPeriod': signalPeriod.toDouble(),
      'macdFastEma': fastSeries.last,
      'macdSlowEma': slowSeries.last,
      'macdLine': latestMacd,
      'macdSignalLine': latestSignal,
      'macdHistogram': latestHistogram,
      'macdPreviousLine': previousMacd,
      'macdPreviousSignalLine': previousSignal,
      'macdPreviousHistogram': previousHistogram,
      'macdHistogramSlope': histogramSlope,
      'macdLineSlope': macdSlope,
      'macdCrossoverState': crossoverState,
      'macdZeroLineState': zeroLineState,
      'macdHistogramState': histogramState,
      'macdHistogramExpansionState': histogramExpansionState,
      'macdPriceSlope': priceSlope,
      'macdMomentumQualityScore': qualityScore,
      'macdFalseSignalRiskScore': riskScore,
    },
    reason:
        'MACD(12,26,9) ${latestMacd.toStringAsFixed(2)} / Signal ${latestSignal.toStringAsFixed(2)} / Histogram ${latestHistogram.toStringAsFixed(2)} / $crossoverLabel / $zeroLineLabel',
    detailLines: [
      'TradingView 기본 구조: MACD = EMA12 - EMA26',
      'Signal = MACD 9 EMA / Histogram = MACD - Signal',
      'MACD ${latestMacd.toStringAsFixed(3)} / Signal ${latestSignal.toStringAsFixed(3)}',
      'Histogram ${latestHistogram.toStringAsFixed(3)} / slope ${histogramSlope.toStringAsFixed(3)} / $histogramLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'MACD ${latestMacd.toStringAsFixed(2)}',
      confirmationValue:
          '${_compactScore('품질', qualityScore)} / $histogramLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $crossoverLabel',
    ),
  );
}

IndicatorStatus _relativeStrength(
  List<MarketChartBar> bars,
  List<MarketChartBar> benchmarkBars,
) {
  const family = IndicatorFamily.relativeStrength;
  if (bars.length < 22) {
    return indicatorUnavailable(family, '차트 데이터 부족: 22개 필요');
  }
  if (benchmarkBars.length < 21) {
    return indicatorUnavailable(family, '벤치마크 데이터 없음');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  if (!_hasFiniteBenchmarkCloses(benchmarkBars)) {
    return indicatorUnavailable(family, '비정상 벤치마크 데이터 포함');
  }
  final series = relativeStrengthSeries(
    bars: bars,
    benchmarkBars: benchmarkBars,
  );
  if (series.points.length < 22) {
    return indicatorUnavailable(family, '정렬된 벤치마크 데이터 부족: 22개 필요');
  }
  final window = series.points.sublist(series.points.length - 20);
  final latest = window.last;
  final lineAverage = average(window.map((point) => point.line).toList());
  final previous = window[window.length - 2];
  final slope = latest.line - previous.line;
  final rs21 = _relativePerformanceWindow(series, 21);
  final rs63 = _relativePerformanceWindow(series, 63);
  final rs126 = _relativePerformanceWindow(series, 126);
  final rs252 = _relativePerformanceWindow(series, 252);
  final composite = _weightedRelativeStrengthComposite(
    rs21: rs21,
    rs63: rs63,
    rs126: rs126,
    rs252: rs252,
  );
  final rsConsistency = _relativeStrengthConsistencyScore(
    rs21: rs21,
    rs63: rs63,
    rs126: rs126,
    rs252: rs252,
  );
  final rsAverageDistance = latest.line - lineAverage;
  final rsAverageDistancePct = lineAverage == 0
      ? null
      : (rsAverageDistance / lineAverage) * 100;
  final rsLineHigh = _relativeStrengthLineHigh(series, 252);
  final rsLineLow = _relativeStrengthLineLow(series, 252);
  final rsLinePosition = _relativeStrengthLinePosition(
    line: latest.line,
    low: rsLineLow,
    high: rsLineHigh,
  );
  final rsDrawdownFromHigh = rsLineHigh == null || rsLineHigh == 0
      ? null
      : ((latest.line / rsLineHigh) - 1) * 100;
  final rsNewHigh = rsLineHigh != null && latest.line >= rsLineHigh ? 1.0 : 0.0;
  final rsQuality = _relativeStrengthQualityScore(
    composite: composite,
    consistency: rsConsistency,
    averageDistancePct: rsAverageDistancePct,
    slope: slope,
    linePosition: rsLinePosition,
  );
  final rsQualityComponents = _relativeStrengthQualityComponents(
    composite: composite,
    consistency: rsConsistency,
    averageDistancePct: rsAverageDistancePct,
    slope: slope,
    linePosition: rsLinePosition,
  );
  final rsRelativeWeaknessRisk = _relativeStrengthWeaknessRiskScore(
    composite: composite,
    consistency: rsConsistency,
    averageDistancePct: rsAverageDistancePct,
    slope: slope,
    linePosition: rsLinePosition,
    drawdownFromHighPct: rsDrawdownFromHigh,
    newHigh: rsNewHigh,
  );
  final rsWeaknessRiskComponents = _relativeStrengthWeaknessRiskComponents(
    composite: composite,
    consistency: rsConsistency,
    averageDistancePct: rsAverageDistancePct,
    slope: slope,
    linePosition: rsLinePosition,
    drawdownFromHighPct: rsDrawdownFromHigh,
    newHigh: rsNewHigh,
  );
  final windows = [
    rs21,
    rs63,
    rs126,
    rs252,
  ].where((value) => value != null).length.toDouble();
  final state =
      composite != null && composite >= 1.25 && rs63 != null && rs63 > 1
      ? IndicatorSignalState.strongBuy
      : composite != null && composite >= 1.10
      ? IndicatorSignalState.buy
      : composite != null && composite >= 1.00
      ? IndicatorSignalState.healthy
      : composite != null && composite >= 0.95
      ? IndicatorSignalState.neutral
      : composite != null && composite >= 0.85
      ? IndicatorSignalState.caution
      : composite != null && composite >= 0.75
      ? IndicatorSignalState.danger
      : IndicatorSignalState.avoid;
  return indicatorAvailable(
    family,
    state,
    value: latest.line,
    metrics: {
      'rs': latest.ratio,
      'rsLine': latest.line,
      'rsAverage': lineAverage,
      'rsSlope': slope,
      'previousRsLine': previous.line,
      'rsAverageDistance': rsAverageDistance,
      'rsAverageDistancePct': ?rsAverageDistancePct,
      'rs21': ?rs21,
      'rs63': ?rs63,
      'rs126': ?rs126,
      'rs252': ?rs252,
      'rsComposite': ?composite,
      'rsCompositeWindows': windows,
      'rsConsistencyScore': rsConsistency,
      'rsLineHigh': ?rsLineHigh,
      'rsLineLow': ?rsLineLow,
      'rsLinePositionPercent': ?rsLinePosition,
      'rsDrawdownFromHighPercent': ?rsDrawdownFromHigh,
      'rsNewHigh': rsNewHigh,
      'rsQualityScore': rsQuality,
      'rsCompositeScore': rsQualityComponents.compositeScore,
      'rsConsistencyQualityScore': rsQualityComponents.consistencyScore,
      'rsAverageDistanceScore': rsQualityComponents.averageScore,
      'rsSlopeScore': rsQualityComponents.slopeScore,
      'rsPositionScore': rsQualityComponents.positionScore,
      'rsRelativeWeaknessRiskScore': rsRelativeWeaknessRisk,
      'rsCompositeRisk': rsWeaknessRiskComponents.compositeRisk,
      'rsConsistencyRisk': rsWeaknessRiskComponents.consistencyRisk,
      'rsAverageRisk': rsWeaknessRiskComponents.averageRisk,
      'rsSlopeRisk': rsWeaknessRiskComponents.slopeRisk,
      'rsPositionRisk': rsWeaknessRiskComponents.positionRisk,
      'rsDrawdownRisk': rsWeaknessRiskComponents.drawdownRisk,
      'rsNewHighRisk': rsWeaknessRiskComponents.newHighRisk,
    },
    reason:
        "O'Neil RS v1 ${composite?.toStringAsFixed(2) ?? '없음'}x / RS 품질 ${rsQuality.toStringAsFixed(0)}점 / 약화위험 ${rsRelativeWeaknessRisk.toStringAsFixed(0)}점 / RS Line ${latest.line.toStringAsFixed(2)} / 평균 ${lineAverage.toStringAsFixed(2)}",
  );
}

double? _relativePerformanceWindow(RelativeStrengthSeries series, int window) {
  if (series.points.length <= window) return null;
  final points = series.points.sublist(series.points.length - window - 1);
  final first = points.first.line;
  if (first == 0) return 0;
  return points.last.line / first;
}

double? _weightedRelativeStrengthComposite({
  required double? rs21,
  required double? rs63,
  required double? rs126,
  required double? rs252,
}) {
  final weighted = [
    (value: rs63, weight: 0.4),
    (value: rs126, weight: 0.2),
    (value: rs252, weight: 0.2),
    (value: rs21, weight: 0.2),
  ];
  var total = 0.0;
  var weightTotal = 0.0;
  for (final item in weighted) {
    final value = item.value;
    if (value == null) continue;
    total += value * item.weight;
    weightTotal += item.weight;
  }
  if (weightTotal == 0) return null;
  return total / weightTotal;
}

double _relativeStrengthConsistencyScore({
  required double? rs21,
  required double? rs63,
  required double? rs126,
  required double? rs252,
}) {
  final weighted = [
    (value: rs63, weight: 0.4),
    (value: rs126, weight: 0.2),
    (value: rs252, weight: 0.2),
    (value: rs21, weight: 0.2),
  ];
  var passed = 0.0;
  var total = 0.0;
  for (final item in weighted) {
    final value = item.value;
    if (value == null) continue;
    total += item.weight;
    if (value >= 1.0) passed += item.weight;
  }
  if (total == 0) return 0;
  return (passed / total) * 100;
}

double? _relativeStrengthLineHigh(
  RelativeStrengthSeries series,
  int maxWindow,
) {
  if (series.points.isEmpty) return null;
  final points = _relativeStrengthLookback(series, maxWindow);
  return points.map((point) => point.line).reduce(maxDouble);
}

double? _relativeStrengthLineLow(RelativeStrengthSeries series, int maxWindow) {
  if (series.points.isEmpty) return null;
  final points = _relativeStrengthLookback(series, maxWindow);
  return points.map((point) => point.line).reduce(minDouble);
}

List<RelativeStrengthPoint> _relativeStrengthLookback(
  RelativeStrengthSeries series,
  int maxWindow,
) {
  if (series.points.length <= maxWindow) return series.points;
  return series.points.sublist(series.points.length - maxWindow);
}

double? _relativeStrengthLinePosition({
  required double line,
  required double? low,
  required double? high,
}) {
  if (low == null || high == null) return null;
  final width = high - low;
  if (width == 0) return 50;
  return ((line - low) / width) * 100;
}

double _relativeStrengthQualityScore({
  required double? composite,
  required double consistency,
  required double? averageDistancePct,
  required double slope,
  required double? linePosition,
}) {
  final components = _relativeStrengthQualityComponents(
    composite: composite,
    consistency: consistency,
    averageDistancePct: averageDistancePct,
    slope: slope,
    linePosition: linePosition,
  );
  return (components.compositeScore * 0.35) +
      (components.consistencyScore * 0.20) +
      (components.averageScore * 0.15) +
      (components.slopeScore * 0.15) +
      (components.positionScore * 0.15);
}

({
  double compositeScore,
  double consistencyScore,
  double averageScore,
  double slopeScore,
  double positionScore,
})
_relativeStrengthQualityComponents({
  required double? composite,
  required double consistency,
  required double? averageDistancePct,
  required double slope,
  required double? linePosition,
}) {
  final averageScore = averageDistancePct == null
      ? 0.0
      : ((averageDistancePct + 5) / 15 * 100).clamp(0.0, 100.0);
  return (
    compositeScore: _relativeStrengthCompositeScore(composite),
    consistencyScore: consistency.clamp(0.0, 100.0),
    averageScore: averageScore,
    slopeScore: ((slope + 2) / 4 * 100).clamp(0.0, 100.0),
    positionScore: (linePosition ?? 0).clamp(0.0, 100.0),
  );
}

double _relativeStrengthCompositeScore(double? composite) {
  if (composite == null) return 0;
  if (composite >= 1.25) return 100;
  if (composite >= 1.10) return 80;
  if (composite >= 1.00) return 60;
  if (composite >= 0.95) return 45;
  if (composite >= 0.85) return 30;
  if (composite >= 0.75) return 15;
  return 0;
}

double _relativeStrengthWeaknessRiskScore({
  required double? composite,
  required double consistency,
  required double? averageDistancePct,
  required double slope,
  required double? linePosition,
  required double? drawdownFromHighPct,
  required double newHigh,
}) {
  final components = _relativeStrengthWeaknessRiskComponents(
    composite: composite,
    consistency: consistency,
    averageDistancePct: averageDistancePct,
    slope: slope,
    linePosition: linePosition,
    drawdownFromHighPct: drawdownFromHighPct,
    newHigh: newHigh,
  );
  return (components.compositeRisk +
          components.consistencyRisk +
          components.averageRisk +
          components.slopeRisk +
          components.positionRisk +
          components.drawdownRisk +
          components.newHighRisk)
      .clamp(0.0, 100.0);
}

({
  double compositeRisk,
  double consistencyRisk,
  double averageRisk,
  double slopeRisk,
  double positionRisk,
  double drawdownRisk,
  double newHighRisk,
})
_relativeStrengthWeaknessRiskComponents({
  required double? composite,
  required double consistency,
  required double? averageDistancePct,
  required double slope,
  required double? linePosition,
  required double? drawdownFromHighPct,
  required double newHigh,
}) {
  final compositeRisk = composite == null
      ? 18.0
      : composite >= 1.10
      ? 0.0
      : composite >= 1.00
      ? 8.0
      : composite >= 0.95
      ? 14.0
      : composite >= 0.85
      ? 22.0
      : 30.0;
  final consistencyRisk =
      ((100.0 - consistency.clamp(0.0, 100.0)) / 100.0) * 18.0;
  final averageRisk = averageDistancePct == null
      ? 8.0
      : averageDistancePct < 0
      ? (averageDistancePct.abs() / 8.0).clamp(0.0, 1.0) * 16.0
      : (1.0 - (averageDistancePct.clamp(0.0, 8.0) / 8.0)) * 6.0;
  final slopeRisk = slope < 0
      ? (slope.abs() / 3.0).clamp(0.0, 1.0) * 14.0
      : (1.0 - (slope.clamp(0.0, 3.0) / 3.0)) * 5.0;
  final positionRisk = linePosition == null
      ? 8.0
      : (1.0 - (linePosition.clamp(0.0, 100.0) / 100.0)) * 14.0;
  final drawdownRisk = drawdownFromHighPct == null
      ? 6.0
      : (drawdownFromHighPct.abs().clamp(0.0, 12.0) / 12.0) * 12.0;
  return (
    compositeRisk: compositeRisk,
    consistencyRisk: consistencyRisk,
    averageRisk: averageRisk,
    slopeRisk: slopeRisk,
    positionRisk: positionRisk,
    drawdownRisk: drawdownRisk,
    newHighRisk: newHigh == 1 ? 0.0 : 4.0,
  );
}

IndicatorStatus _mansfieldRelativeStrength(
  List<MarketChartBar> bars,
  List<MarketChartBar> benchmarkBars,
) {
  const family = IndicatorFamily.mansfieldRelativeStrength;
  if (benchmarkBars.isEmpty) {
    return indicatorUnavailable(family, '벤치마크 데이터 없음');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  if (!_hasFinitePositiveCloses(benchmarkBars)) {
    return indicatorUnavailable(family, '비정상 벤치마크 데이터 포함');
  }
  final rsSeries = weeklyRelativeStrengthSeries(
    bars: bars,
    benchmarkBars: benchmarkBars,
  );
  if (rsSeries.points.length < 52) {
    return indicatorUnavailable(family, '정렬된 주봉 데이터 부족: 52주 필요');
  }
  final series = mansfieldRelativeStrengthSeries(rsSeries, period: 52);
  final latest = series.latest;
  final value = latest.value ?? 0;
  final previous = _previousMansfieldPoint(series.points);
  final previousValue = previous?.value;
  final mansfieldSlope = previousValue == null ? null : value - previousValue;
  final zeroCross = _zeroLineCross(previousValue, value);
  final rsLineSlope = previous == null ? null : latest.rsLine - previous.rsLine;
  final rsAverage = latest.average;
  final previousAverage = previous?.average;
  final rsAverageSlope = rsAverage == null || previousAverage == null
      ? null
      : rsAverage - previousAverage;
  final rsDistance = rsAverage == null ? null : latest.rsLine - rsAverage;
  final rsAveragePosition = rsAverage == null
      ? null
      : latest.rsLine >= rsAverage
      ? 1.0
      : -1.0;
  final aboveZeroWeeks = _mansfieldAboveZeroWeeks(series.points);
  final change13 = _mansfieldValueChange(series.points, 13);
  final change26 = _mansfieldValueChange(series.points, 26);
  final mansfieldHigh = _mansfieldHigh(series.points, 52);
  final mansfieldLow = _mansfieldLow(series.points, 52);
  final mansfieldPriorHigh = _mansfieldPriorHigh(series.points, 52);
  final mansfieldPosition = _mansfieldPosition(
    value: value,
    low: mansfieldLow,
    high: mansfieldHigh,
  );
  final highBreakoutDistance = mansfieldPriorHigh == null
      ? null
      : value - mansfieldPriorHigh;
  final highBreakout = highBreakoutDistance == null
      ? null
      : highBreakoutDistance >= 0
      ? 1.0
      : 0.0;
  final leadershipScore = _mansfieldLeadershipScore(
    value: value,
    slope: mansfieldSlope,
    rsLineSlope: rsLineSlope,
    rsAverageSlope: rsAverageSlope,
    aboveZeroWeeks: aboveZeroWeeks,
    position: mansfieldPosition,
  );
  final leadershipRiskScore = _mansfieldLeadershipRiskScore(
    value: value,
    slope: mansfieldSlope,
    rsLineSlope: rsLineSlope,
    rsAverageSlope: rsAverageSlope,
    aboveZeroWeeks: aboveZeroWeeks,
    change13: change13,
    change26: change26,
    position: mansfieldPosition,
    zeroCross: zeroCross,
  );
  final exhaustionRiskScore = _mansfieldExhaustionRiskScore(
    slope: mansfieldSlope,
    rsLineSlope: rsLineSlope,
    change13: change13,
    change26: change26,
    position: mansfieldPosition,
  );
  final leadershipPersistenceScore = _mansfieldLeadershipPersistenceScore(
    value: value,
    rsLineSlope: rsLineSlope,
    rsAverageSlope: rsAverageSlope,
    aboveZeroWeeks: aboveZeroWeeks,
    change13: change13,
    change26: change26,
    position: mansfieldPosition,
    exhaustionRisk: exhaustionRiskScore,
  );
  final breakoutConfirmationScore = _mansfieldBreakoutConfirmationScore(
    value: value,
    slope: mansfieldSlope,
    rsLineSlope: rsLineSlope,
    rsAverageSlope: rsAverageSlope,
    aboveZeroWeeks: aboveZeroWeeks,
    position: mansfieldPosition,
    highBreakoutDistance: highBreakoutDistance,
    highBreakout: highBreakout,
    persistenceScore: leadershipPersistenceScore,
    exhaustionRisk: exhaustionRiskScore,
  );
  final state = mansfieldState(value);
  return indicatorAvailable(
    family,
    state,
    value: value,
    metrics: {
      'mansfield': value,
      'previousMansfield': ?previousValue,
      'mansfieldSlope': ?mansfieldSlope,
      'mansfieldZeroCross': zeroCross,
      'mansfieldPeriod': 52,
      'rsLine': latest.rsLine,
      'rsLineSlope': ?rsLineSlope,
      'rsAverage': rsAverage ?? 0,
      'rsAverageSlope': ?rsAverageSlope,
      'rsDistanceFromAverage': ?rsDistance,
      'rsAveragePosition': ?rsAveragePosition,
      'weeklyRsRatio': rsSeries.latest.ratio,
      'mansfieldWeeks': rsSeries.points.length.toDouble(),
      'mansfieldDistancePct': value,
      'mansfieldAboveZeroWeeks': aboveZeroWeeks,
      'mansfield13WeekChange': ?change13,
      'mansfield26WeekChange': ?change26,
      'mansfieldHigh52w': ?mansfieldHigh,
      'mansfieldPriorHigh52w': ?mansfieldPriorHigh,
      'mansfieldLow52w': ?mansfieldLow,
      'mansfieldPositionPercent': ?mansfieldPosition,
      'mansfieldHighBreakoutDistance': ?highBreakoutDistance,
      'mansfieldHighBreakout': ?highBreakout,
      'mansfieldLeadershipScore': leadershipScore,
      'mansfieldLeadershipRiskScore': leadershipRiskScore,
      'mansfieldLeadershipPersistenceScore': leadershipPersistenceScore,
      'mansfieldExhaustionRiskScore': exhaustionRiskScore,
      'mansfieldBreakoutConfirmationScore': breakoutConfirmationScore,
    },
    reason:
        'Mansfield 52주 ${value.toStringAsFixed(1)} / 리더십 ${leadershipScore.toStringAsFixed(0)}점 / 신고가확인 ${breakoutConfirmationScore.toStringAsFixed(0)}점 / 지속성 ${leadershipPersistenceScore.toStringAsFixed(0)}점 / 훼손위험 ${leadershipRiskScore.toStringAsFixed(0)}점 / 소진위험 ${exhaustionRiskScore.toStringAsFixed(0)}점${_mansfieldSlopeReason(mansfieldSlope)}${_mansfieldCrossReason(zeroCross)}',
  );
}

MansfieldRelativeStrengthPoint? _previousMansfieldPoint(
  List<MansfieldRelativeStrengthPoint> points,
) {
  for (var index = points.length - 2; index >= 0; index -= 1) {
    final point = points[index];
    if (point.value != null) return point;
  }
  return null;
}

double _mansfieldAboveZeroWeeks(List<MansfieldRelativeStrengthPoint> points) {
  var count = 0;
  for (var index = points.length - 1; index >= 0; index -= 1) {
    final value = points[index].value;
    if (value == null || value <= 0) break;
    count += 1;
  }
  return count.toDouble();
}

double? _mansfieldValueChange(
  List<MansfieldRelativeStrengthPoint> points,
  int weeks,
) {
  if (points.length <= weeks) return null;
  final current = points.last.value;
  final prior = points[points.length - weeks - 1].value;
  if (current == null || prior == null) return null;
  return current - prior;
}

double? _mansfieldHigh(List<MansfieldRelativeStrengthPoint> points, int weeks) {
  final values = _mansfieldLookbackValues(points, weeks);
  if (values.isEmpty) return null;
  return values.reduce(maxDouble);
}

double? _mansfieldPriorHigh(
  List<MansfieldRelativeStrengthPoint> points,
  int weeks,
) {
  if (points.length < 2) return null;
  final prior = points.sublist(0, points.length - 1);
  return _mansfieldHigh(prior, weeks);
}

double? _mansfieldLow(List<MansfieldRelativeStrengthPoint> points, int weeks) {
  final values = _mansfieldLookbackValues(points, weeks);
  if (values.isEmpty) return null;
  return values.reduce(minDouble);
}

List<double> _mansfieldLookbackValues(
  List<MansfieldRelativeStrengthPoint> points,
  int weeks,
) {
  final lookback = points.length <= weeks
      ? points
      : points.sublist(points.length - weeks);
  return [
    for (final point in lookback)
      if (point.value != null) point.value!,
  ];
}

double? _mansfieldPosition({
  required double value,
  required double? low,
  required double? high,
}) {
  if (low == null || high == null) return null;
  final width = high - low;
  if (width == 0) return 50;
  return ((value - low) / width) * 100;
}

double _mansfieldLeadershipScore({
  required double value,
  required double? slope,
  required double? rsLineSlope,
  required double? rsAverageSlope,
  required double aboveZeroWeeks,
  required double? position,
}) {
  final valueScore = ((value + 10) / 20 * 100).clamp(0.0, 100.0);
  final streakScore = (aboveZeroWeeks / 13 * 100).clamp(0.0, 100.0);
  final slopeScore = (((slope ?? 0) + 2) / 4 * 100).clamp(0.0, 100.0);
  final rsSlopeScore = (((rsLineSlope ?? 0) + 2) / 4 * 100).clamp(0.0, 100.0);
  final averageScore = rsAverageSlope == null
      ? 50.0
      : rsAverageSlope > 0
      ? 100.0
      : rsAverageSlope == 0
      ? 50.0
      : 0.0;
  final positionScore = (position ?? 0).clamp(0.0, 100.0);
  return (valueScore * 0.30) +
      (streakScore * 0.20) +
      (slopeScore * 0.20) +
      (rsSlopeScore * 0.10) +
      (averageScore * 0.10) +
      (positionScore * 0.10);
}

double _mansfieldLeadershipRiskScore({
  required double value,
  required double? slope,
  required double? rsLineSlope,
  required double? rsAverageSlope,
  required double aboveZeroWeeks,
  required double? change13,
  required double? change26,
  required double? position,
  required double zeroCross,
}) {
  final zeroLineRisk = value < 0
      ? 30.0
      : (1.0 - (value.clamp(0.0, 10.0) / 10.0)) * 20.0;
  final slopeRisk = slope == null
      ? 10.0
      : slope < 0
      ? (slope.abs() / 4.0).clamp(0.0, 1.0) * 20.0
      : (1.0 - (slope.clamp(0.0, 4.0) / 4.0)) * 8.0;
  final rsLineRisk = rsLineSlope == null
      ? 8.0
      : rsLineSlope < 0
      ? (rsLineSlope.abs() / 4.0).clamp(0.0, 1.0) * 15.0
      : (1.0 - (rsLineSlope.clamp(0.0, 4.0) / 4.0)) * 5.0;
  final averageRisk = rsAverageSlope == null
      ? 5.0
      : rsAverageSlope < 0
      ? 8.0
      : 0.0;
  final streakRisk = (1.0 - (aboveZeroWeeks.clamp(0.0, 13.0) / 13.0)) * 15.0;
  final changes = [change13, change26].nonNulls.toList();
  final changeAverage = changes.isEmpty ? null : average(changes);
  final changeRisk = changeAverage == null
      ? 8.0
      : changeAverage < 0
      ? (changeAverage.abs() / 10.0).clamp(0.0, 1.0) * 12.0
      : (1.0 - (changeAverage.clamp(0.0, 10.0) / 10.0)) * 12.0;
  final positionRisk = position == null
      ? 8.0
      : (1.0 - (position.clamp(0.0, 100.0) / 100.0)) * 12.0;
  final crossRisk = zeroCross < 0
      ? 12.0
      : zeroCross > 0
      ? 0.0
      : 4.0;
  return (zeroLineRisk +
          slopeRisk +
          rsLineRisk +
          averageRisk +
          streakRisk +
          changeRisk +
          positionRisk +
          crossRisk)
      .clamp(0.0, 100.0);
}

double _mansfieldLeadershipPersistenceScore({
  required double value,
  required double? rsLineSlope,
  required double? rsAverageSlope,
  required double aboveZeroWeeks,
  required double? change13,
  required double? change26,
  required double? position,
  required double exhaustionRisk,
}) {
  final zeroLineScore = value <= 0 ? 0.0 : (value.clamp(0.0, 8.0) / 8.0) * 20.0;
  final streakScore = (aboveZeroWeeks.clamp(0.0, 26.0) / 26.0) * 20.0;
  final change13Score = change13 == null
      ? 7.5
      : (((change13 + 6.0) / 12.0).clamp(0.0, 1.0)) * 15.0;
  final change26Score = change26 == null
      ? 7.5
      : (((change26 + 10.0) / 20.0).clamp(0.0, 1.0)) * 15.0;
  final rsLineSlopeScore = rsLineSlope == null
      ? 5.0
      : (((rsLineSlope + 2.0) / 4.0).clamp(0.0, 1.0)) * 10.0;
  final averageSlopeScore = rsAverageSlope == null
      ? 5.0
      : rsAverageSlope > 0
      ? 10.0
      : rsAverageSlope == 0
      ? 5.0
      : 0.0;
  final positionScore = position == null
      ? 5.0
      : (position.clamp(0.0, 100.0) / 100.0) * 10.0;
  final exhaustionPenalty = exhaustionRisk * 0.20;
  return (zeroLineScore +
          streakScore +
          change13Score +
          change26Score +
          rsLineSlopeScore +
          averageSlopeScore +
          positionScore -
          exhaustionPenalty)
      .clamp(0.0, 100.0);
}

double _mansfieldBreakoutConfirmationScore({
  required double value,
  required double? slope,
  required double? rsLineSlope,
  required double? rsAverageSlope,
  required double aboveZeroWeeks,
  required double? position,
  required double? highBreakoutDistance,
  required double? highBreakout,
  required double persistenceScore,
  required double exhaustionRisk,
}) {
  final zeroLineScore = value <= 0 ? 0.0 : (value.clamp(0.0, 8.0) / 8.0) * 16.0;
  final positionScore = position == null
      ? 8.0
      : (((position - 75.0) / 25.0).clamp(0.0, 1.0)) * 16.0;
  final highScore = highBreakoutDistance == null
      ? 8.0
      : highBreakout == 1.0
      ? 18.0
      : (((highBreakoutDistance + 4.0) / 4.0).clamp(0.0, 1.0)) * 14.0;
  final mansfieldSlopeScore = slope == null
      ? 5.0
      : (((slope + 1.0) / 3.0).clamp(0.0, 1.0)) * 12.0;
  final rsLineSlopeScore = rsLineSlope == null
      ? 5.0
      : (((rsLineSlope + 1.0) / 3.0).clamp(0.0, 1.0)) * 12.0;
  final averageSlopeScore = rsAverageSlope == null
      ? 4.0
      : rsAverageSlope > 0
      ? 8.0
      : rsAverageSlope == 0
      ? 4.0
      : 0.0;
  final persistenceComponent = persistenceScore.clamp(0.0, 100.0) * 0.12;
  final streakScore = (aboveZeroWeeks.clamp(0.0, 13.0) / 13.0) * 8.0;
  final exhaustionPenalty = exhaustionRisk.clamp(0.0, 100.0) * 0.10;
  return (zeroLineScore +
          positionScore +
          highScore +
          mansfieldSlopeScore +
          rsLineSlopeScore +
          averageSlopeScore +
          persistenceComponent +
          streakScore -
          exhaustionPenalty)
      .clamp(0.0, 100.0);
}

double _mansfieldExhaustionRiskScore({
  required double? slope,
  required double? rsLineSlope,
  required double? change13,
  required double? change26,
  required double? position,
}) {
  final positionRisk = position == null
      ? 8.0
      : (((position - 80.0) / 20.0).clamp(0.0, 1.0)) * 20.0;
  final slopeRisk = slope == null
      ? 8.0
      : slope < 0
      ? (slope.abs() / 4.0).clamp(0.0, 1.0) * 25.0
      : 0.0;
  final rsLineRisk = rsLineSlope == null
      ? 6.0
      : rsLineSlope < 0
      ? (rsLineSlope.abs() / 4.0).clamp(0.0, 1.0) * 20.0
      : 0.0;
  final change13Risk = change13 == null
      ? 6.0
      : change13 < 0
      ? (change13.abs() / 8.0).clamp(0.0, 1.0) * 20.0
      : 0.0;
  final change26Risk = change26 == null
      ? 4.0
      : change26 < 0
      ? (change26.abs() / 12.0).clamp(0.0, 1.0) * 15.0
      : 0.0;
  final rolloverBonus =
      (position != null && position >= 85.0) &&
          ((slope ?? 0.0) < 0 ||
              (rsLineSlope ?? 0.0) < 0 ||
              (change13 ?? 0.0) < 0)
      ? 20.0
      : 0.0;
  return (positionRisk +
          slopeRisk +
          rsLineRisk +
          change13Risk +
          change26Risk +
          rolloverBonus)
      .clamp(0.0, 100.0);
}

double _zeroLineCross(double? previous, double current) {
  if (previous == null) return 0;
  if (previous <= 0 && current > 0) return 1;
  if (previous >= 0 && current < 0) return -1;
  return 0;
}

String _mansfieldSlopeReason(double? slope) {
  if (slope == null) return '';
  if (slope > 0) return ', 상승';
  if (slope < 0) return ', 하락';
  return ', 보합';
}

String _mansfieldCrossReason(double cross) {
  return switch (cross) {
    1 => ', 0선 상향돌파',
    -1 => ', 0선 하향이탈',
    _ => '',
  };
}

IndicatorStatus _trendTemplate(
  List<MarketChartBar> bars,
  List<MarketChartBar> benchmarkBars,
) {
  const family = IndicatorFamily.trendTemplate;
  if (bars.length < 252) {
    return indicatorUnavailable(family, '차트 데이터 부족: 252개 필요');
  }
  if (benchmarkBars.isEmpty) {
    return indicatorUnavailable(family, '벤치마크 데이터 없음');
  }
  if (!_hasFiniteTrendTemplateBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  if (!_hasFiniteBenchmarkCloses(benchmarkBars)) {
    return indicatorUnavailable(family, '비정상 벤치마크 데이터 포함');
  }
  final closes = bars.map((bar) => bar.close).toList();
  final latest = bars.last.close;
  final sma50 = movingAverage(closes, 50);
  final sma150 = movingAverage(closes, 150);
  final sma200 = movingAverage(closes, 200);
  final priorSma200 = movingAverage(closes.sublist(0, closes.length - 20), 200);
  final week52 = bars.sublist(bars.length - 252);
  final high52w = week52.map((bar) => bar.high).reduce(maxDouble);
  final low52w = week52.map((bar) => bar.low).reduce(minDouble);
  final rsSeries = relativeStrengthSeries(
    bars: bars,
    benchmarkBars: benchmarkBars,
  );
  if (rsSeries.points.length < 50) {
    return indicatorUnavailable(family, '정렬된 벤치마크 데이터 부족: 50개 필요');
  }
  final rsWindow = rsSeries.points.sublist(rsSeries.points.length - 50);
  final rsLine = rsWindow.isEmpty ? null : rsWindow.last.line;
  final rsAverage = rsWindow.isEmpty
      ? null
      : average(rsWindow.map((point) => point.line).toList());
  final priorRsLine = rsWindow.length < 2
      ? null
      : rsWindow[rsWindow.length - 2].line;
  final rsSlope = rsLine == null || priorRsLine == null
      ? null
      : rsLine - priorRsLine;
  final rsCondition =
      rsLine != null &&
      rsAverage != null &&
      rsSlope != null &&
      rsLine > rsAverage &&
      rsSlope > 0;
  final condition1 = latest > sma150 && latest > sma200;
  final condition2 = sma150 > sma200;
  final condition3 = sma200 > priorSma200;
  final condition4 = sma50 > sma150 && sma50 > sma200;
  final condition5 = latest > sma50;
  final lowPlus30 = low52w * 1.30;
  final high75 = high52w * 0.75;
  final condition6 = latest >= lowPlus30;
  final condition7 = latest >= high75;
  final condition8 = rsCondition;
  final priceAboveSma50 = latest > sma50;
  final priceAboveSma150 = latest > sma150;
  final priceAboveSma200 = latest > sma200;
  final sma150AboveSma200 = sma150 > sma200;
  final sma200Rising = sma200 > priorSma200;
  final near52wHigh = latest >= high75;
  final above52wLow30 = latest >= lowPlus30;
  final rsConfirmed = rsCondition;
  final sma200Slope = sma200 - priorSma200;
  final sma200SlopePct = priorSma200 == 0
      ? null
      : (sma200Slope / priorSma200) * 100;
  final maStackSpreadPct = sma200 == 0 ? null : ((sma50 / sma200) - 1) * 100;
  final closeToSma50Pct = sma50 == 0 ? null : ((latest / sma50) - 1) * 100;
  final closeToSma150Pct = sma150 == 0 ? null : ((latest / sma150) - 1) * 100;
  final closeToSma200Pct = sma200 == 0 ? null : ((latest / sma200) - 1) * 100;
  final sma150ToSma200Pct = sma200 == 0 ? null : ((sma150 / sma200) - 1) * 100;
  final high52Position = _trendTemplateRangePositionPercent(
    value: latest,
    low: low52w,
    high: high52w,
  );
  final baseProfile = _trendTemplateBaseProfile(bars);
  final high52DrawdownPct = high52w == 0
      ? null
      : ((latest / high52w) - 1) * 100;
  final high52DistancePct = latest == 0 ? null : ((high52w / latest) - 1) * 100;
  final low52AdvancePct = low52w == 0 ? null : ((latest / low52w) - 1) * 100;
  final lowPlus30MarginPct = lowPlus30 == 0
      ? null
      : ((latest / lowPlus30) - 1) * 100;
  final high75MarginPct = high75 == 0 ? null : ((latest / high75) - 1) * 100;
  final rsDistance = rsLine == null || rsAverage == null
      ? null
      : rsLine - rsAverage;
  final rsDistancePct = rsLine == null || rsAverage == null || rsAverage == 0
      ? null
      : ((rsLine / rsAverage) - 1) * 100;
  final volumeProfile = _trendTemplateVolumeProfile(bars);
  final conditions = [
    condition1,
    condition2,
    condition3,
    condition4,
    condition5,
    condition6,
    condition7,
    condition8,
  ];
  final passed = conditions.where((condition) => condition).length;
  final failedCount = conditions.length - passed;
  final primaryBlocker = _trendTemplatePrimaryBlocker(
    condition1: condition1,
    condition2: condition2,
    condition3: condition3,
    condition4: condition4,
    condition5: condition5,
    condition6: condition6,
    condition7: condition7,
    condition8: condition8,
  );
  final stage2QualityComponents = _trendTemplateStage2QualityComponents(
    passed: passed,
    total: conditions.length,
    sma200SlopePct: sma200SlopePct,
    maStackSpreadPct: maStackSpreadPct,
    closeToSma50Pct: closeToSma50Pct,
    closeToSma200Pct: closeToSma200Pct,
    high52Position: high52Position,
    high52DrawdownPct: high52DrawdownPct,
    low52AdvancePct: low52AdvancePct,
    rsDistancePct: rsDistancePct,
    rsSlope: rsSlope,
  );
  final stage2Quality = _trendTemplateWeightedScore(stage2QualityComponents);
  final stage2FailureRiskComponents = _trendTemplateStage2FailureRiskComponents(
    passed: passed,
    total: conditions.length,
    sma200SlopePct: sma200SlopePct,
    closeToSma50Pct: closeToSma50Pct,
    closeToSma200Pct: closeToSma200Pct,
    high52DrawdownPct: high52DrawdownPct,
    lowPlus30MarginPct: lowPlus30MarginPct,
    high75MarginPct: high75MarginPct,
    rsDistancePct: rsDistancePct,
    rsSlope: rsSlope,
  );
  final stage2FailureRisk = _trendTemplateFlatScore(
    stage2FailureRiskComponents,
  );
  final baseReadinessComponents = _trendTemplateBaseReadinessComponents(
    high52Position: high52Position,
    high52DrawdownPct: high52DrawdownPct,
    closeToSma50Pct: closeToSma50Pct,
    baseRangePct: baseProfile.range20Pct,
    contractionPct: baseProfile.contractionPct,
    dryUpPct: volumeProfile.dryUpPct,
    breakoutMarginPct: volumeProfile.breakoutMarginPct,
    breakout10d: volumeProfile.breakout10d,
  );
  final baseReadinessScore = _trendTemplateWeightedScore(
    baseReadinessComponents,
  );
  final state = passed == 8
      ? IndicatorSignalState.strongBuy
      : passed >= 7
      ? IndicatorSignalState.buy
      : passed >= 5
      ? IndicatorSignalState.healthy
      : passed >= 3
      ? IndicatorSignalState.neutral
      : passed > 0
      ? IndicatorSignalState.caution
      : IndicatorSignalState.avoid;
  final failed = <String>[
    if (!conditions[0]) '종가>150/200일선',
    if (!conditions[1]) '150일선>200일선',
    if (!conditions[2]) '200일선 상승',
    if (!conditions[3]) '50일선>150/200일선',
    if (!conditions[4]) '종가>50일선',
    if (!conditions[5]) '52주 위치(저점+30%)',
    if (!conditions[6]) '52주 위치(고점 75%)',
    if (!conditions[7]) 'RS 상대강도',
  ];
  final failedLabel = failed.isEmpty ? '모든 조건 통과' : '미달: ${failed.join(', ')}';
  final blockerLabel = _trendTemplateBlockerLabel(primaryBlocker);
  final compactPrimary = '$passed/${conditions.length} 통과';
  final compactConfirmation = rsConfirmed
      ? 'RS 확인'
      : rsLine == null
      ? 'RS 확인 불가'
      : 'RS 미확인';
  final compactQuality =
      '${_compactScore('품질', stage2Quality)} / $compactConfirmation';
  final compactRisk =
      '${_compactScore('위험', stage2FailureRisk)} / $blockerLabel';
  final reason =
      'Trend Template $passed/${conditions.length} · Stage 2 품질 ${stage2Quality.toStringAsFixed(0)}점 / 실패위험 ${stage2FailureRisk.toStringAsFixed(0)}점 · SMA50 ${sma50.toStringAsFixed(2)} / SMA150 ${sma150.toStringAsFixed(2)} / SMA200 ${sma200.toStringAsFixed(2)} · $failedLabel';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: latest,
    metrics: {
      'close': latest,
      'sma50': sma50,
      'sma150': sma150,
      'sma200': sma200,
      'priorSma200': priorSma200,
      'high52w': high52w,
      'low52w': low52w,
      'trendTemplateLowPlus30': lowPlus30,
      'trendTemplateHigh75': high75,
      'trendTemplatePassed': passed.toDouble(),
      'trendTemplateTotal': conditions.length.toDouble(),
      'trendTemplateFailed': failedCount.toDouble(),
      'trendTemplatePrimaryBlocker': primaryBlocker.toDouble(),
      'trendTemplateCondition1': condition1 ? 1 : 0,
      'trendTemplateCondition2': condition2 ? 1 : 0,
      'trendTemplateCondition3': condition3 ? 1 : 0,
      'trendTemplateCondition4': condition4 ? 1 : 0,
      'trendTemplateCondition5': condition5 ? 1 : 0,
      'trendTemplateCondition6': condition6 ? 1 : 0,
      'trendTemplateCondition7': condition7 ? 1 : 0,
      'trendTemplateCondition8': condition8 ? 1 : 0,
      'trendTemplatePriceAboveSma50': priceAboveSma50 ? 1 : 0,
      'trendTemplatePriceAboveSma150': priceAboveSma150 ? 1 : 0,
      'trendTemplatePriceAboveSma200': priceAboveSma200 ? 1 : 0,
      'trendTemplateSma150AboveSma200': sma150AboveSma200 ? 1 : 0,
      'trendTemplateSma200Rising': sma200Rising ? 1 : 0,
      'trendTemplateNear52wHigh': near52wHigh ? 1 : 0,
      'trendTemplateWithin25PercentHigh': near52wHigh ? 1 : 0,
      'trendTemplateAbove52wLow30': above52wLow30 ? 1 : 0,
      'trendTemplateRsConfirmed': rsConfirmed ? 1 : 0,
      'trendTemplateRsLine': ?rsLine,
      'trendTemplateRsAverage': ?rsAverage,
      'trendTemplateRsSlope': ?rsSlope,
      'trendTemplateSma200Slope': sma200Slope,
      'trendTemplateSma200SlopePct': ?sma200SlopePct,
      'trendTemplateMaStackSpreadPct': ?maStackSpreadPct,
      'trendTemplateCloseToSma50Pct': ?closeToSma50Pct,
      'trendTemplateCloseToSma150Pct': ?closeToSma150Pct,
      'trendTemplateCloseToSma200Pct': ?closeToSma200Pct,
      'trendTemplateSma150ToSma200Pct': ?sma150ToSma200Pct,
      'trendTemplate52wPositionPercent': ?high52Position,
      'trendTemplate52wDrawdownPct': ?high52DrawdownPct,
      'trendTemplate52wHighDistancePct': ?high52DistancePct,
      'trendTemplateLow52AdvancePct': ?low52AdvancePct,
      'trendTemplateLowPlus30MarginPct': ?lowPlus30MarginPct,
      'trendTemplateHigh75MarginPct': ?high75MarginPct,
      'trendTemplateRsDistance': ?rsDistance,
      'trendTemplateRsDistancePct': ?rsDistancePct,
      'trendTemplateStage2QualityScore': stage2Quality,
      ...stage2QualityComponents,
      'trendTemplateStage2FailureRiskScore': stage2FailureRisk,
      ...stage2FailureRiskComponents,
      'trendTemplateBaseHigh20': ?baseProfile.high20,
      'trendTemplateBaseLow20': ?baseProfile.low20,
      'trendTemplateBaseRange20Pct': ?baseProfile.range20Pct,
      'trendTemplateBaseRange50Pct': ?baseProfile.range50Pct,
      'trendTemplateBaseContractionPct': ?baseProfile.contractionPct,
      'trendTemplateBasePositionPct': ?baseProfile.positionPct,
      'trendTemplateBaseReadinessScore': baseReadinessScore,
      ...baseReadinessComponents,
      'trendTemplateVolumeAverage20': ?volumeProfile.average20,
      'trendTemplateVolumeAverage50': ?volumeProfile.average50,
      'trendTemplateLatestVolumeRatio': ?volumeProfile.latestVolumeRatio,
      'trendTemplateUpDownVolumeRatio': ?volumeProfile.upDownVolumeRatio,
      'trendTemplateVolumeDryUpPct': ?volumeProfile.dryUpPct,
      'trendTemplateBreakoutHigh10': ?volumeProfile.breakoutHigh10,
      'trendTemplateBreakoutMarginPct': ?volumeProfile.breakoutMarginPct,
      'trendTemplateBreakout10d': ?volumeProfile.breakout10d,
      'trendTemplateVolumeAccumulationScore': ?volumeProfile.accumulationScore,
      ...volumeProfile.accumulationComponents,
    },
    reason: reason,
    detailLines: [reason],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: compactPrimary,
      confirmationValue: compactQuality,
      blockerRiskValue: compactRisk,
    ),
  );
}

int _trendTemplatePrimaryBlocker({
  required bool condition1,
  required bool condition2,
  required bool condition3,
  required bool condition4,
  required bool condition5,
  required bool condition6,
  required bool condition7,
  required bool condition8,
}) {
  if (!condition3) return 3;
  if (!condition1) return 1;
  if (!condition2) return 2;
  if (!condition4) return 4;
  if (!condition5) return 5;
  if (!condition6) return 6;
  if (!condition7) return 7;
  if (!condition8) return 8;
  return 0;
}

String _trendTemplateBlockerLabel(int blocker) {
  return switch (blocker) {
    1 => '종가>150/200일선',
    2 => '150일선>200일선',
    3 => '200일선 상승',
    4 => '50일선>150/200일선',
    5 => '종가>50일선',
    6 => '52주 위치(저점+30%)',
    7 => '52주 위치(고점 75%)',
    8 => 'RS 상대강도',
    _ => '모든 조건 통과',
  };
}

_TrendTemplateBaseProfile _trendTemplateBaseProfile(List<MarketChartBar> bars) {
  if (bars.length < 50) return const _TrendTemplateBaseProfile();
  final latest = bars.last.close;
  final window20 = bars.sublist(bars.length - 20);
  final high20 = window20.map((bar) => bar.high).reduce(maxDouble);
  final low20 = window20.map((bar) => bar.low).reduce(minDouble);
  final window50 = bars.sublist(bars.length - 50);
  final high50 = window50.map((bar) => bar.high).reduce(maxDouble);
  final low50 = window50.map((bar) => bar.low).reduce(minDouble);
  final range20Pct = low20 == 0 ? null : ((high20 / low20) - 1) * 100;
  final range50Pct = low50 == 0 ? null : ((high50 / low50) - 1) * 100;
  final contractionPct =
      range20Pct == null || range50Pct == null || range50Pct == 0
      ? null
      : (1 - (range20Pct / range50Pct)) * 100;
  final positionPct = high20 == low20
      ? 50.0
      : ((latest - low20) / (high20 - low20) * 100).clamp(0.0, 100.0);
  return _TrendTemplateBaseProfile(
    high20: high20,
    low20: low20,
    range20Pct: range20Pct,
    range50Pct: range50Pct,
    contractionPct: contractionPct,
    positionPct: positionPct,
  );
}

Map<String, double> _trendTemplateBaseReadinessComponents({
  required double? high52Position,
  required double? high52DrawdownPct,
  required double? closeToSma50Pct,
  required double? baseRangePct,
  required double? contractionPct,
  required double? dryUpPct,
  required double? breakoutMarginPct,
  required double? breakout10d,
}) {
  final highPositionScore = (((high52Position ?? 0) - 75) / 20 * 100).clamp(
    0.0,
    100.0,
  );
  final drawdownScore = high52DrawdownPct == null
      ? 0.0
      : ((15 - (-high52DrawdownPct)) / 15 * 100).clamp(0.0, 100.0);
  final sma50SupportScore = closeToSma50Pct == null
      ? 0.0
      : closeToSma50Pct < 0
      ? 0.0
      : closeToSma50Pct <= 8
      ? 100.0
      : closeToSma50Pct <= 15
      ? ((15 - closeToSma50Pct) / 7 * 100).clamp(0.0, 100.0)
      : 0.0;
  final tightRangeScore = baseRangePct == null
      ? 0.0
      : ((18 - baseRangePct) / 12 * 100).clamp(0.0, 100.0);
  final contractionScore = ((contractionPct ?? 0) / 45 * 100).clamp(0.0, 100.0);
  final dryUpScore = dryUpPct == null
      ? 0.0
      : dryUpPct <= -20
      ? 100.0
      : dryUpPct <= -10
      ? 75.0
      : dryUpPct <= 0
      ? 45.0
      : 15.0;
  final breakoutProximityScore = breakout10d == 1.0
      ? 100.0
      : ((((breakoutMarginPct ?? -8.0) + 5.0) / 5.0) * 100).clamp(0.0, 100.0);
  return {
    'trendTemplateBaseHighPositionScore': highPositionScore * 0.16,
    'trendTemplateBaseDrawdownScore': drawdownScore * 0.12,
    'trendTemplateBaseSma50SupportScore': sma50SupportScore * 0.14,
    'trendTemplateBaseTightRangeScore': tightRangeScore * 0.16,
    'trendTemplateBaseContractionScore': contractionScore * 0.16,
    'trendTemplateBaseDryUpScore': dryUpScore * 0.12,
    'trendTemplateBaseBreakoutProximityScore': breakoutProximityScore * 0.14,
  };
}

final class _TrendTemplateBaseProfile {
  const _TrendTemplateBaseProfile({
    this.high20,
    this.low20,
    this.range20Pct,
    this.range50Pct,
    this.contractionPct,
    this.positionPct,
  });

  final double? high20;
  final double? low20;
  final double? range20Pct;
  final double? range50Pct;
  final double? contractionPct;
  final double? positionPct;
}

_TrendTemplateVolumeProfile _trendTemplateVolumeProfile(
  List<MarketChartBar> bars,
) {
  if (bars.length < 11) {
    return const _TrendTemplateVolumeProfile();
  }
  final latest = bars.last;
  final breakoutWindow = bars.sublist(bars.length - 11, bars.length - 1);
  final breakoutHigh10 = breakoutWindow
      .map((bar) => bar.high)
      .reduce(maxDouble);
  final breakoutMarginPct = breakoutHigh10 == 0
      ? null
      : ((latest.close / breakoutHigh10) - 1) * 100;
  final breakout10d = latest.close > breakoutHigh10 ? 1.0 : 0.0;
  final priceOnlyProfile = _TrendTemplateVolumeProfile(
    breakoutHigh10: breakoutHigh10,
    breakoutMarginPct: breakoutMarginPct,
    breakout10d: breakout10d,
  );
  if (bars.length < 51) {
    return priceOnlyProfile;
  }
  final volumeWindow = bars.sublist(bars.length - 51);
  if (volumeWindow.any((bar) => !_isFinitePositiveVolume(bar.volume))) {
    return priceOnlyProfile;
  }
  final average20 = _averageVolume(bars, 20);
  final average50 = _averageVolume(bars, 50);
  final average5 = _averageVolume(bars, 5);
  if (average20 == null || average50 == null || average5 == null) {
    return priceOnlyProfile;
  }

  final latestVolumeRatio = latest.volume / average20;
  var upVolume = 0.0;
  var downVolume = 0.0;
  for (var index = bars.length - 20; index < bars.length; index += 1) {
    final previousClose = bars[index - 1].close;
    final current = bars[index];
    if (current.close > previousClose) {
      upVolume += current.volume;
    } else if (current.close < previousClose) {
      downVolume += current.volume;
    }
  }
  final upDownVolumeRatio = downVolume == 0
      ? upVolume > 0
            ? 3.0
            : null
      : upVolume / downVolume;
  final dryUpPct = ((average5 / average50) - 1) * 100;
  final accumulationScore = _trendTemplateVolumeAccumulationScore(
    latestVolumeRatio: latestVolumeRatio,
    upDownVolumeRatio: upDownVolumeRatio,
    dryUpPct: dryUpPct,
    breakoutMarginPct: breakoutMarginPct,
    breakout10d: breakout10d,
    latestClose: latest.close,
    previousClose: bars[bars.length - 2].close,
  );
  final accumulationComponents = _trendTemplateVolumeAccumulationComponents(
    latestVolumeRatio: latestVolumeRatio,
    upDownVolumeRatio: upDownVolumeRatio,
    dryUpPct: dryUpPct,
    breakoutMarginPct: breakoutMarginPct,
    breakout10d: breakout10d,
    latestClose: latest.close,
    previousClose: bars[bars.length - 2].close,
  );

  return _TrendTemplateVolumeProfile(
    average20: average20,
    average50: average50,
    latestVolumeRatio: latestVolumeRatio,
    upDownVolumeRatio: upDownVolumeRatio,
    dryUpPct: dryUpPct,
    breakoutHigh10: breakoutHigh10,
    breakoutMarginPct: breakoutMarginPct,
    breakout10d: breakout10d,
    accumulationScore: accumulationScore,
    accumulationComponents: accumulationComponents,
  );
}

double? _averageVolume(List<MarketChartBar> bars, int period) {
  if (bars.length < period) return null;
  final window = bars.sublist(bars.length - period);
  if (window.any((bar) => !_isFinitePositiveVolume(bar.volume))) {
    return null;
  }
  return window.map((bar) => bar.volume).reduce((left, right) => left + right) /
      period;
}

bool _isFinitePositiveVolume(num volume) {
  return volume.isFinite && volume > 0;
}

double _trendTemplateVolumeAccumulationScore({
  required double latestVolumeRatio,
  required double? upDownVolumeRatio,
  required double dryUpPct,
  required double? breakoutMarginPct,
  required double breakout10d,
  required double latestClose,
  required double previousClose,
}) {
  return _trendTemplateWeightedScore(
    _trendTemplateVolumeAccumulationComponents(
      latestVolumeRatio: latestVolumeRatio,
      upDownVolumeRatio: upDownVolumeRatio,
      dryUpPct: dryUpPct,
      breakoutMarginPct: breakoutMarginPct,
      breakout10d: breakout10d,
      latestClose: latestClose,
      previousClose: previousClose,
    ),
  );
}

Map<String, double> _trendTemplateVolumeAccumulationComponents({
  required double latestVolumeRatio,
  required double? upDownVolumeRatio,
  required double dryUpPct,
  required double? breakoutMarginPct,
  required double breakout10d,
  required double latestClose,
  required double previousClose,
}) {
  final upDownScore = upDownVolumeRatio == null
      ? 0.0
      : (((upDownVolumeRatio - 0.75) / 1.25) * 100).clamp(0.0, 100.0);
  final expansionScore = (((latestVolumeRatio - 0.9) / 0.9) * 100).clamp(
    0.0,
    100.0,
  );
  final dryUpScore = dryUpPct <= -20
      ? 100.0
      : dryUpPct <= -10
      ? 75.0
      : dryUpPct <= 0
      ? 45.0
      : 15.0;
  final volumeSetupScore = breakout10d == 1.0
      ? expansionScore
      : (dryUpScore * 0.65) + (expansionScore * 0.35);
  final breakoutScore = breakout10d == 1.0
      ? 100.0
      : ((((breakoutMarginPct ?? -8.0) + 5.0) / 5.0) * 100).clamp(0.0, 100.0);
  final priceDirectionScore = latestClose >= previousClose ? 100.0 : 20.0;
  return {
    'trendTemplateVolumeUpDownScore': upDownScore * 0.35,
    'trendTemplateVolumeSetupScore': volumeSetupScore * 0.30,
    'trendTemplateVolumeBreakoutScore': breakoutScore * 0.25,
    'trendTemplateVolumePriceDirectionScore': priceDirectionScore * 0.10,
  };
}

final class _TrendTemplateVolumeProfile {
  const _TrendTemplateVolumeProfile({
    this.average20,
    this.average50,
    this.latestVolumeRatio,
    this.upDownVolumeRatio,
    this.dryUpPct,
    this.breakoutHigh10,
    this.breakoutMarginPct,
    this.breakout10d,
    this.accumulationScore,
    this.accumulationComponents = const {},
  });

  final double? average20;
  final double? average50;
  final double? latestVolumeRatio;
  final double? upDownVolumeRatio;
  final double? dryUpPct;
  final double? breakoutHigh10;
  final double? breakoutMarginPct;
  final double? breakout10d;
  final double? accumulationScore;
  final Map<String, double> accumulationComponents;
}

double? _trendTemplateRangePositionPercent({
  required double value,
  required double low,
  required double high,
}) {
  final width = high - low;
  if (width == 0) return 50;
  return ((value - low) / width) * 100;
}

Map<String, double> _trendTemplateStage2QualityComponents({
  required int passed,
  required int total,
  required double? sma200SlopePct,
  required double? maStackSpreadPct,
  required double? closeToSma50Pct,
  required double? closeToSma200Pct,
  required double? high52Position,
  required double? high52DrawdownPct,
  required double? low52AdvancePct,
  required double? rsDistancePct,
  required double? rsSlope,
}) {
  final conditionScore = total == 0 ? 0.0 : (passed / total) * 100;
  final slopeScore = (((sma200SlopePct ?? 0) + 2) / 6 * 100).clamp(0.0, 100.0);
  final stackScore = ((maStackSpreadPct ?? 0) / 20 * 100).clamp(0.0, 100.0);
  final closeSmaScore =
      (((closeToSma50Pct ?? -10) + 5) / 20 * 100).clamp(0.0, 100.0) * 0.45 +
      (((closeToSma200Pct ?? -20) + 10) / 40 * 100).clamp(0.0, 100.0) * 0.55;
  final highPositionScore = (high52Position ?? 0).clamp(0.0, 100.0);
  final drawdownScore = high52DrawdownPct == null
      ? 0.0
      : ((high52DrawdownPct + 35) / 35 * 100).clamp(0.0, 100.0);
  final lowAdvanceScore = ((low52AdvancePct ?? 0) / 80 * 100).clamp(0.0, 100.0);
  final rsDistanceScore = (((rsDistancePct ?? -5) + 5) / 20 * 100).clamp(
    0.0,
    100.0,
  );
  final rsSlopeScore = (((rsSlope ?? 0) + 2) / 4 * 100).clamp(0.0, 100.0);
  final rsScore = (rsDistanceScore * 0.65) + (rsSlopeScore * 0.35);
  final rangeScore =
      (highPositionScore * 0.45) +
      (drawdownScore * 0.25) +
      (lowAdvanceScore * 0.30);
  return {
    'trendTemplateStage2ConditionScore': conditionScore * 0.35,
    'trendTemplateStage2Sma200SlopeScore': slopeScore * 0.15,
    'trendTemplateStage2MaStackScore': stackScore * 0.10,
    'trendTemplateStage2CloseMaScore': closeSmaScore * 0.10,
    'trendTemplateStage2RangeScore': rangeScore * 0.15,
    'trendTemplateStage2RsScore': rsScore * 0.15,
  };
}

Map<String, double> _trendTemplateStage2FailureRiskComponents({
  required int passed,
  required int total,
  required double? sma200SlopePct,
  required double? closeToSma50Pct,
  required double? closeToSma200Pct,
  required double? high52DrawdownPct,
  required double? lowPlus30MarginPct,
  required double? high75MarginPct,
  required double? rsDistancePct,
  required double? rsSlope,
}) {
  final conditionRisk = total == 0 ? 30.0 : (1.0 - (passed / total)) * 30.0;
  final slopeRisk = (-(sma200SlopePct ?? 0.0) / 3.0).clamp(0.0, 1.0) * 12.0;
  final closeSma50Risk =
      (-(closeToSma50Pct ?? 0.0) / 8.0).clamp(0.0, 1.0) * 12.0;
  final closeSma200Risk =
      (-(closeToSma200Pct ?? 0.0) / 15.0).clamp(0.0, 1.0) * 10.0;
  final drawdownRisk =
      (((-(high52DrawdownPct ?? 0.0)) - 15.0) / 25.0).clamp(0.0, 1.0) * 10.0;
  final lowPlusRisk =
      (-(lowPlus30MarginPct ?? 0.0) / 20.0).clamp(0.0, 1.0) * 8.0;
  final high75Risk = (-(high75MarginPct ?? 0.0) / 15.0).clamp(0.0, 1.0) * 8.0;
  final rsDistanceRisk = (-(rsDistancePct ?? 0.0) / 10.0).clamp(0.0, 1.0) * 6.0;
  final rsSlopeRisk = (-(rsSlope ?? 0.0) / 2.0).clamp(0.0, 1.0) * 4.0;
  return {
    'trendTemplateFailureConditionRisk': conditionRisk,
    'trendTemplateFailureSma200SlopeRisk': slopeRisk,
    'trendTemplateFailureCloseSma50Risk': closeSma50Risk,
    'trendTemplateFailureCloseSma200Risk': closeSma200Risk,
    'trendTemplateFailureHigh52DrawdownRisk': drawdownRisk,
    'trendTemplateFailureLowPlus30Risk': lowPlusRisk,
    'trendTemplateFailureHigh75Risk': high75Risk,
    'trendTemplateFailureRsDistanceRisk': rsDistanceRisk,
    'trendTemplateFailureRsSlopeRisk': rsSlopeRisk,
  };
}

double _trendTemplateWeightedScore(Map<String, double> components) {
  return components.values.fold(0.0, (sum, value) => sum + value);
}

double _trendTemplateFlatScore(Map<String, double> components) {
  return _trendTemplateWeightedScore(components).clamp(0.0, 100.0);
}

bool _hasFiniteTrendTemplateBars(List<MarketChartBar> bars) {
  return bars.every(
    (bar) =>
        bar.open.isFinite &&
        bar.open > 0 &&
        bar.high.isFinite &&
        bar.high > 0 &&
        bar.low.isFinite &&
        bar.low > 0 &&
        bar.close.isFinite &&
        bar.close > 0,
  );
}

bool _hasFiniteBenchmarkCloses(List<MarketChartBar> bars) {
  return _hasFinitePositiveCloses(bars);
}

bool _hasFinitePositiveCloses(List<MarketChartBar> bars) {
  return bars.every((bar) => bar.close.isFinite && bar.close > 0);
}

IndicatorStatus _squeezeMomentum(List<MarketChartBar> bars) {
  const family = IndicatorFamily.squeezeMomentum;
  if (bars.length < 39) {
    return indicatorUnavailable(family, '차트 데이터 부족: 39개 필요');
  }
  if (!_hasFiniteSqueezeBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final squeeze = _lazyBearSqueezeSnapshot(bars);
  final compressionRatio = squeeze.keltnerWidth == 0
      ? 0.0
      : squeeze.bollingerWidth / squeeze.keltnerWidth;
  final compressionPercent = (1 - compressionRatio) * 100;
  final momentumDelta = squeeze.momentum - squeeze.previousMomentum;
  final previousMomentumDelta = _previousSqueezeMomentumDelta(bars);
  final momentumAcceleration = previousMomentumDelta == null
      ? null
      : momentumDelta - previousMomentumDelta;
  final momentumPhase = _squeezeMomentumPhase(
    squeeze.momentum,
    squeeze.previousMomentum,
  );
  final squeezeOnBars = _squeezeOnBars(bars);
  final releaseBars = _squeezeReleaseBars(
    bars,
    squeezeOn: squeeze.squeezeOn,
    squeezeOff: squeeze.squeezeOff,
  );
  final zeroCross = _squeezeZeroCross(
    previous: squeeze.previousMomentum,
    current: squeeze.momentum,
  );
  final compressionDepth = _squeezeCompressionDepth(compressionRatio);
  final fireDirection = _squeezeFireDirection(
    releaseBars: releaseBars,
    momentum: squeeze.momentum,
    momentumDelta: momentumDelta,
  );
  final fireScore = _squeezeFireScore(
    releaseBars: releaseBars,
    momentumPhase: momentumPhase,
    fireDirection: fireDirection,
    zeroCross: zeroCross,
  );
  final priceProfile = _squeezePriceProfile(
    bars: bars,
    squeeze: squeeze,
    fireDirection: fireDirection,
    releaseBars: releaseBars,
  );
  final setupQualityComponents = _squeezeSetupQualityComponents(
    compressionPercent: compressionPercent,
    compressionDepth: compressionDepth,
    squeezeOnBars: squeezeOnBars,
    squeezeOn: squeeze.squeezeOn,
    fireScore: fireScore,
    momentumPhase: momentumPhase,
    momentumDelta: momentumDelta,
    momentumAcceleration: momentumAcceleration,
  );
  final setupQualityScore = _squeezeSetupQualityScore(
    compressionPercent: compressionPercent,
    compressionDepth: compressionDepth,
    squeezeOnBars: squeezeOnBars,
    squeezeOn: squeeze.squeezeOn,
    fireScore: fireScore,
    momentumPhase: momentumPhase,
    momentumDelta: momentumDelta,
    momentumAcceleration: momentumAcceleration,
  );
  final failureRiskScore = _squeezeFailureRiskScore(
    compressionDepth: compressionDepth,
    squeezeOnBars: squeezeOnBars,
    releaseBars: releaseBars,
    squeezeOn: squeeze.squeezeOn,
    fireScore: fireScore,
    fireDirection: fireDirection,
    momentum: squeeze.momentum,
    momentumDelta: momentumDelta,
    momentumAcceleration: momentumAcceleration,
    zeroCross: zeroCross,
  );
  final failureRiskComponents = _squeezeFailureRiskComponents(
    compressionDepth: compressionDepth,
    squeezeOnBars: squeezeOnBars,
    releaseBars: releaseBars,
    squeezeOn: squeeze.squeezeOn,
    fireScore: fireScore,
    fireDirection: fireDirection,
    momentum: squeeze.momentum,
    momentumDelta: momentumDelta,
    momentumAcceleration: momentumAcceleration,
    zeroCross: zeroCross,
  );
  final state = squeeze.momentum >= 0
      ? squeeze.momentum > squeeze.previousMomentum
            ? (squeeze.squeezeOn
                  ? IndicatorSignalState.healthy
                  : IndicatorSignalState.buy)
            : IndicatorSignalState.neutral
      : squeeze.momentum < squeeze.previousMomentum
      ? IndicatorSignalState.danger
      : IndicatorSignalState.caution;
  final squeezeLabel = squeeze.squeezeOn
      ? 'Squeeze On'
      : squeeze.squeezeOff
      ? 'Squeeze Off'
      : 'No Squeeze';
  final phaseLabel = _squeezeMomentumPhaseLabel(momentumPhase);
  return indicatorAvailable(
    family,
    state,
    value: squeeze.momentum,
    metrics: {
      'momentum': squeeze.momentum,
      'previousMomentum': squeeze.previousMomentum,
      'bbUpper': squeeze.bbUpper,
      'bbLower': squeeze.bbLower,
      'kcUpper': squeeze.kcUpper,
      'kcLower': squeeze.kcLower,
      'bollingerWidth': squeeze.bollingerWidth,
      'keltnerWidth': squeeze.keltnerWidth,
      'squeezeCompressionRatio': compressionRatio,
      'squeezeCompressionPercent': compressionPercent,
      'squeezeCompressionDepth': compressionDepth,
      'squeezeOnBars': squeezeOnBars,
      'squeezeReleaseBars': releaseBars,
      'squeezeFireDirection': fireDirection,
      'squeezeFireScore': fireScore,
      'squeezeSetupQualityScore': setupQualityScore,
      ...setupQualityComponents,
      'squeezeFailureRiskScore': failureRiskScore,
      ...failureRiskComponents,
      'momentumDelta': momentumDelta,
      'previousMomentumDelta': ?previousMomentumDelta,
      'momentumAcceleration': ?momentumAcceleration,
      'momentumPhase': momentumPhase,
      'momentumZeroCross': zeroCross,
      'squeezeClose': priceProfile.close,
      'squeezePreviousClose': priceProfile.previousClose,
      'squeezeCloseChangePct': priceProfile.closeChangePct,
      'squeezeBasis': priceProfile.basis,
      'squeezeBasisDistancePct': priceProfile.basisDistancePct,
      'squeezePriceRangeHigh20': priceProfile.rangeHigh20,
      'squeezePriceRangeLow20': priceProfile.rangeLow20,
      'squeezePricePosition20Pct': priceProfile.rangePosition20Pct,
      'squeezeUpperBreakPct': priceProfile.upperBreakPct,
      'squeezeLowerBreakPct': priceProfile.lowerBreakPct,
      'squeezePriceDirection': priceProfile.priceDirection,
      'squeezePriceAlignment': priceProfile.priceAlignment,
      'squeezeFollowThroughScore': priceProfile.followThroughScore,
      'squeezeFollowThroughChangeScore': priceProfile.changeScore,
      'squeezeFollowThroughBasisScore': priceProfile.basisScore,
      'squeezeFollowThroughRangeScore': priceProfile.rangeScore,
      'squeezeFollowThroughBandScore': priceProfile.bandScore,
      'squeezeFollowThroughTimingScore': priceProfile.timingScore,
      'squeezeFollowThroughAlignmentScore': priceProfile.alignmentScore,
      'squeezeFollowThroughFireScore': priceProfile.fireScore,
      'squeezeOn': squeeze.squeezeOn ? 1 : 0,
      'squeezeOff': squeeze.squeezeOff ? 1 : 0,
      'noSqueeze': squeeze.noSqueeze ? 1 : 0,
    },
    reason:
        '$squeezeLabel / $phaseLabel / 모멘텀 ${squeeze.momentum.toStringAsFixed(2)} / 압축비 ${compressionRatio.toStringAsFixed(2)}x',
  );
}

bool _hasFiniteSqueezeBars(List<MarketChartBar> bars) {
  return bars.every(
    (bar) =>
        bar.open.isFinite &&
        bar.high.isFinite &&
        bar.low.isFinite &&
        bar.close.isFinite &&
        bar.high >= bar.low,
  );
}

final class _SqueezePriceProfile {
  const _SqueezePriceProfile({
    required this.close,
    required this.previousClose,
    required this.closeChangePct,
    required this.basis,
    required this.basisDistancePct,
    required this.rangeHigh20,
    required this.rangeLow20,
    required this.rangePosition20Pct,
    required this.upperBreakPct,
    required this.lowerBreakPct,
    required this.priceDirection,
    required this.priceAlignment,
    required this.followThroughScore,
    required this.changeScore,
    required this.basisScore,
    required this.rangeScore,
    required this.bandScore,
    required this.timingScore,
    required this.alignmentScore,
    required this.fireScore,
  });

  final double close;
  final double previousClose;
  final double closeChangePct;
  final double basis;
  final double basisDistancePct;
  final double rangeHigh20;
  final double rangeLow20;
  final double rangePosition20Pct;
  final double upperBreakPct;
  final double lowerBreakPct;
  final double priceDirection;
  final double priceAlignment;
  final double followThroughScore;
  final double changeScore;
  final double basisScore;
  final double rangeScore;
  final double bandScore;
  final double timingScore;
  final double alignmentScore;
  final double fireScore;
}

_SqueezePriceProfile _squeezePriceProfile({
  required List<MarketChartBar> bars,
  required _SqueezeSnapshot squeeze,
  required double fireDirection,
  required double releaseBars,
}) {
  final latest = bars.last;
  final previous = bars[bars.length - 2];
  final closeChangePct = previous.close == 0
      ? 0.0
      : ((latest.close / previous.close) - 1) * 100;
  final basis = average(_windowCloses(bars, bars.length - 1, 20));
  final basisDistancePct = basis == 0
      ? 0.0
      : ((latest.close / basis) - 1) * 100;
  final rangeHigh20 = _highestHigh(bars, bars.length - 1, 20);
  final rangeLow20 = _lowestLow(bars, bars.length - 1, 20);
  final rangeWidth = rangeHigh20 - rangeLow20;
  final rangePosition20Pct = rangeWidth == 0
      ? 50.0
      : ((latest.close - rangeLow20) / rangeWidth * 100).clamp(0.0, 100.0);
  final upperBreakPct = squeeze.bbUpper == 0
      ? 0.0
      : ((latest.close / squeeze.bbUpper) - 1) * 100;
  final lowerBreakPct = squeeze.bbLower == 0
      ? 0.0
      : ((latest.close / squeeze.bbLower) - 1) * 100;
  final priceDirection = closeChangePct > 0
      ? 1.0
      : closeChangePct < 0
      ? -1.0
      : 0.0;
  final releaseDirection = releaseBars > 0 ? fireDirection : 0.0;
  final priceAlignment = releaseDirection != 0 && priceDirection != 0
      ? priceDirection == releaseDirection
            ? 1.0
            : -1.0
      : 0.0;
  final followThroughComponents = _squeezeFollowThroughComponents(
    releaseDirection: releaseDirection,
    releaseBars: releaseBars,
    fireDirection: fireDirection,
    closeChangePct: closeChangePct,
    basisDistancePct: basisDistancePct,
    rangePosition20Pct: rangePosition20Pct,
    upperBreakPct: upperBreakPct,
    lowerBreakPct: lowerBreakPct,
    priceAlignment: priceAlignment,
  );
  final followThroughScore = _squeezeFollowThroughScore(
    releaseDirection: releaseDirection,
    releaseBars: releaseBars,
    fireDirection: fireDirection,
    closeChangePct: closeChangePct,
    basisDistancePct: basisDistancePct,
    rangePosition20Pct: rangePosition20Pct,
    upperBreakPct: upperBreakPct,
    lowerBreakPct: lowerBreakPct,
    priceAlignment: priceAlignment,
  );
  return _SqueezePriceProfile(
    close: latest.close,
    previousClose: previous.close,
    closeChangePct: closeChangePct,
    basis: basis,
    basisDistancePct: basisDistancePct,
    rangeHigh20: rangeHigh20,
    rangeLow20: rangeLow20,
    rangePosition20Pct: rangePosition20Pct,
    upperBreakPct: upperBreakPct,
    lowerBreakPct: lowerBreakPct,
    priceDirection: priceDirection,
    priceAlignment: priceAlignment,
    followThroughScore: followThroughScore,
    changeScore: followThroughComponents['squeezeFollowThroughChangeScore']!,
    basisScore: followThroughComponents['squeezeFollowThroughBasisScore']!,
    rangeScore: followThroughComponents['squeezeFollowThroughRangeScore']!,
    bandScore: followThroughComponents['squeezeFollowThroughBandScore']!,
    timingScore: followThroughComponents['squeezeFollowThroughTimingScore']!,
    alignmentScore:
        followThroughComponents['squeezeFollowThroughAlignmentScore']!,
    fireScore: followThroughComponents['squeezeFollowThroughFireScore']!,
  );
}

double _squeezeFollowThroughScore({
  required double releaseDirection,
  required double releaseBars,
  required double fireDirection,
  required double closeChangePct,
  required double basisDistancePct,
  required double rangePosition20Pct,
  required double upperBreakPct,
  required double lowerBreakPct,
  required double priceAlignment,
}) {
  final components = _squeezeFollowThroughComponents(
    releaseDirection: releaseDirection,
    releaseBars: releaseBars,
    fireDirection: fireDirection,
    closeChangePct: closeChangePct,
    basisDistancePct: basisDistancePct,
    rangePosition20Pct: rangePosition20Pct,
    upperBreakPct: upperBreakPct,
    lowerBreakPct: lowerBreakPct,
    priceAlignment: priceAlignment,
  );
  return (components['squeezeFollowThroughChangeScore']! * 0.18) +
      (components['squeezeFollowThroughBasisScore']! * 0.16) +
      (components['squeezeFollowThroughRangeScore']! * 0.18) +
      (components['squeezeFollowThroughBandScore']! * 0.18) +
      (components['squeezeFollowThroughTimingScore']! * 0.12) +
      (components['squeezeFollowThroughAlignmentScore']! * 0.12) +
      (components['squeezeFollowThroughFireScore']! * 0.06);
}

Map<String, double> _squeezeFollowThroughComponents({
  required double releaseDirection,
  required double releaseBars,
  required double fireDirection,
  required double closeChangePct,
  required double basisDistancePct,
  required double rangePosition20Pct,
  required double upperBreakPct,
  required double lowerBreakPct,
  required double priceAlignment,
}) {
  if (releaseBars <= 0 || releaseDirection == 0) {
    return const {
      'squeezeFollowThroughChangeScore': 0.0,
      'squeezeFollowThroughBasisScore': 0.0,
      'squeezeFollowThroughRangeScore': 0.0,
      'squeezeFollowThroughBandScore': 0.0,
      'squeezeFollowThroughTimingScore': 0.0,
      'squeezeFollowThroughAlignmentScore': 0.0,
      'squeezeFollowThroughFireScore': 0.0,
    };
  }
  final directionalChange = closeChangePct * releaseDirection;
  final changeScore = ((directionalChange + 0.25) / 2.25 * 100).clamp(
    0.0,
    100.0,
  );
  final basisScore = ((basisDistancePct * releaseDirection + 1.0) / 3.0 * 100)
      .clamp(0.0, 100.0);
  final rangeScore = releaseDirection > 0
      ? ((rangePosition20Pct - 50.0) / 35.0 * 100).clamp(0.0, 100.0)
      : ((50.0 - rangePosition20Pct) / 35.0 * 100).clamp(0.0, 100.0);
  final bandMargin = releaseDirection > 0 ? upperBreakPct : -lowerBreakPct;
  final bandScore = ((bandMargin + 1.0) / 2.0 * 100).clamp(0.0, 100.0);
  final timingScore = releaseBars <= 0
      ? 35.0
      : releaseBars <= 3
      ? 100.0
      : releaseBars <= 5
      ? 70.0
      : 30.0;
  final alignmentScore = priceAlignment > 0
      ? 100.0
      : priceAlignment < 0
      ? 0.0
      : 45.0;
  final fireScore = fireDirection == releaseDirection ? 100.0 : 45.0;
  return {
    'squeezeFollowThroughChangeScore': changeScore,
    'squeezeFollowThroughBasisScore': basisScore,
    'squeezeFollowThroughRangeScore': rangeScore,
    'squeezeFollowThroughBandScore': bandScore,
    'squeezeFollowThroughTimingScore': timingScore,
    'squeezeFollowThroughAlignmentScore': alignmentScore,
    'squeezeFollowThroughFireScore': fireScore,
  };
}

double? _previousSqueezeMomentumDelta(List<MarketChartBar> bars) {
  final latestIndex = bars.length - 1;
  if (latestIndex < 40) return null;
  final previous = _lazyBearMomentumAt(bars, latestIndex - 1, 20);
  final beforePrevious = _lazyBearMomentumAt(bars, latestIndex - 2, 20);
  return previous - beforePrevious;
}

double _squeezeMomentumPhase(double momentum, double previousMomentum) {
  if (momentum == 0) return 0;
  if (momentum > 0 && momentum >= previousMomentum) return 2;
  if (momentum > 0) return 1;
  if (momentum < previousMomentum) return -2;
  return -1;
}

double _squeezeZeroCross({required double previous, required double current}) {
  if (previous <= 0 && current > 0) return 1;
  if (previous >= 0 && current < 0) return -1;
  return 0;
}

double _squeezeCompressionDepth(double compressionRatio) {
  if (compressionRatio < 0.50) return 3;
  if (compressionRatio < 0.75) return 2;
  if (compressionRatio < 1.00) return 1;
  return 0;
}

double _squeezeFireDirection({
  required double releaseBars,
  required double momentum,
  required double momentumDelta,
}) {
  if (releaseBars <= 0) return 0;
  if (momentum > 0 && momentumDelta > 0) return 1;
  if (momentum < 0 && momentumDelta < 0) return -1;
  return 0;
}

double _squeezeFireScore({
  required double releaseBars,
  required double momentumPhase,
  required double fireDirection,
  required double zeroCross,
}) {
  if (releaseBars <= 0 || releaseBars > 5 || fireDirection == 0) return 0;
  final timingScore = releaseBars <= 3 ? 30 : 10;
  final phaseScore = momentumPhase == 2 || momentumPhase == -2 ? 45 : 25;
  final crossScore =
      (fireDirection > 0 && zeroCross > 0) ||
          (fireDirection < 0 && zeroCross < 0)
      ? 25
      : 10;
  return (timingScore + phaseScore + crossScore).toDouble();
}

double _squeezeSetupQualityScore({
  required double compressionPercent,
  required double compressionDepth,
  required double squeezeOnBars,
  required bool squeezeOn,
  required double fireScore,
  required double momentumPhase,
  required double momentumDelta,
  required double? momentumAcceleration,
}) {
  final components = _squeezeSetupQualityComponents(
    compressionPercent: compressionPercent,
    compressionDepth: compressionDepth,
    squeezeOnBars: squeezeOnBars,
    squeezeOn: squeezeOn,
    fireScore: fireScore,
    momentumPhase: momentumPhase,
    momentumDelta: momentumDelta,
    momentumAcceleration: momentumAcceleration,
  );
  return components.values
      .fold(0.0, (sum, value) => sum + value)
      .clamp(0.0, 100.0);
}

Map<String, double> _squeezeSetupQualityComponents({
  required double compressionPercent,
  required double compressionDepth,
  required double squeezeOnBars,
  required bool squeezeOn,
  required double fireScore,
  required double momentumPhase,
  required double momentumDelta,
  required double? momentumAcceleration,
}) {
  final compressionScore = (compressionPercent.clamp(0.0, 50.0) / 50.0) * 30.0;
  final depthScore = (compressionDepth / 3.0).clamp(0.0, 1.0) * 20.0;
  final durationScore = (squeezeOnBars / 8.0).clamp(0.0, 1.0) * 20.0;
  final hasDirectionalMomentum = momentumDelta != 0;
  final phaseScore = !hasDirectionalMomentum
      ? 0.0
      : momentumPhase == 2 || momentumPhase == -2
      ? 15.0
      : 8.0;
  final accelerationScore = momentumAcceleration == null
      ? 5.0
      : _sameNonZeroSign(momentumAcceleration, momentumDelta)
      ? 10.0
      : 0.0;
  final stateScore = squeezeOn
      ? hasDirectionalMomentum
            ? 5.0
            : 0.0
      : fireScore * 0.05;
  return {
    'squeezeSetupCompressionScore': compressionScore,
    'squeezeSetupDepthScore': depthScore,
    'squeezeSetupDurationScore': durationScore,
    'squeezeSetupPhaseScore': phaseScore,
    'squeezeSetupAccelerationScore': accelerationScore,
    'squeezeSetupStateScore': stateScore,
  };
}

double _squeezeFailureRiskScore({
  required double compressionDepth,
  required double squeezeOnBars,
  required double releaseBars,
  required bool squeezeOn,
  required double fireScore,
  required double fireDirection,
  required double momentum,
  required double momentumDelta,
  required double? momentumAcceleration,
  required double zeroCross,
}) {
  final components = _squeezeFailureRiskComponents(
    compressionDepth: compressionDepth,
    squeezeOnBars: squeezeOnBars,
    releaseBars: releaseBars,
    squeezeOn: squeezeOn,
    fireScore: fireScore,
    fireDirection: fireDirection,
    momentum: momentum,
    momentumDelta: momentumDelta,
    momentumAcceleration: momentumAcceleration,
    zeroCross: zeroCross,
  );
  return components.values
      .fold(0.0, (sum, value) => sum + value)
      .clamp(0.0, 100.0);
}

Map<String, double> _squeezeFailureRiskComponents({
  required double compressionDepth,
  required double squeezeOnBars,
  required double releaseBars,
  required bool squeezeOn,
  required double fireScore,
  required double fireDirection,
  required double momentum,
  required double momentumDelta,
  required double? momentumAcceleration,
  required double zeroCross,
}) {
  final shallowCompressionRisk =
      (1.0 - (compressionDepth / 3.0).clamp(0.0, 1.0)) * 25.0;
  final staleCompressionRisk = squeezeOnBars > 8
      ? ((squeezeOnBars - 8.0) / 8.0).clamp(0.0, 1.0) * 20.0
      : squeezeOnBars > 0
      ? 8.0
      : 0.0;
  final releaseRisk = releaseBars > 0
      ? ((100.0 - fireScore) / 100.0) * 25.0
      : squeezeOn
      ? 10.0
      : 12.0;
  final momentumRisk = fireDirection == 0 && releaseBars > 0
      ? 15.0
      : _sameNonZeroSign(momentumDelta, momentum)
      ? 0.0
      : 10.0;
  final accelerationRisk = momentumAcceleration == null
      ? 5.0
      : _sameNonZeroSign(momentumAcceleration, momentumDelta)
      ? 0.0
      : 10.0;
  final zeroCrossRisk = zeroCross == 0 && releaseBars > 0 ? 5.0 : 0.0;
  return {
    'squeezeFailureShallowCompressionRisk': shallowCompressionRisk,
    'squeezeFailureStaleCompressionRisk': staleCompressionRisk,
    'squeezeFailureReleaseRisk': releaseRisk,
    'squeezeFailureMomentumRisk': momentumRisk,
    'squeezeFailureAccelerationRisk': accelerationRisk,
    'squeezeFailureZeroCrossRisk': zeroCrossRisk,
  };
}

bool _sameNonZeroSign(double left, double right) {
  return left != 0 && right != 0 && left.sign == right.sign;
}

String _squeezeMomentumPhaseLabel(double phase) {
  return switch (phase.toInt()) {
    2 => '밝은 양봉',
    1 => '어두운 양봉',
    -2 => '밝은 음봉',
    -1 => '어두운 음봉',
    _ => '색상 없음',
  };
}

double _squeezeOnBars(List<MarketChartBar> bars) {
  var count = 0;
  for (var index = bars.length - 1; index >= 38; index -= 1) {
    final snapshot = _lazyBearSqueezeSnapshotAt(bars, index);
    if (!snapshot.squeezeOn) break;
    count += 1;
  }
  return count.toDouble();
}

double _squeezeReleaseBars(
  List<MarketChartBar> bars, {
  required bool squeezeOn,
  required bool squeezeOff,
}) {
  if (squeezeOn || !squeezeOff) return 0;
  final latestIndex = bars.length - 1;
  for (var index = latestIndex - 1; index >= 38; index -= 1) {
    final snapshot = _lazyBearSqueezeSnapshotAt(bars, index);
    if (snapshot.squeezeOn) return (latestIndex - index).toDouble();
  }
  return 0;
}

_SqueezeSnapshot _lazyBearSqueezeSnapshot(List<MarketChartBar> bars) {
  return _lazyBearSqueezeSnapshotAt(bars, bars.length - 1);
}

_SqueezeSnapshot _lazyBearSqueezeSnapshotAt(
  List<MarketChartBar> bars,
  int latestIndex,
) {
  const length = 20;
  const mult = 2.0;
  const lengthKC = 20;
  const multKC = 1.5;
  final closes = _windowCloses(bars, latestIndex, length);
  final basis = average(closes);
  final deviation = standardDeviation(closes, basis);
  final bbUpper = basis + deviation * mult;
  final bbLower = basis - deviation * mult;
  final kcMiddle = average(_windowCloses(bars, latestIndex, lengthKC));
  final rangeAverage = average([
    for (
      var index = latestIndex - lengthKC + 1;
      index <= latestIndex;
      index += 1
    )
      _trueRangeAt(bars, index),
  ]);
  final kcUpper = kcMiddle + rangeAverage * multKC;
  final kcLower = kcMiddle - rangeAverage * multKC;
  final squeezeOn = bbLower > kcLower && bbUpper < kcUpper;
  final squeezeOff = bbLower < kcLower && bbUpper > kcUpper;
  return _SqueezeSnapshot(
    momentum: _lazyBearMomentumAt(bars, latestIndex, lengthKC),
    previousMomentum: latestIndex < (lengthKC * 2) - 1
        ? 0
        : _lazyBearMomentumAt(bars, latestIndex - 1, lengthKC),
    bbUpper: bbUpper,
    bbLower: bbLower,
    kcUpper: kcUpper,
    kcLower: kcLower,
    squeezeOn: squeezeOn,
    squeezeOff: squeezeOff,
    noSqueeze: !squeezeOn && !squeezeOff,
  );
}

double _lazyBearMomentumAt(
  List<MarketChartBar> bars,
  int endIndex,
  int period,
) {
  final source = <double>[
    for (var index = endIndex - period + 1; index <= endIndex; index += 1)
      bars[index].close -
          average([
            average([
              _highestHigh(bars, index, period),
              _lowestLow(bars, index, period),
            ]),
            average(_windowCloses(bars, index, period)),
          ]),
  ];
  return _linearRegression(source);
}

List<double> _windowCloses(
  List<MarketChartBar> bars,
  int endIndex,
  int period,
) {
  return [
    for (var index = endIndex - period + 1; index <= endIndex; index += 1)
      bars[index].close,
  ];
}

double _highestHigh(List<MarketChartBar> bars, int endIndex, int period) {
  return [
    for (var index = endIndex - period + 1; index <= endIndex; index += 1)
      bars[index].high,
  ].reduce(maxDouble);
}

double _lowestLow(List<MarketChartBar> bars, int endIndex, int period) {
  return [
    for (var index = endIndex - period + 1; index <= endIndex; index += 1)
      bars[index].low,
  ].reduce(minDouble);
}

double _trueRangeAt(List<MarketChartBar> bars, int index) {
  if (index == 0) return bars[index].high - bars[index].low;
  return maxDouble(
    bars[index].high - bars[index].low,
    maxDouble(
      (bars[index].high - bars[index - 1].close).abs(),
      (bars[index].low - bars[index - 1].close).abs(),
    ),
  );
}

double _linearRegression(List<double> values) {
  final xAverage = (values.length - 1) / 2;
  final yAverage = average(values);
  var numerator = 0.0;
  var denominator = 0.0;
  for (var index = 0; index < values.length; index += 1) {
    final xDelta = index - xAverage;
    numerator += xDelta * (values[index] - yAverage);
    denominator += xDelta * xDelta;
  }
  final slope = denominator == 0 ? 0.0 : numerator / denominator;
  final intercept = yAverage - slope * xAverage;
  return intercept + slope * (values.length - 1);
}

final class _SqueezeSnapshot {
  const _SqueezeSnapshot({
    required this.momentum,
    required this.previousMomentum,
    required this.bbUpper,
    required this.bbLower,
    required this.kcUpper,
    required this.kcLower,
    required this.squeezeOn,
    required this.squeezeOff,
    required this.noSqueeze,
  });

  final double momentum;
  final double previousMomentum;
  final double bbUpper;
  final double bbLower;
  final double kcUpper;
  final double kcLower;
  final bool squeezeOn;
  final bool squeezeOff;
  final bool noSqueeze;

  double get bollingerWidth => bbUpper - bbLower;

  double get keltnerWidth => kcUpper - kcLower;
}

IndicatorStatus _overlays(List<MarketChartBar> bars) {
  const family = IndicatorFamily.overlays;
  const donchianPeriod = 20;
  const tetherPeriod = 50;
  if (bars.length < 50) {
    return indicatorUnavailable(family, '차트 데이터 부족: 50개 필요');
  }
  if (!_hasFiniteOverlayBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final donchianRange = _highLowRange(bars, donchianPeriod);
  final tetherRange = _highLowRange(bars, tetherPeriod);
  final donchian = donchianRange.midpoint;
  final tether = tetherRange.midpoint;
  final latest = bars.last.close;
  final previous = bars[bars.length - 2].close;
  final donchianWidth = donchianRange.high - donchianRange.low;
  final tetherWidth = tetherRange.high - tetherRange.low;
  final donchianSignalRange =
      _highLowRangeEndingBefore(bars, donchianPeriod, 1) ?? donchianRange;
  final tetherSignalRange =
      _highLowRangeEndingBefore(bars, tetherPeriod, 1) ?? tetherRange;
  final previousDonchianSignalRange = _highLowRangeEndingBefore(
    bars,
    donchianPeriod,
    2,
  );
  final previousTetherSignalRange = _highLowRangeEndingBefore(
    bars,
    tetherPeriod,
    2,
  );
  final donchianPosition = _rangePositionPercent(latest, donchianSignalRange);
  final tetherPosition = _rangePositionPercent(latest, tetherSignalRange);
  final previousDonchianPosition = previousDonchianSignalRange == null
      ? null
      : _rangePositionPercent(previous, previousDonchianSignalRange);
  final previousTetherPosition = previousTetherSignalRange == null
      ? null
      : _rangePositionPercent(previous, previousTetherSignalRange);
  final donchianDistance = latest - donchian;
  final tetherDistance = latest - tether;
  final donchianBreakout = _rangeBreakout(latest, donchianSignalRange);
  final tetherBreakout = _rangeBreakout(latest, tetherSignalRange);
  final donchianSignalWidth =
      donchianSignalRange.high - donchianSignalRange.low;
  final tetherSignalWidth = tetherSignalRange.high - tetherSignalRange.low;
  final donchianUpperDistance = donchianSignalRange.high - latest;
  final donchianLowerDistance = latest - donchianSignalRange.low;
  final tetherUpperDistance = tetherSignalRange.high - latest;
  final tetherLowerDistance = latest - tetherSignalRange.low;
  final donchianUpperDistancePct = _rangeDistancePercent(
    donchianUpperDistance,
    donchianSignalWidth,
  );
  final donchianLowerDistancePct = _rangeDistancePercent(
    donchianLowerDistance,
    donchianSignalWidth,
  );
  final tetherUpperDistancePct = _rangeDistancePercent(
    tetherUpperDistance,
    tetherSignalWidth,
  );
  final tetherLowerDistancePct = _rangeDistancePercent(
    tetherLowerDistance,
    tetherSignalWidth,
  );
  final donchianPositionDelta =
      donchianPosition == null || previousDonchianPosition == null
      ? null
      : donchianPosition - previousDonchianPosition;
  final tetherPositionDelta =
      tetherPosition == null || previousTetherPosition == null
      ? null
      : tetherPosition - previousTetherPosition;
  final donchianTetherCompression = tetherWidth == 0
      ? null
      : donchianWidth / tetherWidth;
  final overlayQualityScore = _overlayQualityScore(
    donchianPosition: donchianPosition,
    tetherPosition: tetherPosition,
    donchianBreakout: donchianBreakout,
    tetherBreakout: tetherBreakout,
    donchianPositionDelta: donchianPositionDelta,
    tetherPositionDelta: tetherPositionDelta,
    compressionRatio: donchianTetherCompression,
  );
  final overlayQualityComponents = _overlayQualityComponents(
    donchianPosition: donchianPosition,
    tetherPosition: tetherPosition,
    donchianBreakout: donchianBreakout,
    tetherBreakout: tetherBreakout,
    donchianPositionDelta: donchianPositionDelta,
    tetherPositionDelta: tetherPositionDelta,
    compressionRatio: donchianTetherCompression,
  );
  final overlayRangeReversalRiskScore = _overlayRangeReversalRiskScore(
    donchianPosition: donchianPosition,
    tetherPosition: tetherPosition,
    donchianBreakout: donchianBreakout,
    tetherBreakout: tetherBreakout,
    donchianPositionDelta: donchianPositionDelta,
    tetherPositionDelta: tetherPositionDelta,
    donchianUpperDistancePct: donchianUpperDistancePct,
    donchianLowerDistancePct: donchianLowerDistancePct,
    tetherUpperDistancePct: tetherUpperDistancePct,
    tetherLowerDistancePct: tetherLowerDistancePct,
    compressionRatio: donchianTetherCompression,
  );
  final overlayRiskComponents = _overlayRangeReversalRiskComponents(
    donchianPosition: donchianPosition,
    tetherPosition: tetherPosition,
    donchianBreakout: donchianBreakout,
    tetherBreakout: tetherBreakout,
    donchianPositionDelta: donchianPositionDelta,
    tetherPositionDelta: tetherPositionDelta,
    donchianUpperDistancePct: donchianUpperDistancePct,
    donchianLowerDistancePct: donchianLowerDistancePct,
    tetherUpperDistancePct: tetherUpperDistancePct,
    tetherLowerDistancePct: tetherLowerDistancePct,
    compressionRatio: donchianTetherCompression,
  );
  final state = latest >= donchian && latest >= tether
      ? latest > previous
            ? IndicatorSignalState.buy
            : IndicatorSignalState.healthy
      : latest < donchian && latest < tether
      ? IndicatorSignalState.danger
      : IndicatorSignalState.neutral;
  return indicatorAvailable(
    family,
    state,
    value: latest,
    metrics: {
      'close': latest,
      'previousClose': previous,
      'donchianPeriod': donchianPeriod.toDouble(),
      'donchianMidpoint': donchian,
      'donchianHigh': donchianRange.high,
      'donchianLow': donchianRange.low,
      'donchianWidth': donchianWidth,
      'donchianPosition': ?donchianPosition,
      'previousDonchianPosition': ?previousDonchianPosition,
      'donchianPositionDelta': ?donchianPositionDelta,
      'donchianDistance': donchianDistance,
      'donchianUpperDistance': donchianUpperDistance,
      'donchianLowerDistance': donchianLowerDistance,
      'donchianUpperDistancePct': ?donchianUpperDistancePct,
      'donchianLowerDistancePct': ?donchianLowerDistancePct,
      'donchianBreakout': donchianBreakout.toDouble(),
      'tetherPeriod': tetherPeriod.toDouble(),
      'tetherLine': tether,
      'tetherHigh': tetherRange.high,
      'tetherLow': tetherRange.low,
      'tetherWidth': tetherWidth,
      'tetherPosition': ?tetherPosition,
      'previousTetherPosition': ?previousTetherPosition,
      'tetherPositionDelta': ?tetherPositionDelta,
      'tetherDistance': tetherDistance,
      'tetherUpperDistance': tetherUpperDistance,
      'tetherLowerDistance': tetherLowerDistance,
      'tetherUpperDistancePct': ?tetherUpperDistancePct,
      'tetherLowerDistancePct': ?tetherLowerDistancePct,
      'tetherBreakout': tetherBreakout.toDouble(),
      'donchianTetherCompression': ?donchianTetherCompression,
      'overlayQualityScore': overlayQualityScore,
      'overlayPositionScore': overlayQualityComponents.positionScore,
      'overlaySupportScore': overlayQualityComponents.supportScore,
      'overlayBreakoutScore': overlayQualityComponents.breakoutScore,
      'overlayMomentumScore': overlayQualityComponents.momentumScore,
      'overlayCompressionScore': overlayQualityComponents.compressionScore,
      'overlayRangeReversalRiskScore': overlayRangeReversalRiskScore,
      'overlayBoundaryRisk': overlayRiskComponents.boundaryRisk,
      'overlaySupportRisk': overlayRiskComponents.supportRisk,
      'overlayMomentumRisk': overlayRiskComponents.momentumRisk,
      'overlayCompressionRisk': overlayRiskComponents.compressionRisk,
      'overlayBreakoutRisk': overlayRiskComponents.breakoutRisk,
    },
    reason:
        'Tether 50일 ${tether.toStringAsFixed(2)} / Donchian 20일 ${donchian.toStringAsFixed(2)} / Overlay 품질 ${overlayQualityScore.toStringAsFixed(0)}점 / 반전위험 ${overlayRangeReversalRiskScore.toStringAsFixed(0)}점',
  );
}

double? _rangeDistancePercent(double distance, double width) {
  if (width == 0) return null;
  return (distance / width) * 100;
}

double _overlayQualityScore({
  required double? donchianPosition,
  required double? tetherPosition,
  required int donchianBreakout,
  required int tetherBreakout,
  required double? donchianPositionDelta,
  required double? tetherPositionDelta,
  required double? compressionRatio,
}) {
  final components = _overlayQualityComponents(
    donchianPosition: donchianPosition,
    tetherPosition: tetherPosition,
    donchianBreakout: donchianBreakout,
    tetherBreakout: tetherBreakout,
    donchianPositionDelta: donchianPositionDelta,
    tetherPositionDelta: tetherPositionDelta,
    compressionRatio: compressionRatio,
  );
  return (components.positionScore * 0.30) +
      (components.supportScore * 0.25) +
      (components.breakoutScore * 0.20) +
      (components.momentumScore * 0.15) +
      (components.compressionScore * 0.10);
}

({
  double positionScore,
  double supportScore,
  double breakoutScore,
  double momentumScore,
  double compressionScore,
})
_overlayQualityComponents({
  required double? donchianPosition,
  required double? tetherPosition,
  required int donchianBreakout,
  required int tetherBreakout,
  required double? donchianPositionDelta,
  required double? tetherPositionDelta,
  required double? compressionRatio,
}) {
  final positionValues = [donchianPosition, tetherPosition].nonNulls.toList();
  final positionAverage = positionValues.isEmpty
      ? 0.0
      : average(positionValues).clamp(0.0, 100.0);
  final supportScore =
      ((donchianPosition ?? 0) >= 50 ? 50.0 : 0.0) +
      ((tetherPosition ?? 0) >= 50 ? 50.0 : 0.0);
  final breakoutScore = switch ((donchianBreakout, tetherBreakout)) {
    (1, 1) => 100.0,
    (1, _) || (_, 1) => 82.0,
    (-1, -1) => 0.0,
    (-1, _) || (_, -1) => 18.0,
    _ => 55.0,
  };
  final deltaValues = [
    donchianPositionDelta,
    tetherPositionDelta,
  ].nonNulls.toList();
  final deltaAverage = deltaValues.isEmpty ? 0.0 : average(deltaValues);
  final momentumScore = ((deltaAverage + 12) / 24 * 100).clamp(0.0, 100.0);
  final compressionScore = compressionRatio == null
      ? 50.0
      : ((1.25 - compressionRatio) / 0.75 * 100).clamp(0.0, 100.0);
  return (
    positionScore: positionAverage,
    supportScore: supportScore,
    breakoutScore: breakoutScore,
    momentumScore: momentumScore,
    compressionScore: compressionScore,
  );
}

double _overlayRangeReversalRiskScore({
  required double? donchianPosition,
  required double? tetherPosition,
  required int donchianBreakout,
  required int tetherBreakout,
  required double? donchianPositionDelta,
  required double? tetherPositionDelta,
  required double? donchianUpperDistancePct,
  required double? donchianLowerDistancePct,
  required double? tetherUpperDistancePct,
  required double? tetherLowerDistancePct,
  required double? compressionRatio,
}) {
  final components = _overlayRangeReversalRiskComponents(
    donchianPosition: donchianPosition,
    tetherPosition: tetherPosition,
    donchianBreakout: donchianBreakout,
    tetherBreakout: tetherBreakout,
    donchianPositionDelta: donchianPositionDelta,
    tetherPositionDelta: tetherPositionDelta,
    donchianUpperDistancePct: donchianUpperDistancePct,
    donchianLowerDistancePct: donchianLowerDistancePct,
    tetherUpperDistancePct: tetherUpperDistancePct,
    tetherLowerDistancePct: tetherLowerDistancePct,
    compressionRatio: compressionRatio,
  );
  return (components.boundaryRisk +
          components.supportRisk +
          components.momentumRisk +
          components.compressionRisk +
          components.breakoutRisk)
      .clamp(0.0, 100.0);
}

({
  double boundaryRisk,
  double supportRisk,
  double momentumRisk,
  double compressionRisk,
  double breakoutRisk,
})
_overlayRangeReversalRiskComponents({
  required double? donchianPosition,
  required double? tetherPosition,
  required int donchianBreakout,
  required int tetherBreakout,
  required double? donchianPositionDelta,
  required double? tetherPositionDelta,
  required double? donchianUpperDistancePct,
  required double? donchianLowerDistancePct,
  required double? tetherUpperDistancePct,
  required double? tetherLowerDistancePct,
  required double? compressionRatio,
}) {
  final positionValues = [donchianPosition, tetherPosition].nonNulls.toList();
  final averagePosition = positionValues.isEmpty
      ? 50.0
      : average(positionValues);
  final upperBreak = donchianBreakout == 1 || tetherBreakout == 1;
  final lowerBreak = donchianBreakout == -1 || tetherBreakout == -1;
  final direction = upperBreak
      ? 1
      : lowerBreak
      ? -1
      : averagePosition >= 50
      ? 1
      : -1;
  final activeBoundaryDistancePct = direction > 0
      ? _minAbsNullable([donchianUpperDistancePct, tetherUpperDistancePct])
      : _minAbsNullable([donchianLowerDistancePct, tetherLowerDistancePct]);
  final boundaryRisk = activeBoundaryDistancePct == null
      ? 12.0
      : (1.0 - (activeBoundaryDistancePct.clamp(0.0, 30.0) / 30.0)) * 35.0;
  final supportScore =
      ((donchianPosition ?? 0) >= 50 ? 50.0 : 0.0) +
      ((tetherPosition ?? 0) >= 50 ? 50.0 : 0.0);
  final supportRisk = ((100.0 - supportScore) / 100.0) * 15.0;
  final deltaValues = [
    donchianPositionDelta,
    tetherPositionDelta,
  ].nonNulls.toList();
  final deltaAverage = deltaValues.isEmpty ? null : average(deltaValues);
  final momentumRisk = deltaAverage == null
      ? 8.0
      : direction > 0
      ? ((4.0 - deltaAverage) / 16.0 * 20.0).clamp(0.0, 20.0)
      : ((deltaAverage + 4.0) / 16.0 * 20.0).clamp(0.0, 20.0);
  final compressionRisk = compressionRatio == null
      ? 8.0
      : ((1.20 - compressionRatio) / 0.80 * 15.0).clamp(0.0, 15.0);
  final breakoutRisk = switch ((donchianBreakout, tetherBreakout)) {
    (1, 1) || (-1, -1) => 4.0,
    (1, _) || (_, 1) || (-1, _) || (_, -1) => 10.0,
    _ => 8.0,
  };
  return (
    boundaryRisk: boundaryRisk,
    supportRisk: supportRisk,
    momentumRisk: momentumRisk,
    compressionRisk: compressionRisk,
    breakoutRisk: breakoutRisk,
  );
}

double? _minAbsNullable(Iterable<double?> values) {
  double? current;
  for (final value in values) {
    if (value == null || !value.isFinite) continue;
    final candidate = value.abs();
    if (current == null || candidate < current) {
      current = candidate;
    }
  }
  return current;
}

bool _hasFiniteOverlayBars(List<MarketChartBar> bars) {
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

double? _rangePositionPercent(
  double value,
  ({double high, double low, double midpoint}) range,
) {
  final width = range.high - range.low;
  if (width == 0) return null;
  return ((value - range.low) / width) * 100;
}

int _rangeBreakout(
  double value,
  ({double high, double low, double midpoint}) range,
) {
  if (value > range.high) return 1;
  if (value < range.low) return -1;
  return 0;
}

({double high, double low, double midpoint}) _highLowRange(
  List<MarketChartBar> bars,
  int period,
) {
  final window = bars.sublist(bars.length - period);
  final high = window.map((bar) => bar.high).reduce(maxDouble);
  final low = window.map((bar) => bar.low).reduce(minDouble);
  return (high: high, low: low, midpoint: (high + low) / 2);
}

({double high, double low, double midpoint})? _highLowRangeEndingBefore(
  List<MarketChartBar> bars,
  int period,
  int trailingBars,
) {
  final endExclusive = bars.length - trailingBars;
  if (endExclusive < period) return null;
  final window = bars.sublist(endExclusive - period, endExclusive);
  final high = window.map((bar) => bar.high).reduce(maxDouble);
  final low = window.map((bar) => bar.low).reduce(minDouble);
  return (high: high, low: low, midpoint: (high + low) / 2);
}

IndicatorStatus _anchoredVwap(List<MarketChartBar> bars) {
  const family = IndicatorFamily.anchoredVwap;
  if (bars.length < 20) {
    return indicatorUnavailable(family, '차트 데이터 부족: 20개 필요');
  }
  if (!_hasFiniteOhlcvBars(bars, requirePositiveVolume: false)) {
    return indicatorUnavailable(family, '비정상 OHLCV 데이터 포함');
  }
  final lookback = bars.length < 60 ? bars.length : 60;
  final start = bars.length - lookback;
  var anchorIndex = start;
  for (var index = start + 1; index < bars.length; index += 1) {
    if (bars[index].low < bars[anchorIndex].low) anchorIndex = index;
  }
  final anchored = _anchoredVwapSnapshot(bars: bars, anchorIndex: anchorIndex);
  if (anchored == null) {
    return indicatorUnavailable(family, 'VWAP 계산용 거래량 없음');
  }
  final close = bars.last.close;
  final anchorBar = bars[anchorIndex];
  final fairValueState = anchored.distance >= 0 ? 1.0 : -1.0;
  final balanceQuality = _anchoredVwapBalanceQuality(anchored.bandDeviation);
  final extensionRisk = _anchoredVwapExtensionRisk(anchored.bandDeviation);
  final upperBand2 = anchored.vwap + anchored.deviation * 2;
  final lowerBand2 = anchored.vwap - anchored.deviation * 2;
  final upperBand3 = anchored.vwap + anchored.deviation * 3;
  final lowerBand3 = anchored.vwap - anchored.deviation * 3;
  final absoluteBandDeviation = anchored.bandDeviation.abs();
  final bandTier = absoluteBandDeviation >= 3
      ? 3.0
      : absoluteBandDeviation >= 2
      ? 2.0
      : absoluteBandDeviation >= 1
      ? 1.0
      : 0.0;
  final nextBandMultiple = absoluteBandDeviation < 1
      ? 1.0
      : absoluteBandDeviation < 2
      ? 2.0
      : 3.0;
  final bandDirection = anchored.distance >= 0 ? 1.0 : -1.0;
  final nextBandValue =
      anchored.vwap + bandDirection * anchored.deviation * nextBandMultiple;
  final nextBandDistance = close - nextBandValue;
  final nextBandDistancePct = close == 0
      ? 0.0
      : (nextBandDistance / close) * 100;
  final state = anchored.bandDeviation >= 1.5
      ? IndicatorSignalState.caution
      : anchored.bandDeviation >= 0
      ? IndicatorSignalState.healthy
      : anchored.bandDeviation >= -1
      ? IndicatorSignalState.neutral
      : IndicatorSignalState.danger;
  final fairValueLabel = fairValueState > 0 ? '공정가 위' : '공정가 아래';
  final anchorDate = bars[anchorIndex].time.toUtc();
  final anchorDateLabel = anchorDate.toIso8601String().split('T').first;
  final autoPeriodAnchorIndex = _autoAnchoredVwapDailyAnchorIndex(bars);
  final autoPeriod = _anchoredVwapSnapshot(
    bars: bars,
    anchorIndex: autoPeriodAnchorIndex,
  );
  final entry = indicatorEntry(family);

  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: anchored.vwap,
    metrics: {
      'anchoredVwapAnchorIndex': anchorIndex.toDouble(),
      'anchoredVwapAnchorDateEpochMs': anchorDate.millisecondsSinceEpoch
          .toDouble(),
      'anchoredVwap': anchored.vwap,
      'anchoredVwapDistance': anchored.distance,
      'anchoredVwapDistancePct': anchored.distancePct,
      'anchoredVwapBandDeviation': anchored.bandDeviation,
      'anchoredVwapDeviation': anchored.deviation,
      'anchoredVwapClose': close,
      'anchoredVwapAnchorLow': anchorBar.low,
      'anchoredVwapAnchorHigh': anchorBar.high,
      'anchoredVwapAnchorClose': anchorBar.close,
      'anchoredVwapUpperBand1': anchored.upperBand,
      'anchoredVwapLowerBand1': anchored.lowerBand,
      'anchoredVwapUpperBand2': upperBand2,
      'anchoredVwapLowerBand2': lowerBand2,
      'anchoredVwapUpperBand3': upperBand3,
      'anchoredVwapLowerBand3': lowerBand3,
      'anchoredVwapBandTier': bandTier,
      'anchoredVwapNextBandMultiple': nextBandMultiple,
      'anchoredVwapNextBandValue': nextBandValue,
      'anchoredVwapNextBandDistance': nextBandDistance,
      'anchoredVwapNextBandDistancePct': nextBandDistancePct,
      'anchoredVwapFairValueState': fairValueState,
      'anchoredVwapBars': anchored.bars,
      'anchoredVwapTotalVolume': anchored.totalVolume,
      'anchoredVwapBalanceQualityScore': balanceQuality,
      'anchoredVwapExtensionRiskScore': extensionRisk,
      'anchoredVwapAutoPeriodAnchorIndex': autoPeriodAnchorIndex.toDouble(),
      'anchoredVwapAutoPeriod': 1,
      'anchoredVwapAutoPeriodVwap': ?autoPeriod?.vwap,
      'anchoredVwapAutoPeriodDistancePct': ?autoPeriod?.distancePct,
      'anchoredVwapAutoPeriodBandDeviation': ?autoPeriod?.bandDeviation,
      'anchoredVwapAutoPeriodDeviation': ?autoPeriod?.deviation,
      'anchoredVwapAutoPeriodUpperBand1': ?autoPeriod?.upperBand,
      'anchoredVwapAutoPeriodLowerBand1': ?autoPeriod?.lowerBand,
      'anchoredVwapAutoPeriodBars': ?autoPeriod?.bars,
    },
    reason:
        'Anchor $anchorDateLabel / VWAP ${anchored.vwap.toStringAsFixed(2)} / $fairValueLabel ${anchored.distancePct.toStringAsFixed(1)}% / 밴드 ${anchored.bandDeviation.toStringAsFixed(2)}σ',
    detailLines: [
      'Anchor index $anchorIndex ($anchorDateLabel)',
      'VWAP ${anchored.vwap.toStringAsFixed(2)} / 거리 ${anchored.distancePct.toStringAsFixed(2)}%',
      '1σ 밴드 ${anchored.lowerBand.toStringAsFixed(2)} - ${anchored.upperBand.toStringAsFixed(2)} / 상태 $fairValueLabel',
      '2σ 밴드 ${lowerBand2.toStringAsFixed(2)} - ${upperBand2.toStringAsFixed(2)} / 3σ 밴드 ${lowerBand3.toStringAsFixed(2)} - ${upperBand3.toStringAsFixed(2)}',
      '다음 ${nextBandMultiple.toStringAsFixed(0)}σ 밴드 ${nextBandValue.toStringAsFixed(2)} / 거리 ${nextBandDistance.toStringAsFixed(2)}',
      if (autoPeriod != null)
        'TradingView Auto 1D 월간 앵커 VWAP ${autoPeriod.vwap.toStringAsFixed(2)} / 거리 ${autoPeriod.distancePct.toStringAsFixed(2)}%',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'VWAP ${anchored.vwap.toStringAsFixed(2)}',
      confirmationValue:
          '${_compactScore('균형', balanceQuality)} / $fairValueLabel',
      blockerRiskValue:
          '${_compactScore('이탈', extensionRisk)} / ${anchored.bandDeviation.toStringAsFixed(2)}σ',
    ),
  );
}

IndicatorStatus _adxDmi(List<MarketChartBar> bars) {
  const family = IndicatorFamily.adxDmi;
  const period = 14;
  if (bars.length < period * 2) {
    return indicatorUnavailable(family, '차트 데이터 부족: 28개 필요');
  }
  if (!_hasFiniteOhlcBars(bars)) {
    return indicatorUnavailable(family, '비정상 OHLC 데이터 포함');
  }
  final snapshot = _wilderAdxDmi(bars, period: period);
  if (snapshot == null) {
    return indicatorUnavailable(family, 'ADX/DMI 계산 가능 범위 부족');
  }
  final previousSnapshot = bars.length > period * 2
      ? _wilderAdxDmi(bars.sublist(0, bars.length - 1), period: period)
      : null;
  final strengthBucket = _adxStrengthBucket(snapshot.adx);
  final dominance = _adxDominance(snapshot);
  final previousDominance = previousSnapshot == null
      ? 0.0
      : _adxDominance(previousSnapshot);
  final adxSlope = previousSnapshot == null
      ? null
      : snapshot.adx - previousSnapshot.adx;
  final adxRisingState = adxSlope == null
      ? 0.0
      : adxSlope > 1e-9
      ? 1.0
      : adxSlope < -1e-9
      ? -1.0
      : 0.0;
  final diCrossState = previousDominance < 0 && dominance > 0
      ? 1.0
      : previousDominance > 0 && dominance < 0
      ? -1.0
      : 0.0;
  final dominancePersistenceBars = _adxDominancePersistenceBars(
    bars,
    period: period,
    dominance: dominance,
  );
  final qualityScore = _adxTrendQualityScore(
    adx: snapshot.adx,
    dominance: dominance,
  );
  final riskScore = _adxTrendFailureRiskScore(
    adx: snapshot.adx,
    dominance: dominance,
    spread: snapshot.plusDi - snapshot.minusDi,
  );
  final state = snapshot.adx >= 25 && dominance > 0
      ? IndicatorSignalState.buy
      : snapshot.adx >= 25 && dominance < 0
      ? IndicatorSignalState.danger
      : snapshot.adx >= 20
      ? IndicatorSignalState.neutral
      : IndicatorSignalState.caution;
  final strengthLabel = _adxStrengthLabel(strengthBucket);
  final dominanceLabel = dominance > 0
      ? '+DI 우위'
      : dominance < 0
      ? '-DI 우위'
      : '방향 중립';
  final entry = indicatorEntry(family);

  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: snapshot.adx,
    metrics: {
      'adxWilderPeriod': period.toDouble(),
      'adxWilder': snapshot.adx,
      'adxPreviousWilder': ?previousSnapshot?.adx,
      'adxSlope': ?adxSlope,
      'adxRisingState': adxRisingState,
      'plusDiWilder': snapshot.plusDi,
      'minusDiWilder': snapshot.minusDi,
      'adxTrendStrengthBucket': strengthBucket,
      'adxDirectionalDominance': dominance,
      'adxDirectionalSpread': snapshot.plusDi - snapshot.minusDi,
      'adxPreviousDirectionalDominance': previousDominance,
      'adxDiCrossState': diCrossState,
      'adxDominancePersistenceBars': dominancePersistenceBars.toDouble(),
      'adxSmoothedTrueRange': snapshot.smoothedTrueRange,
      'adxSmoothedPlusDm': snapshot.smoothedPlusDm,
      'adxSmoothedMinusDm': snapshot.smoothedMinusDm,
      'adxTrendQualityScore': qualityScore,
      'adxTrendFailureRiskScore': riskScore,
    },
    reason:
        'Wilder ADX(14) ${snapshot.adx.toStringAsFixed(1)} / $strengthLabel / +DI ${snapshot.plusDi.toStringAsFixed(1)} / -DI ${snapshot.minusDi.toStringAsFixed(1)} / $dominanceLabel',
    detailLines: [
      'Wilder smoothing period 14',
      'ADX ${snapshot.adx.toStringAsFixed(2)} / strength $strengthLabel',
      if (adxSlope != null)
        'ADX change ${adxSlope.toStringAsFixed(2)} / DI cross ${diCrossState.toStringAsFixed(0)} / dominance persistence $dominancePersistenceBars bars',
      '+DI ${snapshot.plusDi.toStringAsFixed(2)} / -DI ${snapshot.minusDi.toStringAsFixed(2)} / $dominanceLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'ADX ${snapshot.adx.toStringAsFixed(1)}',
      confirmationValue:
          '${_compactScore('품질', qualityScore)} / $dominanceLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $strengthLabel',
    ),
  );
}

IndicatorStatus _onBalanceVolume(List<MarketChartBar> bars) {
  const family = IndicatorFamily.onBalanceVolume;
  if (bars.length < 20) {
    return indicatorUnavailable(family, '차트 데이터 부족: 20개 필요');
  }
  if (!_hasFiniteOhlcBars(bars) || bars.any((bar) => bar.volume < 0)) {
    return indicatorUnavailable(family, '비정상 OHLCV 데이터 포함');
  }
  if (!bars.any((bar) => bar.volume > 0)) {
    return indicatorUnavailable(family, 'OBV 계산용 거래량 없음');
  }
  final obv = <double>[0];
  for (var index = 1; index < bars.length; index += 1) {
    final previous = bars[index - 1];
    final current = bars[index];
    final volume = current.volume.toDouble();
    final next = current.close > previous.close
        ? obv.last + volume
        : current.close < previous.close
        ? obv.last - volume
        : obv.last;
    obv.add(next);
  }
  final slopeWindow = obv.length < 10 ? obv.length : 10;
  final obvSlope = _linearSlope(obv.sublist(obv.length - slopeWindow));
  final priceSlope = _linearSlope(
    bars.sublist(bars.length - slopeWindow).map((bar) => bar.close).toList(),
  );
  final flowSignal = obvSlope > 0
      ? 1.0
      : obvSlope < 0
      ? -1.0
      : 0.0;
  final confirmation = priceSlope == 0 || obvSlope == 0
      ? 0.0
      : priceSlope.sign == obvSlope.sign
      ? 1.0
      : -1.0;
  final structureWindow = obv.length < 20 ? obv.length : 20;
  final obvWindow = obv.sublist(obv.length - structureWindow);
  final priceWindow = bars
      .sublist(bars.length - structureWindow)
      .map((bar) => bar.close)
      .toList();
  final previousObvWindow = obvWindow.take(obvWindow.length - 1).toList();
  final previousPriceWindow = priceWindow.take(priceWindow.length - 1).toList();
  final obvHigh = obvWindow.reduce(math.max);
  final obvLow = obvWindow.reduce(math.min);
  final previousObvHigh = previousObvWindow.reduce(math.max);
  final previousObvLow = previousObvWindow.reduce(math.min);
  final priceHigh = priceWindow.reduce(math.max);
  final priceLow = priceWindow.reduce(math.min);
  final previousPriceHigh = previousPriceWindow.reduce(math.max);
  final previousPriceLow = previousPriceWindow.reduce(math.min);
  final obvPosition = obvHigh == obvLow
      ? 50.0
      : ((obv.last - obvLow) / (obvHigh - obvLow)) * 100;
  final obvNewHigh = obv.last >= previousObvHigh ? 1.0 : 0.0;
  final obvNewLow = obv.last <= previousObvLow ? 1.0 : 0.0;
  final priceNewHigh = bars.last.close >= previousPriceHigh ? 1.0 : 0.0;
  final priceNewLow = bars.last.close <= previousPriceLow ? 1.0 : 0.0;
  final breakoutConfirmationState = priceNewHigh == 1.0 && obvNewHigh == 1.0
      ? 2.0
      : priceNewLow == 1.0 && obvNewLow == 1.0
      ? -2.0
      : priceNewHigh == 1.0 || priceNewLow == 1.0
      ? 0.0
      : confirmation;
  final divergenceState = priceNewHigh == 1.0 && obvNewHigh == 0.0
      ? -1.0
      : priceNewLow == 1.0 && obvNewLow == 0.0
      ? 1.0
      : 0.0;
  final confirmationQuality = _obvConfirmationQuality(
    flowSignal: flowSignal,
    confirmation: confirmation,
  );
  final divergenceRisk = _obvDivergenceRisk(
    flowSignal: flowSignal,
    confirmation: confirmation,
  );
  final state = confirmation > 0 && flowSignal > 0
      ? IndicatorSignalState.buy
      : confirmation < 0 && flowSignal < 0
      ? IndicatorSignalState.caution
      : confirmation < 0
      ? IndicatorSignalState.neutral
      : flowSignal < 0
      ? IndicatorSignalState.danger
      : IndicatorSignalState.healthy;
  final confirmationLabel = confirmation > 0
      ? '가격 확인'
      : confirmation < 0
      ? '가격 다이버전스'
      : '확인 중립';
  final flowLabel = flowSignal > 0
      ? 'OBV 유입'
      : flowSignal < 0
      ? 'OBV 유출'
      : 'OBV 정체';
  final entry = indicatorEntry(family);

  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: obv.last,
    metrics: {
      'obvCumulativeFlow': obv.last,
      'obvFlowSlope': obvSlope,
      'obvPriceSlope': priceSlope,
      'obvFlowSignal': flowSignal,
      'obvPriceConfirmation': confirmation,
      'obvLookbackBars': slopeWindow.toDouble(),
      'obvLatestVolume': bars.last.volume.toDouble(),
      'obvStructureLookbackBars': structureWindow.toDouble(),
      'obvHigh20': obvHigh,
      'obvLow20': obvLow,
      'obvPreviousHigh20': previousObvHigh,
      'obvPreviousLow20': previousObvLow,
      'obvPosition20Pct': obvPosition,
      'obvPriceHigh20': priceHigh,
      'obvPriceLow20': priceLow,
      'obvPricePreviousHigh20': previousPriceHigh,
      'obvPricePreviousLow20': previousPriceLow,
      'obvNewHigh20': obvNewHigh,
      'obvNewLow20': obvNewLow,
      'obvPriceNewHigh20': priceNewHigh,
      'obvPriceNewLow20': priceNewLow,
      'obvBreakoutConfirmationState': breakoutConfirmationState,
      'obvDivergenceState': divergenceState,
      'obvConfirmationQualityScore': confirmationQuality,
      'obvDivergenceRiskScore': divergenceRisk,
    },
    reason:
        'OBV ${obv.last.toStringAsFixed(0)} / 기울기 ${obvSlope.toStringAsFixed(0)} / $flowLabel / $confirmationLabel / ${_obvBreakoutConfirmationLabel(breakoutConfirmationState)}',
    detailLines: [
      '누적 흐름 ${obv.last.toStringAsFixed(0)}',
      'OBV slope ${obvSlope.toStringAsFixed(2)} / price slope ${priceSlope.toStringAsFixed(2)}',
      '20봉 OBV ${obvLow.toStringAsFixed(0)}-${obvHigh.toStringAsFixed(0)} / 위치 ${obvPosition.toStringAsFixed(1)}%',
      '$flowLabel / $confirmationLabel / ${_obvDivergenceLabel(divergenceState)}',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'OBV ${obv.last.toStringAsFixed(0)}',
      confirmationValue:
          '${_compactScore('확인', confirmationQuality)} / $confirmationLabel',
      blockerRiskValue: '${_compactScore('괴리', divergenceRisk)} / $flowLabel',
    ),
  );
}

IndicatorStatus _volumeProfile(List<MarketChartBar> bars) {
  const family = IndicatorFamily.volumeProfile;
  if (bars.length < 20) {
    return indicatorUnavailable(
      family,
      '일봉 Volume Profile 근사 차트 데이터 부족: 20개 필요',
    );
  }
  if (!_hasFiniteOhlcBars(bars) || bars.any((bar) => bar.volume < 0)) {
    return indicatorUnavailable(family, '비정상 OHLCV 데이터 포함');
  }
  final profileBars = bars.length < 60 ? bars : bars.sublist(bars.length - 60);
  final totalVolume = profileBars.fold<double>(
    0,
    (sum, bar) => sum + bar.volume,
  );
  if (totalVolume <= 0) {
    return indicatorUnavailable(family, '일봉 Volume Profile 근사용 거래량 없음');
  }
  final low = profileBars.map((bar) => bar.low).reduce(minDouble);
  final high = profileBars.map((bar) => bar.high).reduce(maxDouble);
  final range = high - low;
  if (range <= 0) {
    return indicatorUnavailable(family, '일봉 Volume Profile 근사용 가격 범위 없음');
  }
  final binCount = _volumeProfileBinCount(profileBars.length);
  final binSize = range / binCount;
  final bins = List<double>.filled(binCount, 0);
  final upBins = List<double>.filled(binCount, 0);
  final downBins = List<double>.filled(binCount, 0);
  for (final bar in profileBars) {
    _addVolumeProfileRangeVolume(
      bins: bins,
      upBins: upBins,
      downBins: downBins,
      low: low,
      binSize: binSize,
      bar: bar,
    );
  }
  var pocIndex = 0;
  for (var index = 1; index < bins.length; index += 1) {
    if (bins[index] > bins[pocIndex]) pocIndex = index;
  }
  var selectedVolume = bins[pocIndex];
  final selected = <int>{pocIndex};
  var lowerIndex = pocIndex;
  var upperIndex = pocIndex;
  while (selectedVolume / totalVolume < 0.70 &&
      (lowerIndex > 0 || upperIndex < bins.length - 1)) {
    final lowerCandidate = lowerIndex > 0 ? bins[lowerIndex - 1] : -1.0;
    final upperCandidate = upperIndex < bins.length - 1
        ? bins[upperIndex + 1]
        : -1.0;
    if (upperCandidate > lowerCandidate) {
      upperIndex += 1;
      selected.add(upperIndex);
      selectedVolume += bins[upperIndex];
    } else {
      lowerIndex -= 1;
      selected.add(lowerIndex);
      selectedVolume += bins[lowerIndex];
    }
  }
  final sortedIndexes = [
    for (var index = 0; index < bins.length; index += 1) index,
  ]..sort((left, right) => bins[right].compareTo(bins[left]));
  final valueAreaLowIndex = selected.reduce(
    (left, right) => left < right ? left : right,
  );
  final valueAreaHighIndex = selected.reduce(
    (left, right) => left > right ? left : right,
  );
  final poc = _volumeProfileBinMidpoint(low, binSize, pocIndex);
  final valueAreaLow = low + valueAreaLowIndex * binSize;
  final valueAreaHigh = low + (valueAreaHighIndex + 1) * binSize;
  final hvnIndex = sortedIndexes.first;
  final lvnIndex = sortedIndexes.reversed.firstWhere(
    (index) => bins[index] > 0,
    orElse: () => sortedIndexes.last,
  );
  final hvn = _volumeProfileBinMidpoint(low, binSize, hvnIndex);
  final lvn = _volumeProfileBinMidpoint(low, binSize, lvnIndex);
  final close = bars.last.close;
  final pocDistance = close - poc;
  final pocDistancePct = poc == 0 ? 0.0 : (pocDistance / poc) * 100;
  final valueAreaWidth = valueAreaHigh - valueAreaLow;
  final valueAreaWidthPct = close == 0 ? 0.0 : (valueAreaWidth / close) * 100;
  final valueAreaPositionPct = valueAreaWidth == 0
      ? 0.0
      : ((close - valueAreaLow) / valueAreaWidth) * 100;
  final vahDistancePct = close == 0
      ? 0.0
      : ((valueAreaHigh - close) / close) * 100;
  final valDistancePct = close == 0
      ? 0.0
      : ((close - valueAreaLow) / close) * 100;
  final pocVolumePct = bins[pocIndex] / totalVolume * 100;
  final hvnVolumePct = bins[hvnIndex] / totalVolume * 100;
  final lvnVolumePct = bins[lvnIndex] / totalVolume * 100;
  final nodeContrast = lvnVolumePct == 0 ? null : hvnVolumePct / lvnVolumePct;
  final upVolume = upBins.fold<double>(0, (sum, volume) => sum + volume);
  final downVolume = downBins.fold<double>(0, (sum, volume) => sum + volume);
  final deltaVolume = upVolume - downVolume;
  final upVolumePct = upVolume / totalVolume * 100;
  final downVolumePct = downVolume / totalVolume * 100;
  final deltaVolumePct = deltaVolume / totalVolume * 100;
  final pocUpVolumePct = bins[pocIndex] == 0
      ? 0.0
      : upBins[pocIndex] / bins[pocIndex] * 100;
  final pocDownVolumePct = bins[pocIndex] == 0
      ? 0.0
      : downBins[pocIndex] / bins[pocIndex] * 100;
  final pocDeltaVolumePct = pocUpVolumePct - pocDownVolumePct;
  final valueAreaUpVolume = selected.fold<double>(
    0,
    (sum, index) => sum + upBins[index],
  );
  final valueAreaDownVolume = selected.fold<double>(
    0,
    (sum, index) => sum + downBins[index],
  );
  final valueAreaDeltaVolume = valueAreaUpVolume - valueAreaDownVolume;
  final valueAreaUpVolumePct = selectedVolume == 0
      ? 0.0
      : valueAreaUpVolume / selectedVolume * 100;
  final valueAreaDownVolumePct = selectedVolume == 0
      ? 0.0
      : valueAreaDownVolume / selectedVolume * 100;
  final valueAreaDeltaVolumePct = valueAreaUpVolumePct - valueAreaDownVolumePct;
  final dominanceState = deltaVolumePct > 5
      ? 1.0
      : deltaVolumePct < -5
      ? -1.0
      : 0.0;
  final valueAreaState = close > valueAreaHigh
      ? 1.0
      : close < valueAreaLow
      ? -1.0
      : 0.0;
  final positiveBins = bins.where((volume) => volume > 0).length;
  final quality = _volumeProfileApproximationQuality(
    profileBars: profileBars.length,
    binCount: binCount,
    positiveBins: positiveBins,
  );
  final profileRisk = _volumeProfileApproximationRisk(
    quality: quality,
    positiveBins: positiveBins,
    binCount: binCount,
  );
  final state = valueAreaState == 0
      ? IndicatorSignalState.neutral
      : valueAreaState > 0
      ? IndicatorSignalState.healthy
      : IndicatorSignalState.caution;
  final valueAreaLabel = valueAreaState > 0
      ? '가치영역 위'
      : valueAreaState < 0
      ? '가치영역 아래'
      : '가치영역 내부';
  final dominanceLabel = _volumeProfileDominanceLabel(dominanceState);
  final qualityLabel = _volumeProfileQualityLabel(quality);
  final entry = indicatorEntry(family);

  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: poc,
    metrics: {
      'volumeProfileApproximation': 1,
      'volumeProfileRangeAllocation': 1,
      'volumeProfileApproximationQuality': quality,
      'volumeProfilePoc': poc,
      'volumeProfileValueAreaHigh': valueAreaHigh,
      'volumeProfileValueAreaLow': valueAreaLow,
      'volumeProfileHvn': hvn,
      'volumeProfileLvn': lvn,
      'volumeProfileCurrentValueAreaState': valueAreaState,
      'volumeProfileClose': close,
      'volumeProfilePocDistance': pocDistance,
      'volumeProfilePocDistancePct': pocDistancePct,
      'volumeProfileValueAreaWidth': valueAreaWidth,
      'volumeProfileValueAreaWidthPct': valueAreaWidthPct,
      'volumeProfileValueAreaPositionPct': valueAreaPositionPct,
      'volumeProfileVahDistancePct': vahDistancePct,
      'volumeProfileValDistancePct': valDistancePct,
      'volumeProfileTotalVolume': totalVolume,
      'volumeProfileBars': profileBars.length.toDouble(),
      'volumeProfileBins': binCount.toDouble(),
      'volumeProfilePositiveBins': positiveBins.toDouble(),
      'volumeProfilePocVolume': bins[pocIndex],
      'volumeProfilePocVolumePct': pocVolumePct,
      'volumeProfileUpVolume': upVolume,
      'volumeProfileDownVolume': downVolume,
      'volumeProfileDeltaVolume': deltaVolume,
      'volumeProfileUpVolumePct': upVolumePct,
      'volumeProfileDownVolumePct': downVolumePct,
      'volumeProfileDeltaVolumePct': deltaVolumePct,
      'volumeProfileDominanceState': dominanceState,
      'volumeProfilePocUpVolumePct': pocUpVolumePct,
      'volumeProfilePocDownVolumePct': pocDownVolumePct,
      'volumeProfilePocDeltaVolumePct': pocDeltaVolumePct,
      'volumeProfileValueAreaUpVolume': valueAreaUpVolume,
      'volumeProfileValueAreaDownVolume': valueAreaDownVolume,
      'volumeProfileValueAreaDeltaVolume': valueAreaDeltaVolume,
      'volumeProfileValueAreaUpVolumePct': valueAreaUpVolumePct,
      'volumeProfileValueAreaDownVolumePct': valueAreaDownVolumePct,
      'volumeProfileValueAreaDeltaVolumePct': valueAreaDeltaVolumePct,
      'volumeProfileHvnVolumePct': hvnVolumePct,
      'volumeProfileLvnVolumePct': lvnVolumePct,
      'volumeProfileNodeContrast': ?nodeContrast,
      'volumeProfileValueAreaVolumePct': selectedVolume / totalVolume * 100,
      'volumeProfileApproximationRiskScore': profileRisk,
    },
    reason:
        '일봉 Volume Profile 근사 / POC ${poc.toStringAsFixed(2)} / VA ${valueAreaLow.toStringAsFixed(2)}-${valueAreaHigh.toStringAsFixed(2)} / $valueAreaLabel / $dominanceLabel / 근사 품질 $qualityLabel',
    detailLines: [
      '일봉 Volume Profile 근사: 각 일봉 거래량을 고저 범위가 겹치는 가격 bin에 분산 배정',
      'POC ${poc.toStringAsFixed(2)} / VAH ${valueAreaHigh.toStringAsFixed(2)} / VAL ${valueAreaLow.toStringAsFixed(2)}',
      'POC 거리 ${pocDistance.toStringAsFixed(2)} / VA 위치 ${valueAreaPositionPct.toStringAsFixed(1)}% / VA 폭 ${valueAreaWidth.toStringAsFixed(2)}',
      'HVN ${hvn.toStringAsFixed(2)} / LVN ${lvn.toStringAsFixed(2)} / $valueAreaLabel / 품질 $qualityLabel',
      'Up/Down volume ${upVolumePct.toStringAsFixed(1)}% / ${downVolumePct.toStringAsFixed(1)}% / delta ${deltaVolumePct.toStringAsFixed(1)}% / $dominanceLabel',
      'POC 거래량 ${pocVolumePct.toStringAsFixed(1)}% / HVN ${hvnVolumePct.toStringAsFixed(1)}% / LVN ${lvnVolumePct.toStringAsFixed(1)}%',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '근사 POC ${poc.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', quality)} / $qualityLabel',
      blockerRiskValue: '${_compactScore('위험', profileRisk)} / $valueAreaLabel',
    ),
  );
}

int _autoAnchoredVwapDailyAnchorIndex(List<MarketChartBar> bars) {
  final latest = bars.last.time.toUtc();
  var index = bars.length - 1;
  while (index > 0) {
    final previous = bars[index - 1].time.toUtc();
    if (previous.year != latest.year || previous.month != latest.month) break;
    index -= 1;
  }
  return index;
}

({
  double vwap,
  double distance,
  double distancePct,
  double bandDeviation,
  double deviation,
  double upperBand,
  double lowerBand,
  double bars,
  double totalVolume,
})?
_anchoredVwapSnapshot({
  required List<MarketChartBar> bars,
  required int anchorIndex,
}) {
  if (anchorIndex < 0 || anchorIndex >= bars.length) return null;
  final anchoredBars = bars.sublist(anchorIndex);
  final totalVolume = anchoredBars.fold<double>(
    0,
    (sum, bar) => sum + bar.volume,
  );
  if (totalVolume <= 0) return null;
  final vwap =
      anchoredBars.fold<double>(
        0,
        (sum, bar) => sum + _typicalPrice(bar) * bar.volume,
      ) /
      totalVolume;
  final weightedVariance =
      anchoredBars.fold<double>(0, (sum, bar) {
        final delta = _typicalPrice(bar) - vwap;
        return sum + bar.volume * delta * delta;
      }) /
      totalVolume;
  final deviation = weightedVariance <= 0 ? 0.0 : math.sqrt(weightedVariance);
  final distance = bars.last.close - vwap;
  return (
    vwap: vwap,
    distance: distance,
    distancePct: vwap == 0 ? 0.0 : (distance / vwap) * 100,
    bandDeviation: deviation == 0 ? 0.0 : distance / deviation,
    deviation: deviation,
    upperBand: vwap + deviation,
    lowerBand: vwap - deviation,
    bars: anchoredBars.length.toDouble(),
    totalVolume: totalVolume,
  );
}

void _addVolumeProfileRangeVolume({
  required List<double> bins,
  List<double>? upBins,
  List<double>? downBins,
  required double low,
  required double binSize,
  required MarketChartBar bar,
}) {
  void addDirectionalVolume(int index, double volume) {
    bins[index] += volume;
    if (bar.close >= bar.open) {
      upBins?[index] += volume;
    } else {
      downBins?[index] += volume;
    }
  }

  final barLow = bar.low;
  final barHigh = bar.high;
  final barRange = barHigh - barLow;
  if (barRange <= 0) {
    final rawIndex = ((_typicalPrice(bar) - low) / binSize).floor();
    final index = rawIndex.clamp(0, bins.length - 1);
    addDirectionalVolume(index, bar.volume.toDouble());
    return;
  }

  var allocated = 0.0;
  final firstIndex = ((barLow - low) / binSize).floor().clamp(
    0,
    bins.length - 1,
  );
  final lastIndex = ((barHigh - low) / binSize).floor().clamp(
    0,
    bins.length - 1,
  );
  for (var index = firstIndex; index <= lastIndex; index += 1) {
    final binLow = low + index * binSize;
    final binHigh = binLow + binSize;
    final overlapLow = maxDouble(barLow, binLow);
    final overlapHigh = minDouble(barHigh, binHigh);
    final overlap = overlapHigh - overlapLow;
    if (overlap <= 0) continue;
    final volumeShare = bar.volume * (overlap / barRange);
    addDirectionalVolume(index, volumeShare);
    allocated += volumeShare;
  }

  final remainder = bar.volume - allocated;
  if (remainder.abs() > 1e-9) {
    final rawIndex = ((_typicalPrice(bar) - low) / binSize).floor();
    final index = rawIndex.clamp(0, bins.length - 1);
    addDirectionalVolume(index, remainder);
  }
}

bool _hasFiniteOhlcBars(List<MarketChartBar> bars) {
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

bool _hasFiniteOhlcvBars(
  List<MarketChartBar> bars, {
  required bool requirePositiveVolume,
}) {
  return _hasFiniteOhlcBars(bars) &&
      bars.every(
        (bar) => requirePositiveVolume ? bar.volume > 0 : bar.volume >= 0,
      );
}

double _typicalPrice(MarketChartBar bar) {
  return (bar.high + bar.low + bar.close) / 3;
}

_AdxDmiSnapshot? _wilderAdxDmi(
  List<MarketChartBar> bars, {
  required int period,
}) {
  final trueRanges = <double>[];
  final plusDm = <double>[];
  final minusDm = <double>[];
  for (var index = 1; index < bars.length; index += 1) {
    final current = bars[index];
    final previous = bars[index - 1];
    final upMove = current.high - previous.high;
    final downMove = previous.low - current.low;
    trueRanges.add(
      maxDouble(
        current.high - current.low,
        maxDouble(
          (current.high - previous.close).abs(),
          (current.low - previous.close).abs(),
        ),
      ),
    );
    plusDm.add(upMove > downMove && upMove > 0 ? upMove : 0);
    minusDm.add(downMove > upMove && downMove > 0 ? downMove : 0);
  }
  if (trueRanges.length < period * 2 - 1) return null;
  var smoothedTr = trueRanges
      .take(period)
      .fold<double>(0, (sum, value) => sum + value);
  var smoothedPlus = plusDm
      .take(period)
      .fold<double>(0, (sum, value) => sum + value);
  var smoothedMinus = minusDm
      .take(period)
      .fold<double>(0, (sum, value) => sum + value);
  final dxValues = <double>[];

  void addDx() {
    final plusDi = smoothedTr == 0 ? 0.0 : 100 * (smoothedPlus / smoothedTr);
    final minusDi = smoothedTr == 0 ? 0.0 : 100 * (smoothedMinus / smoothedTr);
    final sum = plusDi + minusDi;
    dxValues.add(sum == 0 ? 0.0 : 100 * ((plusDi - minusDi).abs() / sum));
  }

  addDx();
  for (var index = period; index < trueRanges.length; index += 1) {
    smoothedTr = smoothedTr - (smoothedTr / period) + trueRanges[index];
    smoothedPlus = smoothedPlus - (smoothedPlus / period) + plusDm[index];
    smoothedMinus = smoothedMinus - (smoothedMinus / period) + minusDm[index];
    addDx();
  }
  if (dxValues.length < period) return null;
  var adx = average(dxValues.take(period).toList());
  for (final dx in dxValues.skip(period)) {
    adx = ((adx * (period - 1)) + dx) / period;
  }
  final plusDi = smoothedTr == 0 ? 0.0 : 100 * (smoothedPlus / smoothedTr);
  final minusDi = smoothedTr == 0 ? 0.0 : 100 * (smoothedMinus / smoothedTr);
  return _AdxDmiSnapshot(
    adx: adx,
    plusDi: plusDi,
    minusDi: minusDi,
    smoothedTrueRange: smoothedTr,
    smoothedPlusDm: smoothedPlus,
    smoothedMinusDm: smoothedMinus,
  );
}

/// Uses the same Wilder recurrence as the status calculator; warmup remains absent.
List<double?> wilderRsiValuesForChart(List<MarketChartBar> bars) => [
  for (final value in _wilderRsiSeries([
    for (final bar in bars) bar.close,
  ], 14).values)
    value.isFinite ? value : null,
];

_RsiSnapshot _wilderRsiSeries(List<double> closes, int period) {
  final values = List<double>.filled(closes.length, double.nan);
  if (closes.length <= period) {
    return _RsiSnapshot(values: values, averageGain: 0, averageLoss: 0);
  }
  final gains = <double>[];
  final losses = <double>[];
  for (var index = 1; index < closes.length; index += 1) {
    final change = closes[index] - closes[index - 1];
    gains.add(change > 0 ? change : 0);
    losses.add(change < 0 ? -change : 0);
  }
  var averageGain = average(gains.take(period).toList());
  var averageLoss = average(losses.take(period).toList());
  values[period] = _rsiFromAverages(
    averageGain: averageGain,
    averageLoss: averageLoss,
  );
  for (var index = period; index < gains.length; index += 1) {
    averageGain = ((averageGain * (period - 1)) + gains[index]) / period;
    averageLoss = ((averageLoss * (period - 1)) + losses[index]) / period;
    values[index + 1] = _rsiFromAverages(
      averageGain: averageGain,
      averageLoss: averageLoss,
    );
  }
  return _RsiSnapshot(
    values: values,
    averageGain: averageGain,
    averageLoss: averageLoss,
  );
}

double _rsiFromAverages({
  required double averageGain,
  required double averageLoss,
}) {
  if (averageGain == 0 && averageLoss == 0) return 50;
  if (averageLoss == 0) return 100;
  if (averageGain == 0) return 0;
  final rs = averageGain / averageLoss;
  return 100 - (100 / (1 + rs));
}

List<double> _stochRsiSeries({
  required List<double> rsiSeries,
  required int period,
}) {
  return [
    for (var index = 0; index < rsiSeries.length; index += 1)
      if (index < period - 1 || rsiSeries[index].isNaN)
        double.nan
      else
        _stochRsiAt(rsiSeries, index: index, period: period),
  ];
}

double _stochRsiAt(
  List<double> rsiSeries, {
  required int index,
  required int period,
}) {
  final window = rsiSeries
      .sublist(index - period + 1, index + 1)
      .where((value) => value.isFinite && !value.isNaN)
      .toList();
  if (window.length < period) return double.nan;
  final low = window.reduce((left, right) => left < right ? left : right);
  final high = window.reduce((left, right) => left > right ? left : right);
  if (high == low) return 50;
  return ((rsiSeries[index] - low) / (high - low) * 100).clamp(0.0, 100.0);
}

List<double> _smaNullableSeries(List<double> values, int period) {
  return [
    for (var index = 0; index < values.length; index += 1)
      if (index < period - 1)
        double.nan
      else
        _smaNullableAt(values, index: index, period: period),
  ];
}

double _smaNullableAt(
  List<double> values, {
  required int index,
  required int period,
}) {
  final window = values
      .sublist(index - period + 1, index + 1)
      .where((value) => value.isFinite && !value.isNaN)
      .toList();
  if (window.length < period) return double.nan;
  return average(window);
}

_BollingerSnapshot? _bollingerSnapshotAt(
  List<MarketChartBar> bars, {
  required int latestIndex,
  required int period,
  required double multiplier,
}) {
  if (latestIndex < period - 1) return null;
  final closes = _windowCloses(bars, latestIndex, period);
  final basis = average(closes);
  final deviation = standardDeviation(closes, basis);
  final upper = basis + deviation * multiplier;
  final lower = basis - deviation * multiplier;
  final width = upper - lower;
  final close = bars[latestIndex].close;
  final percentB = width == 0 ? 0.5 : (close - lower) / width;
  final bandwidthPct = basis == 0 ? 0.0 : width / basis * 100;
  return _BollingerSnapshot(
    basis: basis,
    upper: upper,
    lower: lower,
    deviation: deviation,
    bandwidthPct: bandwidthPct,
    percentB: percentB,
  );
}

_IchimokuSnapshot? _ichimokuSnapshotAt(
  List<MarketChartBar> bars, {
  required int latestIndex,
  required int conversionPeriod,
  required int basePeriod,
  required int spanBPeriod,
  required int displacement,
}) {
  final visibleIndex = latestIndex - displacement;
  if (visibleIndex < spanBPeriod - 1 || latestIndex < spanBPeriod - 1) {
    return null;
  }
  final conversion = _ichimokuMidpoint(
    bars,
    endIndex: latestIndex,
    period: conversionPeriod,
  );
  final base = _ichimokuMidpoint(
    bars,
    endIndex: latestIndex,
    period: basePeriod,
  );
  final leadingSpanA = (conversion + base) / 2;
  final leadingSpanB = _ichimokuMidpoint(
    bars,
    endIndex: latestIndex,
    period: spanBPeriod,
  );
  final visibleConversion = _ichimokuMidpoint(
    bars,
    endIndex: visibleIndex,
    period: conversionPeriod,
  );
  final visibleBase = _ichimokuMidpoint(
    bars,
    endIndex: visibleIndex,
    period: basePeriod,
  );
  final visibleSpanA = (visibleConversion + visibleBase) / 2;
  final visibleSpanB = _ichimokuMidpoint(
    bars,
    endIndex: visibleIndex,
    period: spanBPeriod,
  );
  return _IchimokuSnapshot(
    conversion: conversion,
    base: base,
    leadingSpanA: leadingSpanA,
    leadingSpanB: leadingSpanB,
    visibleSpanA: visibleSpanA,
    visibleSpanB: visibleSpanB,
    cloudTop: maxDouble(visibleSpanA, visibleSpanB),
    cloudBottom: minDouble(visibleSpanA, visibleSpanB),
    laggingComparisonClose: bars[latestIndex - displacement].close,
  );
}

double _ichimokuMidpoint(
  List<MarketChartBar> bars, {
  required int endIndex,
  required int period,
}) {
  return (_highestHigh(bars, endIndex, period) +
          _lowestLow(bars, endIndex, period)) /
      2;
}

double _adxStrengthBucket(double adx) {
  if (adx >= 50) return 4;
  if (adx >= 25) return 3;
  if (adx >= 20) return 2;
  if (adx >= 15) return 1;
  return 0;
}

String _adxStrengthLabel(double bucket) {
  return switch (bucket.toInt()) {
    4 => '매우 강한 추세',
    3 => '강한 추세',
    2 => '형성 중',
    1 => '약한 추세',
    _ => '비추세',
  };
}

double _adxDominance(_AdxDmiSnapshot snapshot) {
  if (snapshot.plusDi > snapshot.minusDi) return 1.0;
  if (snapshot.minusDi > snapshot.plusDi) return -1.0;
  return 0.0;
}

int _adxDominancePersistenceBars(
  List<MarketChartBar> bars, {
  required int period,
  required double dominance,
}) {
  if (dominance == 0) return 0;
  var count = 0;
  for (var end = bars.length; end >= period * 2; end -= 1) {
    final snapshot = _wilderAdxDmi(bars.sublist(0, end), period: period);
    if (snapshot == null || _adxDominance(snapshot) != dominance) break;
    count += 1;
  }
  return count;
}

double _linearSlope(List<double> values) {
  if (values.length < 2) return 0;
  final xAverage = (values.length - 1) / 2;
  final yAverage = average(values);
  var numerator = 0.0;
  var denominator = 0.0;
  for (var index = 0; index < values.length; index += 1) {
    final xDelta = index - xAverage;
    numerator += xDelta * (values[index] - yAverage);
    denominator += xDelta * xDelta;
  }
  return denominator == 0 ? 0 : numerator / denominator;
}

int _volumeProfileBinCount(int length) {
  if (length >= 50) return 24;
  if (length >= 35) return 18;
  return 12;
}

double _volumeProfileBinMidpoint(double low, double binSize, int index) {
  return low + (index + 0.5) * binSize;
}

double _volumeProfileApproximationQuality({
  required int profileBars,
  required int binCount,
  required int positiveBins,
}) {
  final barScore = (profileBars / 60 * 55).clamp(0.0, 55.0);
  final binScore = (positiveBins / binCount * 35).clamp(0.0, 35.0);
  const dailyApproximationPenalty = 10.0;
  return (barScore + binScore - dailyApproximationPenalty).clamp(0.0, 90.0);
}

String _volumeProfileQualityLabel(double quality) {
  if (quality >= 75) return '보통 이상';
  if (quality >= 55) return '보통';
  return '낮음';
}

String _volumeProfileDominanceLabel(double dominanceState) {
  if (dominanceState > 0) return '상방 거래량 우위';
  if (dominanceState < 0) return '하방 거래량 우위';
  return '거래량 균형';
}

String _compactScore(String label, double score) {
  return '$label ${score.clamp(0.0, 100.0).toStringAsFixed(0)}점';
}

double _anchoredVwapBalanceQuality(double bandDeviation) {
  final absoluteDeviation = bandDeviation.abs();
  return (100 - (absoluteDeviation / 2 * 100)).clamp(0.0, 100.0);
}

double _anchoredVwapExtensionRisk(double bandDeviation) {
  final absoluteDeviation = bandDeviation.abs();
  return ((absoluteDeviation - 1) / 2 * 100).clamp(0.0, 100.0);
}

double _adxTrendQualityScore({required double adx, required double dominance}) {
  final strengthScore = (adx / 50 * 100).clamp(0.0, 100.0);
  final directionScore = dominance > 0
      ? 100.0
      : dominance == 0
      ? 45.0
      : 15.0;
  return (strengthScore * 0.70) + (directionScore * 0.30);
}

double _adxTrendFailureRiskScore({
  required double adx,
  required double dominance,
  required double spread,
}) {
  final weakTrendRisk = (1 - (adx / 25).clamp(0.0, 1.0)) * 40;
  final bearishDominanceRisk = dominance < 0
      ? 35.0
      : dominance == 0
      ? 15.0
      : 0.0;
  final spreadRisk = spread < 0
      ? ((spread.abs() / 20).clamp(0.0, 1.0) * 25)
      : (1 - (spread / 20).clamp(0.0, 1.0)) * 10;
  return (weakTrendRisk + bearishDominanceRisk + spreadRisk).clamp(0.0, 100.0);
}

double _obvConfirmationQuality({
  required double flowSignal,
  required double confirmation,
}) {
  if (flowSignal > 0 && confirmation > 0) return 90;
  if (confirmation > 0) return 70;
  if (confirmation == 0) return 45;
  return 20;
}

double _obvDivergenceRisk({
  required double flowSignal,
  required double confirmation,
}) {
  if (confirmation < 0 && flowSignal < 0) return 75;
  if (confirmation < 0) return 60;
  if (flowSignal < 0) return 45;
  return 15;
}

String _obvBreakoutConfirmationLabel(double value) {
  return switch (value.toInt()) {
    2 => '가격/OBV 동반 신고가',
    1 => '가격/OBV 동행',
    -1 => '가격/OBV 동반 약세',
    -2 => '가격/OBV 동반 신저가',
    _ => '돌파 확인 대기',
  };
}

String _obvDivergenceLabel(double value) {
  return switch (value.toInt()) {
    1 => '상승 다이버전스',
    -1 => '하락 다이버전스',
    _ => '명시 다이버전스 없음',
  };
}

List<double> _emaSeries(List<double> values, int period) {
  final multiplier = 2 / (period + 1);
  var current = values.first;
  return [
    for (final value in values)
      current = (value - current) * multiplier + current,
  ];
}

double _ichimokuTrendQualityScore({
  required double cloudPositionState,
  required double projectedCloudState,
  required double visibleCloudState,
  required double conversionBaseSpreadPct,
  required double priceBaseDistancePct,
  required double chikouState,
  required double cloudSlope,
}) {
  var score = 34.0;
  if (cloudPositionState > 0) score += 22;
  if (projectedCloudState > 0) score += 18;
  if (visibleCloudState > 0) score += 10;
  if (conversionBaseSpreadPct > 0) score += 12;
  if (priceBaseDistancePct > 0) score += 8;
  if (chikouState > 0) score += 12;
  if (cloudSlope > 0) score += 6;
  if (cloudPositionState < 0) score -= 28;
  if (projectedCloudState < 0) score -= 18;
  if (conversionBaseSpreadPct < 0) score -= 12;
  if (chikouState < 0) score -= 12;
  return score.clamp(0.0, 100.0);
}

double _ichimokuCloudFailureRiskScore({
  required double cloudPositionState,
  required double projectedCloudState,
  required double conversionBaseSpreadPct,
  required double priceBaseDistancePct,
  required double chikouState,
  required double visibleCloudThicknessPct,
}) {
  var risk = 24.0;
  if (cloudPositionState < 0) risk += 26;
  if (cloudPositionState == 0) risk += 18;
  if (projectedCloudState < 0) risk += 18;
  if (conversionBaseSpreadPct < 0) risk += 14;
  if (priceBaseDistancePct < 0) risk += 12;
  if (chikouState < 0) risk += 12;
  if (visibleCloudThicknessPct > 8) risk += 8;
  if (cloudPositionState > 0 && projectedCloudState > 0) risk -= 16;
  if (conversionBaseSpreadPct > 0 && chikouState > 0) risk -= 10;
  return risk.clamp(0.0, 100.0);
}

double _macdMomentumQualityScore({
  required double zeroLineState,
  required double histogramState,
  required double crossoverState,
  required double histogramSlope,
  required double priceSlope,
}) {
  var score = 40.0;
  if (zeroLineState > 0) score += 18;
  if (histogramState > 0) score += 18;
  if (histogramSlope > 0) score += 14;
  if (crossoverState > 0) score += 10;
  if (priceSlope > 0 && histogramState > 0) score += 10;
  if (zeroLineState < 0) score -= 12;
  if (histogramState < 0) score -= 12;
  if (histogramSlope < 0) score -= 8;
  if (crossoverState < 0) score -= 10;
  return score.clamp(0.0, 100.0);
}

double _macdFalseSignalRiskScore({
  required double zeroLineState,
  required double histogramState,
  required double crossoverState,
  required double histogramSlope,
  required double priceSlope,
}) {
  var risk = 30.0;
  if (zeroLineState == 0) risk += 15;
  if (histogramState == 0) risk += 15;
  if (zeroLineState != histogramState && histogramState != 0) risk += 18;
  if (priceSlope.sign != histogramState.sign && histogramState != 0) risk += 15;
  if (histogramSlope.sign != histogramState.sign && histogramSlope != 0) {
    risk += 12;
  }
  if (crossoverState.abs() > 0) risk += 8;
  if (zeroLineState == histogramState && zeroLineState != 0) risk -= 10;
  return risk.clamp(0.0, 100.0);
}

double _rsiMomentumQualityScore({
  required double rsi,
  required double rsiSlope,
  required double k,
  required double d,
  required double kSlope,
  required double crossState,
}) {
  var score = 35.0;
  score += ((rsi - 50) / 20 * 26).clamp(0.0, 26.0);
  score += (rsiSlope * 4).clamp(0.0, 15.0);
  if (k > d) score += 20;
  score += (kSlope * 2).clamp(0.0, 10.0);
  if (crossState > 0) score += 10;
  if (rsi >= 70) score -= ((rsi - 70) * 0.7).clamp(0.0, 18.0);
  if (rsi < 45) score -= ((45 - rsi) * 1.2).clamp(0.0, 24.0);
  if (crossState < 0) score -= 12;
  return score.clamp(0.0, 100.0);
}

double _rsiReversalRiskScore({
  required double rsi,
  required double rsiSlope,
  required double k,
  required double d,
  required double kSlope,
  required double crossState,
}) {
  var risk = 20.0;
  risk += ((rsi - 70) * 1.7).clamp(0.0, 45.0);
  risk += ((30 - rsi) * 1.2).clamp(0.0, 36.0);
  if (k < d) risk += 18;
  risk += (-rsiSlope * 4).clamp(0.0, 16.0);
  risk += (-kSlope * 1.5).clamp(0.0, 14.0);
  if (crossState < 0) risk += 15;
  if (crossState > 0) risk -= 12;
  if (rsi >= 45 && rsi <= 65 && k > d) risk -= 8;
  return risk.clamp(0.0, 100.0);
}

String _macdCrossoverLabel(double value) {
  return switch (value.toInt()) {
    1 => '상승 크로스',
    -1 => '하락 크로스',
    _ => '크로스 대기',
  };
}

String _macdZeroLineLabel(double value) {
  return switch (value.toInt()) {
    1 => '0선 위',
    -1 => '0선 아래',
    _ => '0선 부근',
  };
}

String _macdHistogramLabel({
  required double histogramState,
  required double histogramSlope,
}) {
  final side = switch (histogramState.toInt()) {
    1 => '양봉 히스토그램',
    -1 => '음봉 히스토그램',
    _ => '히스토그램 중립',
  };
  final slope = histogramSlope > 0
      ? '확대'
      : histogramSlope < 0
      ? '축소'
      : '정체';
  return '$side $slope';
}

String _rsiZoneLabel(double rsi) {
  if (rsi >= 70) return 'RSI 과열권';
  if (rsi <= 30) return 'RSI 과매도권';
  if (rsi >= 50) return 'RSI 50선 위';
  return 'RSI 50선 아래';
}

String _stochRsiLabel({required double k, required double d}) {
  if (k >= 80) return 'Stoch RSI 과열권';
  if (k <= 20) return 'Stoch RSI 과매도권';
  if (k > d) return 'K>D 상승 우위';
  if (k < d) return 'K<D 둔화';
  return 'K=D 중립';
}

String _stochRsiCrossLabel(double value) {
  return switch (value.toInt()) {
    1 => 'Stoch RSI 상향 교차',
    -1 => 'Stoch RSI 하향 교차',
    _ => 'Stoch RSI 교차 없음',
  };
}

double _bollingerVolatilityQualityScore({
  required double percentB,
  required double percentBSlope,
  required double bandwidthSlope,
  required double basisSlope,
  required double bandPositionState,
}) {
  var score = 35.0;
  if (percentB >= 0.5 && percentB <= 1.05) score += 24;
  if (basisSlope > 0) score += 14;
  if (bandwidthSlope > 0) score += 16;
  if (percentBSlope > 0) score += 10;
  if (bandPositionState > 0 && bandwidthSlope > 0) score += 8;
  if (percentB < 0.35) score -= ((0.35 - percentB) * 60).clamp(0.0, 24.0);
  if (percentB > 1.15) score -= ((percentB - 1.15) * 45).clamp(0.0, 18.0);
  return score.clamp(0.0, 100.0);
}

double _bollingerMeanReversionRiskScore({
  required double percentB,
  required double percentBSlope,
  required double bandwidthSlope,
  required double bandPositionState,
}) {
  var risk = 18.0;
  risk += ((percentB - 1.0) * 100).clamp(0.0, 42.0);
  risk += ((0.0 - percentB) * 100).clamp(0.0, 42.0);
  if (bandPositionState.abs() > 0) risk += 16;
  if (bandwidthSlope < 0 && bandPositionState.abs() > 0) risk += 14;
  if (bandPositionState > 0 && percentBSlope < 0) risk += 14;
  if (bandPositionState < 0 && percentBSlope > 0) risk -= 10;
  if (percentB >= 0.35 && percentB <= 0.85) risk -= 8;
  return risk.clamp(0.0, 100.0);
}

String _bollingerPositionLabel(double percentB) {
  if (percentB > 1) return '상단 밴드 돌파';
  if (percentB >= 0.8) return '상단 밴드 근접';
  if (percentB >= 0.5) return '중심선 위';
  if (percentB >= 0) return '중심선 아래';
  return '하단 밴드 이탈';
}

String _bollingerWidthLabel(double bandwidthSlope) {
  if (bandwidthSlope > 0.05) return '밴드 확장';
  if (bandwidthSlope < -0.05) return '밴드 수축';
  return '밴드 폭 보합';
}

String _ichimokuCloudPositionLabel(double state) {
  return switch (state.toInt()) {
    1 => '구름 위',
    -1 => '구름 아래',
    _ => '구름 안',
  };
}

String _ichimokuConversionBaseLabel({
  required double conversion,
  required double base,
  required double crossState,
}) {
  final side = conversion > base
      ? 'Tenkan>Kijun'
      : conversion < base
      ? 'Tenkan<Kijun'
      : 'Tenkan=Kijun';
  final cross = switch (crossState.toInt()) {
    1 => '상향 전환',
    -1 => '하향 전환',
    _ => '교차 없음',
  };
  return '$side $cross';
}

String _ichimokuKumoLabel(double projectedCloudState) {
  return switch (projectedCloudState.toInt()) {
    1 => '미래 구름 양전환',
    -1 => '미래 구름 음전환',
    _ => '미래 구름 중립',
  };
}

double _volumeProfileApproximationRisk({
  required double quality,
  required int positiveBins,
  required int binCount,
}) {
  final qualityRisk = 100 - quality.clamp(0.0, 100.0);
  final sparsityRisk = (1 - (positiveBins / binCount).clamp(0.0, 1.0)) * 35.0;
  return ((qualityRisk * 0.75) + (sparsityRisk * 0.25)).clamp(0.0, 100.0);
}

final class _AdxDmiSnapshot {
  const _AdxDmiSnapshot({
    required this.adx,
    required this.plusDi,
    required this.minusDi,
    required this.smoothedTrueRange,
    required this.smoothedPlusDm,
    required this.smoothedMinusDm,
  });

  final double adx;
  final double plusDi;
  final double minusDi;
  final double smoothedTrueRange;
  final double smoothedPlusDm;
  final double smoothedMinusDm;
}

final class _RsiSnapshot {
  const _RsiSnapshot({
    required this.values,
    required this.averageGain,
    required this.averageLoss,
  });

  final List<double> values;
  final double averageGain;
  final double averageLoss;
}

final class _BollingerSnapshot {
  const _BollingerSnapshot({
    required this.basis,
    required this.upper,
    required this.lower,
    required this.deviation,
    required this.bandwidthPct,
    required this.percentB,
  });

  final double basis;
  final double upper;
  final double lower;
  final double deviation;
  final double bandwidthPct;
  final double percentB;
}

final class _IchimokuSnapshot {
  const _IchimokuSnapshot({
    required this.conversion,
    required this.base,
    required this.leadingSpanA,
    required this.leadingSpanB,
    required this.visibleSpanA,
    required this.visibleSpanB,
    required this.cloudTop,
    required this.cloudBottom,
    required this.laggingComparisonClose,
  });

  final double conversion;
  final double base;
  final double leadingSpanA;
  final double leadingSpanB;
  final double visibleSpanA;
  final double visibleSpanB;
  final double cloudTop;
  final double cloudBottom;
  final double laggingComparisonClose;
}

IndicatorStatus _superTrend(List<MarketChartBar> bars) {
  const family = IndicatorFamily.superTrend;
  const period = 10;
  const multiplier = 3.0;
  if (bars.length < period) {
    return indicatorUnavailable(family, '차트 데이터 부족: 10개 필요');
  }
  if (!_hasFiniteSuperTrendBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final trend = superTrendSnapshot(
    bars,
    period: period,
    multiplier: multiplier,
  );
  final latest = bars.last;
  final previousClose = bars[bars.length - 2].close;
  final distance = latest.close - trend.line;
  final distanceAtr = trend.atr == 0 ? 0.0 : distance / trend.atr;
  final trigger = trend.uptrend ? trend.lowerBand : trend.upperBand;
  final stopCushion = trend.uptrend
      ? latest.close - trend.lowerBand
      : trend.upperBand - latest.close;
  final stopCushionPct = latest.close == 0
      ? 0.0
      : (stopCushion / latest.close) * 100;
  final bandWidth = trend.upperBand - trend.lowerBand;
  final bandWidthAtr = trend.atr == 0 ? 0.0 : bandWidth / trend.atr;
  final trueRangeAtr = trend.atr == 0 ? 0.0 : trend.trueRange / trend.atr;
  final atrPct = latest.close == 0 ? 0.0 : (trend.atr / latest.close) * 100;
  final trendAgeBars = _superTrendAgeBars(
    bars,
    period: period,
    multiplier: multiplier,
  );
  final whipsawProfile = _superTrendWhipsawProfile(
    bars,
    period: period,
    multiplier: multiplier,
    lookbackBars: 20,
  );
  final volatilityRegime = _superTrendVolatilityRegime(atrPct);
  final qualityComponents = _superTrendQualityComponents(
    distanceAtr: distanceAtr,
    stopCushionPct: stopCushionPct,
    bandWidthAtr: bandWidthAtr,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    trendAgeBars: trendAgeBars,
    volatilityRegime: volatilityRegime,
  );
  final qualityScore = _superTrendQualityScore(
    distanceAtr: distanceAtr,
    stopCushionPct: stopCushionPct,
    bandWidthAtr: bandWidthAtr,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    trendAgeBars: trendAgeBars,
    volatilityRegime: volatilityRegime,
  );
  final flipRiskComponents = _superTrendFlipRiskComponents(
    distanceAtr: distanceAtr,
    stopCushionPct: stopCushionPct,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    trendAgeBars: trendAgeBars,
    volatilityRegime: volatilityRegime,
    flip: trend.flip.toDouble(),
  );
  final flipRiskScore = _superTrendFlipRiskScore(
    distanceAtr: distanceAtr,
    stopCushionPct: stopCushionPct,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    trendAgeBars: trendAgeBars,
    volatilityRegime: volatilityRegime,
    flip: trend.flip.toDouble(),
  );
  final whipsawRiskComponents = _superTrendWhipsawRiskComponents(
    recentFlipCount: whipsawProfile.recentFlipCount,
    barsSinceFlip: whipsawProfile.barsSinceFlip,
    stopCushionPct: stopCushionPct,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    volatilityRegime: volatilityRegime,
    flip: trend.flip.toDouble(),
  );
  final whipsawRiskScore = _superTrendWhipsawRiskScore(
    recentFlipCount: whipsawProfile.recentFlipCount,
    barsSinceFlip: whipsawProfile.barsSinceFlip,
    stopCushionPct: stopCushionPct,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    volatilityRegime: volatilityRegime,
    flip: trend.flip.toDouble(),
  );
  final state = trend.uptrend
      ? latest.close >= previousClose
            ? IndicatorSignalState.buy
            : IndicatorSignalState.healthy
      : latest.close < trend.line
      ? IndicatorSignalState.avoid
      : IndicatorSignalState.caution;
  return indicatorAvailable(
    family,
    state,
    value: latest.close,
    metrics: {
      'superTrendPeriod': period.toDouble(),
      'superTrendMultiplier': multiplier,
      'atr': trend.atr,
      'superTrendHl2': trend.hl2,
      'superTrendTrueRange': trend.trueRange,
      'superTrendLine': trend.line,
      'superTrendDistance': distance,
      'superTrendDistanceAtr': distanceAtr,
      'superTrendFlipTrigger': trigger,
      'superTrendStopCushion': stopCushion,
      'superTrendStopCushionPct': stopCushionPct,
      'superTrendBandWidth': bandWidth,
      'superTrendBandWidthAtr': bandWidthAtr,
      'superTrendTrueRangeAtr': trueRangeAtr,
      'superTrendAtrPct': atrPct,
      'superTrendTrendAgeBars': trendAgeBars,
      'superTrendRecentFlipCount20': whipsawProfile.recentFlipCount.toDouble(),
      'superTrendBarsSinceFlip': whipsawProfile.barsSinceFlip.toDouble(),
      'superTrendWhipsawRiskScore': whipsawRiskScore,
      'superTrendVolatilityRegime': volatilityRegime,
      'superTrendQualityScore': qualityScore,
      ...qualityComponents,
      'superTrendFlipRiskScore': flipRiskScore,
      ...flipRiskComponents,
      ...whipsawRiskComponents,
      'superTrendBasicUpperBand': trend.basicUpperBand,
      'superTrendBasicLowerBand': trend.basicLowerBand,
      'superTrendUpperBand': trend.upperBand,
      'superTrendLowerBand': trend.lowerBand,
      'superTrendDirection': trend.direction.toDouble(),
      'superTrendFlip': trend.flip.toDouble(),
    },
    reason:
        'ATR ${trend.atr.toStringAsFixed(2)} / 추세 기준 ${trend.line.toStringAsFixed(2)}',
  );
}

bool _hasFiniteSuperTrendBars(List<MarketChartBar> bars) {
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

double _superTrendAgeBars(
  List<MarketChartBar> bars, {
  required int period,
  required double multiplier,
}) {
  final trueRanges = trueRangeSeries(bars);
  var atr = average(trueRanges.take(period).toList());
  var bar = bars[period - 1];
  var middle = (bar.high + bar.low) / 2;
  var upperBand = middle + multiplier * atr;
  var lowerBand = middle - multiplier * atr;
  var line = upperBand;
  var uptrend = false;
  var age = 0;

  for (var index = period - 1; index < bars.length; index += 1) {
    if (index > period - 1) {
      final previousDirection = uptrend ? 1 : -1;
      final trueRange = trueRanges[index];
      atr = ((atr * (period - 1)) + trueRange) / period;
      bar = bars[index];
      middle = (bar.high + bar.low) / 2;
      final basicUpperBand = middle + multiplier * atr;
      final basicLowerBand = middle - multiplier * atr;
      final previous = bars[index - 1];
      final previousUpperBand = upperBand;
      final previousLowerBand = lowerBand;
      final previousLine = line;
      upperBand =
          basicUpperBand < previousUpperBand ||
              previous.close > previousUpperBand
          ? basicUpperBand
          : previousUpperBand;
      lowerBand =
          basicLowerBand > previousLowerBand ||
              previous.close < previousLowerBand
          ? basicLowerBand
          : previousLowerBand;

      if (previousLine == previousUpperBand) {
        uptrend = bar.close > upperBand;
      } else {
        uptrend = !(bar.close < lowerBand);
      }
      final currentDirection = uptrend ? 1 : -1;
      age = currentDirection == previousDirection ? age + 1 : 1;
      line = uptrend ? lowerBand : upperBand;
      continue;
    }
    age += 1;
  }
  return age.toDouble();
}

({int recentFlipCount, int barsSinceFlip}) _superTrendWhipsawProfile(
  List<MarketChartBar> bars, {
  required int period,
  required double multiplier,
  required int lookbackBars,
}) {
  final trueRanges = trueRangeSeries(bars);
  var atr = average(trueRanges.take(period).toList());
  var bar = bars[period - 1];
  var middle = (bar.high + bar.low) / 2;
  var upperBand = middle + multiplier * atr;
  var lowerBand = middle - multiplier * atr;
  var line = upperBand;
  var uptrend = false;
  final flipIndexes = <int>[];

  for (var index = period; index < bars.length; index += 1) {
    final previousDirection = uptrend ? 1 : -1;
    final trueRange = trueRanges[index];
    atr = ((atr * (period - 1)) + trueRange) / period;
    bar = bars[index];
    middle = (bar.high + bar.low) / 2;
    final basicUpperBand = middle + multiplier * atr;
    final basicLowerBand = middle - multiplier * atr;
    final previous = bars[index - 1];
    final previousUpperBand = upperBand;
    final previousLowerBand = lowerBand;
    final previousLine = line;
    upperBand =
        basicUpperBand < previousUpperBand || previous.close > previousUpperBand
        ? basicUpperBand
        : previousUpperBand;
    lowerBand =
        basicLowerBand > previousLowerBand || previous.close < previousLowerBand
        ? basicLowerBand
        : previousLowerBand;

    if (previousLine == previousUpperBand) {
      uptrend = bar.close > upperBand;
    } else {
      uptrend = !(bar.close < lowerBand);
    }
    final currentDirection = uptrend ? 1 : -1;
    if (currentDirection != previousDirection) {
      flipIndexes.add(index);
    }
    line = uptrend ? lowerBand : upperBand;
  }

  final latestIndex = bars.length - 1;
  final cutoff = latestIndex - lookbackBars + 1;
  final recentFlipCount = flipIndexes
      .where((index) => index >= cutoff && index <= latestIndex)
      .length;
  final barsSinceFlip = flipIndexes.isEmpty
      ? bars.length - period
      : latestIndex - flipIndexes.last;
  return (recentFlipCount: recentFlipCount, barsSinceFlip: barsSinceFlip);
}

double _superTrendVolatilityRegime(double atrPct) {
  if (atrPct >= 6) return 3;
  if (atrPct >= 3) return 2;
  if (atrPct >= 1.5) return 1;
  return 0;
}

double _superTrendQualityScore({
  required double distanceAtr,
  required double stopCushionPct,
  required double bandWidthAtr,
  required double trueRangeAtr,
  required double atrPct,
  required double trendAgeBars,
  required double volatilityRegime,
}) {
  final components = _superTrendQualityComponents(
    distanceAtr: distanceAtr,
    stopCushionPct: stopCushionPct,
    bandWidthAtr: bandWidthAtr,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    trendAgeBars: trendAgeBars,
    volatilityRegime: volatilityRegime,
  );
  return components.values
      .fold(0.0, (sum, value) => sum + value)
      .clamp(0.0, 100.0);
}

Map<String, double> _superTrendQualityComponents({
  required double distanceAtr,
  required double stopCushionPct,
  required double bandWidthAtr,
  required double trueRangeAtr,
  required double atrPct,
  required double trendAgeBars,
  required double volatilityRegime,
}) {
  final cushionScore = (distanceAtr.abs() / 2.0).clamp(0.0, 1.0) * 25.0;
  final stopPctScore = (stopCushionPct.abs() / 4.0).clamp(0.0, 1.0) * 20.0;
  final bandScore =
      (1.0 - ((bandWidthAtr - 3.0).abs() / 3.0).clamp(0.0, 1.0)) * 15.0;
  final trueRangeScore =
      (1.0 - ((trueRangeAtr - 1.0).abs() / 2.0).clamp(0.0, 1.0)) * 12.0;
  final atrScore = (1.0 - ((atrPct - 2.0).abs() / 4.0).clamp(0.0, 1.0)) * 12.0;
  final ageScore = (trendAgeBars / 10.0).clamp(0.0, 1.0) * 10.0;
  final regimeScore = switch (volatilityRegime.toInt()) {
    0 => 6.0,
    1 => 5.0,
    2 => 3.0,
    _ => 4.0,
  };
  return {
    'superTrendQualityDistanceScore': cushionScore,
    'superTrendQualityStopCushionScore': stopPctScore,
    'superTrendQualityBandWidthScore': bandScore,
    'superTrendQualityTrueRangeScore': trueRangeScore,
    'superTrendQualityAtrScore': atrScore,
    'superTrendQualityAgeScore': ageScore,
    'superTrendQualityRegimeScore': regimeScore,
  };
}

double _superTrendWhipsawRiskScore({
  required int recentFlipCount,
  required int barsSinceFlip,
  required double stopCushionPct,
  required double trueRangeAtr,
  required double atrPct,
  required double volatilityRegime,
  required double flip,
}) {
  final components = _superTrendWhipsawRiskComponents(
    recentFlipCount: recentFlipCount,
    barsSinceFlip: barsSinceFlip,
    stopCushionPct: stopCushionPct,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    volatilityRegime: volatilityRegime,
    flip: flip,
  );
  return components.values
      .fold(0.0, (sum, value) => sum + value)
      .clamp(0.0, 100.0);
}

Map<String, double> _superTrendWhipsawRiskComponents({
  required int recentFlipCount,
  required int barsSinceFlip,
  required double stopCushionPct,
  required double trueRangeAtr,
  required double atrPct,
  required double volatilityRegime,
  required double flip,
}) {
  final flipClusterRisk = (recentFlipCount / 4.0).clamp(0.0, 1.0) * 28.0;
  final cooldownRisk = (1.0 - (barsSinceFlip / 8.0).clamp(0.0, 1.0)) * 18.0;
  final cushionRisk =
      (1.0 - (stopCushionPct.abs() / 4.0).clamp(0.0, 1.0)) * 18.0;
  final trueRangeRisk = ((trueRangeAtr - 1.0) / 1.5).clamp(0.0, 1.0) * 16.0;
  final atrRisk = ((atrPct - 2.0) / 4.0).clamp(0.0, 1.0) * 10.0;
  final regimeRisk = switch (volatilityRegime.toInt()) {
    2 => 6.0,
    1 => 3.0,
    0 => 1.0,
    _ => 4.0,
  };
  final currentFlipRisk = flip.abs() > 0 ? 4.0 : 0.0;
  return {
    'superTrendWhipsawFlipClusterRisk': flipClusterRisk,
    'superTrendWhipsawCooldownRisk': cooldownRisk,
    'superTrendWhipsawStopCushionRisk': cushionRisk,
    'superTrendWhipsawTrueRangeRisk': trueRangeRisk,
    'superTrendWhipsawAtrRisk': atrRisk,
    'superTrendWhipsawRegimeRisk': regimeRisk,
    'superTrendWhipsawCurrentFlipRisk': currentFlipRisk,
  };
}

double _superTrendFlipRiskScore({
  required double distanceAtr,
  required double stopCushionPct,
  required double trueRangeAtr,
  required double atrPct,
  required double trendAgeBars,
  required double volatilityRegime,
  required double flip,
}) {
  final components = _superTrendFlipRiskComponents(
    distanceAtr: distanceAtr,
    stopCushionPct: stopCushionPct,
    trueRangeAtr: trueRangeAtr,
    atrPct: atrPct,
    trendAgeBars: trendAgeBars,
    volatilityRegime: volatilityRegime,
    flip: flip,
  );
  return components.values
      .fold(0.0, (sum, value) => sum + value)
      .clamp(0.0, 100.0);
}

Map<String, double> _superTrendFlipRiskComponents({
  required double distanceAtr,
  required double stopCushionPct,
  required double trueRangeAtr,
  required double atrPct,
  required double trendAgeBars,
  required double volatilityRegime,
  required double flip,
}) {
  final distanceRisk = (1.0 - (distanceAtr.abs() / 2.0).clamp(0.0, 1.0)) * 30.0;
  final cushionRisk =
      (1.0 - (stopCushionPct.abs() / 4.0).clamp(0.0, 1.0)) * 20.0;
  final trueRangeRisk = ((trueRangeAtr - 1.0) / 1.5).clamp(0.0, 1.0) * 18.0;
  final atrRisk = ((atrPct - 2.0) / 4.0).clamp(0.0, 1.0) * 12.0;
  final ageRisk = (1.0 - (trendAgeBars / 8.0).clamp(0.0, 1.0)) * 10.0;
  final regimeRisk = switch (volatilityRegime.toInt()) {
    2 => 7.0,
    1 => 4.0,
    0 => 1.0,
    _ => 3.0,
  };
  final flipRisk = flip.abs() > 0 ? 3.0 : 0.0;
  return {
    'superTrendFlipDistanceRisk': distanceRisk,
    'superTrendFlipStopCushionRisk': cushionRisk,
    'superTrendFlipTrueRangeRisk': trueRangeRisk,
    'superTrendFlipAtrRisk': atrRisk,
    'superTrendFlipAgeRisk': ageRisk,
    'superTrendFlipRegimeRisk': regimeRisk,
    'superTrendFlipCurrentFlipRisk': flipRisk,
  };
}

// ===========================================================================
// 신규 종목지표 5종 (WaveTrend / MFI / Keltner / Parabolic SAR / Hull MA)
//
// 기존 16종 계산 로직은 무변경. 아래는 추가 전용이며, 각 지표의 핵심 수치는
// public snapshot 함수로 노출해 손계산 검증 테스트가 직접 호출할 수 있게 한다.
// EMA는 파일 공용 `_emaSeries`(첫 값 시드, alpha=2/(n+1))를 그대로 쓴다.
// ===========================================================================

double _hlc3(MarketChartBar bar) => (bar.high + bar.low + bar.close) / 3;

/// Wilder RMA(=SMMA). 첫 `period` 평균으로 시드한 뒤 재귀 평활한다.
/// TradingView `ta.rma`(= ta.atr 내부 평활)와 동일 규칙.
List<double?> _rmaSeries(List<double> values, int period) {
  final out = List<double?>.filled(values.length, null);
  if (period <= 0 || values.length < period) return out;
  var rma = values.take(period).reduce((a, b) => a + b) / period;
  out[period - 1] = rma;
  for (var i = period; i < values.length; i += 1) {
    rma = (rma * (period - 1) + values[i]) / period;
    out[i] = rma;
  }
  return out;
}

/// 가중이동평균(WMA). 최근 봉이 가중치 `period`, 가장 오래된 봉이 1.
List<double?> _wmaSeries(List<double?> values, int period) {
  final out = List<double?>.filled(values.length, null);
  if (period <= 0) return out;
  final denom = period * (period + 1) / 2;
  for (var i = period - 1; i < values.length; i += 1) {
    var sum = 0.0;
    var complete = true;
    for (var k = 0; k < period; k += 1) {
      final value = values[i - k];
      if (value == null || !value.isFinite) {
        complete = false;
        break;
      }
      sum += value * (period - k);
    }
    if (complete) out[i] = sum / denom;
  }
  return out;
}

// ---------------------------------------------------------------------------
// WaveTrend (LazyBear)
// ---------------------------------------------------------------------------
final class WaveTrendSnapshot {
  const WaveTrendSnapshot({
    required this.wt1,
    required this.wt2,
    required this.priorWt1,
    required this.priorWt2,
  });

  final double wt1;
  final double wt2;
  final double priorWt1;
  final double priorWt2;

  bool get crossUp => priorWt1 <= priorWt2 && wt1 > wt2;
  bool get crossDown => priorWt1 >= priorWt2 && wt1 < wt2;
}

/// WaveTrend 산출. ap=hlc3, esa=EMA(ap,n1), d=EMA(|ap-esa|,n1),
/// ci=(ap-esa)/(0.015·d), wt1=EMA(ci,n2), wt2=SMA(wt1,4).
WaveTrendSnapshot? waveTrendSnapshot(
  List<MarketChartBar> bars, {
  int channelLength = 10,
  int averageLength = 21,
}) {
  if (bars.length < 5) return null;
  final ap = bars.map(_hlc3).toList();
  final esa = _emaSeries(ap, channelLength);
  final absDiff = [
    for (var i = 0; i < ap.length; i += 1) (ap[i] - esa[i]).abs(),
  ];
  final d = _emaSeries(absDiff, channelLength);
  final ci = [
    for (var i = 0; i < ap.length; i += 1)
      d[i] == 0 ? 0.0 : (ap[i] - esa[i]) / (0.015 * d[i]),
  ];
  final wt1 = _emaSeries(ci, averageLength);
  final wt2 = <double>[
    for (var i = 0; i < wt1.length; i += 1)
      i < 3
          ? wt1.sublist(0, i + 1).reduce((a, b) => a + b) / (i + 1)
          : (wt1[i] + wt1[i - 1] + wt1[i - 2] + wt1[i - 3]) / 4,
  ];
  if (wt1.length < 2) return null;
  return WaveTrendSnapshot(
    wt1: wt1.last,
    wt2: wt2.last,
    priorWt1: wt1[wt1.length - 2],
    priorWt2: wt2[wt2.length - 2],
  );
}

IndicatorStatus _waveTrend(List<MarketChartBar> bars) {
  const family = IndicatorFamily.waveTrend;
  if (bars.length < 35) {
    return indicatorUnavailable(family, 'WaveTrend 차트 데이터 부족: 35개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final snapshot = waveTrendSnapshot(bars);
  if (snapshot == null ||
      !snapshot.wt1.isFinite ||
      !snapshot.wt2.isFinite) {
    return indicatorUnavailable(family, 'WaveTrend 계산 데이터 부족');
  }
  final wt1 = snapshot.wt1;
  final wt2 = snapshot.wt2;
  final crossUp = snapshot.crossUp;
  final crossDown = snapshot.crossDown;
  final state = wt1 <= -60
      ? (crossUp ? IndicatorSignalState.strongBuy : IndicatorSignalState.buy)
      : wt1 <= -53 && wt1 > wt2
      ? IndicatorSignalState.buy
      : wt1 >= 60
      ? (crossDown ? IndicatorSignalState.danger : IndicatorSignalState.caution)
      : wt1 >= 53 && wt1 < wt2
      ? IndicatorSignalState.caution
      : wt1 > wt2
      ? IndicatorSignalState.healthy
      : IndicatorSignalState.neutral;
  final momentumSpread = wt1 - wt2;
  final qualityScore = (((wt1 + 60) / 120).clamp(0.0, 1.0) * 60 +
          (momentumSpread > 0 ? 1.0 : 0.0) * 25 +
          (crossUp ? 1.0 : 0.0) * 15)
      .clamp(0.0, 100.0);
  final riskScore = (((wt1 - 60) / 40).clamp(0.0, 1.0) * 60 +
          (momentumSpread < 0 ? 1.0 : 0.0) * 25 +
          (crossDown ? 1.0 : 0.0) * 15)
      .clamp(0.0, 100.0);
  final zoneLabel = wt1 >= 60
      ? '과열'
      : wt1 <= -60
      ? '과매도'
      : '중립대';
  final crossLabel = crossUp
      ? '상향 교차'
      : crossDown
      ? '하향 교차'
      : momentumSpread >= 0
      ? '상승 우위'
      : '하락 우위';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: wt1,
    metrics: {
      'waveTrendChannelLength': 10,
      'waveTrendAverageLength': 21,
      'waveTrendWt1': wt1,
      'waveTrendWt2': wt2,
      'waveTrendPriorWt1': snapshot.priorWt1,
      'waveTrendPriorWt2': snapshot.priorWt2,
      'waveTrendSpread': momentumSpread,
      'waveTrendCrossState': crossUp
          ? 1.0
          : crossDown
          ? -1.0
          : 0.0,
      'waveTrendMomentumQualityScore': qualityScore,
      'waveTrendReversalRiskScore': riskScore,
    },
    reason:
        'WaveTrend(10,21) WT1 ${wt1.toStringAsFixed(1)} / WT2 ${wt2.toStringAsFixed(1)} / $zoneLabel / $crossLabel',
    detailLines: [
      'LazyBear WaveTrend: ap=hlc3, esa=EMA(ap,10), d=EMA(|ap-esa|,10)',
      'ci=(ap-esa)/(0.015·d), WT1=EMA(ci,21), WT2=SMA(WT1,4)',
      'WT1 ${wt1.toStringAsFixed(2)} / WT2 ${wt2.toStringAsFixed(2)} / spread ${momentumSpread.toStringAsFixed(2)}',
      '과매수 +60/+53, 과매도 −60/−53 · $zoneLabel / $crossLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'WT1 ${wt1.toStringAsFixed(1)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $crossLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $zoneLabel',
    ),
  );
}

// ---------------------------------------------------------------------------
// Money Flow Index (MFI)
// ---------------------------------------------------------------------------
final class MoneyFlowSnapshot {
  const MoneyFlowSnapshot({required this.mfi, required this.priorMfi});

  final double mfi;
  final double priorMfi;
}

/// MFI 산출. typical=(H+L+C)/3, RMF=typical·Vol, 방향별 RMF 합의 비율로
/// MFI=100−100/(1+MFR). 음의 RMF 합이 0이면 상승만 있는 경우 MFI=100, 양·음
/// 모두 0인 완전 평탄이면 중립 50(0 나눗셈 방어 + 평탄 오판 방지).
double? _moneyFlowIndexAt(List<MarketChartBar> bars, int index, int period) {
  if (index < period) return null;
  var positive = 0.0;
  var negative = 0.0;
  for (var i = index - period + 1; i <= index; i += 1) {
    final typical = _hlc3(bars[i]);
    final priorTypical = _hlc3(bars[i - 1]);
    final rawMoneyFlow = typical * bars[i].volume;
    if (typical > priorTypical) {
      positive += rawMoneyFlow;
    } else if (typical < priorTypical) {
      negative += rawMoneyFlow;
    }
  }
  // 신규 지표 버그픽스: negative==0일 때 무조건 100을 반환하면, typical이 전혀
  // 변하지 않은 완전 평탄 구간(positive·negative 모두 0)도 과매수 100으로
  // 오판한다. 방향성이 없는 완전 평탄은 중립 50, 상승 자금흐름만 있는 경우
  // (positive>0)만 100.
  if (negative == 0) return positive == 0 ? 50.0 : 100.0;
  final moneyRatio = positive / negative;
  return 100 - 100 / (1 + moneyRatio);
}

MoneyFlowSnapshot? moneyFlowIndexSnapshot(
  List<MarketChartBar> bars, {
  int period = 14,
}) {
  if (bars.length < period + 2) return null;
  final mfi = _moneyFlowIndexAt(bars, bars.length - 1, period);
  final priorMfi = _moneyFlowIndexAt(bars, bars.length - 2, period);
  if (mfi == null || priorMfi == null) return null;
  return MoneyFlowSnapshot(mfi: mfi, priorMfi: priorMfi);
}

IndicatorStatus _moneyFlowIndex(List<MarketChartBar> bars) {
  const family = IndicatorFamily.moneyFlowIndex;
  const period = 14;
  if (bars.length < period + 1) {
    return indicatorUnavailable(family, 'MFI 차트 데이터 부족: 15개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final mfi = _moneyFlowIndexAt(bars, bars.length - 1, period);
  final priorMfi = _moneyFlowIndexAt(bars, bars.length - 2, period);
  if (mfi == null || !mfi.isFinite) {
    return indicatorUnavailable(family, 'MFI 계산 데이터 부족');
  }
  final rising = priorMfi != null && mfi >= priorMfi;
  final state = mfi <= 20
      ? (rising ? IndicatorSignalState.strongBuy : IndicatorSignalState.buy)
      : mfi >= 80
      ? (rising ? IndicatorSignalState.caution : IndicatorSignalState.danger)
      : mfi >= 50 && rising
      ? IndicatorSignalState.healthy
      : mfi >= 50
      ? IndicatorSignalState.neutral
      : mfi < 50 && !rising
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final zoneLabel = mfi >= 80
      ? '과매수'
      : mfi <= 20
      ? '과매도'
      : '중립대';
  final flowLabel = rising ? '자금 유입' : '자금 유출';
  final qualityScore = (((mfi - 20) / 30).clamp(0.0, 1.0) * 60 +
          (rising ? 1.0 : 0.0) * 40)
      .clamp(0.0, 100.0);
  final riskScore = (((mfi - 80) / 20).clamp(0.0, 1.0) * 60 +
          (!rising && mfi >= 60 ? 1.0 : 0.0) * 40)
      .clamp(0.0, 100.0);
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: mfi,
    metrics: {
      'mfiPeriod': period.toDouble(),
      'mfiValue': mfi,
      'mfiPriorValue': priorMfi ?? double.nan,
      'mfiMomentumQualityScore': qualityScore,
      'mfiReversalRiskScore': riskScore,
    },
    reason:
        'MFI(14) ${mfi.toStringAsFixed(1)} / $zoneLabel / $flowLabel',
    detailLines: [
      'MFI: typical=(H+L+C)/3, RMF=typical×Vol',
      '14기간 양/음 RMF 비율 MFR → MFI=100−100/(1+MFR)',
      '과매수 80 / 과매도 20 · 현재 ${mfi.toStringAsFixed(2)} / $flowLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'MFI ${mfi.toStringAsFixed(1)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $flowLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $zoneLabel',
    ),
  );
}

// ---------------------------------------------------------------------------
// Keltner Channels
// ---------------------------------------------------------------------------
final class KeltnerSnapshot {
  const KeltnerSnapshot({
    required this.middle,
    required this.upper,
    required this.lower,
    required this.atr,
    required this.priorMiddle,
    required this.close,
    required this.bollingerUpper,
    required this.bollingerLower,
  });

  final double middle;
  final double upper;
  final double lower;
  final double atr;
  final double priorMiddle;
  final double close;
  final double bollingerUpper;
  final double bollingerLower;

  /// 볼린저 밴드가 켈트너 밴드 안쪽이면 스퀴즈(변동성 압축) 상태.
  bool get squeezeOn =>
      bollingerUpper < upper && bollingerLower > lower;

  /// 밴드 내 위치(-1=하단, 0=중심, +1=상단).
  double get position =>
      upper == middle ? 0.0 : (close - middle) / (upper - middle);
}

KeltnerSnapshot? keltnerSnapshot(
  List<MarketChartBar> bars, {
  int emaPeriod = 20,
  int atrPeriod = 10,
  double multiplier = 2.0,
}) {
  if (bars.length < emaPeriod || bars.length < atrPeriod + 1) return null;
  final closes = bars.map((bar) => bar.close).toList();
  final middle = _emaSeries(closes, emaPeriod);
  final atr = _rmaSeries(trueRangeSeries(bars), atrPeriod);
  final lastAtr = atr.last;
  if (lastAtr == null) return null;
  final lastMiddle = middle.last;
  final priorMiddle = middle[middle.length - 2];
  // 스퀴즈 판정용 볼린저(20,2) 표준편차.
  final window = closes.sublist(closes.length - emaPeriod);
  final mean = window.reduce((a, b) => a + b) / emaPeriod;
  final variance =
      window.map((value) => math.pow(value - mean, 2).toDouble()).reduce(
            (a, b) => a + b,
          ) /
      emaPeriod;
  final deviation = math.sqrt(variance);
  return KeltnerSnapshot(
    middle: lastMiddle,
    upper: lastMiddle + multiplier * lastAtr,
    lower: lastMiddle - multiplier * lastAtr,
    atr: lastAtr,
    priorMiddle: priorMiddle,
    close: bars.last.close,
    bollingerUpper: mean + 2 * deviation,
    bollingerLower: mean - 2 * deviation,
  );
}

IndicatorStatus _keltnerChannels(List<MarketChartBar> bars) {
  const family = IndicatorFamily.keltnerChannels;
  if (bars.length < 20) {
    return indicatorUnavailable(family, 'Keltner Channels 차트 데이터 부족: 20개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final snapshot = keltnerSnapshot(bars);
  if (snapshot == null ||
      !snapshot.middle.isFinite ||
      !snapshot.atr.isFinite) {
    return indicatorUnavailable(family, 'Keltner Channels 계산 데이터 부족');
  }
  final close = snapshot.close;
  final midSlope = snapshot.middle - snapshot.priorMiddle;
  final position = snapshot.position;
  final squeeze = snapshot.squeezeOn;
  final state = close > snapshot.upper
      ? (midSlope > 0 ? IndicatorSignalState.buy : IndicatorSignalState.caution)
      : close < snapshot.lower
      ? IndicatorSignalState.danger
      : close >= snapshot.middle
      ? (midSlope >= 0 ? IndicatorSignalState.healthy : IndicatorSignalState.neutral)
      : IndicatorSignalState.caution;
  final positionLabel = close > snapshot.upper
      ? '상단 돌파'
      : close < snapshot.lower
      ? '하단 이탈'
      : close >= snapshot.middle
      ? '중심 위'
      : '중심 아래';
  final squeezeLabel = squeeze ? '스퀴즈(압축)' : '정상 변동성';
  final qualityScore = ((position.clamp(-1.0, 1.5) + 1.0) / 2.5 * 60 +
          (midSlope > 0 ? 1.0 : 0.0) * 40)
      .clamp(0.0, 100.0);
  final riskScore = ((position.abs() > 1 ? (position.abs() - 1).clamp(0.0, 1.0) : 0.0) * 55 +
          (close < snapshot.middle ? 1.0 : 0.0) * 25 +
          (midSlope < 0 ? 1.0 : 0.0) * 20)
      .clamp(0.0, 100.0);
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: position,
    metrics: {
      'keltnerEmaPeriod': 20,
      'keltnerAtrPeriod': 10,
      'keltnerMultiplier': 2.0,
      'keltnerMiddle': snapshot.middle,
      'keltnerUpper': snapshot.upper,
      'keltnerLower': snapshot.lower,
      'keltnerAtr': snapshot.atr,
      'keltnerClose': close,
      'keltnerPosition': position,
      'keltnerMiddleSlope': midSlope,
      'keltnerSqueezeState': squeeze ? 1.0 : 0.0,
      'keltnerBreakoutQualityScore': qualityScore,
      'keltnerMeanReversionRiskScore': riskScore,
    },
    reason:
        'Keltner(EMA20, 2×ATR10) 위치 ${position.toStringAsFixed(2)} / $positionLabel / $squeezeLabel',
    detailLines: [
      'Keltner: Middle=EMA20, Upper/Lower=Middle ± 2.0×ATR(10, RMA)',
      'ATR=RMA(TrueRange, 10), 밴드 폭=변동성 크기',
      'Middle ${snapshot.middle.toStringAsFixed(3)} / Upper ${snapshot.upper.toStringAsFixed(3)} / Lower ${snapshot.lower.toStringAsFixed(3)}',
      '$positionLabel / $squeezeLabel (BB(20,2) 대비)',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '위치 ${position.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $squeezeLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $positionLabel',
    ),
  );
}

// ---------------------------------------------------------------------------
// Parabolic SAR
// ---------------------------------------------------------------------------
final class ParabolicSarSnapshot {
  const ParabolicSarSnapshot({
    required this.sar,
    required this.isLong,
    required this.flipped,
    required this.close,
    required this.accelerationFactor,
    required this.extremePoint,
  });

  final double sar;
  final bool isLong;
  final bool flipped;
  final double close;
  final double accelerationFactor;
  final double extremePoint;

  /// 가격 대비 SAR 위치를 % 거리로. 롱이면 양수, 숏이면 음수.
  double get distancePercent =>
      close == 0 ? 0.0 : (close - sar) / close * 100;
}

/// 표준 Wilder Parabolic SAR. 롱/숏 플립, EP·AF 갱신, 직전 두 봉 극값
/// 침범 클램프를 포함한다. 반환 시리즈는 봉당 SAR 값(초기 봉은 null).
ParabolicSarSnapshot? parabolicSarSnapshot(
  List<MarketChartBar> bars, {
  double start = 0.02,
  double step = 0.02,
  double maxAf = 0.2,
}) {
  if (bars.length < 3) return null;
  var isLong = bars[1].close >= bars[0].close;
  var sar = isLong ? bars[0].low : bars[0].high;
  var extremePoint = isLong ? bars[1].high : bars[1].low;
  var af = start;
  var flipped = false;
  var priorIsLong = isLong;
  for (var i = 2; i < bars.length; i += 1) {
    priorIsLong = isLong;
    sar = sar + af * (extremePoint - sar);
    if (isLong) {
      // 롱 SAR은 직전 두 봉의 저가를 넘어설 수 없다.
      sar = math.min(sar, bars[i - 1].low);
      sar = math.min(sar, bars[i - 2].low);
      if (bars[i].low < sar) {
        // 숏 반전.
        isLong = false;
        sar = extremePoint;
        extremePoint = bars[i].low;
        af = start;
      } else if (bars[i].high > extremePoint) {
        extremePoint = bars[i].high;
        af = math.min(af + step, maxAf);
      }
    } else {
      sar = math.max(sar, bars[i - 1].high);
      sar = math.max(sar, bars[i - 2].high);
      if (bars[i].high > sar) {
        // 롱 반전.
        isLong = true;
        sar = extremePoint;
        extremePoint = bars[i].high;
        af = start;
      } else if (bars[i].low < extremePoint) {
        extremePoint = bars[i].low;
        af = math.min(af + step, maxAf);
      }
    }
    flipped = isLong != priorIsLong;
  }
  return ParabolicSarSnapshot(
    sar: sar,
    isLong: isLong,
    flipped: flipped,
    close: bars.last.close,
    accelerationFactor: af,
    extremePoint: extremePoint,
  );
}

/// 봉당 SAR 값 시리즈(차트 오버레이용). 초기 2봉은 null.
/// [parabolicSarSnapshot]과 동일한 재귀 규칙을 사용한다.
List<double?> parabolicSarSeries(
  List<MarketChartBar> bars, {
  double start = 0.02,
  double step = 0.02,
  double maxAf = 0.2,
}) {
  final out = List<double?>.filled(bars.length, null);
  if (bars.length < 3) return out;
  var isLong = bars[1].close >= bars[0].close;
  var sar = isLong ? bars[0].low : bars[0].high;
  var extremePoint = isLong ? bars[1].high : bars[1].low;
  var af = start;
  for (var i = 2; i < bars.length; i += 1) {
    sar = sar + af * (extremePoint - sar);
    if (isLong) {
      sar = math.min(sar, bars[i - 1].low);
      sar = math.min(sar, bars[i - 2].low);
      if (bars[i].low < sar) {
        isLong = false;
        sar = extremePoint;
        extremePoint = bars[i].low;
        af = start;
      } else if (bars[i].high > extremePoint) {
        extremePoint = bars[i].high;
        af = math.min(af + step, maxAf);
      }
    } else {
      sar = math.max(sar, bars[i - 1].high);
      sar = math.max(sar, bars[i - 2].high);
      if (bars[i].high > sar) {
        isLong = true;
        sar = extremePoint;
        extremePoint = bars[i].high;
        af = start;
      } else if (bars[i].low < extremePoint) {
        extremePoint = bars[i].low;
        af = math.min(af + step, maxAf);
      }
    }
    out[i] = sar;
  }
  return out;
}

IndicatorStatus _parabolicSar(List<MarketChartBar> bars) {
  const family = IndicatorFamily.parabolicSar;
  if (bars.length < 6) {
    return indicatorUnavailable(family, 'Parabolic SAR 차트 데이터 부족: 6개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final snapshot = parabolicSarSnapshot(bars);
  if (snapshot == null || !snapshot.sar.isFinite) {
    return indicatorUnavailable(family, 'Parabolic SAR 계산 데이터 부족');
  }
  final isLong = snapshot.isLong;
  final flipped = snapshot.flipped;
  final distance = snapshot.distancePercent;
  final state = isLong
      ? (flipped ? IndicatorSignalState.strongBuy : IndicatorSignalState.buy)
      : (flipped ? IndicatorSignalState.danger : IndicatorSignalState.avoid);
  final trendLabel = isLong ? '상승 추세(SAR 아래)' : '하락 추세(SAR 위)';
  final flipLabel = flipped ? '방금 전환' : '추세 유지';
  final qualityScore = (isLong
          ? (50 +
              distance.clamp(0.0, 6.0) / 6.0 * 30 +
              (snapshot.accelerationFactor / 0.2) * 20)
          : 0.0)
      .clamp(0.0, 100.0);
  final riskScore = (isLong
          ? (1.0 - (distance.clamp(0.0, 6.0) / 6.0)) * 40
          : 60 + distance.abs().clamp(0.0, 6.0) / 6.0 * 40)
      .clamp(0.0, 100.0);
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: snapshot.sar,
    metrics: {
      'parabolicSarStart': 0.02,
      'parabolicSarStep': 0.02,
      'parabolicSarMax': 0.2,
      'parabolicSarValue': snapshot.sar,
      'parabolicSarClose': snapshot.close,
      'parabolicSarDistancePercent': distance,
      'parabolicSarDirection': isLong ? 1.0 : -1.0,
      'parabolicSarFlipState': flipped ? 1.0 : 0.0,
      'parabolicSarAccelerationFactor': snapshot.accelerationFactor,
      'parabolicSarTrendQualityScore': qualityScore,
      'parabolicSarFlipRiskScore': riskScore,
    },
    reason:
        'PSAR(0.02/0.2) ${snapshot.sar.toStringAsFixed(2)} / $trendLabel / $flipLabel',
    detailLines: [
      'Parabolic SAR: 재귀 SAR=SAR+AF×(EP−SAR), start 0.02·inc 0.02·max 0.2',
      '가격이 SAR을 침범하면 롱/숏 플립, 직전 2봉 극값으로 SAR 클램프',
      'SAR ${snapshot.sar.toStringAsFixed(3)} / 종가 ${snapshot.close.toStringAsFixed(3)} / AF ${snapshot.accelerationFactor.toStringAsFixed(2)}',
      '$trendLabel / $flipLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'SAR ${snapshot.sar.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $flipLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $trendLabel',
    ),
  );
}

// ---------------------------------------------------------------------------
// Hull Moving Average
// ---------------------------------------------------------------------------
final class HullMaSnapshot {
  const HullMaSnapshot({
    required this.hma,
    required this.priorHma,
    required this.close,
    this.hmaLong,
  });

  final double hma;
  final double priorHma;
  final double close;
  final double? hmaLong;

  bool get rising => hma > priorHma;
}

/// HMA 시리즈. HMA(n)=WMA(2·WMA(n/2)−WMA(n), round(√n)).
List<double?> hullMaSeries(List<MarketChartBar> bars, int period) {
  final closes = bars.map<double?>((bar) => bar.close).toList();
  final half = (period / 2).floor();
  final sqrtLength = math.sqrt(period).round();
  final wmaHalf = _wmaSeries(closes, half);
  final wmaFull = _wmaSeries(closes, period);
  final raw = <double?>[
    for (var i = 0; i < closes.length; i += 1)
      (wmaHalf[i] == null || wmaFull[i] == null)
          ? null
          : 2 * wmaHalf[i]! - wmaFull[i]!,
  ];
  return _wmaSeries(raw, sqrtLength);
}

HullMaSnapshot? hullMovingAverageSnapshot(
  List<MarketChartBar> bars, {
  int period = 9,
  int longPeriod = 55,
}) {
  final hma = hullMaSeries(bars, period);
  if (hma.length < 2) return null;
  final last = hma.last;
  final prior = hma[hma.length - 2];
  if (last == null || prior == null) return null;
  final longSeries = hullMaSeries(bars, longPeriod);
  return HullMaSnapshot(
    hma: last,
    priorHma: prior,
    close: bars.last.close,
    hmaLong: longSeries.isEmpty ? null : longSeries.last,
  );
}

IndicatorStatus _hullMovingAverage(List<MarketChartBar> bars) {
  const family = IndicatorFamily.hullMovingAverage;
  // 신규 지표 버그픽스: HMA(9)는 마지막·직전 두 값이 모두 있어야 rising을
  // 판정하는데, WMA(9)→raw→WMA(√9=3) 파이프라인상 직전 HMA는 12번째 봉에서야
  // 확정된다(11봉이면 priorHma가 null → snapshot null). 임계를 11→12로 교정.
  if (bars.length < 12) {
    return indicatorUnavailable(family, 'Hull MA 차트 데이터 부족: 12개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final snapshot = hullMovingAverageSnapshot(bars);
  if (snapshot == null || !snapshot.hma.isFinite) {
    return indicatorUnavailable(family, 'Hull MA 계산 데이터 부족');
  }
  final close = snapshot.close;
  final hma = snapshot.hma;
  final rising = snapshot.rising;
  final above = close >= hma;
  final hmaLong = snapshot.hmaLong;
  final slopePercent = snapshot.priorHma == 0
      ? 0.0
      : (hma - snapshot.priorHma) / snapshot.priorHma * 100;
  final state = above && rising
      ? (hmaLong != null && hma > hmaLong
          ? IndicatorSignalState.strongBuy
          : IndicatorSignalState.buy)
      : above
      ? IndicatorSignalState.healthy
      : !above && !rising
      ? (hmaLong != null && hma < hmaLong
          ? IndicatorSignalState.avoid
          : IndicatorSignalState.danger)
      : IndicatorSignalState.caution;
  final trendLabel = rising ? 'HMA 상승' : 'HMA 하락';
  final positionLabel = above ? '가격 > HMA' : '가격 < HMA';
  final regimeLabel = hmaLong == null
      ? '장기 미확정'
      : hma >= hmaLong
      ? '장기 정배열'
      : '장기 역배열';
  final qualityScore = ((above ? 1.0 : 0.0) * 40 +
          (rising ? 1.0 : 0.0) * 35 +
          (hmaLong != null && hma > hmaLong ? 1.0 : 0.0) * 25)
      .clamp(0.0, 100.0);
  final riskScore = ((above ? 0.0 : 1.0) * 40 +
          (rising ? 0.0 : 1.0) * 35 +
          (hmaLong != null && hma < hmaLong ? 1.0 : 0.0) * 25)
      .clamp(0.0, 100.0);
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: slopePercent,
    metrics: {
      'hullPeriod': 9,
      'hullLongPeriod': 55,
      'hullHma': hma,
      'hullPriorHma': snapshot.priorHma,
      'hullClose': close,
      'hullSlopePercent': slopePercent,
      'hullHmaLong': ?hmaLong,
      'hullPositionState': above ? 1.0 : -1.0,
      'hullSlopeState': rising ? 1.0 : -1.0,
      'hullTrendQualityScore': qualityScore,
      'hullReversalRiskScore': riskScore,
    },
    reason:
        'Hull MA(9) ${hma.toStringAsFixed(2)} / $positionLabel / $trendLabel / $regimeLabel',
    detailLines: [
      'HMA(n)=WMA(2·WMA(n/2)−WMA(n), round(√n)), 기본 9 · 장기 보조 55',
      'HMA9 ${hma.toStringAsFixed(3)} (기울기 ${slopePercent.toStringAsFixed(2)}%)',
      if (hmaLong != null) 'HMA55 ${hmaLong.toStringAsFixed(3)} · $regimeLabel',
      '$positionLabel / $trendLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'HMA ${hma.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $trendLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $positionLabel',
    ),
  );
}

// ===========================================================================
// 페이즈 4 봉형태·미시구조 실험 지표 (report-only)
//
// 공통 계약: 룩백 부족·손상 입력·정의상 미정의(c=l 등)는 0으로 숨기지 않고
// 데이터 부족(unavailable)으로 표면화한다. delta 시프트는 d≥1이라 룩어헤드가
// 없다. 신호는 카드 표시 전용이며 전략 설정·주문을 건드리지 않는다.
// ===========================================================================

/// 봉내부 강도: (종가−시가)/((고−저)+0.001)을 5일 SMA로 평활한 시리즈.
/// 분모에 0.001을 더해 doji(고=저)에서도 0으로 정의된다.
List<double?> intrabarStrengthSeries(List<MarketChartBar> bars) {
  final raw = [
    for (final bar in bars)
      (bar.close - bar.open) / ((bar.high - bar.low) + 0.001),
  ];
  return [
    for (final value in _smaNullableSeries(raw, 5))
      value.isNaN ? null : value,
  ];
}

IndicatorStatus _intrabarStrength(List<MarketChartBar> bars) {
  const family = IndicatorFamily.intrabarStrength;
  if (bars.length < 6) {
    return indicatorUnavailable(family, '봉내부 강도 차트 데이터 부족: 6개 필요');
  }
  if (!_hasFiniteOhlcBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final series = intrabarStrengthSeries(bars);
  final smoothed = series.last;
  final prior = series[series.length - 2];
  if (smoothed == null || !smoothed.isFinite) {
    return indicatorUnavailable(family, '봉내부 강도 계산 데이터 부족');
  }
  final slope = (prior == null || !prior.isFinite) ? 0.0 : smoothed - prior;
  final state = smoothed >= 0.5
      ? IndicatorSignalState.strongBuy
      : smoothed >= 0.2
      ? IndicatorSignalState.buy
      : smoothed >= 0.05
      ? IndicatorSignalState.healthy
      : smoothed <= -0.5
      ? IndicatorSignalState.avoid
      : smoothed <= -0.2
      ? IndicatorSignalState.danger
      : smoothed <= -0.05
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final normalized = (smoothed.clamp(-1.0, 1.0) + 1) / 2;
  final qualityScore = (normalized * 100).clamp(0.0, 100.0);
  final riskScore = ((1 - normalized) * 100).clamp(0.0, 100.0);
  final positionLabel = smoothed >= 0
      ? '종가가 봉 상단(매수 우위)'
      : '종가가 봉 하단(매도 우위)';
  final slopeLabel = slope > 0 ? '강도 상승' : slope < 0 ? '강도 하락' : '강도 보합';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: smoothed,
    metrics: {
      'intrabarStrengthSmoothed': smoothed,
      'intrabarStrengthSlope': slope,
      'intrabarStrengthSmoothingPeriod': 5,
      'intrabarStrengthQualityScore': qualityScore,
      'intrabarStrengthReversalRiskScore': riskScore,
    },
    reason:
        '봉내부 강도 ${smoothed.toStringAsFixed(3)} / $positionLabel / $slopeLabel',
    detailLines: [
      '봉내부 강도 = (종가−시가)/((고−저)+0.001), 5일 SMA 평활',
      '+1에 가까울수록 종가가 봉 상단, −1에 가까울수록 봉 하단에서 마감',
      '평활 ${smoothed.toStringAsFixed(4)} / 기울기 ${slope.toStringAsFixed(4)}',
      '$positionLabel / $slopeLabel',
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '강도 ${smoothed.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $slopeLabel',
      blockerRiskValue: '${_compactScore('위험', riskScore)} / $positionLabel',
    ),
  );
}

/// 봉위치 항(c−l 분모): ((c−l)−(h−c))/(c−l). c=l이면 정의되지 않아 NaN.
double _barPositionTermCloseLow(MarketChartBar bar) {
  final denom = bar.close - bar.low;
  if (denom == 0) return double.nan;
  return ((bar.close - bar.low) - (bar.high - bar.close)) / denom;
}

IndicatorStatus _barPositionReversal9(List<MarketChartBar> bars) {
  const family = IndicatorFamily.barPositionReversal9;
  if (bars.length < 10) {
    return indicatorUnavailable(family, '봉위치 반전 차트 데이터 부족: 10개 필요');
  }
  if (!_hasFiniteOhlcBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final current = _barPositionTermCloseLow(bars[bars.length - 1]);
  final prior = _barPositionTermCloseLow(bars[bars.length - 10]);
  if (!current.isFinite || !prior.isFinite) {
    return indicatorUnavailable(family, '봉위치 반전 계산 불가: 종가=저가 구간');
  }
  // −delta(term, 9) = term[t−9] − term[t]. 위치가 내려갔을수록 양수(반전 후보).
  final reversal = prior - current;
  final state = reversal >= 1.5
      ? IndicatorSignalState.strongBuy
      : reversal >= 0.5
      ? IndicatorSignalState.buy
      : reversal >= 0.15
      ? IndicatorSignalState.healthy
      : reversal <= -1.5
      ? IndicatorSignalState.avoid
      : reversal <= -0.5
      ? IndicatorSignalState.danger
      : reversal <= -0.15
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final normalized = (reversal.clamp(-2.0, 2.0) + 2) / 4;
  final qualityScore = (normalized * 100).clamp(0.0, 100.0);
  final riskScore = ((1 - normalized) * 100).clamp(0.0, 100.0);
  final directionLabel = reversal > 0
      ? '위치 하락 후 반등 여지'
      : reversal < 0
      ? '위치 상승(과열 여지)'
      : '위치 변화 없음';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: reversal,
    metrics: {
      'barPositionReversalValue': reversal,
      'barPositionReversalCurrentTerm': current,
      'barPositionReversalPriorTerm': prior,
      'barPositionReversalLag': 9,
      'barPositionReversalQualityScore': qualityScore,
      'barPositionReversalRiskScore': riskScore,
    },
    reason:
        '봉위치 반전9 ${reversal.toStringAsFixed(3)} / $directionLabel',
    detailLines: [
      '봉위치 반전 = −Δ₉(((c−l)−(h−c))/(c−l)) = 9봉 전 위치 − 현재 위치',
      '양수면 최근 종가 위치가 낮아진 것(역추세 반등 후보)',
      '현재 항 ${current.toStringAsFixed(4)} / 9봉 전 항 ${prior.toStringAsFixed(4)}',
      directionLabel,
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '반전 ${reversal.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $directionLabel',
      blockerRiskValue: _compactScore('위험', riskScore),
    ),
  );
}

/// 봉위치 항(h−l 분모, ε 포함): ((c−l)−(h−c))/((h−l)+0.001), 범위 대체로 [−1, 1].
double _barPositionTermHighLow(MarketChartBar bar) {
  return ((bar.close - bar.low) - (bar.high - bar.close)) /
      ((bar.high - bar.low) + 0.001);
}

/// 봉위치 델타 1일: −Δ₁(term)을 5일 SMA로 평활한 시리즈.
List<double?> barPositionDelta1Series(List<MarketChartBar> bars) {
  final terms = [for (final bar in bars) _barPositionTermHighLow(bar)];
  final delta = <double>[
    for (var index = 0; index < terms.length; index += 1)
      index == 0 ? double.nan : terms[index - 1] - terms[index],
  ];
  return [
    for (final value in _smaNullableSeries(delta, 5))
      value.isNaN ? null : value,
  ];
}

IndicatorStatus _barPositionDelta1(List<MarketChartBar> bars) {
  const family = IndicatorFamily.barPositionDelta1;
  if (bars.length < 6) {
    return indicatorUnavailable(family, '봉위치 델타 차트 데이터 부족: 6개 필요');
  }
  if (!_hasFiniteOhlcBars(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final series = barPositionDelta1Series(bars);
  final smoothed = series.last;
  if (smoothed == null || !smoothed.isFinite) {
    return indicatorUnavailable(family, '봉위치 델타 계산 데이터 부족');
  }
  final state = smoothed >= 1.0
      ? IndicatorSignalState.strongBuy
      : smoothed >= 0.5
      ? IndicatorSignalState.buy
      : smoothed >= 0.15
      ? IndicatorSignalState.healthy
      : smoothed <= -1.0
      ? IndicatorSignalState.avoid
      : smoothed <= -0.5
      ? IndicatorSignalState.danger
      : smoothed <= -0.15
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final normalized = (smoothed.clamp(-2.0, 2.0) + 2) / 4;
  final qualityScore = (normalized * 100).clamp(0.0, 100.0);
  final riskScore = ((1 - normalized) * 100).clamp(0.0, 100.0);
  final directionLabel = smoothed > 0
      ? '단기 위치 하락 후 반등 압력'
      : smoothed < 0
      ? '단기 위치 상승 압력'
      : '단기 위치 균형';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: smoothed,
    metrics: {
      'barPositionDeltaSmoothed': smoothed,
      'barPositionDeltaSmoothingPeriod': 5,
      'barPositionDeltaQualityScore': qualityScore,
      'barPositionDeltaRiskScore': riskScore,
    },
    reason:
        '봉위치 델타1 ${smoothed.toStringAsFixed(3)} / $directionLabel',
    detailLines: [
      '봉위치 델타 = −Δ₁(((c−l)−(h−c))/((h−l)+0.001)), 5일 SMA 평활',
      '양수면 최근 종가 위치가 낮아졌다가 되돌리는 단기 반전 압력',
      '평활 ${smoothed.toStringAsFixed(4)}',
      directionLabel,
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '델타 ${smoothed.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $directionLabel',
      blockerRiskValue: _compactScore('위험', riskScore),
    ),
  );
}

IndicatorStatus _high52wRatio(List<MarketChartBar> bars) {
  const family = IndicatorFamily.high52wRatio;
  if (bars.length < 252) {
    return indicatorUnavailable(family, '52주 신고가 비율 차트 데이터 부족: 252개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final window = bars.sublist(bars.length - 252);
  final maxClose = window.map((bar) => bar.close).reduce(maxDouble);
  final close = bars.last.close;
  if (!(maxClose > 0)) {
    return indicatorUnavailable(family, '52주 최고가 계산 불가');
  }
  final ratio = close / maxClose;
  final state = ratio >= 0.98
      ? IndicatorSignalState.strongBuy
      : ratio >= 0.95
      ? IndicatorSignalState.buy
      : ratio >= 0.85
      ? IndicatorSignalState.healthy
      : ratio >= 0.75
      ? IndicatorSignalState.neutral
      : ratio >= 0.70
      ? IndicatorSignalState.caution
      : ratio >= 0.50
      ? IndicatorSignalState.danger
      : IndicatorSignalState.avoid;
  final qualityScore = (((ratio - 0.5) / 0.5).clamp(0.0, 1.0) * 100)
      .clamp(0.0, 100.0);
  final drawdownPct = (1 - ratio) * 100;
  final riskScore = (((1 - ratio) / 0.5).clamp(0.0, 1.0) * 100)
      .clamp(0.0, 100.0);
  final proximityLabel = ratio >= 0.95
      ? '52주 신고가 근접'
      : ratio >= 0.70
      ? '고점 대비 조정 구간'
      : '고점 대비 크게 이탈';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: ratio,
    metrics: {
      'high52wRatio': ratio,
      'high52wMaxClose': maxClose,
      'high52wClose': close,
      'high52wDrawdownPct': drawdownPct,
      'high52wLookback': 252,
      'high52wRatioQualityScore': qualityScore,
      'high52wRatioDrawdownRiskScore': riskScore,
    },
    reason:
        '52주 신고가 비율 ${(ratio * 100).toStringAsFixed(1)}% / $proximityLabel',
    detailLines: [
      '52주 신고가 비율 = 종가 / 252일 최고 종가',
      '1.0(100%)이면 52주 신고가, 낮을수록 고점 대비 이탈',
      '비율 ${ratio.toStringAsFixed(4)} / 고점 대비 −${drawdownPct.toStringAsFixed(1)}%',
      proximityLabel,
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '${(ratio * 100).toStringAsFixed(1)}%',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $proximityLabel',
      blockerRiskValue:
          '${_compactScore('위험', riskScore)} / 고점−${drawdownPct.toStringAsFixed(1)}%',
    ),
  );
}

IndicatorStatus _carhartMomentum(List<MarketChartBar> bars) {
  const family = IndicatorFamily.carhartMomentum;
  if (bars.length < 253) {
    return indicatorUnavailable(family, 'Carhart 모멘텀 차트 데이터 부족: 253개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final close = bars.last.close;
  final close21 = bars[bars.length - 1 - 21].close;
  final close252 = bars[bars.length - 1 - 252].close;
  if (!(close21 > 0) || !(close252 > 0)) {
    return indicatorUnavailable(family, 'Carhart 모멘텀 기준 종가 손상');
  }
  final ret21 = close / close21 - 1;
  final ret252 = close / close252 - 1;
  // 12−1 모멘텀: 최근 1개월(단기 반전) 제거한 12개월 모멘텀.
  final momentum = ret252 - ret21;
  final state = momentum >= 0.5
      ? IndicatorSignalState.strongBuy
      : momentum >= 0.2
      ? IndicatorSignalState.buy
      : momentum >= 0.05
      ? IndicatorSignalState.healthy
      : momentum <= -0.5
      ? IndicatorSignalState.avoid
      : momentum <= -0.2
      ? IndicatorSignalState.danger
      : momentum <= -0.05
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final normalized = (momentum.clamp(-1.0, 1.0) + 1) / 2;
  final qualityScore = (normalized * 100).clamp(0.0, 100.0);
  final riskScore = ((1 - normalized) * 100).clamp(0.0, 100.0);
  final momentumLabel = momentum > 0 ? '중기 모멘텀 우위' : '중기 모멘텀 열위';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: momentum,
    metrics: {
      'carhartMomentum': momentum,
      'carhartReturn252': ret252,
      'carhartReturn21': ret21,
      'carhartMomentumQualityScore': qualityScore,
      'carhartMomentumRiskScore': riskScore,
    },
    reason:
        'Carhart 모멘텀 ${(momentum * 100).toStringAsFixed(1)}% / $momentumLabel',
    detailLines: [
      'Carhart 12−1 모멘텀 = ret(252) − ret(21)',
      '최근 1개월 단기 반전을 제외한 중기 상대 성과',
      'ret252 ${(ret252 * 100).toStringAsFixed(1)}% / ret21 ${(ret21 * 100).toStringAsFixed(1)}%',
      momentumLabel,
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '${(momentum * 100).toStringAsFixed(1)}%',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $momentumLabel',
      blockerRiskValue: _compactScore('위험', riskScore),
    ),
  );
}

/// 표본 왜도(모집단 적률 기반 g1). σ=0(변화 없는 수익률)이면 NaN을 돌려준다.
double _sampleSkewness(List<double> values) {
  final count = values.length;
  if (count < 3) return double.nan;
  final mean = average(values);
  var m2 = 0.0;
  var m3 = 0.0;
  for (final value in values) {
    final delta = value - mean;
    m2 += delta * delta;
    m3 += delta * delta * delta;
  }
  m2 /= count;
  m3 /= count;
  if (m2 <= 0) return double.nan;
  return m3 / math.pow(m2, 1.5);
}

IndicatorStatus _returnSkew60(List<MarketChartBar> bars) {
  const family = IndicatorFamily.returnSkew60;
  if (bars.length < 61) {
    return indicatorUnavailable(family, '수익률 왜도 차트 데이터 부족: 61개 필요');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  final closes = bars.map((bar) => bar.close).toList();
  final returns = <double>[
    for (var index = 1; index < closes.length; index += 1)
      closes[index] / closes[index - 1] - 1,
  ];
  final window = returns.sublist(returns.length - 60);
  final skew = _sampleSkewness(window);
  if (!skew.isFinite) {
    return indicatorUnavailable(family, '수익률 왜도 계산 불가: 변동 없음');
  }
  // 지표 = −왜도. 음의 왜도(급락 꼬리) → 지표 양수 → 스트레스.
  final indicator = -skew;
  final state = indicator <= -0.5
      ? IndicatorSignalState.buy
      : indicator <= -0.15
      ? IndicatorSignalState.healthy
      : indicator >= 0.8
      ? IndicatorSignalState.avoid
      : indicator >= 0.4
      ? IndicatorSignalState.danger
      : indicator >= 0.15
      ? IndicatorSignalState.caution
      : IndicatorSignalState.neutral;
  final calm = (skew.clamp(-1.5, 1.5) + 1.5) / 3;
  final stress = (indicator.clamp(-1.5, 1.5) + 1.5) / 3;
  final qualityScore = (calm * 100).clamp(0.0, 100.0);
  final riskScore = (stress * 100).clamp(0.0, 100.0);
  final skewLabel = skew > 0.15
      ? '상방 꼬리(우호적)'
      : skew < -0.15
      ? '하방 꼬리(스트레스)'
      : '대칭 분포';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: indicator,
    metrics: {
      'returnSkewIndicator': indicator,
      'returnSkewRaw': skew,
      'returnSkewLookback': 60,
      'returnSkewCalmQualityScore': qualityScore,
      'returnSkewStressRiskScore': riskScore,
    },
    reason:
        '수익률 왜도60 −왜도 ${indicator.toStringAsFixed(3)} / $skewLabel',
    detailLines: [
      '수익률 왜도 지표 = −skew(일간수익률, 60)',
      '음의 왜도(하방 꼬리)는 양수 지표로 나와 스트레스를 표면화',
      '원 왜도 ${skew.toStringAsFixed(4)} / 지표 ${indicator.toStringAsFixed(4)}',
      skewLabel,
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: '−왜도 ${indicator.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $skewLabel',
      blockerRiskValue: _compactScore('위험', riskScore),
    ),
  );
}

/// 시간 정렬된 종목·벤치마크 일간수익률 쌍. 두 종가가 모두 있는 거래일만
/// 사용하며, 연속한 정렬 거래일 사이의 수익률만 짝짓는다.
List<({double asset, double bench})> _alignedReturnPairs(
  List<MarketChartBar> bars,
  List<MarketChartBar> benchmarkBars,
) {
  final benchmarkByTime = {
    for (final bar in benchmarkBars) bar.time.toUtc(): bar.close,
  };
  final aligned = <({double asset, double bench})>[];
  for (final bar in bars) {
    final benchmarkClose = benchmarkByTime[bar.time.toUtc()];
    if (benchmarkClose == null || benchmarkClose <= 0 || bar.close <= 0) {
      continue;
    }
    aligned.add((asset: bar.close, bench: benchmarkClose));
  }
  return [
    for (var index = 1; index < aligned.length; index += 1)
      (
        asset: aligned[index].asset / aligned[index - 1].asset - 1,
        bench: aligned[index].bench / aligned[index - 1].bench - 1,
      ),
  ];
}

IndicatorStatus _rollingBeta252(
  List<MarketChartBar> bars,
  List<MarketChartBar> benchmarkBars,
) {
  const family = IndicatorFamily.rollingBeta252;
  if (bars.length < 253) {
    return indicatorUnavailable(family, '롤링 베타 차트 데이터 부족: 253개 필요');
  }
  if (benchmarkBars.length < 253) {
    return indicatorUnavailable(family, '벤치마크 데이터 없음');
  }
  if (!_hasFinitePositiveCloses(bars)) {
    return indicatorUnavailable(family, '비정상 차트 데이터 포함');
  }
  if (!_hasFiniteBenchmarkCloses(benchmarkBars)) {
    return indicatorUnavailable(family, '비정상 벤치마크 데이터 포함');
  }
  final pairs = _alignedReturnPairs(bars, benchmarkBars);
  if (pairs.length < 252) {
    return indicatorUnavailable(family, '정렬된 벤치마크 데이터 부족: 252개 필요');
  }
  final window = pairs.sublist(pairs.length - 252);
  final assetMean = average([for (final pair in window) pair.asset]);
  final benchMean = average([for (final pair in window) pair.bench]);
  var covariance = 0.0;
  var benchVariance = 0.0;
  for (final pair in window) {
    final assetDelta = pair.asset - assetMean;
    final benchDelta = pair.bench - benchMean;
    covariance += assetDelta * benchDelta;
    benchVariance += benchDelta * benchDelta;
  }
  if (!(benchVariance > 0)) {
    return indicatorUnavailable(family, '롤링 베타 계산 불가: 벤치마크 분산 0');
  }
  final beta = covariance / benchVariance;
  // 위험선호 레짐 프록시: SOXL(3배)이 벤치마크 변동을 얼마나 증폭하는지.
  // 베타가 높을수록 위험선호(리스크온)이자 하방 증폭 위험도 함께 커진다.
  final state = beta >= 2.5
      ? IndicatorSignalState.strongBuy
      : beta >= 2.0
      ? IndicatorSignalState.buy
      : beta >= 1.5
      ? IndicatorSignalState.healthy
      : beta >= 1.0
      ? IndicatorSignalState.neutral
      : beta >= 0.5
      ? IndicatorSignalState.caution
      : beta >= 0.0
      ? IndicatorSignalState.danger
      : IndicatorSignalState.avoid;
  final qualityScore = ((beta.clamp(0.0, 3.0)) / 3 * 100).clamp(0.0, 100.0);
  final riskScore = ((beta.clamp(0.0, 4.0)) / 4 * 100).clamp(0.0, 100.0);
  final regimeLabel = beta >= 2.0
      ? '위험선호(리스크온)'
      : beta >= 1.0
      ? '중립 레짐'
      : beta >= 0
      ? '위험회피(리스크오프)'
      : '벤치마크 역행(이상)';
  final entry = indicatorEntry(family);
  return IndicatorStatus.available(
    family: family,
    title: entry.title,
    subtitle: entry.subtitle,
    state: state,
    value: beta,
    metrics: {
      'rollingBeta': beta,
      'rollingBetaCovariance': covariance / window.length,
      'rollingBetaBenchVariance': benchVariance / window.length,
      'rollingBetaLookback': 252,
      'rollingBetaRiskAppetiteQualityScore': qualityScore,
      'rollingBetaLeverageRiskScore': riskScore,
    },
    reason:
        '롤링 베타252 ${beta.toStringAsFixed(2)} / $regimeLabel',
    detailLines: [
      '롤링 베타 = Cov(종목수익률, 벤치마크수익률, 252) / Var(벤치마크, 252)',
      '벤치마크는 상대강도 계산과 같은 시세를 시간 정렬해 사용',
      '베타 ${beta.toStringAsFixed(3)} / 252일 롤링',
      regimeLabel,
    ],
    compactDecision: CompactCardDecision.available(
      stateOrScore: state.label,
      primaryValue: 'β ${beta.toStringAsFixed(2)}',
      confirmationValue: '${_compactScore('품질', qualityScore)} / $regimeLabel',
      blockerRiskValue: _compactScore('위험', riskScore),
    ),
  );
}
