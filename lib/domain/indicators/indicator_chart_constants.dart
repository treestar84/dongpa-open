// 시세 탭 차트의 지표 표시에 쓰는 공용 수치 상수입니다.
//
// 하단 패널 페인터(market_tab.dart)와 지표 모달의 표시 임계값
// (indicator_guide.dart의 ChartGuide.thresholds)이 같은 수치를 가리키도록
// 임계값을 여기 한 곳에서만 정의합니다. 페인터의 하드코딩과 가이드 문구가
// 따로 관리되던 이중 관리를 없앱니다.
import 'indicator_models.dart';

/// 과열/과매도 구간 종류입니다.
enum PanelZoneKind { overbought, oversold }

/// 숫자 라벨과 함께 그리는 수평 임계선입니다.
final class PanelThreshold {
  const PanelThreshold(this.value, {required this.label});

  /// 임계 수치(패널 y축 값).
  final double value;

  /// 임계선 옆에 찍는 짧은 숫자 라벨입니다(예: '70').
  final String label;
}

/// 과열/과매도 구간 음영입니다. 경계는 [double.infinity]/[double.negativeInfinity]로
/// 패널 상·하단까지 확장할 수 있습니다.
final class PanelZone {
  const PanelZone({required this.from, required this.to, required this.kind});

  /// 구간의 아래 경계 값입니다.
  final double from;

  /// 구간의 위 경계 값입니다.
  final double to;

  final PanelZoneKind kind;
}

/// 고정 y축 범위입니다. RSI·MFI처럼 0~100으로 고정된 지표에 씁니다.
final class PanelAxisRange {
  const PanelAxisRange({required this.min, required this.max});

  final double min;
  final double max;
}

/// 패널 지표 한 종의 차트 표시 규격입니다.
final class PanelChartSpec {
  const PanelChartSpec({
    this.fixedRange,
    this.thresholds = const [],
    this.zones = const [],
    this.zeroLine = false,
    this.baseline,
    this.baselineLabel,
    this.minVisible,
    this.maxVisible,
  });

  /// 고정 y축 범위(있으면 동적 범위 대신 사용).
  final PanelAxisRange? fixedRange;

  /// 숫자 라벨이 붙는 수평 임계선들입니다.
  final List<PanelThreshold> thresholds;

  /// 과열/과매도 음영 구간들입니다.
  final List<PanelZone> zones;

  /// 0선을 그립니다(MACD·Squeeze·OBV·WaveTrend).
  final bool zeroLine;

  /// 기준선 값입니다(정규화 상대강도 100 등). 임계 대조에서는 제외합니다.
  final double? baseline;

  /// 기준선 라벨입니다.
  final String? baselineLabel;

  /// 동적 범위를 최소 이 값까지 낮춰 임계선이 항상 보이게 합니다(WaveTrend −70).
  final double? minVisible;

  /// 동적 범위를 최소 이 값까지 높여 임계선이 항상 보이게 합니다(WaveTrend +70).
  final double? maxVisible;
}

/// 하단 패널 지표별 표시 규격 레지스트리입니다.
///
/// 여기 없는 패널 지표는 임계선·음영 없이 기본 선만 그립니다.
const Map<IndicatorFamily, PanelChartSpec> panelChartSpecs = {
  IndicatorFamily.macd: PanelChartSpec(zeroLine: true),
  IndicatorFamily.squeezeMomentum: PanelChartSpec(zeroLine: true),
  IndicatorFamily.onBalanceVolume: PanelChartSpec(zeroLine: true),
  IndicatorFamily.rsiStochRsi: PanelChartSpec(
    fixedRange: PanelAxisRange(min: 0, max: 100),
    thresholds: [
      PanelThreshold(70, label: '70'),
      PanelThreshold(50, label: '50'),
      PanelThreshold(30, label: '30'),
    ],
    zones: [
      PanelZone(from: 70, to: 100, kind: PanelZoneKind.overbought),
      PanelZone(from: 0, to: 30, kind: PanelZoneKind.oversold),
    ],
  ),
  IndicatorFamily.moneyFlowIndex: PanelChartSpec(
    fixedRange: PanelAxisRange(min: 0, max: 100),
    thresholds: [
      PanelThreshold(80, label: '80'),
      PanelThreshold(20, label: '20'),
    ],
    zones: [
      PanelZone(from: 80, to: 100, kind: PanelZoneKind.overbought),
      PanelZone(from: 0, to: 20, kind: PanelZoneKind.oversold),
    ],
  ),
  IndicatorFamily.waveTrend: PanelChartSpec(
    zeroLine: true,
    minVisible: -70,
    maxVisible: 70,
    thresholds: [
      PanelThreshold(60, label: '60'),
      PanelThreshold(53, label: '53'),
      PanelThreshold(-53, label: '-53'),
      PanelThreshold(-60, label: '-60'),
    ],
    zones: [
      PanelZone(from: 60, to: double.infinity, kind: PanelZoneKind.overbought),
      PanelZone(
        from: double.negativeInfinity,
        to: -60,
        kind: PanelZoneKind.oversold,
      ),
    ],
  ),
  IndicatorFamily.adxDmi: PanelChartSpec(
    thresholds: [PanelThreshold(25, label: '25')],
  ),
  IndicatorFamily.relativeStrength: PanelChartSpec(
    baseline: 100,
    baselineLabel: '기준',
  ),
  IndicatorFamily.mansfieldRelativeStrength: PanelChartSpec(
    baseline: 100,
    baselineLabel: '기준',
  ),
};

/// 지표의 패널 표시 규격을 가져옵니다. 규격이 없으면 null입니다.
PanelChartSpec? panelChartSpecFor(IndicatorFamily family) =>
    panelChartSpecs[family];

/// 가격 오버레이 밴드류(BB·Keltner·Ichimoku)의 채움 투명도입니다(통일).
const double kIndicatorBandFillAlpha = 0.12;
