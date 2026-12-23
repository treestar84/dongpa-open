import 'package:flutter/material.dart';

import '../theme/colors.dart';
import 'ds_tokens.dart';
import 'ds_motion.dart';

enum DsButtonTone { primary, secondary, danger }

class DsButton extends StatelessWidget {
  const DsButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.tone = DsButtonTone.primary,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final DsButtonTone tone;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      DsButtonTone.primary => AppColors.accent,
      DsButtonTone.secondary => AppColors.surfaceVariant,
      DsButtonTone.danger => AppColors.statusError,
    };
    final foreground = tone == DsButtonTone.primary
        ? Colors.black
        : AppColors.textPrimary;
    final child = icon == null
        ? Text(label)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16),
              const SizedBox(width: 6),
              Text(label),
            ],
          );

    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: color,
        foregroundColor: foreground,
        disabledBackgroundColor: AppColors.surfaceVariant.withValues(
          alpha: 0.5,
        ),
        disabledForegroundColor: AppColors.textMuted,
        padding: DsControlStyle.buttonPadding,
        shape: DsControlStyle.shape(DsControlStyle.buttonRadius),
      ),
      child: child,
    );
  }
}

class DsInput extends StatelessWidget {
  const DsInput({
    super.key,
    required this.label,
    this.hint,
    this.controller,
    this.keyboardType,
    this.suffixIcon,
  });

  final String label;
  final String? hint;
  final TextEditingController? controller;
  final TextInputType? keyboardType;
  final Widget? suffixIcon;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        suffixIcon: suffixIcon,
      ),
    );
  }
}

class DsExpandable extends StatelessWidget {
  const DsExpandable({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        expansionAnimationStyle: DsMotion.sheet(context),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: DsSpacing.sm),
        iconColor: AppColors.textSecondary,
        collapsedIconColor: AppColors.textMuted,
        title: Text(title, style: DsTextStyles.sectionLabel),
        subtitle: Text(subtitle, style: DsTextStyles.caption),
        children: children,
      ),
    );
  }
}

class DsSegmentedTabs extends StatelessWidget {
  const DsSegmentedTabs({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onChanged,
  });

  final List<String> items;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<int>(
        segments: [
          for (var index = 0; index < items.length; index++)
            ButtonSegment(
              value: index,
              label: Text(items[index], textAlign: TextAlign.center),
            ),
        ],
        selected: {selectedIndex},
        showSelectedIcon: false,
        onSelectionChanged: (selection) => onChanged(selection.single),
        style: ButtonStyle(
          animationDuration: DsMotion.duration(context, DsMotion.response),
          minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 8),
          ),
          side: const WidgetStatePropertyAll(BorderSide.none),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(DsRadius.sm),
            ),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.surfaceVariant
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.accentLight
                : AppColors.textMuted,
          ),
          textStyle: WidgetStatePropertyAll(
            Theme.of(context).textTheme.labelLarge?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          visualDensity: VisualDensity.standard,
        ),
      ),
    );
  }
}

class DsMetricTile extends StatelessWidget {
  const DsMetricTile({
    super.key,
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(DsSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(DsRadius.sm),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: DsTextStyles.caption),
          const SizedBox(height: DsSpacing.xs),
          Text(value, style: DsTextStyles.value.copyWith(color: accent)),
        ],
      ),
    );
  }
}
