import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../domain/macro/macro_models.dart';
import '../theme/colors.dart';

/// 경기 사이클(CFNAI/CFNAIMA3) 상세 모달 전용 레짐 배경 셰이딩 차트.
///
/// [points]는 `growthCycleEffectiveSeries`가 판정에 실제로 쓰는 시계열
/// 그대로다 — 이 위젯은 셰이딩 구간 탐지 외에 새 계산을 하지 않는다
/// (report-only). [thresholdValue] 미만 구간에 반투명 밴드를 깔고, 같은
/// 임계값에 점선 수평선 + 라벨을 그린다.
class MacroRegimeChart extends StatelessWidget {
  const MacroRegimeChart({
    super.key,
    required this.points,
    required this.thresholdValue,
    required this.thresholdLabel,
  });

  final List<MacroDataPoint> points;
  final double thresholdValue;
  final String thresholdLabel;

  @override
  Widget build(BuildContext context) {
    if (points.length < 2) return const SizedBox.shrink();
    final values = points.map((p) => p.value).toList(growable: false);
    var minY = values.reduce((a, b) => a < b ? a : b);
    var maxY = values.reduce((a, b) => a > b ? a : b);
    minY = minY < thresholdValue ? minY : thresholdValue;
    maxY = maxY > thresholdValue ? maxY : thresholdValue;
    final padding = ((maxY - minY).abs() * 0.12).clamp(0.02, double.infinity);
    minY -= padding;
    maxY += padding;
    final lastIndex = (points.length - 1).toDouble();
    final spans = computeBelowThresholdSpans(points, thresholdValue);

    return SizedBox(
      key: const ValueKey('macro-regime-chart'),
      height: 180,
      child: LineChart(
        duration: Duration.zero,
        LineChartData(
          minX: 0,
          maxX: lastIndex,
          minY: minY,
          maxY: maxY,
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            leftTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            rightTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize:
                    24 * MediaQuery.textScalerOf(context).scale(11) / 11,
                interval: lastIndex <= 0 ? 1 : lastIndex,
                getTitlesWidget: (value, meta) {
                  final index = value.round();
                  if (index != 0 && index != points.length - 1) {
                    return const SizedBox.shrink();
                  }
                  return SideTitleWidget(
                    meta: meta,
                    space: 4,
                    fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
                    child: Text(
                      DateFormat('yy/MM').format(points[index].date),
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            touchSpotThreshold: double.infinity,
            touchTooltipData: LineTouchTooltipData(
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipColor: (_) => AppColors.surfaceVariant,
              getTooltipItems: (spots) => [
                for (final spot in spots)
                  LineTooltipItem(
                    '${DateFormat('yyyy.MM.dd').format(points[spot.spotIndex].date)}\n${spot.y.toStringAsFixed(2)}',
                    const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
          rangeAnnotations: RangeAnnotations(
            verticalRangeAnnotations: [
              for (final span in spans)
                VerticalRangeAnnotation(
                  x1: span.$1,
                  x2: span.$2,
                  color: AppColors.indicatorDanger.withValues(alpha: 0.08),
                ),
            ],
          ),
          extraLinesData: ExtraLinesData(
            horizontalLines: [
              HorizontalLine(
                y: thresholdValue,
                color: AppColors.textMuted.withValues(alpha: 0.7),
                strokeWidth: 1,
                dashArray: const [5, 4],
                label: HorizontalLineLabel(
                  show: true,
                  alignment: Alignment.topRight,
                  padding: const EdgeInsets.only(bottom: 2, right: 2),
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                  labelResolver: (_) => thresholdLabel,
                ),
              ),
            ],
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (var i = 0; i < points.length; i++)
                  FlSpot(i.toDouble(), points[i].value),
              ],
              isCurved: false,
              barWidth: 1.6,
              color: AppColors.textPrimary,
              dotData: const FlDotData(show: false),
            ),
          ],
        ),
      ),
    );
  }
}

/// [threshold] 미만 구간을 인접 포인트끼리 묶어 (x1, x2) 밴드 목록으로 반환한다.
/// 경계는 앞뒤 포인트 중간(±0.5)까지 넓혀 라인이 임계선을 넘나드는 지점과
/// 밴드 경계가 시각적으로 맞도록 한다. 순수 함수라 위젯 없이 단위 테스트 가능하다.
List<(double, double)> computeBelowThresholdSpans(
  List<MacroDataPoint> points,
  double threshold,
) {
  final spans = <(double, double)>[];
  final lastIndex = points.length - 1;
  int? start;
  for (var i = 0; i < points.length; i++) {
    final below = points[i].value < threshold;
    if (below && start == null) {
      start = i;
    } else if (!below && start != null) {
      spans.add((
        _clampIndex(start - 0.5, lastIndex),
        _clampIndex(i - 1 + 0.5, lastIndex),
      ));
      start = null;
    }
  }
  if (start != null) {
    spans.add((
      _clampIndex(start - 0.5, lastIndex),
      _clampIndex(lastIndex + 0.5, lastIndex),
    ));
  }
  return spans;
}

double _clampIndex(double value, int lastIndex) {
  if (value < 0) return 0;
  if (value > lastIndex) return lastIndex.toDouble();
  return value;
}
