import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/regime/regime_store.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/reflection/reflection_builder.dart';
import '../../domain/reflection/reflection_models.dart';
import '../../domain/regime/regime_models.dart';
import '../../domain/regime/regime_policy.dart';
import '../../domain/regime/risk_gate.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/reflection_provider.dart';
import '../../providers/regime_confirm_provider.dart';
import '../../providers/regime_provider.dart';
import '../design_system/ds_components.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import 'regime_ui_common.dart';

/// 전략 탭 설정 섹션 — 레짐 제안 행 + L2 confirm 흐름 + 적용 배지/해제.
///
/// - 적용 중 override가 있으면 "레짐 조정 적용 중" 배지 + 해제 버튼.
/// - 아니면 [regimeProposalProvider]가 non-null일 때 제안 행 → 탭 시 confirm 모달.
/// - 둘 다 아니면 아무것도 그리지 않는다(기존 화면 불변).
///
/// **자동 적용(L3) 경로 없음** — 적용은 오직 사용자 confirm + RiskGate 승인으로만.
class RegimeProposalCard extends ConsumerWidget {
  const RegimeProposalCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(regimePolicyProvider).valueOrNull;
    final applied = ref.watch(approvedOverrideProvider);

    if (applied != null && !applied.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _RegimePolicyToggleCard(policy: policy),
          const SizedBox(height: 12),
          _AppliedBadgeCard(applied: applied),
        ],
      );
    }

    final proposal = ref.watch(regimeProposalProvider).valueOrNull;
    if (proposal == null || proposal.isEmpty) {
      return _RegimePolicyToggleCard(policy: policy);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _RegimePolicyToggleCard(policy: policy),
        const SizedBox(height: 12),
        SectionCard(
          title: '레짐 제안',
          child: InkWell(
            key: const ValueKey('regime-proposal-row'),
            onTap: () => _showConfirm(context, proposal),
            child: Row(
              children: [
                RegimeLevelBadge(level: proposal.basis.level, dense: true),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _proposalHeadline(proposal),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  color: AppColors.textMuted,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 큰 루프 제안 활성 스위치. [RegimePolicy.enabled]를 저장소에 반영하고
/// 관련 provider를 invalidate한다 — 자동 적용은 추가하지 않는다(토글은 오직
/// [regimeProposalProvider]가 제안을 낼 수 있게 할 뿐, confirm(L2) 게이트는 그대로).
class _RegimePolicyToggleCard extends ConsumerWidget {
  const _RegimePolicyToggleCard({required this.policy});

  final RegimePolicy? policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = policy?.enabled ?? false;
    return SectionCard(
      title: '레짐 조정 활성화',
      child: Material(
        color: Colors.transparent,
        child: SwitchListTile(
          key: const ValueKey('regime-policy-enabled-switch'),
          contentPadding: EdgeInsets.zero,
          value: enabled,
          activeThumbColor: AppColors.accent,
          title: const Text(
            '파라미터 조정 제안',
            style: TextStyle(color: AppColors.textPrimary, fontSize: 14),
          ),
          subtitle: const Text(
            '거시·종목 지표 기반 조정 제안을 표시합니다. 적용은 항상 확인 후 수동.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          onChanged: policy == null
              ? null
              : (v) => _setEnabled(ref, policy!, v),
        ),
      ),
    );
  }

  Future<void> _setEnabled(WidgetRef ref, RegimePolicy current, bool v) async {
    final store = ref.read(regimeStoreProvider);
    await store.savePolicy(current.copyWith(enabled: v));
    ref.invalidate(regimePolicyProvider);
  }
}

class _AppliedBadgeCard extends ConsumerWidget {
  const _AppliedBadgeCard({required this.applied});

  final DongpaParamOverride applied;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SectionCard(
      title: '레짐 조정',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.accent.withValues(alpha: 0.5)),
                ),
                child: const Text(
                  '레짐 조정 적용 중',
                  style: TextStyle(
                    color: AppColors.accentLight,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              RegimeLevelBadge(level: applied.basis.level, dense: true),
            ],
          ),
          const SizedBox(height: 10),
          for (final line in _overrideChangeLines(applied))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                line,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ),
          const SizedBox(height: 12),
          DsButton(
            key: const ValueKey('regime-override-release'),
            label: '조정 해제',
            tone: DsButtonTone.secondary,
            icon: Icons.undo,
            onPressed: () => _release(context, ref),
          ),
        ],
      ),
    );
  }

  Future<void> _release(BuildContext context, WidgetRef ref) async {
    await ref.read(approvedOverrideProvider.notifier).release();
    await ref.read(regimeStoreProvider).appendAudit(
      RegimeAuditRecord(
        ts: DateTime.now().toUtc(),
        decisionJson: applied.basis.toJson(),
        overrideJson: applied.toJson(),
        verdict: 'released',
        reason: '사용자 조정 해제',
        appliedBy: 'user',
      ),
    );
    ref.invalidate(regimeAuditRecentProvider);
  }
}

