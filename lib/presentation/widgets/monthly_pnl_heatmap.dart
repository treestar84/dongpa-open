import 'package:flutter/material.dart';

import '../../domain/performance/daily_performance.dart';
import '../theme/colors.dart';

/// 일별 성과 스냅샷([DailyPerformance]) 시계열에서 하루치 손익 맵을 만든다.
/// 하루치 손익은 총자산의 전일 대비 증감으로 정의하며(일별 손익 추이 카드와
/// 동일 의미), 기준일이 없는 첫 날은 제외한다. 계산 엔진(lib/data/dongpa/,
/// lib/domain/dongpa/)에는 개입하지 않고 이미 적재된 스냅샷만 읽는다.
Map<DateTime, double> dailyPnlFromHistory(List<DailyPerformance> history) {
  final rows = [...history]..sort((a, b) => a.date.compareTo(b.date));
  final result = <DateTime, double>{};
  for (var i = 1; i < rows.length; i++) {
    final day = _parseDay(rows[i].date);
    if (day == null) continue;
    result[day] = rows[i].totalAssets - rows[i - 1].totalAssets;
  }
  return result;
}

/// 히트맵 셀 색상. 데이터가 없거나 0인 날은 무채색(회색), 양수는
/// [AppColors.positive], 음수는 [AppColors.negative] 계열로 크기에 비례해
/// 농도를 높인다. [maxAbs]는 표시 구간의 최대 손익 절댓값.
Color heatmapCellColor(double? pnl, double maxAbs) {
  if (pnl == null || pnl == 0) return AppColors.surfaceVariant;
  final target = pnl > 0 ? AppColors.positive : AppColors.negative;
  final t = maxAbs <= 0 ? 1.0 : (pnl.abs() / maxAbs).clamp(0.0, 1.0);
  final eased = 0.25 + 0.75 * t;
  return Color.lerp(AppColors.surface, target, eased)!;
}

