import 'package:flutter/material.dart';

import '../compact_card_decision.dart';
import '../../presentation/theme/colors.dart';

enum IndicatorSignalState {
  strongBuy,
  buy,
  healthy,
  neutral,
  caution,
  danger,
  avoid;

  String get label {
    return switch (this) {
      IndicatorSignalState.strongBuy => '사도 됨',
      IndicatorSignalState.buy => '매수/보유',
      IndicatorSignalState.healthy => '양호',
      IndicatorSignalState.neutral => '관망',
      IndicatorSignalState.caution => '주의',
      IndicatorSignalState.danger => '위험',
      IndicatorSignalState.avoid => '사면 안됨',
    };
  }

  Color get color {
    return switch (this) {
      IndicatorSignalState.strongBuy => AppColors.indicatorStrongBuy,
      IndicatorSignalState.buy => AppColors.indicatorBuy,
      IndicatorSignalState.healthy => AppColors.indicatorHealthy,
      IndicatorSignalState.neutral => AppColors.indicatorNeutral,
      IndicatorSignalState.caution => AppColors.indicatorCaution,
      IndicatorSignalState.danger => AppColors.indicatorDanger,
      IndicatorSignalState.avoid => AppColors.indicatorAvoid,
    };
  }
}

enum IndicatorAvailability { available, unavailable }

enum IndicatorFamily {
  relativeStrength,
  mansfieldRelativeStrength,
  trendTemplate,
  squeezeMomentum,
  macd,
  rsiStochRsi,
  bollingerBands,
  ichimokuCloud,
  smartMoneyConcept,
  overlays,
  anchoredVwap,
  adxDmi,
  onBalanceVolume,
  volumeProfile,
  superTrend,
  trendlineBreaks,
  waveTrend,
  moneyFlowIndex,
  keltnerChannels,
  parabolicSar,
  hullMovingAverage,
  intrabarStrength,
  barPositionReversal9,
  barPositionDelta1,
  high52wRatio,
  carhartMomentum,
  returnSkew60,
  rollingBeta252,
}

/// The observations used for this calculation, distinct from UI refresh time.
final class IndicatorDataContext {
  const IndicatorDataContext({
    required this.priceAsOf,
    required this.barCount,
    required this.benchmarkSymbol,
    required this.benchmarkAsOf,
    required this.benchmarkFailed,
  });
  final DateTime? priceAsOf;
  final int barCount;
  final String benchmarkSymbol;
  final DateTime? benchmarkAsOf;
  final bool benchmarkFailed;
}

final class IndicatorStatus {
  const IndicatorStatus({
    required this.family,
    required this.title,
    required this.subtitle,
    required this.availability,
    this.state,
    this.reason = '',
    this.value,
    this.metrics = const {},
    this.detailLines = const [],
    this.dataContext,
    CompactCardDecision? compactDecision,
  }) : _compactDecision = compactDecision;

  factory IndicatorStatus.available({
    required IndicatorFamily family,
    required String title,
    required String subtitle,
    required IndicatorSignalState state,
    String reason = '',
    double? value,
    Map<String, double> metrics = const {},
    List<String> detailLines = const [],
    CompactCardDecision? compactDecision,
  }) {
    return IndicatorStatus(
      family: family,
      title: title,
      subtitle: subtitle,
      availability: IndicatorAvailability.available,
      state: state,
      reason: reason,
      value: value,
      metrics: metrics,
      detailLines: detailLines,
      compactDecision: compactDecision,
    );
  }

  factory IndicatorStatus.unavailable({
    required IndicatorFamily family,
    required String title,
    required String subtitle,
    required String reason,
  }) {
    return IndicatorStatus(
      family: family,
      title: title,
      subtitle: subtitle,
      availability: IndicatorAvailability.unavailable,
      reason: reason,
      detailLines: [reason],
      compactDecision: CompactCardDecision.unavailable(reason: reason),
    );
  }

  final IndicatorFamily family;
  final String title;
  final String subtitle;
  final IndicatorAvailability availability;
  final IndicatorSignalState? state;
  final String reason;
  final double? value;
  final Map<String, double> metrics;
  final List<String> detailLines;
  final CompactCardDecision? _compactDecision;

  final IndicatorDataContext? dataContext;

  IndicatorStatus withDataContext(IndicatorDataContext context) =>
      IndicatorStatus(
        family: family,
        title: title,
        subtitle: subtitle,
        availability: availability,
        state: state,
        reason: reason,
        value: value,
        metrics: metrics,
        detailLines: detailLines,
        compactDecision: _compactDecision,
        dataContext: context,
      );

  String get displayLabel {
    if (availability == IndicatorAvailability.unavailable) return '데이터 없음';
    return state?.label ?? '데이터 없음';
  }

  Color get color {
    if (availability == IndicatorAvailability.unavailable) {
      return AppColors.indicatorUnavailable;
    }
    return state?.color ?? AppColors.indicatorUnavailable;
  }

