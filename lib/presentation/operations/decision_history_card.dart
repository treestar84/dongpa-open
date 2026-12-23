/// 운용 탭 Zone 4 "최근 의사결정" 타임라인(2026-07-26 고도화, 커스텀 모드
/// 전용). 다이얼 변경 이력과 플랜 승인/거부 이력을 시간순으로 머지해 최근
/// 5건만 보여준다 — 지금까지 다이얼을 왜 언제 바꿨는지, 최근 승인/거부가
/// 무엇이었는지 되짚을 곳이 없던 결함을 메운다. [RiskBudgetPanel]과 동일하게
/// [operationsModeProvider]가 custom일 때만 자신을 그린다.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/bigloop/bigloop_models.dart';
import '../../providers/bigloop_provider.dart';
import '../design_system/ds_tokens.dart';
import '../shell/nav_state.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import 'portfolio_header_card.dart' show strategyDisplayLabel;

sealed class _HistoryEntry {
  const _HistoryEntry(this.at);
  final DateTime at;
}

class _DialEntry extends _HistoryEntry {
  _DialEntry(this.record) : super(record.updatedAt);
  final DialChangeRecord record;
}

class _PlanEntry extends _HistoryEntry {
  _PlanEntry(this.plan) : super(plan.decidedAt ?? plan.asOf);
  final AllocationPlan plan;
}

class DecisionHistoryCard extends ConsumerWidget {
  const DecisionHistoryCard({
    super.key,
    this.alwaysVisible = false,
    this.expandedHistory = false,
  });

  final bool alwaysVisible;
  final bool expandedHistory;

  static const int maxEntries = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(operationsModeProvider);
    if (!alwaysVisible && mode != OperationsMode.custom) {
      return const SizedBox.shrink();
    }

    final dials = ref.watch(bigloopDialHistoryProvider);
    final plans = ref.watch(bigloopPlanHistoryProvider);
    if (dials.hasError || plans.hasError) {
      return SectionCard(
        title: '결정 이력을 불러오지 못했습니다',
        child: TextButton(
          onPressed: () {
            ref.invalidate(bigloopDialHistoryProvider);
            ref.invalidate(bigloopPlanHistoryProvider);
          },
          child: const Text('다시 시도'),
        ),
      );
    }
    if (dials.isLoading || plans.isLoading) {
      return const SectionCard(
        title: '결정 이력 불러오는 중',
        child: LinearProgressIndicator(),
      );
    }
    final dialHistory = dials.valueOrNull;
    final planHistory = plans.valueOrNull;
    if (dialHistory == null && planHistory == null) {
      return const SizedBox.shrink();
    }

    final entries = <_HistoryEntry>[
      ...(dialHistory ?? const []).map(_DialEntry.new),
      ...(planHistory ?? const [])
          .where((p) => p.verdict != AllocationVerdict.proposed)
          .map(_PlanEntry.new),
    ]..sort((a, b) => b.at.compareTo(a.at));

    final recent = entries
        .take(expandedHistory ? entries.length : maxEntries)
        .toList(growable: false);

    return SectionCard(
      key: const ValueKey('decision-history-card'),
      title: '최근 의사결정',
      child: recent.isEmpty
          ? const Text(
              '아직 결정 이력이 없습니다. 큰루프에서 배분을 검토하면 승인·거부와 다이얼 변경이 기록됩니다.',
              style: DsTextStyles.caption,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in recent)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _HistoryRow(entry: entry),
                  ),
              ],
            ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry});

  final _HistoryEntry entry;

  String _dateLabel(DateTime at) =>
      '${at.month}/${at.day} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final String text;
    switch (e) {
      case _DialEntry():
        text = '다이얼 ${e.record.previousValue} → ${e.record.value}';
      case _PlanEntry():
        final verdictLabel = switch (e.plan.verdict) {
          AllocationVerdict.approved => '승인',
          AllocationVerdict.rejected => '거부',
          AllocationVerdict.expired => '만료',
          AllocationVerdict.proposed => '제안',
        };
        final strategies = e.plan.allocations
            .map((a) => strategyDisplayLabel(a.strategyId))
            .join(', ');
        text = '플랜 $verdictLabel — $strategies';
    }

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _dateLabel(e.at),
          style: DsTextStyles.caption.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
          ),
        ),
      ],
    );
    if (e is! _PlanEntry || e.plan.rationale.isEmpty) return row;
    return ExpansionTile(
      key: PageStorageKey(e.plan.planId),
      tilePadding: EdgeInsets.zero,
      title: row,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final w in e.plan.instrumentWeights.entries)
          Text('종목 합산 목표 ${w.key} · ${(100 * w.value).toStringAsFixed(2)}%'),
        for (final reason in e.plan.rationale)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(reason, style: DsTextStyles.caption),
          ),
      ],
    );
  }
}
