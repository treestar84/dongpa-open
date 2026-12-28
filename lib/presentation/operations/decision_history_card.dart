import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../domain/bigloop/bigloop_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../providers/bigloop_provider.dart';
import '../../providers/broker_provider.dart';
import '../design_system/ds_tokens.dart';
import '../shell/nav_state.dart';
import '../theme/colors.dart';
import '../widgets/review_controls.dart';
import '../widgets/review_source.dart';
import '../widgets/section_card.dart';
import 'portfolio_header_card.dart' show strategyDisplayLabel;

enum _Kind {
  all('전체'),
  approved('승인'),
  rejected('거부'),
  expired('만료'),
  dial('다이얼');

  const _Kind(this.label);
  final String label;
}

DateTime? _known(DateTime? value) =>
    value == null || value.millisecondsSinceEpoch <= 0 ? null : value;
String _clock(DateTime time) {
  final kst = time.toUtc().add(const Duration(hours: 9));
  String two(int value) => value.toString().padLeft(2, '0');
  final legacy = time.isUtc ? '' : ' · 기기 현지 해석';
  return '${dateDash(kst)} ${two(kst.hour)}:${two(kst.minute)} KST$legacy';
}

class _Entry {
  const _Entry(
    this.kind,
    this.title,
    this.date,
    this.order,
    this.index,
    this.terms, {
    this.plan,
  });
  final _Kind kind;
  final String title, date, terms;
  final DateTime? order;
  final int index;
  final AllocationPlan? plan;

  static List<_Entry> merge(
    List<DialChangeRecord> dials,
    List<AllocationPlan> plans,
  ) {
    final entries = <_Entry>[];
    for (final d in dials) {
      final at = _known(d.updatedAt);
      final title = '다이얼 ${d.previousValue} → ${d.value}';
      final date = at == null ? '변경 시각 미확인' : _clock(at);
      entries.add(
        _Entry(_Kind.dial, title, date, at, entries.length, '$title $date'),
      );
    }
    for (final p in plans) {
      final kind = switch (p.verdict) {
        AllocationVerdict.approved => _Kind.approved,
        AllocationVerdict.rejected => _Kind.rejected,
        AllocationVerdict.expired => _Kind.expired,
        AllocationVerdict.proposed => null,
      };
      if (kind == null) continue;
      final at = _known(p.decidedAt);
      final basis = _known(p.asOf);
      final date = at != null
          ? _clock(at)
          : basis != null
          ? '계획 기준일 ${dateDash(basis)} · ${basis.isUtc ? 'UTC' : '기기 현지 해석'} · 결정 시각 미상'
          : '결정 시각 미확인';
      final names = p.allocations
          .map((a) => strategyDisplayLabel(a.strategyId))
          .join(', ');
      final title = '플랜 ${kind.label}${names.isEmpty ? '' : ' — $names'}';
      final query = [
        title,
        date,
        for (final a in p.allocations) a.strategyId,
        ...p.instrumentWeights.keys,
        ...p.rationale,
      ].join(' ');
      entries.add(
        _Entry(kind, title, date, at ?? basis, entries.length, query, plan: p),
      );
    }
    entries.sort((a, b) {
      if (a.order == null && b.order != null) return 1;
      if (a.order != null && b.order == null) return -1;
      final compare = b.order?.compareTo(a.order!) ?? 0;
      return compare == 0 ? a.index.compareTo(b.index) : compare;
    });
    return entries;
  }
}

class DecisionHistoryCard extends ConsumerWidget {
  const DecisionHistoryCard({
    super.key,
    this.alwaysVisible = false,
    this.expandedHistory = false,
  });
  final bool alwaysVisible, expandedHistory;
  static const int maxEntries = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!alwaysVisible &&
        ref.watch(operationsModeProvider) != OperationsMode.custom) {
      return const SizedBox.shrink();
    }
    if (!expandedHistory) return const _Decisions();
    return const ConfirmedReview(child: _ScopedDecisions());
  }
}