Future<void> _showConfirm(BuildContext context, DongpaParamOverride proposal) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) => _RegimeConfirmSheet(proposal: proposal),
  );
}

class _RegimeConfirmSheet extends ConsumerStatefulWidget {
  const _RegimeConfirmSheet({required this.proposal});

  final DongpaParamOverride proposal;

  @override
  ConsumerState<_RegimeConfirmSheet> createState() =>
      _RegimeConfirmSheetState();
}

class _RegimeConfirmSheetState extends ConsumerState<_RegimeConfirmSheet> {
  bool _applying = false;
  String? _rejectionReason;

  @override
  Widget build(BuildContext context) {
    final proposal = widget.proposal;
    final base = ref.watch(dongpaConfigProvider).valueOrNull;
    final holdingQty =
        ref.watch(dongpaStateProvider).valueOrNull?.holdingQty ?? 0;
    final reflections = ref.watch(seasonReflectionsProvider).valueOrNull;
    final similar = reflections == null
        ? const <SeasonReflection>[]
        : findSimilarSeasons(current: proposal.basis, history: reflections);
    final lastApplied = ref.watch(regimeLastAppliedProvider).valueOrNull;

    // 사전(구조) 판정: 백테스트 근거 이전 단계라 evidence=null. evidence_required는
    // 아직 검증 전이라는 뜻이므로 위반 목록에서 제외해 표시한다. lastAppliedAt을
    // 넘겨 주당 재변경 스로틀(M1)도 사전 판정에 반영한다.
    final preVerdict = base == null
        ? null
        : evaluateOverride(
            override: proposal,
            current: base,
            currentHoldingQty: holdingQty,
            lastAppliedAt: lastApplied?.appliedAt,
            asOf: DateTime.now().toUtc(),
            evidence: null,
          );
    final structuralViolations = preVerdict == null
        ? const <String>[]
        : preVerdict.violations
              .where((v) => !v.startsWith('evidence_required'))
              .toList();

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                RegimeLevelBadge(level: proposal.basis.level),
                const SizedBox(width: 10),
                const Text(
                  '레짐 조정 제안',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const _ConfirmHeading('변경 내용'),
            for (final line in _overrideChangeLines(proposal, base: base))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  line,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            const _ConfirmHeading('RiskGate 사전 판정'),
            if (structuralViolations.isEmpty)
              const Text(
                '구조 규칙 위반 없음 · 백테스트 근거로 최종 판정',
                style: TextStyle(color: AppColors.statusOk, fontSize: 12),
              )
            else
              for (final v in structuralViolations)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '· $v',
                    style: const TextStyle(
                      color: AppColors.statusError,
                      fontSize: 12,
                    ),
                  ),
                ),
            if (similar.isNotEmpty) ...[
              const SizedBox(height: 16),
              const _ConfirmHeading('유사 시즌 회고'),
              for (final s in similar)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    s.note,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
            if (_rejectionReason != null) ...[
              const SizedBox(height: 16),
              Container(
                key: const ValueKey('regime-confirm-rejection'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.statusError.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.statusError.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  '적용 거부: $_rejectionReason',
                  style: const TextStyle(
                    color: AppColors.statusError,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: DsButton(
                    label: '무시',
                    tone: DsButtonTone.secondary,
                    onPressed: _applying
                        ? null
                        : () => Navigator.of(context).maybePop(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DsButton(
                    key: const ValueKey('regime-confirm-apply'),
                    label: _applying ? '검증 중…' : '적용',
                    onPressed: (_applying || base == null)
                        ? null
                        : () => _apply(base, holdingQty),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _apply(DongpaConfig base, int holdingQty) async {
    setState(() {
      _applying = true;
      _rejectionReason = null;
    });

    final proposal = widget.proposal;
    final store = ref.read(regimeStoreProvider);
    final now = DateTime.now().toUtc();
    final lastApplied = ref.read(regimeLastAppliedProvider).valueOrNull;

    // ① runSweep 1회로 백테스트 근거 생성.
    BacktestEvidence? evidence;
    try {
      evidence = await ref.read(regimeEvidenceBuilderProvider)(proposal);
    } catch (_) {
      evidence = null;
    }

    // ② RiskGate 최종 판정. lastAppliedAt으로 주당 재변경 스로틀(M1) 적용.
    final verdict = evaluateOverride(
      override: proposal,
      current: base,
      currentHoldingQty: holdingQty,
      lastAppliedAt: lastApplied?.appliedAt,
      asOf: now,
      evidence: evidence,
    );

    if (verdict.approved) {
      // ③ 승인 → override 세팅 + 영속 + 감사 append.
      await ref
          .read(approvedOverrideProvider.notifier)
          .apply(proposal, appliedAt: now);
      await store.appendAudit(
        RegimeAuditRecord(
          ts: now,
          decisionJson: proposal.basis.toJson(),
          overrideJson: proposal.toJson(),
          verdict: 'approved',
          reason: '사용자 confirm · RiskGate 승인',
          appliedBy: 'user',
        ),
      );
      ref.invalidate(regimeAuditRecentProvider);
      if (mounted) Navigator.of(context).maybePop();
    } else {
      // ④ 거부 → 사유 표시 + 감사 append (적용하지 않음).
      final reason = verdict.violations.join(' · ');
      await store.appendAudit(
        RegimeAuditRecord(
          ts: now,
          decisionJson: proposal.basis.toJson(),
          overrideJson: proposal.toJson(),
          verdict: 'rejected',
          reason: reason,
          appliedBy: 'user',
        ),
      );
      ref.invalidate(regimeAuditRecentProvider);
      if (mounted) {
        setState(() {
          _applying = false;
          _rejectionReason = reason;
        });
      }
    }
  }
}

class _ConfirmHeading extends StatelessWidget {
  const _ConfirmHeading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        label,
        style: const TextStyle(
          color: AppColors.accentLight,
          fontSize: 12,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

String _proposalHeadline(DongpaParamOverride proposal) {
  final lines = _overrideChangeLines(proposal);
  if (lines.isEmpty) return '레짐 기반 조정 제안';
  return lines.join(' · ');
}

/// override의 조정 필드를 사람이 읽는 변경 문장으로. [base]가 주어지면
/// '이전 → 이후' 형태, 없으면 '이후' 값만 표시한다.
List<String> _overrideChangeLines(
  DongpaParamOverride override, {
  DongpaConfig? base,
}) {
  final lines = <String>[];
  if (override.seedSplit != null) {
    lines.add(
      base == null
          ? '분할 수 ${override.seedSplit}'
          : '분할 수 ${base.seedSplit} → ${override.seedSplit}',
    );
  }
  if (override.aggressiveBuyRate != null) {
    final pct = (override.aggressiveBuyRate! * 100).toStringAsFixed(1);
    lines.add(
      base == null
          ? '공세 매수율 $pct%'
          : '공세 매수율 ${(base.aggressiveBuyRate * 100).toStringAsFixed(1)}% → $pct%',
    );
  }
  if (override.safeHoldDays != null) {
    lines.add(
      base == null
          ? '안전 보유일 ${override.safeHoldDays}'
          : '안전 보유일 ${base.safeHoldDays} → ${override.safeHoldDays}',
    );
  }
  if (override.aggressiveHoldDays != null) {
    lines.add(
      base == null
          ? '공세 보유일 ${override.aggressiveHoldDays}'
          : '공세 보유일 ${base.aggressiveHoldDays} → ${override.aggressiveHoldDays}',
    );
  }
  return lines;
}
