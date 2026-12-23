import 'package:flutter/material.dart';

import '../theme/colors.dart';

class TopCategoryTabs<T> extends StatelessWidget {
  const TopCategoryTabs({
    super.key,
    required this.items,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.itemKeyPrefix,
    this.expand = false,
    this.padding = const EdgeInsets.fromLTRB(12, 8, 12, 8),
  });

  final List<T> items;
  final T selected;
  final String Function(T item) labelOf;
  final ValueChanged<T> onChanged;
  final String? itemKeyPrefix;
  final bool expand;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tabs = [
      for (final item in items)
        TopCategoryTab(
          key: itemKeyPrefix == null
              ? null
              : ValueKey('$itemKeyPrefix-${_itemKey(item)}'),
          label: labelOf(item),
          selected: item == selected,
          onTap: () => onChanged(item),
        ),
    ];
    return Container(
      width: double.infinity,
      color: AppColors.background,
      padding: padding,
      child: LayoutBuilder(
        builder: (context, box) {
          if (!expand) {
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(spacing: 4, children: tabs),
            );
          }
          if (tabs.isEmpty) return const SizedBox.shrink();
          final scaler = MediaQuery.textScalerOf(context);
          final narrow = box.maxWidth / tabs.length < scaler.scale(13) * 4 + 12;
          final columns = narrow
              ? (box.maxWidth ~/ (scaler.scale(13) * 4 + 20)).clamp(
                  1,
                  tabs.length,
                )
              : tabs.length;
          final width = (box.maxWidth - 4 * (columns - 1)) / columns;
          return Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final tab in tabs) SizedBox(width: width, child: tab),
            ],
          );
        },
      ),
    );
  }
}

class TopCategoryTab extends StatelessWidget {
  const TopCategoryTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.height = 48,
    this.minWidth = 58,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double height;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? AppColors.accentLight : AppColors.textMuted;

    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: minWidth,
              minHeight: height < 48 ? 48 : height,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Center(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _itemKey(Object? item) {
  final value = item;
  if (value is Enum) return value.name;
  return value.toString();
}
