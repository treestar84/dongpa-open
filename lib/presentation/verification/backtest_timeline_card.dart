import 'package:flutter/material.dart';

import '../../core/date_format.dart';
import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_timeline.dart';
import '../design_system/ds_components.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart' show formatUsd;
import 'lab_metrics.dart';

class BacktestTimelineCard extends StatelessWidget {
  const BacktestTimelineCard({super.key, required this.result});
  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) => PageStorage(
    key: ObjectKey(result),
    bucket: PageStorageBucket(),
    child: DsExpandable(
      key: const ValueKey('backtest-lab-timeline'),
      title: '기간별 성과와 낙폭',
      subtitle: '월별·연도별 수익률, 일별 잔액과 회복 과정',
      children: [_Explorer(result)],
    ),
  );
}

enum _Mode {
  month('월별'),
  year('연도별'),
  loss('낙폭 구간');

  const _Mode(this.label);
  final String label;
}

String _rate(double? value) =>
    value == null ? '미산출' : labPercent(value, signed: true);

class _Explorer extends StatefulWidget {
  const _Explorer(this.result);
  final BacktestRunResult result;

  @override
  State<_Explorer> createState() => _ExplorerState();
}

class _ExplorerState extends State<_Explorer> {
  late final data = BacktestTimeline(widget.result);
  late int day = data.days.length - 1;
  late int episode = data.deepestIndex ?? 0;
  _Mode mode = _Mode.month;
  List<BacktestPeriod> get groups =>
      mode == _Mode.year ? data.years : data.months;

  String _title(BacktestPeriod group) {
    final date = data.days[group.firstIndex].date;
    return mode == _Mode.year
        ? '${date.year}년'
        : '${date.year}년 ${date.month}월';
  }

  void _selectPeriod(int index) =>
      setState(() => day = groups[index].lastIndex);
  void _selectDay(int index) => setState(() => day = index);

