import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../theme/colors.dart';

/// 카드에 얹는 미니 스파크라인. 축·그리드·라벨·터치 없이 추세 형태만 보여준다.
/// 숫자는 표기하지 않는다(ADR-0001: 카드에 이미 숫자가 있으면 중복 금지).
/// 값이 2개 미만이면 그리지 않는다.
class MiniSparkline extends StatelessWidget {
  const MiniSparkline({
    super.key,
    required this.values,
    this.color,
    this.height = 32,
  });

  final List<double> values;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (values.length < 2 || values.any((value) => !value.isFinite)) {
      return const SizedBox.shrink();
    }

    final lineColor =
        color ??
        (values.last >= values.first ? AppColors.positive : AppColors.negative);
    final minY = values.reduce((a, b) => a < b ? a : b);
    final maxY = values.reduce((a, b) => a > b ? a : b);
    final pad = (maxY - minY) * 0.08 + 0.01;
    final spots = [
      for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i]),
    ];

    return SizedBox(
      height: height,
      child: LineChart(
        duration: Duration.zero,
        LineChartData(
          minX: 0,
          maxX: (values.length - 1).toDouble(),
          minY: minY - pad,
          maxY: maxY + pad,
          gridData: const FlGridData(show: false),
          titlesData: const FlTitlesData(show: false),
          borderData: FlBorderData(show: false),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: false,
              color: lineColor,
              barWidth: 1.5,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                color: lineColor.withValues(alpha: 0.08),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
