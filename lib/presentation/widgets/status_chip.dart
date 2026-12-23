import 'package:flutter/material.dart';

import '../theme/colors.dart';

enum ChipStatus { ok, warn, error, neutral, info }

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.label, required this.status});

  final String label;
  final ChipStatus status;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      ChipStatus.ok => (
        AppColors.statusOk.withValues(alpha: 0.15),
        AppColors.statusOk,
      ),
      ChipStatus.warn => (
        AppColors.warning.withValues(alpha: 0.15),
        AppColors.warning,
      ),
      ChipStatus.error => (
        AppColors.statusError.withValues(alpha: 0.15),
        AppColors.statusError,
      ),
      ChipStatus.info => (
        AppColors.info.withValues(alpha: 0.15),
        AppColors.info,
      ),
      ChipStatus.neutral => (AppColors.surfaceVariant, AppColors.textSecondary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}
