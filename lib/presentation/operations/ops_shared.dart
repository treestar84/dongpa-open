import 'package:flutter/material.dart';

import '../../data/strategy/strategy_settings_store.dart';
import '../theme/colors.dart';

String money(double value) => '\$${value.toStringAsFixed(2)}';

String signedMoney(double value) =>
    '${value >= 0 ? '+' : '-'}\$${value.abs().toStringAsFixed(2)}';

String percent(double value) => '${(value * 100).toStringAsFixed(2)}%';

String signedPercent(double value) =>
    '${value >= 0 ? '+' : '-'}${(value.abs() * 100).toStringAsFixed(2)}%';

String signedInt(int value) => value >= 0 ? '+$value' : '$value';

class AdvancedPanel extends StatelessWidget {
  const AdvancedPanel({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.accentLight,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class AdvancedMetricRow extends StatelessWidget {
  const AdvancedMetricRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String orderTypeLabel(String orderType) => switch (orderType) {
  'BUY_LOC' => 'BUY LOC',
  'SELL_LOC' => 'SELL LOC',
  'SELL_MOC' => 'SELL MOC',
  _ => orderType,
};

// ── 라이브 게이트 카드 ────────────────────────────────────────────────────────

StrategyRunState operationsDongpaRunState(List<StrategyRunState> states) {
  for (final state in states) {
    if (state.strategyId == 'dongpa_soxl') return state;
  }
  return const StrategyRunState(
    strategyId: 'dongpa_soxl',
    mode: 'preview_only',
    notes: [],
  );
}

InputDecoration inputDeco({required String hint}) => InputDecoration(
  hintText: hint,
  hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 14),
  filled: true,
  fillColor: AppColors.surfaceVariant,
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.border),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.border),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.accent, width: 1.5),
  ),
  errorBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.statusError),
  ),
  focusedErrorBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.statusError, width: 1.5),
  ),
);

class ResultBanner extends StatelessWidget {
  const ResultBanner({super.key, required this.message, required this.isOk});

  final String message;
  final bool isOk;

  @override
  Widget build(BuildContext context) {
    final color = isOk ? AppColors.statusOk : AppColors.statusError;
    final icon = isOk ? Icons.check_circle_outline : Icons.error_outline;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: color, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
