import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../domain/indicators/indicator_guide.dart';
import '../../domain/indicators/indicator_models.dart';
import '../../domain/indicators/indicator_usage.dart';
import '../../domain/indicators/indicator_chart_support.dart';
import 'signal_explorer.dart';
import '../../providers/indicator_provider.dart';
import '../theme/colors.dart';
import '../design_system/ds_motion.dart';

void showIndicatorExplanationSheet(
  BuildContext context,
  IndicatorStatus status, {
  VoidCallback? onOpenChart,
}) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    barrierColor: Colors.black.withValues(alpha: 0.58),
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: DsMotion.sheet(context),
    isScrollControlled: true,
    builder: (context) =>
        _IndicatorExplanationSheet(status: status, onOpenChart: onOpenChart),
  );
}

class _IndicatorExplanationSheet extends ConsumerStatefulWidget {
  const _IndicatorExplanationSheet({required this.status, this.onOpenChart});
  final VoidCallback? onOpenChart;

  final IndicatorStatus status;

  @override
  ConsumerState<_IndicatorExplanationSheet> createState() =>
      _IndicatorExplanationSheetState();
}

class _IndicatorExplanationSheetState
    extends ConsumerState<_IndicatorExplanationSheet> {
  bool _showChartGuide = false;
  bool _showPlain = false;
  bool _showTechnical = false;

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final guide = indicatorGuideFor(status.family);
    final support = indicatorChartSupport(status.family);
    final usage = indicatorUsage(status.family);
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final applied = ref.watch(appliedChartIndicatorsProvider);
    final isApplied = applied.contains(status.family);
    final unavailable =
        status.availability == IndicatorAvailability.unavailable;
    final panelFull =
        support.panel &&
        applied.where((f) => indicatorChartSupport(f).panel).length >= 2;
    final canToggle =
        isApplied || (!unavailable && support.available && !panelFull);

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + bottomPadding),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _SheetHeader(status: status),
              if (status.dataContext?.priceAsOf case final date?) ...[
                const SizedBox(height: 8),
                Text(
                  '가격 기준 ${DateFormat('yyyy.MM.dd').format(date)} · 일봉',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              Text(
                usage.question,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              _CurrentReading(status: status, guide: guide),
              const SizedBox(height: 16),
              SignalReadingHelp(usage: usage),
              const SizedBox(height: 16),
              _ChartApplyToggleButton(
                applied: isApplied,
                onPressed: canToggle
                    ? () => _toggleAppliedIndicator(ref, status.family)
                    : null,
              ),
              const SizedBox(height: 8),
              Text(
                support.description,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (!isApplied && panelFull && support.available)
                const Text('하단 지표는 2개까지 표시합니다. 기존 선택 하나를 해제하세요.'),
              if (isApplied && support.available) ...[
                const SizedBox(height: 6),
                const _AppliedBadge(),
                if (widget.onOpenChart != null)
                  TextButton.icon(
                    key: const ValueKey('indicator-open-chart'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onOpenChart!();
                    },
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('적용한 차트 보기'),
                  ),
              ],
              const SizedBox(height: 12),
              _GuideToggleRow(
                chartExpanded: _showChartGuide,
                plainExpanded: _showPlain,
                technicalExpanded: _showTechnical,
                onChart: () =>
                    setState(() => _showChartGuide = !_showChartGuide),
                onPlain: () => setState(() => _showPlain = !_showPlain),
                onTechnical: () =>
                    setState(() => _showTechnical = !_showTechnical),
              ),
              DsReveal(
                visible: _showChartGuide,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _ChartGuideSection(
                    guide: guide.chartGuide,
                    support: support,
                  ),
                ),
              ),
              DsReveal(
                visible: _showPlain,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _PlainGuideSection(guide: guide.plainGuide),
                ),
              ),
              DsReveal(
                visible: _showTechnical,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (status.reason.isNotEmpty)
                        _LabeledParagraph(
                          label: '현재 계산 근거',
                          body: status.reason,
                        ),
                      _TechnicalGuideSection(guide: guide.technicalGuide),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _toggleAppliedIndicator(WidgetRef ref, IndicatorFamily family) {
  final notifier = ref.read(appliedChartIndicatorsProvider.notifier);
  final current = ref.read(appliedChartIndicatorsProvider);
  if (current.contains(family)) {
    notifier.state = {...current}..remove(family);
  } else {
    notifier.state = {...current, family};
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.status});

  final IndicatorStatus status;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 14,
          height: 52,
          decoration: BoxDecoration(
            color: status.color,
            border: Border.all(color: Colors.black.withValues(alpha: 0.35)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                status.title,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                status.subtitle,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CurrentReading extends StatelessWidget {
  const _CurrentReading({required this.status, required this.guide});

  final IndicatorStatus status;
  final IndicatorGuide guide;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('indicator-current-reading'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        '현재 규칙 해석: ${indicatorReadingLabel(status)}\n${_currentReadingBody(status, guide)}',
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 12,
          height: 1.45,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

String _currentReadingBody(IndicatorStatus status, IndicatorGuide guide) {
  if (status.availability == IndicatorAvailability.unavailable) {
    return status.reason.isEmpty ? '아직 표시할 데이터가 없습니다.' : status.reason;
  }
  // Keep the named leading observation; the full raw reason remains in the
  // technical section. A unitless generic value (e.g. "131") is ambiguous.
  final primary = status.reason.isNotEmpty
      ? status.reason.split(' / ').first
      : '${status.title}: ${status.compactDecision.primaryMetric.value}';
  return '$primary\n단일 지표 해석이며 주문 승인이 아닙니다.';
}

class _AppliedBadge extends StatelessWidget {
  const _AppliedBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('indicator-chart-applied-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.16),
        border: Border.all(color: AppColors.accent),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle, size: 13, color: AppColors.accent),
          SizedBox(width: 5),
          Flexible(
            child: Text(
              '차트에 적용 중 · 시세 탭에서 확인',
              style: TextStyle(
                color: AppColors.accent,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideToggleRow extends StatelessWidget {
  const _GuideToggleRow({
    required this.chartExpanded,
    required this.plainExpanded,
    required this.technicalExpanded,
    required this.onChart,
    required this.onPlain,
    required this.onTechnical,
  });

  final bool chartExpanded;
  final bool plainExpanded;
  final bool technicalExpanded;
  final VoidCallback onChart;
  final VoidCallback onPlain;
  final VoidCallback onTechnical;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      _GuideToggleButton(
        valueKey: 'indicator-chart-guide-toggle',
        expanded: chartExpanded,
        icon: Icons.add_chart,
        label: '차트 적용 방식',
        collapsedLabel: '차트 방식',
        onPressed: onChart,
      ),
      _GuideToggleButton(
        valueKey: 'indicator-detail-toggle',
        expanded: plainExpanded,
        icon: Icons.analytics_outlined,
        label: '상세설명',
        collapsedLabel: '상세설명',
        onPressed: onPlain,
      ),
      _GuideToggleButton(
        valueKey: 'indicator-technical-toggle',
        expanded: technicalExpanded,
        icon: Icons.timeline_outlined,
        label: '기술설명',
        collapsedLabel: '기술설명',
        onPressed: onTechnical,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(12) > 16) {
          return Column(
            children: [
              for (final button in buttons)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: button,
                ),
            ],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < buttons.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: buttons[i]),
            ],
          ],
        );
      },
    );
  }
}

class _GuideToggleButton extends StatelessWidget {
  const _GuideToggleButton({
    required this.valueKey,
    required this.expanded,
    required this.icon,
    required this.label,
    required this.collapsedLabel,
    required this.onPressed,
  });

  final String valueKey;
  final bool expanded;
  final IconData icon;
  final String label;
  final String collapsedLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 12, fontWeight: FontWeight.w900);
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: ValueKey(valueKey),
        onPressed: onPressed,
        icon: Icon(expanded ? Icons.expand_less : icon, size: 16),
        label: Text(
          expanded ? '접기' : collapsedLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          side: const BorderSide(color: AppColors.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
          textStyle: textStyle,
        ),
      ),
    );
  }
}

class _ChartApplyToggleButton extends StatelessWidget {
  const _ChartApplyToggleButton({
    required this.applied,
    required this.onPressed,
  });

  final bool applied;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 12, fontWeight: FontWeight.w900);
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        key: const ValueKey('indicator-chart-apply-toggle'),
        onPressed: onPressed,
        icon: Icon(applied ? Icons.visibility_off : Icons.add_chart, size: 16),
        label: Text(
          applied ? '차트에서 해제' : '차트에 적용',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        style: FilledButton.styleFrom(
          backgroundColor: applied
              ? AppColors.surfaceVariant
              : AppColors.accent,
          foregroundColor: applied ? AppColors.textPrimary : Colors.black,
          disabledBackgroundColor: AppColors.surfaceVariant,
          disabledForegroundColor: AppColors.textMuted,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
          textStyle: textStyle,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 계층별 렌더러 (범용 위젯 — 지표별 switch 없음)
// ---------------------------------------------------------------------------

class _ChartGuideSection extends StatelessWidget {
  const _ChartGuideSection({required this.guide, required this.support});

  final ChartGuide guide;
  final IndicatorChartSupport support;

  @override
  Widget build(BuildContext context) {
    return _GuidePanel(
      panelKey: 'indicator-chart-guide-panel',
      children: [
        _KeyValueRow(
          label: '그리기 방식',
          value: !support.available
              ? '차트 미지원'
              : support.panel
              ? '하단 패널'
              : '가격 오버레이',
        ),
        _LabeledParagraph(label: '현재 지원 범위', body: support.description),
        if (guide.thresholds.isNotEmpty) ...[
          const _SubHeading('지표 해석 기준'),
          const Text('해석에 쓰는 기준이며, 현재 차트에 모두 그려지는 것은 아닙니다.'),
          _GuideTable(
            rows: [
              for (final threshold in guide.thresholds)
                (threshold.value, threshold.label),
            ],
          ),
        ],
        if (guide.settings.isNotEmpty) ...[
          const _SubHeading('지표 판정 설정'),
          _GuideTable(
            rows: [
              for (final setting in guide.settings)
                (setting.name, setting.value),
            ],
          ),
        ],
      ],
    );
  }
}

class _PlainGuideSection extends StatelessWidget {
  const _PlainGuideSection({required this.guide});

  final PlainGuide guide;

  @override
  Widget build(BuildContext context) {
    return _GuidePanel(
      panelKey: 'indicator-detailed-explanation',
      children: [
        _LabeledParagraph(label: '무엇을 보는 지표인가', body: guide.whatItSees),
        _LabeledParagraph(label: '어떻게 판단하나', body: guide.howToRead),
        _LabeledParagraph(label: '주의할 점', body: guide.caution),
      ],
    );
  }
}

class _TechnicalGuideSection extends StatelessWidget {
  const _TechnicalGuideSection({required this.guide});

  final TechnicalGuide guide;

  @override
  Widget build(BuildContext context) {
    return _GuidePanel(
      panelKey: 'indicator-technical-explanation',
      children: [
        const _SubHeading('수식'),
        _FormulaBlock(formula: guide.formula),
        if (guide.params.isNotEmpty) ...[
          const _SubHeading('파라미터'),
          _GuideTable(
            rows: [for (final param in guide.params) (param.name, param.value)],
          ),
        ],
        const _SubHeading('계산 출처'),
        _Paragraph(guide.source),
        if (guide.limitations.isNotEmpty) ...[
          const _SubHeading('한계·왜곡 조건'),
          _BulletList(items: guide.limitations),
        ],
        const _SubHeading('신뢰도 근거'),
        _Paragraph(guide.reliabilityNote),
      ],
    );
  }
}

class _GuidePanel extends StatelessWidget {
  const _GuidePanel({required this.panelKey, required this.children});

  final String panelKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey(panelKey),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _SubHeading extends StatelessWidget {
  const _SubHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _LabeledParagraph extends StatelessWidget {
  const _LabeledParagraph({required this.label, required this.body});

  final String label;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            body,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              height: 1.42,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _Paragraph extends StatelessWidget {
  const _Paragraph(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: AppColors.textSecondary,
        fontSize: 12,
        height: 1.42,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

class _FormulaBlock extends StatelessWidget {
  const _FormulaBlock({required this.formula});

  final String formula;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.72),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        formula,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 12,
          height: 1.5,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _GuideTable extends StatelessWidget {
  const _GuideTable({required this.rows});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _KeyValueRow(label: row.$1, value: row.$2),
          ),
      ],
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 108,
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _BulletList extends StatelessWidget {
  const _BulletList({required this.items});

  final List<String> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 5, right: 6),
                  child: Icon(
                    Icons.circle,
                    size: 5,
                    color: AppColors.textMuted,
                  ),
                ),
                Expanded(
                  child: Text(
                    item,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      height: 1.42,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
