import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../domain/market/market_models.dart';
import '../../domain/market/price_comparison.dart';
import '../../domain/market/observation_age.dart';
import '../../providers/dongpa_provider.dart';
import '../../domain/nyse/nyse_calendar_store.dart';
import '../../providers/indicator_provider.dart';
import '../../providers/market_provider.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/korean_text.dart';
import '../widgets/section_card.dart';

/// This example lives entirely in the presentation layer. It is never sent to
/// the indicator engine, evidence scorecard, account or submission providers.
PriceComparison _example() {
  final a = <MarketChartBar>[], b = <MarketChartBar>[];
  final holidays = NyseCalendarStore.holidays;
  var day = DateTime.utc(2026, 1, 2);
  while (a.length < 61) {
    if (day.weekday < 6 &&
        !holidays.contains(DateTime(day.year, day.month, day.day))) {
      final i = a.length;
      MarketChartBar bar(double price) => MarketChartBar(
        time: day,
        open: price,
        low: price,
        high: price,
        close: price,
        volume: 0,
      );
      a.add(
        bar(100 + .35 * i + 4 * math.sin(i * .41) + 2.25 * math.cos(i * .92)),
      );
      b.add(bar(100 + .1 * i + 2.1 * math.cos(i * .37) + math.sin(i * .68)));
    }
    day = day.add(const Duration(days: 1));
  }
  return PriceComparison.align(a, b);
}

class PriceComparisonCard extends ConsumerWidget {
  const PriceComparisonCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pair = ref.watch(selectedMarketPairProvider);
    final mode = ref.watch(marketDataModeProvider);
    Widget problem(String message, {bool retry = true}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message, style: DsTextStyles.body),
        if (retry)
          TextButton.icon(
            onPressed: () => ref.invalidate(selectedMarketPairProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('일봉 다시 조회'),
          ),
      ],
    );
    return SectionCard(
      key: const ValueKey('price-comparison-card'),
      title: '같은 기간 가격 변화',
      child: pair.when(
        skipLoadingOnRefresh: false,
        loading: () => const LinearProgressIndicator(),
        error: (_, _) => problem('비교할 일봉을 불러오지 못했습니다. 연결 상태를 확인하세요.'),
        data: (data) {
          if (data == null) return const _ExamplePanel();
          if (data.benchmarkFailed) {
            return problem('${data.benchmark} 조회 실패 · 상대 비교를 보류합니다.');
          }
          if (data.bars.isEmpty || data.benchmarkBars.isEmpty) {
            final kiwoom = !mode.isDemo && !mode.supportsDailyBars;
            return problem(
              kiwoom
                  ? '키움 연결에서는 현재가만 제공합니다. 일봉 비교에는 KIS 연결이 필요합니다.'
                  : '두 종목의 일봉이 모두 필요합니다. 현재가만으로는 비교할 수 없습니다.',
              retry: !kiwoom,
            );
          }
          return ComparisonView(
            key: ObjectKey(data),
            comparison: PriceComparison.align(data.bars, data.benchmarkBars),
            primary: data.symbol,
            benchmark: data.benchmark,
            source: mode.label,
            asOf: ref.watch(dongpaNowProvider),
          );
        },
      ),
    );
  }
}

class _ExamplePanel extends StatefulWidget {
  const _ExamplePanel();

  @override
  State<_ExamplePanel> createState() => _ExamplePanelState();
}

class _ExamplePanelState extends State<_ExamplePanel> {
  bool open = false;
  late final comparison = _example();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'KIS 일봉을 연결하면 선택한 종목과 기준 지수를 추종하는 ETF를 같은 날부터 비교할 수 있습니다.',
        style: DsTextStyles.body,
      ),
      TextButton.icon(
        key: const ValueKey('toggle-comparison-example'),
        onPressed: () => setState(() => open = !open),
        icon: Icon(open ? Icons.expand_less : Icons.show_chart_rounded),
        label: Text(open ? '예시 접기' : '합성 데이터로 체험'),
      ),
      if (open)
        ComparisonView(
          comparison: comparison,
          primary: '예시 A',
          benchmark: '예시 B',
          source: '합성 예시 · 판단과 주문에서 제외',
          example: true,
        ),
    ],
  );
}

String _signed(double value, [String unit = '%']) {
  final rounded = value.abs() < .005 ? 0.0 : value;
  return '${rounded > 0 ? '+' : ''}${rounded.toStringAsFixed(2)}$unit';
}

class ComparisonView extends StatefulWidget {
  const ComparisonView({
    super.key,
    required this.comparison,
    required this.primary,
    required this.benchmark,
    required this.source,
    this.asOf,
    this.example = false,
  });
  final PriceComparison comparison;
  final String primary, benchmark, source;
  final bool example;
  final DateTime? asOf;
  @override
  State<ComparisonView> createState() => _ComparisonViewState();
}

class _ComparisonViewState extends State<ComparisonView> {
  static const _ranges = [5, 20, 60];
  late int _range;
  int? _cursor;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  void _reset() {
    _range = widget.comparison.observations > 20 ? 20 : 5;
    _cursor = null;
  }

