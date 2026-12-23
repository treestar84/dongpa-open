/// 포트폴리오 헤더에서 판단 근거를 검토한 뒤 배분 계획을 제안한다.
/// 원래 [BigLoopCard]의 다이얼·AI추천·플랜 제안/승인/거부 섹션을 옮겨 담았고,
/// **판단 근거(AI 추천) → 조작(다이얼) → 결과(플랜) → 확정(승인)** 순서로
/// 배치한다. DrawdownGate 배지는 Zone 1([DrawdownBadgeRow], 이 파일에서
/// public으로 노출)로, 리스크 예산 패널은 Zone 4(operations_tab.dart)로
/// 이동해 여기서는 더 이상 마운트하지 않는다(중복 제거).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/strategy/strategy_settings_store.dart' show strategyLabel;
import '../../domain/bigloop/advisory_scorecard.dart';
import '../../domain/bigloop/bigloop_models.dart';
import '../../domain/bigloop/drawdown_gate.dart';
import '../../providers/bigloop_provider.dart';
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_provider.dart' show dongpaNowProvider;
import '../../providers/order_coordinator_provider.dart';
import '../design_system/ds_components.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';

class PortfolioHeaderCard extends ConsumerStatefulWidget {
  const PortfolioHeaderCard({super.key});

  @override
  ConsumerState<PortfolioHeaderCard> createState() =>
      _PortfolioHeaderCardState();
}

class _PortfolioHeaderCardState extends ConsumerState<PortfolioHeaderCard> {
  double? _draggingDial;
  bool _busy = false;
  String? _resultMessage;
  bool _resultOk = false;

