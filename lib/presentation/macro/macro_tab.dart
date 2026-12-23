import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../domain/macro/macro_guide.dart';
import '../../domain/macro/macro_models.dart';
import '../../domain/indicators/indicator_usage.dart';
import '../indicators/signal_explorer.dart';
import '../../providers/macro_provider.dart';
import '../design_system/ds_components.dart';
import '../design_system/ds_motion.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import 'macro_regime_chart.dart';
import 'official_market_sheet.dart';

class MacroTab extends ConsumerWidget {
  const MacroTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(macroDashboardProvider);
    return ColoredBox(
      color: AppColors.background,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (!snapshot.hasValue || snapshot.hasError)
              const Align(
                alignment: Alignment.centerRight,
                child: OfficialMarketButton(),
              ),
            Expanded(
              child: AsyncValueView<MacroDashboardSnapshot>(
                value: snapshot,
                onRetry: () => ref.invalidate(macroDashboardProvider),
                data: (data) => _MacroBody(snapshot: data),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MacroBody extends StatelessWidget {
  const _MacroBody({required this.snapshot});

  final MacroDashboardSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return SignalExplorer<MacroIndicatorStatus>(
      viewId: 'macro',
      items: snapshot.statuses,
      usageOf: (s) => macroUsage(s.id),
      codeOf: (s) =>
          '${s.title} ${s.subtitle} ${macroGuideRegistry[s.id]!.data.source}',
      isStarter: (s) => starterMacroIndicators.contains(s.id),
      conditionOf: (s) => !s.isAvailable
          ? SignalCondition.missing
          : s.needsAttention
          ? SignalCondition.attention
          : SignalCondition.other,
      readingOrder:
          '금리·자금 여건 → 경기·고용 → 심리·이벤트 → 시장 내부 순서로 보세요. 발표 주기가 다른 지표의 기준일을 비교하고, 마지막에 종목 지표를 확인합니다.',
      header: [
        _MacroHeader(snapshot: snapshot),
        if (!snapshot.fredConfigured) const _FredKeyMissingCard(),
      ],
      itemBuilder: (status, view) => _MacroCell(
        status: status,
        view: view,
        onTap: () => showMacroDetails(context, snapshot, status),
      ),
    );
  }
}

Future<void> showMacroDetails(
  BuildContext context,
  MacroDashboardSnapshot snapshot,
  MacroIndicatorStatus status,
) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.surface,
  showDragHandle: true,
  useSafeArea: true,
  isScrollControlled: true,
  constraints: BoxConstraints(
    maxHeight: MediaQuery.sizeOf(context).height * .9,
  ),
  sheetAnimationStyle: DsMotion.sheet(context),
  builder: (_) => _MacroDetailSheet(
    status: status,
    growthCyclePoints: snapshot.growthCyclePoints,
  ),
);

class _FredKeyMissingCard extends StatelessWidget {
  const _FredKeyMissingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.4)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: AppColors.info, size: 20),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '설정 탭에서 FRED API 키를 입력하면 거시 지표가 표시됩니다.',
              style: TextStyle(
                color: AppColors.info,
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

class _MacroHeader extends StatelessWidget {
  const _MacroHeader({required this.snapshot});

  final MacroDashboardSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final available = snapshot.statuses.where((s) => s.isAvailable).toList();
    final mixed =
        available.any((s) => s.score > 50) &&
        available.any((s) => s.score < 50);
    final reading = mixed ? '신호 엇갈림' : snapshot.overallState?.label ?? '판단 보류';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('거시 환경', style: Theme.of(context).textTheme.titleLarge),
              const OfficialMarketButton(),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$reading · 확인 가능한 지표 ${available.length}/${snapshot.statuses.length}개',
          ),
          const SizedBox(height: 4),
          Text(
            '조회 ${DateFormat('MM/dd HH:mm').format(snapshot.fetchedAt.toLocal())} · ${snapshot.sourceLabel}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Text(
            '조회 시각과 각 지표의 발표 기준일은 다릅니다.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _MacroCell extends StatelessWidget {
  const _MacroCell({
    required this.status,
    required this.onTap,
    required this.view,
  });
  final MacroIndicatorStatus status;
  final VoidCallback onTap;
  final SignalViewMode view;
  @override
  Widget build(BuildContext context) => view == SignalViewMode.heatmap
      ? SignalHeatmapTile(
          key: ValueKey('macro-cell-${status.id.name}'),
          usage: macroUsage(status.id),
          code: status.title,
          stateLabel: status.isAvailable ? status.displayLabel : '확인 불가',
          color: status.isAvailable ? status.color : AppColors.textMuted,
          value: status.isAvailable ? status.valueLabel : null,
          onTap: onTap,
        )
      : SignalListTile(
          key: ValueKey('macro-cell-${status.id.name}'),
          usage: macroUsage(status.id),
          code: status.title,
          stateLabel: status.isAvailable ? status.displayLabel : '확인 불가',
          color: status.isAvailable ? status.color : AppColors.textMuted,
          value: status.isAvailable
              ? '${status.valueLabel} · ${status.updatedAt == null ? '기준일 확인 불가' : '기준 ${DateFormat('yyyy.MM.dd').format(status.updatedAt!)}'}'
              : null,
          onTap: onTap,
        );
}

/// 거시 상세 모달. 지표별 커스텀 위젯 없이 [macroGuideRegistry]만 소비하는
/// 범용 렌더러다: 헤더+현재 판정 → [데이터·판정 기준]/[상세설명]/[기술설명] 3펼침.
class _MacroDetailSheet extends StatelessWidget {
  const _MacroDetailSheet({required this.status, this.growthCyclePoints});

  final MacroIndicatorStatus status;

  /// 경기 사이클 지표(`MacroIndicatorId.growthCycle`)에만 쓰이는 레짐
  /// 셰이딩 차트용 원시 시계열. 다른 지표에서는 항상 null이다.
  final List<MacroDataPoint>? growthCyclePoints;

  @override
  Widget build(BuildContext context) {
    final guide = macroGuideRegistry[status.id]!;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('macro-detail-sheet-scroll'),
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _MacroDetailHeader(status: status, guide: guide),
            const SizedBox(height: 12),
            _MacroCurrentSummary(status: status, guide: guide),
            const SizedBox(height: 16),
            SignalReadingHelp(usage: macroUsage(status.id)),
            const SizedBox(height: 12),
            DsExpandable(
              key: const ValueKey('macro-guide-data'),
              title: '데이터·판정 기준',
              subtitle: '${guide.data.source} · ${guide.data.updateCadence}',
              children: [
                _MacroDataGuideView(
                  status: status,
                  guide: guide,
                  growthCyclePoints: growthCyclePoints,
                ),
              ],
            ),
            const _MacroSheetDivider(),
            DsExpandable(
              key: const ValueKey('macro-guide-plain'),
              title: '상세설명',
              subtitle: guide.summaryLine,
              children: [_MacroPlainGuideView(guide: guide)],
            ),
            const _MacroSheetDivider(),
            DsExpandable(
              key: const ValueKey('macro-guide-technical'),
              title: '기술설명',
              subtitle: '정의·산식·출처·한계',
              children: [
                _MacroTechnicalGuideView(status: status, guide: guide),
              ],
            ),
            if (status.updatedAt case final updatedAt?) ...[
              const SizedBox(height: 10),
              Text(
                '데이터 기준일 ${DateFormat('yyyy-MM-dd').format(updatedAt)} · ${guide.data.updateCadence}',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MacroDetailHeader extends StatelessWidget {
  const _MacroDetailHeader({required this.status, required this.guide});

  final MacroIndicatorStatus status;
  final MacroGuide guide;

  @override
  Widget build(BuildContext context) {
    final scoreLabel = status.isAvailable
        ? '규칙 해석 · ${status.displayLabel}'
        : '판단 보류';
    return Row(
      children: [
        Container(width: 14, height: 42, color: status.color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                guide.plainTitle,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                '$scoreLabel · ${guide.summaryLine}',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MacroCurrentSummary extends StatelessWidget {
  const _MacroCurrentSummary({required this.status, required this.guide});

  final MacroIndicatorStatus status;
  final MacroGuide guide;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('macro-current-summary'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: status.color.withValues(alpha: 0.12),
        border: Border.all(color: status.color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              Text(
                '현재 판정: ${status.displayLabel}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                status.valueLabel,
                style: TextStyle(
                  color: status.color,
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _macroCurrentSummaryBody(status, guide),
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              height: 1.38,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

String _macroCurrentSummaryBody(MacroIndicatorStatus status, MacroGuide guide) {
  if (!status.isAvailable) {
    return '아직 판정에 필요한 데이터가 부족합니다. 연결 상태와 갱신 시간을 먼저 확인합니다.';
  }
  return '현재 값은 ${status.valueLabel}입니다. ${guide.plain.postureFor(status.state)}';
}

class _MacroDataGuideView extends StatelessWidget {
  const _MacroDataGuideView({
    required this.status,
    required this.guide,
    this.growthCyclePoints,
  });

  final MacroIndicatorStatus status;
  final MacroGuide guide;
  final List<MacroDataPoint>? growthCyclePoints;

  @override
  Widget build(BuildContext context) {
    final data = guide.data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _MacroGuideField(label: '원천 데이터', value: data.source),
        _MacroGuideField(label: '갱신 주기', value: data.updateCadence),
        if (status.id == MacroIndicatorId.growthCycle)
          _MacroGrowthCycleRegimeChart(
            status: status,
            points: growthCyclePoints,
          ),
        const SizedBox(height: 8),
        const Text(
          '판정 구간',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 6),
        _MacroThresholdTable(
          bands: data.thresholds,
          activeState: status.isAvailable ? status.state : null,
        ),
        const SizedBox(height: 8),
        Text(
          data.history,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            height: 1.42,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// 경기 사이클 전용 레짐 배경 셰이딩 차트. 시계열이 없거나 너무 짧으면
/// (report-only 시각화일 뿐 판정에는 영향 없음) 조용히 숨는다.
class _MacroGrowthCycleRegimeChart extends StatelessWidget {
  const _MacroGrowthCycleRegimeChart({required this.status, this.points});

  final MacroIndicatorStatus status;
  final List<MacroDataPoint>? points;

  @override
  Widget build(BuildContext context) {
    final seriesPoints = points;
    final threshold = status.metrics['expansionThreshold'];
    if (seriesPoints == null || seriesPoints.length < 2 || threshold == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MacroRegimeChart(
        points: seriesPoints,
        thresholdValue: threshold,
        thresholdLabel: '추세 성장선 ${threshold.toStringAsFixed(2)}',
      ),
    );
  }
}

class _MacroThresholdTable extends StatelessWidget {
  const _MacroThresholdTable({required this.bands, required this.activeState});

  final List<MacroThresholdBand> bands;
  final MacroSignalState? activeState;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('macro-threshold-table'),
      decoration: BoxDecoration(border: Border.all(color: AppColors.border)),
      child: Column(
        children: [
          for (var index = 0; index < bands.length; index += 1)
            _MacroThresholdRow(
              band: bands[index],
              isActive: bands[index].state == activeState,
              isLast: index == bands.length - 1,
            ),
        ],
      ),
    );
  }
}

class _MacroThresholdRow extends StatelessWidget {
  const _MacroThresholdRow({
    required this.band,
    required this.isActive,
    required this.isLast,
  });

  final MacroThresholdBand band;
  final bool isActive;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: isActive
            ? band.state.color.withValues(alpha: 0.22)
            : Colors.transparent,
        border: isLast
            ? null
            : const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: Row(
        children: [
          Container(width: 10, height: 10, color: band.state.color),
          const SizedBox(width: 8),
          SizedBox(
            width: 96,
            child: Text(
              band.range,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 11,
                fontWeight: isActive ? FontWeight.w900 : FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              band.meaning,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            band.state.label,
            style: TextStyle(
              color: band.state.color,
              fontSize: 11,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroPlainGuideView extends StatelessWidget {
  const _MacroPlainGuideView({required this.guide});

  final MacroGuide guide;

  @override
  Widget build(BuildContext context) {
    final plain = guide.plain;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _MacroGuideParagraph(title: '무엇을 보나', body: plain.whatItSees),
        _MacroGuideParagraph(title: '어떻게 읽나', body: plain.howToRead),
        _MacroGuideParagraph(title: '주의할 점', body: plain.caution),
      ],
    );
  }
}

class _MacroTechnicalGuideView extends StatelessWidget {
  const _MacroTechnicalGuideView({required this.status, required this.guide});

  final MacroIndicatorStatus status;
  final MacroGuide guide;

  @override
  Widget build(BuildContext context) {
    final technical = guide.technical;
    return Column(
      key: const ValueKey('macro-technical-explanation'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _MacroGuideParagraph(title: '정의', body: technical.definition),
        _MacroGuideParagraph(title: '산식', body: technical.formula),
        _MacroGuideParagraph(title: '시리즈 출처', body: technical.sourceDetail),
        _MacroGuideParagraph(
          title: '한계·주의',
          body: technical.limitations.map((line) => '· $line').join('\n'),
        ),
        _MacroGuideParagraph(title: '신뢰도', body: technical.reliabilityNote),
        if (status.detailLines.isNotEmpty) ...[
          const SizedBox(height: 4),
          const Text(
            '현재 수치 원문',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          for (final line in status.detailLines)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                line,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _MacroGuideField extends StatelessWidget {
  const _MacroGuideField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroGuideParagraph extends StatelessWidget {
  const _MacroGuideParagraph({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 3),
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

class _MacroSheetDivider extends StatelessWidget {
  const _MacroSheetDivider();

  @override
  Widget build(BuildContext context) {
    return const Divider(height: 1, color: AppColors.border);
  }
}
