import 'package:flutter/material.dart';

import '../theme/colors.dart';
import 'ds_tokens.dart';

class DsPreviewSwatch extends StatelessWidget {
  const DsPreviewSwatch({
    super.key,
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.sm),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(DsRadius.xs),
              border: Border.all(color: AppColors.border),
            ),
          ),
          const SizedBox(width: DsSpacing.md),
          Expanded(child: Text(label, style: DsTextStyles.body)),
          Text(value, style: DsTextStyles.caption),
        ],
      ),
    );
  }
}

class DsPreviewAuditRow extends StatelessWidget {
  const DsPreviewAuditRow({
    super.key,
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.sm),
      child: Row(
        children: [
          Expanded(child: Text(label, style: DsTextStyles.caption)),
          Text(value, style: DsTextStyles.body),
        ],
      ),
    );
  }
}