  @override
  void didUpdateWidget(ComparisonView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.primary != oldWidget.primary ||
        widget.benchmark != oldWidget.benchmark ||
        widget.comparison.lastDate != oldWidget.comparison.lastDate ||
        widget.comparison.observations != oldWidget.comparison.observations) {
      _reset();
    }
  }

  void _inspect(int target) => setState(() => _cursor = target);

  @override
  Widget build(BuildContext context) {
    final data = widget.comparison;
    final points = data.window(_range);
    final index = _cursor ?? points.length - 1;
    final point = points.isEmpty ? null : points[index];
    final start = points.firstOrNull?.date;
    final omitted = start == null ? 0 : data.omittedSince(start);
    final age = widget.example
        ? ObservationAge.current
        : observationAge(data.lastDate, widget.asOf ?? DateTime.now());
    if (age == ObservationAge.future) {
      return const Text(
        '미래 날짜의 일봉이 있습니다. 날짜를 확인한 뒤 다시 조회하세요.',
        style: DsTextStyles.body,
      );
    }
    final stale = age == ObservationAge.old;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              '${widget.primary}  /  ${widget.benchmark}',
              style: DsTextStyles.pageTitle,
            ),
            Text(
              widget.source,
              style: DsTextStyles.body.copyWith(
                color: widget.example
                    ? AppColors.focusAmber
                    : AppColors.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final n in _ranges)
              ChoiceChip(
                key: ValueKey('comparison-window-$n'),
                label: Text('$n일'),
                showCheckmark: false,
                selected: n == _range && points.isNotEmpty,
                selectedColor: AppColors.seriesPrimary,
                labelStyle: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: data.observations <= n
                      ? AppColors.textMuted
                      : n == _range
                      ? Colors.black
                      : AppColors.textSecondary,
                ),
                tooltip: '공통 종가 ${n + 1}개 필요',
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: data.observations <= n
                    ? null
                    : (_) => setState(() {
                        _range = n;
                        _cursor = null;
                      }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (point == null || start == null)
          Text(
            data.observations <= 5
                ? '공통 종가 ${data.observations}개 · 5일 비교에는 최소 6개가 필요합니다.'
                : '수익률을 계산할 수 없습니다. 일봉 가격을 확인하세요.',
            style: DsTextStyles.body,
          )
        else ...[
          Wrap(
            spacing: 10,
            runSpacing: 2,
            children: [
              Text(
                '${dateDash(start)} ~ ${dateDash(points.last.date)}',
                style: DsTextStyles.body,
              ),
              Text('공통 종가 ${points.length}개', style: DsTextStyles.body),
            ],
          ),
          if (stale || omitted > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                [
                  if (stale) '최근 7일 공통 가격 없음',
                  if (data.hasDifferentEndDates) '마지막 관측일 불일치',
                  if (omitted > 0) '누락·오류 $omitted일 제외',
                ].join(' · '),
                style: DsTextStyles.body.copyWith(color: AppColors.focusAmber),
              ),
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 20,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            children: [
              _Legend(
                label: widget.primary,
                value: _signed(point.primary),
                color: AppColors.seriesPrimary,
              ),
              _Legend(
                label: widget.benchmark,
                value: _signed(point.benchmark),
                color: AppColors.seriesBenchmark,
                dashed: true,
              ),
              _Legend(
                label: '차이',
                value: _signed(point.primary - point.benchmark, '%p'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ComparisonPlot(
            points: points,
            index: index,
            inspect: _inspect,
            primary: widget.primary,
            benchmark: widget.benchmark,
          ),
          const SizedBox(height: 4),
          LayoutBuilder(
            builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final narrow = box.maxWidth < 265 * scale;
              final date = Text(
                dateDash(point.date),
                key: const ValueKey('comparison-date'),
                textAlign: TextAlign.center,
                style: DsTextStyles.numeric.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              );
              final controls = Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    key: const ValueKey('comparison-previous'),
                    tooltip: '이전 관측일',
                    onPressed: index == 0 ? null : () => _inspect(index - 1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  if (!narrow) Flexible(child: date),
                  IconButton(
                    key: const ValueKey('comparison-next'),
                    tooltip: '다음 관측일',
                    onPressed: index == points.length - 1
                        ? null
                        : () => _inspect(index + 1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                  TextButton(
                    key: const ValueKey('comparison-reset'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: index == points.length - 1
                        ? null
                        : () => _inspect(points.length - 1),
                    child: const Text('최신'),
                  ),
                ],
              );
              return narrow ? Column(children: [date, controls]) : controls;
            },
          ),
          KoreanText(
            '그래프를 눌러 날짜를 선택하세요. 시작일 대비 가격 변동률이며 분배금은 제외됩니다.${widget.example ? '' : ' 장중 일봉은 달라질 수 있습니다.'}',
            style: DsTextStyles.body,
          ),
        ],
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.label,
    required this.value,
    this.color,
    this.dashed = false,
  });
  final String label, value;
  final Color? color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (color != null) ...[
            SizedBox(
              width: 16,
              child: Row(
                children: [
                  Expanded(child: Container(height: 3, color: color)),
                  if (dashed) ...[
                    const SizedBox(width: 4),
                    Expanded(child: Container(height: 3, color: color)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(child: Text(label, style: DsTextStyles.body)),
        ],
      ),
      Text(
        value,
        style: DsTextStyles.value.copyWith(
          color: color ?? AppColors.textPrimary,
        ),
      ),
    ],
  );
}

class _ComparisonPlot extends StatelessWidget {
  const _ComparisonPlot({
    required this.points,
    required this.index,
    required this.inspect,
    required this.primary,
    required this.benchmark,
  });
  final List<ReturnPoint> points;
  final int index;
  final ValueChanged<int> inspect;
  final String primary, benchmark;

  @override
  Widget build(BuildContext context) {
    final point = points[index];
    final high = points.fold<double>(
      0,
      (v, p) => math.max(v, math.max(p.primary, p.benchmark)),
    );
    final low = points.fold<double>(
      0,
      (v, p) => math.min(v, math.min(p.primary, p.benchmark)),
    );
    // Include zero and a minimum padding on both sides, also for flat charts.
    final padding = math.max(.1, (high - low) * .08);
    final top = high + padding, bottom = low - padding;
    final labelStyle = DsTextStyles.body.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    String announcement(ReturnPoint p) =>
        '${dateDash(p.date)}, $primary ${_signed(p.primary)}, $benchmark ${_signed(p.benchmark)}';
    return Semantics(
      label: '$primary 실선, $benchmark 점선. 관측일별 비교',
      value: announcement(point),
      increasedValue: index < points.length - 1
          ? announcement(points[index + 1])
          : null,
      decreasedValue: index > 0 ? announcement(points[index - 1]) : null,
      onIncrease: index < points.length - 1 ? () => inspect(index + 1) : null,
      onDecrease: index > 0 ? () => inspect(index - 1) : null,
      child: ExcludeSemantics(
        child: SizedBox(
          height: 164,
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, size) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      final ratio =
                          ((details.localPosition.dx - _PlotPainter.margin) /
                                  (size.maxWidth - 2 * _PlotPainter.margin))
                              .clamp(0.0, 1.0);
                      inspect((ratio * (points.length - 1)).round());
                    },
                    child: CustomPaint(
                      key: const ValueKey('comparison-plot'),
                      size: Size.infinite,
                      painter: _PlotPainter(points, index, top, bottom),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('${top.toStringAsFixed(1)}%', style: labelStyle),
                  Text('${bottom.toStringAsFixed(1)}%', style: labelStyle),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlotPainter extends CustomPainter {
  const _PlotPainter(this.points, this.index, this.top, this.bottom);
  static const margin = 7.0;
  final List<ReturnPoint> points;
  final int index;
  final double top, bottom;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 2 * margin ||
        !top.isFinite ||
        !bottom.isFinite ||
        top <= bottom ||
        !(top - bottom).isFinite) {
      return;
    }
    double x(int i) =>
        margin + (size.width - 2 * margin) * i / (points.length - 1);
    double y(double v) => 10 + (size.height - 20) * (top - v) / (top - bottom);
    final grid = Paint()
      ..color = AppColors.border
      ..strokeWidth = 1;
    for (final v in [top, (top + bottom) / 2, bottom]) {
      canvas.drawLine(
        Offset(margin, y(v)),
        Offset(size.width - margin, y(v)),
        grid,
      );
    }
    grid.color = AppColors.textMuted;
    canvas.drawLine(
      Offset(margin, y(0)),
      Offset(size.width - margin, y(0)),
      grid,
    );
    canvas.drawLine(
      Offset(x(index), y(top)),
      Offset(x(index), y(bottom)),
      grid,
    );
    void plot(
      Color color,
      double Function(ReturnPoint) get, {
      required bool dashed,
    }) {
      final path = Path()..moveTo(x(0), y(get(points.first)));
      for (var i = 1; i < points.length; i++) {
        path.lineTo(x(i), y(get(points[i])));
      }
      final stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = dashed ? 2.2 : 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      if (dashed) {
        for (final m in path.computeMetrics()) {
          for (var d = 0.0; d < m.length; d += 10) {
            canvas.drawPath(
              m.extractPath(d, math.min(d + 5, m.length)),
              stroke,
            );
          }
        }
      } else {
        canvas.drawPath(path, stroke);
      }
      final focus = Offset(x(index), y(get(points[index])));
      canvas.drawCircle(focus, 5.5, Paint()..color = AppColors.surface);
      canvas.drawCircle(focus, 3.8, Paint()..color = color);
    }

    plot(AppColors.seriesPrimary, (p) => p.primary, dashed: false);
    plot(AppColors.seriesBenchmark, (p) => p.benchmark, dashed: true);
  }

  @override
  bool shouldRepaint(_PlotPainter old) =>
      index != old.index || points != old.points;
}
