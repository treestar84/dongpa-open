import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../design_system/ds_components.dart';
import '../design_system/ds_motion.dart';
import '../theme/colors.dart';

@immutable
class HistoryChartPoint {
  const HistoryChartPoint(this.date, this.value);
  final DateTime date;
  final double value;

  // Calendar dates, not elapsed local hours: DST must not distort day spacing.
  double get day =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch /
      Duration.millisecondsPerDay;
}

/// Read-only historical observations. No smoothing, downsampling, forecast or
/// interpolation of numeric values. A long press scrubs without stealing normal
/// vertical scrolling. Buttons and semantic actions offer the same inspection.
class HistoryChart extends StatefulWidget {
  const HistoryChart({
    super.key,
    required this.title,
    required this.sourceLabel,
    required this.points,
    required this.formatValue,
    this.color = AppColors.accentLight,
    this.height = 180,
    this.allowExpand = true,
    this.inlineExpand = false,
    this.initialRange = 2,
  });

  final String title;
  final String sourceLabel;
  final List<HistoryChartPoint> points;
  final String Function(double) formatValue;
  final Color color;
  final double height;
  final bool allowExpand;

  /// Keep the expanded view inside a source-scoped parent on refresh.
  final bool inlineExpand;
  final int initialRange;

  @override
  State<HistoryChart> createState() => _HistoryChartState();
}

class _HistoryChartState extends State<HistoryChart> {
  late int _range = widget.initialRange;
  double? _selectedDay;
  bool _large = false;
  static final _date = DateFormat('yyyy.MM.dd');

  void _select(HistoryChartPoint point) {
    if (_selectedDay == point.day) return;
    setState(() => _selectedDay = point.day);
    if (!DsMotion.reduced(context)) HapticFeedback.selectionClick();
  }

  void _expand() {
    if (widget.inlineExpand) {
      setState(() => _large = !_large);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: DsMotion.sheet(context),
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .85,
        minChildSize: .5,
        maxChildSize: .95,
        builder: (context, controller) => ListView(
          controller: controller,
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '차트 닫기',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 16),
            HistoryChart(
              title: widget.title,
              sourceLabel: widget.sourceLabel,
              points: widget.points,
              formatValue: widget.formatValue,
              color: widget.color,
              height: 280,
              allowExpand: false,
              initialRange: _range,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.points.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: Text('아직 표시할 기록이 없습니다.')),
      );
    }
    if (widget.points.any((p) => !p.value.isFinite)) {
      return const Text('차트에 유효하지 않은 값이 있습니다. 원본 기록을 확인해 주세요.');
    }
    final sorted = [...widget.points]..sort((a, b) => a.day.compareTo(b.day));
    final days = switch (_range) {
      0 => 30,
      1 => 90,
      _ => null,
    };
    final points = days == null
        ? sorted
        : sorted.where((p) => p.day > sorted.last.day - days).toList();
    final selected = points.indexWhere((p) => p.day == _selectedDay);
    final index = selected < 0 ? points.length - 1 : selected;
    final current = points[index];
    final minY = points.map((p) => p.value).reduce(math.min);
    final maxY = points.map((p) => p.value).reduce(math.max);
    final pad = maxY == minY
        ? math.max(maxY.abs() * .01, .01)
        : (maxY - minY) * .15;
    final minX = points.first.day;
    final maxX = points.length == 1 ? minX + 1 : points.last.day;
    final value = widget.formatValue(current.value);
    final date = _date.format(current.date);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${selected < 0 ? '최신 기록' : '선택한 기록'} · $date',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    value,
                    key: const ValueKey('history-chart-value'),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            if (widget.allowExpand)
              IconButton(
                tooltip: _large
                    ? '${widget.title} 축소'
                    : '${widget.title} 크게 보기',
                onPressed: _expand,
                icon: Icon(
                  _large ? Icons.close_fullscreen : Icons.open_in_full,
                  size: 20,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(widget.sourceLabel, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        DsSegmentedTabs(
          items: const ['30일', '90일', '전체'],
          selectedIndex: _range,
          onChanged: (value) => setState(() {
            _range = value;
            _selectedDay = null;
          }),
        ),
        const SizedBox(height: 16),
        Text(
          '최저 ${widget.formatValue(minY)}  ·  최고 ${widget.formatValue(maxY)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Semantics(
          label: '${widget.title}, $date, $value',
          hint: '이전 또는 다음 기록으로 값을 확인할 수 있습니다.',
          onDecrease: index > 0 ? () => _select(points[index - 1]) : null,
          onIncrease: index < points.length - 1
              ? () => _select(points[index + 1])
              : null,
          child: SizedBox(
            height: _large ? 320 : widget.height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                void inspect(Offset position) {
                  final day =
                      minX +
                      (position.dx / constraints.maxWidth).clamp(0, 1) *
                          (maxX - minX);
                  final point = points.reduce(
                    (a, b) =>
                        (a.day - day).abs() <= (b.day - day).abs() ? a : b,
                  );
                  _select(point);
                }

                return GestureDetector(
                  key: const ValueKey('history-chart-plot'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (event) => inspect(event.localPosition),
                  onLongPressStart: (event) => inspect(event.localPosition),
                  onLongPressMoveUpdate: (event) =>
                      inspect(event.localPosition),
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: LineChart(
                          // A range change replaces observations, never morphs prices.
                          duration: Duration.zero,
                          LineChartData(
                            minX: minX,
                            maxX: maxX,
                            minY: minY - pad,
                            maxY: maxY + pad,
                            titlesData: const FlTitlesData(show: false),
                            borderData: FlBorderData(show: false),
                            gridData: FlGridData(
                              drawVerticalLine: false,
                              horizontalInterval: (maxY - minY + pad * 2) / 3,
                              getDrawingHorizontalLine: (_) => const FlLine(
                                color: AppColors.border,
                                strokeWidth: .5,
                                dashArray: [3, 5],
                              ),
                            ),
                            lineTouchData: const LineTouchData(enabled: false),
                            extraLinesData: ExtraLinesData(
                              verticalLines: [
                                if (selected >= 0)
                                  VerticalLine(
                                    x: current.day,
                                    color: AppColors.textMuted,
                                    strokeWidth: 1,
                                    dashArray: [4, 4],
                                  ),
                              ],
                            ),
                            lineBarsData: [
                              LineChartBarData(
                                spots: [
                                  for (final p in points)
                                    FlSpot(p.day, p.value),
                                ],
                                isCurved: false,
                                color: widget.color,
                                barWidth: 2,
                                belowBarData: BarAreaData(
                                  show: true,
                                  color: widget.color.withValues(alpha: .04),
                                ),
                                dotData: FlDotData(
                                  checkToShowDot: (spot, bar) =>
                                      spot.x == current.day,
                                  getDotPainter: (spot, percent, bar, i) =>
                                      FlDotCirclePainter(
                                        radius: 3.5,
                                        color: widget.color,
                                        strokeWidth: 2,
                                        strokeColor: AppColors.surface,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 16,
          runSpacing: 4,
          children: [
            Text(
              _date.format(points.first.date),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              _date.format(points.last.date),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              tooltip: '이전 기록',
              onPressed: index > 0 ? () => _select(points[index - 1]) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                '${points.length}개 기록',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            TextButton(
              onPressed: selected >= 0
                  ? () => setState(() => _selectedDay = null)
                  : null,
              child: const Text('최신'),
            ),
            IconButton(
              tooltip: '다음 기록',
              onPressed: index < points.length - 1
                  ? () => _select(points[index + 1])
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Text(
          '차트를 길게 눌러 이동하면 시점별 값을 볼 수 있습니다.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
