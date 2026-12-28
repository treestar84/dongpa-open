import 'package:flutter/material.dart';
import '../theme/colors.dart';

class ReviewHint extends StatelessWidget {
  const ReviewHint(this.text, {super.key, this.warning = false});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 12,
      height: 1.5,
      color: warning ? AppColors.warning : AppColors.textSecondary,
    ),
  );
}

/// Let long amounts and large text use a new line instead of clipping digits.
class ReviewMetric extends StatelessWidget {
  const ReviewMetric(this.label, this.value, {super.key, this.color});
  final String label, value;
  final Color? color;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 2,
        children: [
          ReviewHint(label),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: color ?? AppColors.textPrimary,
            ),
          ),
        ],
      ),
    ),
  );
}

class ReviewChoices<T> extends StatelessWidget {
  const ReviewChoices({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
  });
  final Map<T, String> labels;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final e in labels.entries)
        ChoiceChip(
          label: Text(e.value),
          selected: e.key == selected,
          showCheckmark: false,
          onSelected: (_) => onChanged(e.key),
          selectedColor: AppColors.accent.withValues(alpha: .22),
          backgroundColor: AppColors.surfaceVariant,
          side: BorderSide(
            color: e.key == selected ? AppColors.accent : AppColors.border,
          ),
          labelStyle: TextStyle(
            color: e.key == selected
                ? AppColors.accentLight
                : AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
    ],
  );
}

class ReviewSearch extends StatelessWidget {
  const ReviewSearch({
    super.key,
    required this.label,
    required this.controller,
    required this.changed,
  });
  final String label;
  final TextEditingController controller;
  final VoidCallback changed;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: TextField(
      controller: controller,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.search),
        border: const OutlineInputBorder(),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: '검색 지우기',
                icon: const Icon(Icons.clear),
                onPressed: () {
                  controller.clear();
                  changed();
                },
              ),
      ),
      onChanged: (_) => changed(),
    ),
  );
}

bool matchesReviewText(String query, String text) {
  final target = text.toLowerCase();
  return query
      .toLowerCase()
      .trim()
      .split(RegExp(r'\s+'))
      .every(target.contains);
}

/// A change of source or filter must change this widget's key. Page and
/// expansion state then disappear together, including on a change to zero rows.
class ReviewPages<T> extends StatefulWidget {
  const ReviewPages({
    super.key,
    required this.items,
    required this.label,
    required this.empty,
    required this.itemBuilder,
    this.size = 10,
  });
  final List<T> items;
  final String label, empty;
  final Widget Function(T item) itemBuilder;
  final int size;
  @override
  State<ReviewPages<T>> createState() => _ReviewPagesState<T>();
}

class _ReviewPagesState<T> extends State<ReviewPages<T>> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    if (count == 0) return ReviewHint(widget.empty);
    final end = (count - 1) ~/ widget.size;
    final page = _page.clamp(0, end);
    final start = page * widget.size;
    final visible = widget.items.skip(start).take(widget.size);
    Widget jump(String label, IconData icon, int to) => IconButton(
      tooltip: '${widget.label} $label 페이지',
      onPressed: to == page || to < 0 || to > end
          ? null
          : () => setState(() => _page = to),
      icon: Icon(icon),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (end > 0)
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Semantics(
                liveRegion: true,
                child: ReviewHint(
                  '${widget.label} ${page + 1} / ${end + 1} · 총 $count건',
                ),
              ),
              Wrap(
                children: [
                  jump('첫', Icons.first_page, 0),
                  jump('이전', Icons.chevron_left, page - 1),
                  jump('다음', Icons.chevron_right, page + 1),
                  jump('마지막', Icons.last_page, end),
                ],
              ),
            ],
          ),
        for (final (i, item) in visible.indexed) ...[
          if (i != 0) const Divider(height: 14, color: AppColors.border),
          KeyedSubtree(
            key: ValueKey(start + i),
            child: widget.itemBuilder(item),
          ),
        ],
      ],
    );
  }
}