DateTime? _parseDay(String value) {
  if (value.length < 10) return null;
  final y = int.tryParse(value.substring(0, 4));
  final m = int.tryParse(value.substring(5, 7));
  final d = int.tryParse(value.substring(8, 10));
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

String _defaultFormatPnl(double v) {
  final sign = v >= 0 ? '+' : '-';
  return '$sign\$${v.abs().toStringAsFixed(2)}';
}

int _ym(DateTime d) => d.year * 12 + (d.month - 1);

/// GitHub 스타일 월 캘린더 손익 히트맵. 날짜 셀의 색 농도로 손익 크기를
/// 표현하고, 셀 탭 시 날짜·손익을 스낵바로 보여준다. 이전/다음 화살표로
/// 월을 전환한다.
class MonthlyPnlHeatmap extends StatefulWidget {
  const MonthlyPnlHeatmap({
    super.key,
    required this.dailyPnl,
    this.formatPnl = _defaultFormatPnl,
  });

  final Map<DateTime, double> dailyPnl;
  final String Function(double) formatPnl;

  @override
  State<MonthlyPnlHeatmap> createState() => _MonthlyPnlHeatmapState();
}

class _MonthlyPnlHeatmapState extends State<MonthlyPnlHeatmap> {
  late DateTime _month;

  @override
  void initState() {
    super.initState();
    _month = _latestMonth(widget.dailyPnl) ?? _firstOfMonth(DateTime.now());
  }

  static DateTime _firstOfMonth(DateTime d) => DateTime(d.year, d.month);

  static DateTime? _latestMonth(Map<DateTime, double> data) => data.isEmpty
      ? null
      : _firstOfMonth(data.keys.reduce((a, b) => a.isAfter(b) ? a : b));

  @override
  void didUpdateWidget(covariant MonthlyPnlHeatmap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.dailyPnl, widget.dailyPnl)) return;
    final latest = _latestMonth(widget.dailyPnl);
    if (latest == null) return;
    final first = _firstOfMonth(
      widget.dailyPnl.keys.reduce((a, b) => a.isBefore(b) ? a : b),
    );
    if (oldWidget.dailyPnl.isEmpty ||
        _month == _latestMonth(oldWidget.dailyPnl) ||
        _month.isBefore(first) ||
        _month.isAfter(latest)) {
      _month = latest;
    }
  }

  @override
  Widget build(BuildContext context) {
    final keys = widget.dailyPnl.keys;
    final hasData = keys.isNotEmpty;
    final minYm = hasData
        ? keys.map(_ym).reduce((a, b) => a < b ? a : b)
        : _ym(_month);
    final maxYm = hasData
        ? keys.map(_ym).reduce((a, b) => a > b ? a : b)
        : _ym(_month);
    final canPrev = _ym(_month) > minYm;
    final canNext = _ym(_month) < maxYm;

    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leading = DateTime(_month.year, _month.month, 1).weekday % 7; // 일=0

    double maxAbs = 0;
    for (var day = 1; day <= daysInMonth; day++) {
      final pnl = widget.dailyPnl[DateTime(_month.year, _month.month, day)];
      if (pnl != null && pnl.abs() > maxAbs) maxAbs = pnl.abs();
    }

    final cells = <Widget>[];
    for (var i = 0; i < leading; i++) {
      cells.add(const Expanded(child: SizedBox.shrink()));
    }
    for (var day = 1; day <= daysInMonth; day++) {
      final date = DateTime(_month.year, _month.month, day);
      cells.add(
        Expanded(
          child: _HeatCell(
            date: date,
            formatted: widget.dailyPnl[date] == null
                ? null
                : widget.formatPnl(widget.dailyPnl[date]!),
            pnl: widget.dailyPnl[date],
            color: heatmapCellColor(widget.dailyPnl[date], maxAbs),
            onTap: widget.dailyPnl[date] == null
                ? null
                : () => _showTooltip(date, widget.dailyPnl[date]!),
          ),
        ),
      );
    }
    while (cells.length % 7 != 0) {
      cells.add(const Expanded(child: SizedBox.shrink()));
    }

    final weeks = <Widget>[];
    for (var i = 0; i < cells.length; i += 7) {
      weeks.add(Row(children: cells.sublist(i, i + 7)));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MonthHeader(
          label: '${_month.year}년 ${_month.month}월',
          canPrev: canPrev,
          canNext: canNext,
          onPrev: canPrev
              ? () => setState(
                  () => _month = DateTime(_month.year, _month.month - 1),
                )
              : null,
          onNext: canNext
              ? () => setState(
                  () => _month = DateTime(_month.year, _month.month + 1),
                )
              : null,
        ),
        const SizedBox(height: 8),
        const _WeekdayLabels(),
        const SizedBox(height: 4),
        ...weeks,
        const SizedBox(height: 10),
        const _HeatLegend(),
      ],
    );
  }

  void _showTooltip(DateTime date, double pnl) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          content: Text(
            '${date.month}월 ${date.day}일  ${widget.formatPnl(pnl)}',
          ),
        ),
      );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.label,
    required this.canPrev,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
  });

  final String label;
  final bool canPrev;
  final bool canNext;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          key: const ValueKey('heatmap-prev-month'),
          onPressed: onPrev,
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          icon: Icon(
            Icons.chevron_left,
            color: canPrev ? AppColors.textSecondary : AppColors.border,
          ),
        ),
        Text(
          label,
          key: const ValueKey('heatmap-month-label'),
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        IconButton(
          key: const ValueKey('heatmap-next-month'),
          onPressed: onNext,
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          icon: Icon(
            Icons.chevron_right,
            color: canNext ? AppColors.textSecondary : AppColors.border,
          ),
        ),
      ],
    );
  }
}

class _WeekdayLabels extends StatelessWidget {
  const _WeekdayLabels();

  static const _labels = ['일', '월', '화', '수', '목', '금', '토'];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final label in _labels)
          Expanded(
            child: Center(
              child: Text(
                label,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _HeatCell extends StatelessWidget {
  const _HeatCell({
    required this.date,
    required this.formatted,
    required this.pnl,
    required this.color,
    required this.onTap,
  });

  final DateTime date;
  final String? formatted;
  final double? pnl;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dd = date.day.toString().padLeft(2, '0');
    final key =
        'heatmap-cell-${date.year}-'
        '${date.month.toString().padLeft(2, '0')}-$dd';
    return Semantics(
      label:
          '${date.year}년 ${date.month}월 ${date.day}일, ${formatted == null
              ? '미기록'
              : pnl == 0
              ? '변동 없음, $formatted'
              : formatted}',
      button: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: AspectRatio(
          aspectRatio: 1,
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              key: ValueKey(key),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: AppColors.border, width: 0.5),
              ),
              alignment: Alignment.center,
              child: Text(
                '${date.day}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeatLegend extends StatelessWidget {
  const _HeatLegend();

  @override
  Widget build(BuildContext context) {
    final swatches = <Color>[
      heatmapCellColor(-1, 1),
      heatmapCellColor(-0.4, 1),
      AppColors.surfaceVariant,
      heatmapCellColor(0.4, 1),
      heatmapCellColor(1, 1),
    ];
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        const Text(
          '손실',
          style: TextStyle(color: AppColors.textMuted, fontSize: 10),
        ),
        const SizedBox(width: 6),
        for (final c in swatches)
          Container(
            width: 12,
            height: 12,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: c,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        const SizedBox(width: 6),
        const Text(
          '이익',
          style: TextStyle(color: AppColors.textMuted, fontSize: 10),
        ),
      ],
    );
  }
}
