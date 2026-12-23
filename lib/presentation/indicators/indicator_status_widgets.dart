import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../domain/indicators/indicator_models.dart';
import '../../domain/indicators/indicator_usage.dart';
import 'signal_explorer.dart';
import '../theme/colors.dart';

class UnavailableNotice extends StatelessWidget {
  const UnavailableNotice({super.key, required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.indicatorUnavailable.withValues(alpha: 0.42),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        reason,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class IndicatorCell extends StatelessWidget {
  const IndicatorCell({
    super.key,
    required this.status,
    required this.onTap,
    this.view = SignalViewMode.list,
  });
  final IndicatorStatus status;
  final VoidCallback onTap;
  final SignalViewMode view;

  @override
  Widget build(BuildContext context) {
    final metric = status.compactDecision.primaryMetric.value.trim();
    final showValue =
        status.availability == IndicatorAvailability.available &&
        metric.isNotEmpty &&
        metric != status.displayLabel &&
        metric != status.title;
    final shortCode = switch (status.family) {
      IndicatorFamily.rsiStochRsi => 'RSI',
      IndicatorFamily.bollingerBands => 'BB',
      IndicatorFamily.trendTemplate => 'Trend',
      _ => status.title,
    };
    final stripped = metric.startsWith('$shortCode ')
        ? metric.substring(shortCode.length + 1)
        : metric;
    final number = double.tryParse(stripped);
    final shortValue =
        number != null && number.isFinite && number.abs() >= 100000
        ? NumberFormat.compact(locale: 'en_US').format(number)
        : stripped;
    return view == SignalViewMode.heatmap
        ? SignalHeatmapTile(
            key: ValueKey('indicator-cell-${status.family.name}'),
            usage: indicatorUsage(status.family),
            code: shortCode,
            stateLabel: indicatorReadingLabel(status),
            color: status.availability == IndicatorAvailability.unavailable
                ? AppColors.textMuted
                : status.color,
            value: showValue ? shortValue : null,
            onTap: onTap,
          )
        : SignalListTile(
            key: ValueKey('indicator-cell-${status.family.name}'),
            usage: indicatorUsage(status.family),
            code: status.title,
            stateLabel: indicatorReadingLabel(status),
            color: status.availability == IndicatorAvailability.unavailable
                ? AppColors.textMuted
                : status.color,
            value: showValue ? metric : null,
            onTap: onTap,
          );
  }
}