  Future<void> _pick({
    required String title,
    required int count,
    required int selected,
    String Function(int)? keyDate,
    required String Function(int) label,
    required String Function(int) detail,
    required ValueChanged<int> select,
  }) async {
    final index = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => _TimelinePicker(
        title: title,
        count: count,
        selected: selected,
        keyDate: keyDate ?? label,
        label: label,
        detail: detail,
      ),
    );
    if (mounted && index != null) select(index);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final item in _Mode.values)
            ChoiceChip(
              label: Text(item.label),
              showCheckmark: false,
              selected: item == mode,
              onSelected: (_) => setState(() => mode = item),
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (mode == _Mode.loss) ..._losses() else ..._period(),
    ],
  );

  List<Widget> _period() {
    final all = groups;
    final index = all.indexWhere((p) => day <= p.lastIndex);
    final group = all[index];
    final first = group.firstIndex, last = group.lastIndex;
    final ref = group.reference;
    final item = data.days[day];
    final depth = group.depth;
    final spread = group.spread;
    final date = dateDash(item.date);
    return [
      LabPager(
        name: 'lab-period',
        index: index,
        count: all.length,
        noun: mode == _Mode.year ? '연도' : '달',
        label: _title(group),
        onChanged: _selectPeriod,
      ),
      if (all.length > 1)
        OutlinedButton(
          key: const ValueKey('lab-period-picker'),
          onPressed: () => _pick(
            title: '기간 선택',
            count: all.length,
            selected: index,
            select: _selectPeriod,
            label: (i) => _title(all[i]),
            keyDate: (i) => dateDash(
              data.days[all[i].firstIndex].date,
            ).substring(0, mode == _Mode.year ? 4 : 7),
            detail: (i) =>
                '${dateDash(data.days[all[i].firstIndex].date)}부터 · 전략 ${_rate(all[i].returnRate)}',
          ),
          child: Text('기간 찾기 · ${index + 1} / ${all.length}'),
        ),
      const SizedBox(height: 10),
      Text(
        '${dateDash(data.days[first].date)} – ${dateDash(data.days[last].date)} · ${group.count}거래일',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        '${first == 0 ? "초기 기준점" : "직전 거래일"} ${dateDash(ref.date)}부터 계산',
        style: labNote,
      ),
      const SizedBox(height: 12),
      LabMetrics(
        rows: [
          ('구간 수익률', _rate(group.returnRate)),
          ('구간 최대 낙폭', depth == null ? '미산출' : labPercent(-depth)),
          if (group.holdRate != null) ('같은 기간 단순 보유', _rate(group.holdRate)),
          if (spread != null) ('전략 − 단순 보유', '${_rate(spread)}p'),
        ],
      ),
      const SizedBox(height: 8),
      const Text(
        '연율화하지 않은 시간가중 수익률입니다. 구간 낙폭은 기준점부터 이 기간 안의 고점만 사용합니다.',
        style: labNote,
      ),
      if (group.returnRate == null)
        const Text('시작 금액이 0이거나 비율을 계산할 수 없어 수익률을 표시하지 않습니다.', style: labNote),
      const Divider(height: 28),
      Text('거래일 상세', style: Theme.of(context).textTheme.titleMedium),
      const Text('전략 성과선에서 거래일을 선택할 수 있습니다. 점선은 구간 시작 기준입니다.', style: labNote),
      const SizedBox(height: 8),
      _DayPlot(data: data, group: group, index: day, onChanged: _selectDay),
      LabPager(
        name: 'lab-session',
        index: day - first,
        count: group.count,
        noun: '거래일',
        label: date,
        onChanged: (i) => _selectDay(first + i),
      ),
      if (group.count > 1)
        OutlinedButton(
          key: const ValueKey('lab-session-picker'),
          onPressed: () => _pick(
            title: '거래일 선택',
            count: group.count,
            selected: day - first,
            label: (i) => dateDash(data.days[first + i].date),
            detail: (i) => '일 수익률 ${_rate(data.days[first + i].dailyReturn)}',
            select: (i) => _selectDay(first + i),
          ),
          child: Text('거래일 찾기 · ${day - first + 1} / ${group.count}'),
        ),
      const SizedBox(height: 12),
      LabMetrics(
        rows: [
          ('일 수익률', _rate(item.dailyReturn)),
          if (item.benchmarkReturn != null)
            ('단순 보유 일 수익률', _rate(item.benchmarkReturn)),
          ('전체 고점 대비', labPercent(-item.drawdown)),
          ('거래 후 잔액', formatUsd(item.balance)),
          ('시간가중 성과값', formatUsd(item.indexed)),
          ('거래 전 입금', formatUsd(item.movement.deposit)),
          ('거래 후 출금', formatUsd(item.movement.withdrawal)),
        ],
      ),
      const SizedBox(height: 8),
      const Text(
        '성과값은 입출금을 제외한 수익률을 초기자본에 적용한 금액입니다. 전체 고점은 실행 시작부터 해당 거래일까지 계산합니다.',
        style: labNote,
      ),
    ];
  }

  List<Widget> _losses() {
    final all = data.episodes;
    if (all.isEmpty) {
      return [const Text('이전 고점보다 낮았던 거래일이 없습니다.', style: labNote)];
    }
    final loss = all[episode];
    final trough = data.days[loss.troughIndex];
    final recovery = loss.recovered;
    void select(int index) => setState(() => episode = index);
    Widget shortcut(String label, int index) => ChoiceChip(
      label: Text(label),
      selected: index == episode,
      showCheckmark: false,
      onSelected: (_) => select(index),
    );
    return [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          shortcut('가장 깊은 구간', data.deepestIndex!),
          shortcut('가장 긴 구간', data.longestIndex!),
          if (data.ongoingIndex case final current?) shortcut('미회복', current),
        ],
      ),
      LabPager(
        name: 'lab-drawdown',
        index: episode,
        count: all.length,
        noun: '구간',
        onChanged: select,
      ),
      if (all.length > 1)
        OutlinedButton(
          key: const ValueKey('lab-drawdown-picker'),
          onPressed: () => _pick(
            title: '낙폭 구간 선택',
            count: all.length,
            selected: episode,
            select: select,
            label: (i) => '저점 ${dateDash(data.days[all[i].troughIndex].date)}',
            detail: (i) =>
                '${labPercent(-all[i].depth)} · ${all[i].belowPeak}거래일${all[i].recovered == null ? " · 미회복" : ""}',
          ),
          child: const Text('저점 날짜로 찾기'),
        ),
      const SizedBox(height: 12),
      LabMetrics(
        rows: [
          ('낙폭', labPercent(-loss.depth)),
          ('고점 아래', '${loss.belowPeak}거래일'),
          ('이전 고점', dateDash(loss.peak)),
          ('저점', dateDash(trough.date)),
          ('회복일', recovery == null ? '종료일 현재 미회복' : dateDash(recovery)),
        ],
      ),
      const SizedBox(height: 8),
      const Text(
        '이전 고점 이상으로 돌아오면 회복입니다. 고점과 회복일은 고점 아래 머문 거래일 수에서 뺍니다.',
        style: labNote,
      ),
      if (data.ongoingIndex == null)
        const Text('종료일에는 모든 구간이 회복됐습니다.', style: labNote),
      TextButton(
        onPressed: () => setState(() {
          day = loss.troughIndex;
          mode = _Mode.month;
        }),
        child: const Text('저점 거래일 보기'),
      ),
    ];
  }
}

