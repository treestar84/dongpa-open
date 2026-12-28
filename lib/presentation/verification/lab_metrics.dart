import 'package:flutter/material.dart';
import '../theme/colors.dart';

const labNote = TextStyle(
  color: AppColors.textSecondary,
  fontSize: 13,
  height: 1.45,
);

String labPercent(double fraction, {bool signed = false}) {
  final value = fraction * 100;
  if (!value.isFinite) return '산출 제외';
  final text = value.toStringAsFixed(2);
  if (text == '-0.00' || text == '0.00') return '0.00%';
  return '${signed && value > 0 ? '+' : ''}$text%';
}

class LabMetrics extends StatelessWidget {
  const LabMetrics({super.key, required this.rows});
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final columns = ((bounds.maxWidth + 12) / (145 * scale)).floor().clamp(
        1,
        4,
      );
      final width = (bounds.maxWidth - (columns - 1) * 12) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final (label, value) in rows)
            SizedBox(
              width: width,
              child: Semantics(
                container: true,
                label: '$label $value',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: labNote),
                    Text(
                      value,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Buttons stay labelled at large font sizes and can be used without dragging.
class LabPager extends StatelessWidget {
  const LabPager({
    super.key,
    required this.name,
    required this.index,
    required this.count,
    required this.noun,
    required this.onChanged,
    this.label,
  });
  final String name, noun;
  final String? label;
  final int index, count;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    children: [
      TextButton(
        key: ValueKey('$name-previous'),
        onPressed: index > 0 ? () => onChanged(index - 1) : null,
        child: Text('이전 $noun'),
      ),
      Semantics(
        liveRegion: true,
        child: Text(label ?? '${index + 1} / $count', style: labNote),
      ),
      TextButton(
        key: ValueKey('$name-next'),
        onPressed: index + 1 < count ? () => onChanged(index + 1) : null,
        child: Text('다음 $noun'),
      ),
    ],
  );
}
