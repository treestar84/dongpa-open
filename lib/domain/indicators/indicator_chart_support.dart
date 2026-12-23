import 'indicator_models.dart';

/// Explicit renderer capabilities; a guide describing a chart is not evidence
/// that this app implements it. Unsupported substitutes must never be painted.
class IndicatorChartSupport {
  const IndicatorChartSupport(
    this.available,
    this.description, {
    this.panel = false,
  });
  final bool available;
  final String description;
  final bool panel;
}

IndicatorChartSupport indicatorChartSupport(IndicatorFamily family) =>
    switch (family) {
      IndicatorFamily.macd => const IndicatorChartSupport(
        true,
        'MACD 히스토그램만 표시합니다. MACD선·시그널선은 표시하지 않습니다.',
        panel: true,
      ),
      IndicatorFamily.rsiStochRsi => const IndicatorChartSupport(
        true,
        'Wilder RSI(14)만 표시합니다. Stoch RSI는 표시하지 않습니다.',
        panel: true,
      ),
      IndicatorFamily.onBalanceVolume => const IndicatorChartSupport(
        true,
        'OBV 누적선을 표시합니다.',
        panel: true,
      ),
      IndicatorFamily.waveTrend => const IndicatorChartSupport(
        true,
        'WaveTrend WT1만 표시합니다. 교차선 WT2는 표시하지 않습니다.',
        panel: true,
      ),
      IndicatorFamily.moneyFlowIndex => const IndicatorChartSupport(
        true,
        'MFI(14)를 표시합니다.',
        panel: true,
      ),
      IndicatorFamily.bollingerBands => const IndicatorChartSupport(
        true,
        '20봉 중심선과 상·하단 밴드를 표시합니다.',
      ),
      IndicatorFamily.ichimokuCloud => const IndicatorChartSupport(
        false,
        '26봉 선행 이동을 반영하는 일목 구름 차트는 아직 지원하지 않습니다.',
      ),
      IndicatorFamily.trendTemplate => const IndicatorChartSupport(
        true,
        '50·200봉 평균선만 표시합니다. 추세 조건 전체를 그리는 것은 아닙니다.',
      ),
      IndicatorFamily.overlays => const IndicatorChartSupport(
        true,
        'Donchian 20봉 통로만 표시합니다. Tether 50봉 선은 표시하지 않습니다.',
      ),
      IndicatorFamily.superTrend => const IndicatorChartSupport(
        true,
        'SuperTrend 추종선을 표시합니다.',
      ),
      IndicatorFamily.keltnerChannels => const IndicatorChartSupport(
        true,
        'Keltner 중심선과 통로를 표시합니다.',
      ),
      IndicatorFamily.parabolicSar => const IndicatorChartSupport(
        true,
        'PSAR 값을 점 대신 선으로 연결해 표시합니다.',
      ),
      IndicatorFamily.hullMovingAverage => const IndicatorChartSupport(
        true,
        'Hull 9·55봉 평균선을 표시합니다.',
      ),
      IndicatorFamily.relativeStrength ||
      IndicatorFamily.mansfieldRelativeStrength => const IndicatorChartSupport(
        false,
        '비교 종목을 함께 사용하는 상대강도 차트는 아직 지원하지 않습니다.',
      ),
      IndicatorFamily.adxDmi => const IndicatorChartSupport(
        false,
        '실제 ADX·DI 시계열 차트는 아직 지원하지 않습니다.',
      ),
      IndicatorFamily.squeezeMomentum => const IndicatorChartSupport(
        false,
        '실제 Squeeze Momentum 시계열 차트는 아직 지원하지 않습니다.',
      ),
      IndicatorFamily.smartMoneyConcept => const IndicatorChartSupport(
        false,
        '구조 돌파·주문 구역을 재현하는 차트는 아직 지원하지 않습니다.',
      ),
      IndicatorFamily.anchoredVwap => const IndicatorChartSupport(
        false,
        '판정과 같은 기준점을 사용하는 Anchored VWAP 차트는 아직 지원하지 않습니다.',
      ),
      IndicatorFamily.volumeProfile => const IndicatorChartSupport(
        false,
        '판정과 같은 기간·분포를 사용하는 거래량 프로파일 차트는 아직 지원하지 않습니다.',
      ),
      IndicatorFamily.trendlineBreaks => const IndicatorChartSupport(
        false,
        '판정과 같은 피벗·추세선을 사용하는 차트는 아직 지원하지 않습니다.',
      ),
      _ => const IndicatorChartSupport(
        false,
        '이 지표는 현재 값과 설명으로 확인합니다. 차트 표시는 아직 지원하지 않습니다.',
      ),
    };