  Future<void> _toggleEnabled(bool value) async {
    setState(() => _busy = true);
    try {
      await ref.read(bigLoopStoreProvider).saveEnabled(value);
      ref.invalidate(bigloopEnabledProvider);
      ref.invalidate(bigloopProposedPlanProvider);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commitDial(double value, AggressivenessDial prev) async {
    // busy 락 — 슬라이더·"규칙 참고값으로 맞추기" 버튼 둘 다 busy를 보고
    // 비활성화되므로, 저장이 끝나기 전 빠른 연속 탭으로 다이얼 이력에 같은
    // 변경이 중복 기록되는 걸 막는다.
    setState(() {
      _draggingDial = value;
      _busy = true;
    });
    final now = ref.read(dongpaNowProvider);
    final nextValue = value.round();
    final store = ref.read(bigLoopStoreProvider);
    await store.saveDial(
      AggressivenessDial(value: nextValue, updatedAt: now, updatedBy: 'user'),
    );
    if (nextValue != prev.value) {
      await store.appendDialHistory(
        DialChangeRecord(
          value: nextValue,
          previousValue: prev.value,
          updatedAt: now,
          updatedBy: 'user',
        ),
      );
      ref.invalidate(bigloopDialHistoryProvider);
    }
    ref.invalidate(bigloopDialProvider);
    ref.invalidate(bigloopProposedPlanProvider);
    if (mounted) {
      setState(() {
        _draggingDial = null;
        _busy = false;
      });
    }
  }

  Future<void> _approve(AllocationPlan plan) async {
    setState(() {
      _busy = true;
      _resultMessage = null;
    });
    try {
      final result = await approveBigloopPlan(ref, plan);
      ref.invalidate(bigloopProposedPlanProvider);
      if (!mounted) return;
      setState(() {
        switch (result) {
          case BigloopDecisionApplied():
            _resultMessage = '플랜을 승인했습니다 — 전략 배분에 반영됨';
            _resultOk = true;
          case BigloopDecisionDenied(:final reason):
            _resultMessage = reason;
            _resultOk = false;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resultMessage = '승인 처리 중 오류: $e';
        _resultOk = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject(AllocationPlan plan) async {
    setState(() {
      _busy = true;
      _resultMessage = null;
    });
    try {
      final result = await rejectBigloopPlan(ref, plan);
      ref.invalidate(bigloopProposedPlanProvider);
      if (!mounted) return;
      setState(() {
        switch (result) {
          case BigloopDecisionApplied():
            _resultMessage = '플랜을 거부했습니다';
            _resultOk = true;
          case BigloopDecisionDenied(:final reason):
            _resultMessage = reason;
            _resultOk = false;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resultMessage = '거부 처리 중 오류: $e';
        _resultOk = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabledState = ref.watch(bigloopEnabledProvider);
    if (enabledState.hasError) {
      return SectionCard(
        title: '큰루프 설정을 확인하지 못했습니다',
        child: TextButton(
          onPressed: () => ref.invalidate(bigloopEnabledProvider),
          child: const Text('다시 시도'),
        ),
      );
    }
    if (enabledState.isLoading) {
      return const SectionCard(
        title: '큰루프 확인 중',
        child: LinearProgressIndicator(),
      );
    }
    final enabled = enabledState.requireValue;
    // 카드가 보이는 동안 일별 성과 기록·틸트 재계산을 트리거한다(REQ-080/082
    // 배선). 내부적으로 멱등이라 결과는 구독만 하고 버린다.
    ref.watch(bigloopDailyCycleProvider);

    return SectionCard(
      title: '배분 결정',
      trailing: Switch(
        key: const ValueKey('bigloop-enabled-toggle'),
        value: enabled,
        onChanged: _busy ? null : _toggleEnabled,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!enabled)
            const Text('비활성 — 기존 수동 배분 유지', style: DsTextStyles.caption)
          else ...[
            // 순서: 판단 근거(AI 추천) → 조작(다이얼) → 결과(플랜) → 확정(승인).
            const _AdvisorySection(),
            const SizedBox(height: DsSpacing.lg),
            _DialSection(
              draggingDial: _draggingDial,
              busy: _busy,
              onChanging: (v) => setState(() => _draggingDial = v),
              onCommit: _commitDial,
            ),
            const SizedBox(height: DsSpacing.lg),
            _PlanSection(busy: _busy, onApprove: _approve, onReject: _reject),
          ],
          if (_resultMessage != null) ...[
            const SizedBox(height: DsSpacing.md),
            Text(
              _resultMessage!,
              style: TextStyle(
                color: _resultOk ? AppColors.statusOk : AppColors.statusError,
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DialSection extends ConsumerWidget {
  const _DialSection({
    required this.draggingDial,
    required this.busy,
    required this.onChanging,
    required this.onCommit,
  });

  final double? draggingDial;
  final bool busy;
  final ValueChanged<double> onChanging;
  final void Function(double value, AggressivenessDial prev) onCommit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dialAsync = ref.watch(bigloopDialProvider);
    final dial = dialAsync.valueOrNull;
    final baseValue = dial?.value.toDouble() ?? 30.0;
    final displayValue = draggingDial ?? baseValue;
    final sigmaTargetPct = (displayValue / 100) * 20.0;
    final recommendedDial = ref
        .watch(bigloopAdvisoryProvider)
        .valueOrNull
        ?.recommendedDial;
    final showQuickApply =
        !busy &&
        dial != null &&
        recommendedDial != null &&
        recommendedDial != displayValue.round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('공격성 다이얼', style: DsTextStyles.sectionLabel),
            const Spacer(),
            Text(
              '${displayValue.round()} · 목표 변동성 ${sigmaTargetPct.toStringAsFixed(1)}%',
              style: DsTextStyles.value.copyWith(fontSize: 12),
            ),
          ],
        ),
        Slider(
          key: const ValueKey('bigloop-dial'),
          value: displayValue.clamp(0, 100),
          min: 0,
          max: 100,
          divisions: null,
          activeColor: AppColors.accent,
          onChanged: (dial == null || busy) ? null : onChanging,
          onChangeEnd: (dial == null || busy) ? null : (v) => onCommit(v, dial),
        ),
        if (showQuickApply)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const ValueKey('bigloop-dial-apply-advisory'),
              onPressed: () => onCommit(recommendedDial.toDouble(), dial),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              child: Text(
                '규칙 참고값($recommendedDial)으로 맞추기',
                style: const TextStyle(
                  color: AppColors.accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 규칙 참고 칩 + "왜?" 펼침(§7.4, REQ-046). 추천은 표시만 한다 — 다이얼 값을
/// 바꾸는 어떤 버튼도 두지 않는다(자동 적용 절대 금지).
class _AdvisorySection extends ConsumerStatefulWidget {
  const _AdvisorySection();

  @override
  ConsumerState<_AdvisorySection> createState() => _AdvisorySectionState();
}

class _AdvisorySectionState extends ConsumerState<_AdvisorySection> {
  bool _expanded = false;

  String _categoryStanceLabel(AdvisoryEvidence e) {
    final sign = e.stance > 0 ? '강세' : (e.stance < 0 ? '약세' : '중립');
    return '${e.category.label} · ${e.sourceId} · $sign';
  }

  @override
  Widget build(BuildContext context) {
    final asyncOpinion = ref.watch(bigloopAdvisoryProvider);
    final opinion = asyncOpinion.valueOrNull;
    if (asyncOpinion.isLoading || asyncOpinion.hasError || opinion == null) {
      return const SizedBox.shrink();
    }

    final chipText = opinion.isOnHold
        ? '판단 보류'
        : '규칙 참고 ${opinion.recommendedDial} · 데이터 ${switch (opinion.confidenceBand) {
            'high' => '충분',
            'medium' => '일부 충족',
            _ => '부족',
          }}';
    final chipColor = opinion.isOnHold
        ? AppColors.textMuted
        : AppColors.textSecondary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.surfaceVariant,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                chipText,
                style: TextStyle(
                  color: chipColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 2),
            InkWell(
              key: const ValueKey('bigloop-advisory-why'),
              borderRadius: BorderRadius.circular(DsRadius.xs),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '왜?',
                      style: TextStyle(
                        color: AppColors.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                    Icon(
                      _expanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 14,
                      color: AppColors.accent,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '시장 국면: ${switch (opinion.regimeLevel) {
              'riskOff' => '위험 회피',
              'defensive' => '방어',
              'constructive' => '회복',
              'riskOn' => '위험 선호',
              _ => '중립',
            }}',
            style: DsTextStyles.caption,
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in opinion.topEvidence)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      _categoryStanceLabel(e),
                      style: DsTextStyles.caption,
                    ),
                  ),
                for (final caveat in opinion.caveats)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      caveat,
                      style: const TextStyle(
                        color: AppColors.warning,
                        fontSize: 11,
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

/// DrawdownGate 4단계 배지(Zone 1 [today_snapshot_card.dart]에서 사용). 이전엔
/// 포트폴리오 헤더 카드 내부에 있었으나, "오늘의 스냅샷"으로 이동해 중복을
/// 없앴다(2026-07-26 고도화).
class DrawdownBadgeRow extends ConsumerWidget {
  const DrawdownBadgeRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stateAsync = ref.watch(bigloopDrawdownStateProvider);
    final state = stateAsync.valueOrNull;
    if (state == null) {
      return const SizedBox.shrink();
    }
    final (label, status) = switch (state.level) {
      DrawdownGateLevel.normal => ('NORMAL', ChipStatus.ok),
      DrawdownGateLevel.soft => ('SOFT', ChipStatus.warn),
      DrawdownGateLevel.hard => ('HARD', ChipStatus.error),
      DrawdownGateLevel.critical => ('CRITICAL', ChipStatus.error),
    };
    // HARD와 CRITICAL은 둘 다 error 색이라 칩만으로는 구분이 안 된다 —
    // CRITICAL만 채워진 배경(강조)을 줘 두 단계를 시각적으로 분리한다.
    final isCritical = state.level == DrawdownGateLevel.critical;
    final isElevated = state.level != DrawdownGateLevel.normal;
    return Row(
      key: const ValueKey('bigloop-drawdown-badge'),
      children: [
        if (isCritical)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.statusError,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              'CRITICAL',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          )
        else
          StatusChip(label: label, status: status),
        const SizedBox(width: 8),
        Text(
          'factor ${state.level.factor.toStringAsFixed(2)}x',
          style: isElevated
              ? DsTextStyles.value.copyWith(
                  fontSize: 13,
                  color: isCritical ? AppColors.statusError : AppColors.warning,
                )
              : DsTextStyles.caption,
        ),
      ],
    );
  }
}

String _actionLabel(AllocationAction action) => switch (action) {
  AllocationAction.increase => '증액',
  AllocationAction.decrease => '감액',
  AllocationAction.hold => '유지',
  AllocationAction.enroll => '편입 제안',
  AllocationAction.retire => '축소',
};

String strategyDisplayLabel(String strategyId) =>
    strategyId == 'bond_sgov' ? '채권(SGOV)' : strategyLabel(strategyId);

class _PlanSection extends ConsumerWidget {
  const _PlanSection({
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final bool busy;
  final ValueChanged<AllocationPlan> onApprove;
  final ValueChanged<AllocationPlan> onReject;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final planAsync = ref.watch(bigloopProposedPlanProvider);
    final halted = ref.watch(haltTrippedProvider).valueOrNull ?? false;
    final totalCapital = ref.watch(bigLoopTotalCapitalProvider).valueOrNull;
    final coordination = ref.watch(bigloopCoordinationProvider).valueOrNull;

    return planAsync.when(
      skipLoadingOnRefresh: false,
      loading: () => Semantics(
        liveRegion: true,
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              Text('현재 계좌의 배분을 계산하고 있습니다.'),
            ],
          ),
        ),
      ),
      error: (e, _) => Text(
        '플랜 계산 실패: $e',
        style: const TextStyle(color: AppColors.statusError, fontSize: 12),
      ),
      data: (plan) {
        if (plan == null) {
          return const Text(
            '계좌 스냅샷을 확인할 수 없어 플랜을 생성할 수 없습니다',
            style: DsTextStyles.caption,
          );
        }

        String? denyReason;
        if (halted) {
          denyReason = 'HALT 발동 중 — 승인 불가';
        } else if (totalCapital == null) {
          denyReason = '계좌 스냅샷 없음 — 승인 불가';
        }

        return Container(
          key: const ValueKey('bigloop-plan-card'),
          padding: const EdgeInsets.all(DsSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surfaceVariant.withValues(alpha: 0.52),
            borderRadius: BorderRadius.circular(DsRadius.sm),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in plan.instrumentWeights.entries)
                Text(
                  '종목 합산 목표 ${e.key} · ${(100 * e.value).toStringAsFixed(2)}%',
                  style: DsTextStyles.sectionLabel,
                ),
              const Text(
                '전략별 운용 한도 (USD) · 현재 → 목표',
                style: DsTextStyles.caption,
              ),
              const SizedBox(height: 8),
              for (final allocation in plan.allocations)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          strategyDisplayLabel(allocation.strategyId),
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      Text(
                        '${(allocation.currentNotional).toStringAsFixed(0)} → '
                        '${(allocation.targetNotional).toStringAsFixed(0)}\n목표 ${(100 * allocation.targetWeight).toStringAsFixed(1)}%',
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(width: 8),
                      StatusChip(
                        label: _actionLabel(allocation.action),
                        status: switch (allocation.action) {
                          AllocationAction.increase => ChipStatus.ok,
                          AllocationAction.decrease => ChipStatus.warn,
                          AllocationAction.retire => ChipStatus.error,
                          AllocationAction.enroll => ChipStatus.info,
                          AllocationAction.hold => ChipStatus.neutral,
                        },
                      ),
                    ],
                  ),
                ),
              if (coordination != null &&
                  (coordination.suppressedLines.isNotEmpty ||
                      coordination.cashJudgmentDeferred))
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpacing.sm),
                  child: Container(
                    key: const ValueKey('bigloop-plan-coordination-note'),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(DsRadius.xs),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (coordination.cashJudgmentDeferred)
                          Text(
                            coordination.cashDeferralMessage,
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 11,
                              height: 1.35,
                            ),
                          ),
                        for (final suppressed in coordination.suppressedLines)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              '억제 — ${suppressed.line.symbol} ${suppressed.line.qty}주: ${suppressed.reason}',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11,
                                height: 1.35,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (plan.rationale.isNotEmpty)
                Material(
                  type: MaterialType.transparency,
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('근거', style: DsTextStyles.sectionLabel),
                    children: [
                      for (final line in plan.rationale)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(line, style: DsTextStyles.caption),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: DsSpacing.sm),
              if (denyReason != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpacing.sm),
                  child: Text(
                    denyReason,
                    style: const TextStyle(
                      color: AppColors.statusError,
                      fontSize: 11,
                    ),
                  ),
                ),
              const Padding(
                padding: EdgeInsets.only(bottom: DsSpacing.sm),
                child: Text(
                  key: ValueKey('bigloop-plan-regime-coexistence-note'),
                  '레짐 파라미터 제안과 큰루프 플랜이 동시에 열려 있으면 플랜(자본)을 먼저 결정하세요',
                  style: DsTextStyles.caption,
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: DsButton(
                      label: '거부',
                      tone: DsButtonTone.secondary,
                      onPressed: busy ? null : () => onReject(plan),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsButton(
                      key: const ValueKey('bigloop-approve'),
                      label: '승인',
                      onPressed: (busy || denyReason != null)
                          ? null
                          : () => onApprove(plan),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