  CompactCardDecision get compactDecision {
    final decision = _compactDecision;
    if (decision != null) return decision;
    if (availability == IndicatorAvailability.unavailable) {
      return CompactCardDecision.unavailable(reason: reason);
    }
    return CompactCardDecision.available(
      stateOrScore: displayLabel,
      primaryValue: _formatCompactValue(value) ?? displayLabel,
      confirmationValue: state?.label ?? '확인 불가',
      blockerRiskValue: reason.isEmpty ? '특이사항 없음' : reason,
    );
  }
}

String? _formatCompactValue(double? value) {
  if (value == null || !value.isFinite) return null;
  final absolute = value.abs();
  if (absolute >= 100) return value.toStringAsFixed(0);
  if (absolute >= 10) return value.toStringAsFixed(1);
  return value.toStringAsFixed(2);
}

typedef IndicatorCalculator =
    IndicatorStatus Function({
      required List<dynamic> bars,
      required List<dynamic> benchmarkBars,
    });

final class IndicatorRegistryEntry {
  const IndicatorRegistryEntry({
    required this.family,
    required this.title,
    required this.subtitle,
    required this.requiredBars,
  });

  final IndicatorFamily family;
  final String title;
  final String subtitle;
  final int requiredBars;
}

const defaultIndicatorRegistry = [
  IndicatorRegistryEntry(
    family: IndicatorFamily.relativeStrength,
    title: 'RS',
    subtitle: '상대강도',
    requiredBars: 22,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.mansfieldRelativeStrength,
    title: 'Mansfield RS',
    subtitle: '정규화 상대강도',
    requiredBars: 260,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.trendTemplate,
    title: 'Trend Template',
    subtitle: '미너비니 추세 조건',
    requiredBars: 252,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.squeezeMomentum,
    title: 'Squeeze Momentum',
    subtitle: '변동성 압축/모멘텀',
    requiredBars: 39,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.macd,
    title: 'MACD',
    subtitle: '12/26 EMA 모멘텀',
    requiredBars: 35,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.rsiStochRsi,
    title: 'RSI/Stoch RSI',
    subtitle: 'Wilder RSI + Stoch RSI',
    requiredBars: 32,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.bollingerBands,
    title: 'Bollinger Bands',
    subtitle: 'SMA20 ± 2σ',
    requiredBars: 21,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.ichimokuCloud,
    title: 'Ichimoku Cloud',
    subtitle: '9/26/52 Kumo',
    requiredBars: 79,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.smartMoneyConcept,
    title: 'SMC',
    subtitle: 'BOS/CHOCH + OB',
    requiredBars: 21,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.overlays,
    title: 'Overlay',
    subtitle: 'Tether + Donchian',
    requiredBars: 50,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.anchoredVwap,
    title: 'Anchored VWAP',
    subtitle: '앵커 VWAP + 밴드',
    requiredBars: 20,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.adxDmi,
    title: 'ADX/DMI',
    subtitle: 'Wilder 추세 강도',
    requiredBars: 28,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.onBalanceVolume,
    title: 'OBV',
    subtitle: '거래량 누적 흐름',
    requiredBars: 20,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.volumeProfile,
    title: 'Volume Profile',
    subtitle: '일봉 근사 매물대',
    requiredBars: 20,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.superTrend,
    title: 'SuperTrend',
    subtitle: 'ATR 추세',
    requiredBars: 10,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.trendlineBreaks,
    title: 'Trendline Breaks',
    subtitle: '추세선 돌파',
    requiredBars: 29,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.waveTrend,
    title: 'WaveTrend',
    subtitle: 'LazyBear 모멘텀',
    requiredBars: 35,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.moneyFlowIndex,
    title: 'MFI',
    subtitle: '자금 흐름 지수',
    requiredBars: 15,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.keltnerChannels,
    title: 'Keltner Channels',
    subtitle: 'EMA20 ± 2×ATR',
    requiredBars: 20,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.parabolicSar,
    title: 'Parabolic SAR',
    subtitle: '추세 전환 추적',
    requiredBars: 6,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.hullMovingAverage,
    title: 'Hull MA',
    subtitle: 'HMA 9/55',
    requiredBars: 12,
  ),
  // 페이즈 4 봉형태·미시구조 실험 지표(report-only, 차트 미지원).
  IndicatorRegistryEntry(
    family: IndicatorFamily.intrabarStrength,
    title: '봉내부 강도',
    subtitle: '종가 위치 SMA5',
    requiredBars: 6,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.barPositionReversal9,
    title: '봉위치 반전',
    subtitle: '9일 위치 반전',
    requiredBars: 10,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.barPositionDelta1,
    title: '봉위치 델타',
    subtitle: '1일 위치 델타 SMA5',
    requiredBars: 6,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.high52wRatio,
    title: '52주 신고가 비율',
    subtitle: '종가/252일 최고',
    requiredBars: 252,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.carhartMomentum,
    title: 'Carhart 모멘텀',
    subtitle: '12−1개월 모멘텀',
    requiredBars: 253,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.returnSkew60,
    title: '수익률 왜도',
    subtitle: '60일 −왜도(스트레스)',
    requiredBars: 61,
  ),
  IndicatorRegistryEntry(
    family: IndicatorFamily.rollingBeta252,
    title: '롤링 베타',
    subtitle: '252일 벤치마크 베타',
    requiredBars: 253,
  ),
];