class _ScopedDecisions extends ConsumerWidget {
  const _ScopedDecisions();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final broker = ref.watch(selectedBrokerProvider);
    final scope = ref.watch(orderAccountScopeProvider);
    if (scope.isLoading) {
      return const ReviewNotice('결정 이력 범위 확인 중', loading: true);
    }
    final account = scope.asData?.value;
    if (scope.hasError || (account != null && account.broker != broker)) {
      return ReviewNotice(
        '결정 이력의 계좌 범위를 확인하지 못했습니다.',
        retry: () => ref.invalidate(orderAccountScopeProvider),
      );
    }
    return _Decisions(
      key: ObjectKey(account),
      scope:
          '${broker.shortName} · 플랜은 ${account == null ? '증권사' : '선택 계좌'} 단위, 다이얼은 증권사 단위입니다. 불러온 기록만 표시합니다.',
    );
  }
}

class _Decisions extends ConsumerWidget {
  const _Decisions({super.key, this.scope});
  final String? scope;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dials = ref.watch(bigloopDialHistoryProvider);
    final plans = ref.watch(bigloopPlanHistoryProvider);
    if (dials.isLoading || plans.isLoading) {
      return const ReviewNotice('결정 이력 불러오는 중', loading: true);
    }
    if (dials.hasError || plans.hasError) {
      return ReviewNotice(
        '결정 이력을 불러오지 못했습니다',
        retry: () {
          ref.invalidate(bigloopDialHistoryProvider);
          ref.invalidate(bigloopPlanHistoryProvider);
        },
      );
    }
    final entries = _Entry.merge(dials.requireValue, plans.requireValue);
    return SectionCard(
      key: const ValueKey('decision-history-card'),
      title: '최근 의사결정',
      child: scope != null
          ? _DecisionList(
              key: ValueKey((dials.requireValue, plans.requireValue)),
              entries: entries,
              scope: scope!,
            )
          : entries.isEmpty
          ? const _Empty()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in entries.take(
                  DecisionHistoryCard.maxEntries,
                ))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _HistoryRow(entry: entry),
                  ),
              ],
            ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) => const Text(
    '아직 결정 이력이 없습니다. 큰루프에서 배분을 검토하면 승인·거부와 다이얼 변경이 기록됩니다.',
    style: DsTextStyles.caption,
  );
}

class _DecisionList extends StatefulWidget {
  const _DecisionList({super.key, required this.entries, required this.scope});
  final List<_Entry> entries;
  final String scope;
  @override
  State<_DecisionList> createState() => _ListState();
}

class _ListState extends State<_DecisionList> {
  final search = TextEditingController();
  _Kind kind = _Kind.all;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries
        .where(
          (e) =>
              (kind == _Kind.all || kind == e.kind) &&
              matchesReviewText(search.text, e.terms),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReviewHint(widget.scope),
        if (widget.entries.isEmpty)
          const _Empty()
        else ...[
          ReviewSearch(
            label: '날짜·전략·사유 검색',
            controller: search,
            changed: () => setState(() {}),
          ),
          ReviewChoices(
            labels: {for (final k in _Kind.values) k: k.label},
            selected: kind,
            onChanged: (value) => setState(() => kind = value),
          ),
          const SizedBox(height: 8),
          ReviewHint(
            '검색 결과 ${entries.length} / ${widget.entries.length}건 · 최근순',
          ),
          ReviewPages<_Entry>(
            key: ValueKey((kind, search.text)),
            items: entries,
            label: '결정 이력',
            empty: '조건에 맞는 결정 이력이 없습니다',
            itemBuilder: (entry) => _HistoryRow(entry: entry),
          ),
        ],
      ],
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry});
  final _Entry entry;
  String weight(double ratio) => ratio.isFinite && ratio >= 0 && ratio <= 1
      ? '${(ratio * 100).toStringAsFixed(2)}%'
      : '미확인';

  @override
  Widget build(BuildContext context) {
    final plan = entry.plan;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ReviewHint(entry.date),
        Text(
          entry.title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ],
    );
    if (plan == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: title,
      );
    }
    final reasons = plan.rationale.where((r) => r.trim().isNotEmpty);
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: title,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final allocation in plan.allocations)
          ReviewMetric(
            '전략 · ${strategyDisplayLabel(allocation.strategyId)}',
            weight(allocation.targetWeight),
          ),
        for (final e in plan.instrumentWeights.entries)
          ReviewMetric('종목 합산 목표 ${e.key}', weight(e.value)),
        if (reasons.isEmpty) const ReviewHint('사유 기록 없음'),
        for (final reason in reasons)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(reason, style: DsTextStyles.caption),
          ),
      ],
    );
  }
}