/// The plot includes the pre-period anchor. Its only selectable points are
/// observed sessions. Buttons and the date picker offer equivalent controls.
class _DayPlot extends StatelessWidget {
  const _DayPlot({
    required this.data,
    required this.group,
    required this.index,
    required this.onChanged,
  });
  final BacktestTimeline data;
  final BacktestPeriod group;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '전략 성과선',
    value: dateDash(data.days[index].date),
    increasedValue: index < group.lastIndex
        ? dateDash(data.days[index + 1].date)
        : null,
    decreasedValue: index > group.firstIndex
        ? dateDash(data.days[index - 1].date)
        : null,
    onIncrease: index < group.lastIndex ? () => onChanged(index + 1) : null,
    onDecrease: index > group.firstIndex ? () => onChanged(index - 1) : null,
    child: LayoutBuilder(
      builder: (context, bounds) => GestureDetector(
        key: const ValueKey('lab-session-plot'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (details) {
          final width = bounds.maxWidth - _SeriesPainter.inset * 2;
          if (width <= 0) return;
          final offset =
              ((details.localPosition.dx - _SeriesPainter.inset) /
                      width *
                      group.count)
                  .round();
          onChanged(group.firstIndex + offset.clamp(1, group.count) - 1);
        },
        child: CustomPaint(
          size: Size(bounds.maxWidth, 120),
          painter: _SeriesPainter(data, group, index),
        ),
      ),
    ),
  );
}

class _SeriesPainter extends CustomPainter {
  const _SeriesPainter(this.data, this.group, this.index);
  static const inset = 7.0;
  final BacktestTimeline data;
  final BacktestPeriod group;
  final int index;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - 2 * inset, h = size.height - 2 * inset;
    if (w <= 0 || h <= 0) return;
    var low = group.reference.equity, high = low;
    for (var i = group.firstIndex; i <= group.lastIndex; i++) {
      final value = data.days[i].indexed;
      if (value < low) low = value;
      if (value > high) high = value;
    }
    double y(double v) =>
        inset + (high == low ? .5 : (high - v) / (high - low)) * h;
    Offset at(int i) => Offset(
      inset + w * (i - group.firstIndex + 1) / group.count,
      y(data.days[i].indexed),
    );
    final guide = Paint()
      ..color = AppColors.textMuted
      ..strokeWidth = 1;
    final base = y(group.reference.equity);
    for (var x = inset; x < w + inset; x += 7) {
      canvas.drawLine(Offset(x, base), Offset(x + 3, base), guide);
    }
    final path = Path()..moveTo(inset, base);
    for (var i = group.firstIndex; i <= group.lastIndex; i++) {
      final point = at(i);
      path.lineTo(point.dx, point.dy);
    }
    final point = at(index);
    canvas.drawLine(
      Offset(point.dx, inset),
      Offset(point.dx, inset + h),
      guide,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.seriesPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(point, 6, Paint()..color = AppColors.surface);
    canvas.drawCircle(point, 4, Paint()..color = AppColors.seriesPrimary);
  }

  @override
  bool shouldRepaint(_SeriesPainter old) =>
      old.data != data || old.group != group || old.index != index;
}

class _TimelinePicker extends StatefulWidget {
  const _TimelinePicker({
    required this.title,
    required this.count,
    required this.selected,
    required this.label,
    required this.keyDate,
    required this.detail,
  });
  final String title;
  final int count, selected;
  final String Function(int) label, detail, keyDate;

  @override
  State<_TimelinePicker> createState() => _TimelinePickerState();
}

class _TimelinePickerState extends State<_TimelinePicker> {
  String digits = '';
  static final other = RegExp('[^0-9]');

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (var i = widget.count - 1; i >= 0; i--)
        if (digits.isEmpty ||
            (widget.keyDate(i).replaceAll(other, '').contains(digits) ||
                widget.label(i).replaceAll(other, '').contains(digits)))
          i,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .82,
        child: SafeArea(
          top: false,
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextField(
                    key: const ValueKey('lab-date-filter'),
                    keyboardType: TextInputType.datetime,
                    decoration: InputDecoration(
                      labelText: widget.title,
                      hintText: '날짜 검색',
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (value) =>
                        setState(() => digits = value.replaceAll(other, '')),
                  ),
                ),
              ),
              if (rows.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('일치하는 날짜가 없습니다.'),
                  ),
                )
              else
                SliverList.builder(
                  key: ValueKey(digits),
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final index = rows[i];
                    return ListTile(
                      selected: index == widget.selected,
                      title: Text(widget.label(index)),
                      subtitle: Text(widget.detail(index)),
                      onTap: () => Navigator.pop(context, index),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
