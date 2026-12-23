/// 운용 탭 Zone 1 "오늘의 스냅샷"(2026-07-26 고도화). 100% 읽기전용 — 총자본·
/// 평가손익·레짐·DrawdownGate·"오늘 할 일" 칩을 5초 안에 스캔할 수 있게
/// 한곳에 모은다. 손익 계산은 [portfolioSnapshotProvider](신규 원장 로직
/// 없음, 기존 provider 조합)에 위임하고, 레짐·Drawdown 배지는 기존 위젯을
/// 그대로 재사용한다(재발명 금지).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/bigloop/portfolio_snapshot.dart';
import '../../providers/broker_provider.dart';
import '../../providers/portfolio_snapshot_provider.dart';
import '../../providers/regime_provider.dart';
import '../design_system/ds_tokens.dart';
import '../regime/regime_ui_common.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import 'portfolio_header_card.dart' show DrawdownBadgeRow;

class TodaySnapshotCard extends ConsumerWidget {
  const TodaySnapshotCard({
    super.key,
    this.onTapPending,
    this.onTapOrders,
    this.onTapSuppressed,
    this.onTapDividend,
    this.onOpenSettings,
  });

  final VoidCallback? onTapPending;
  final VoidCallback? onTapOrders;
  final VoidCallback? onTapSuppressed;
  final VoidCallback? onTapDividend;

  /// HALT 해제는 설정 화면의 명시 토글만 허용한다(ADR-0005) — 이 카드에서는
  /// 트립만 가능하고, 이미 트립된 상태면 이 콜백으로 설정 탭으로 보낸다.
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(portfolioSnapshotProvider);
    final regimeConfirmation = ref
        .watch(regimeConfirmationProvider)
        .valueOrNull;

    return SectionCard(
      key: const ValueKey('today-snapshot-card'),
      title: '오늘의 스냅샷',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CapitalRow(snapshot: snapshot),
          const SizedBox(height: DsSpacing.sm),
          OperationsSafetyBar(onOpenSettings: onOpenSettings),
          const SizedBox(height: DsSpacing.sm),
          Row(
            children: [
              if (regimeConfirmation != null) ...[
                RegimeLevelBadge(
                  level: regimeConfirmation.resolvedLevel,
                  dense: true,
                ),
                const SizedBox(width: 8),
                if (!regimeConfirmation.isConfirmed)
                  Text(
                    '확정까지 ${regimeConfirmation.progressDays}/${regimeConfirmation.confirmDays}일',
                    style: DsTextStyles.caption,
                  ),
                const SizedBox(width: 8),
              ],
              const DrawdownBadgeRow(),
            ],
          ),
          const SizedBox(height: DsSpacing.md),
          Wrap(
            key: const ValueKey('today-snapshot-action-chips'),
            spacing: 8,
            runSpacing: 8,
            children: [
              _ActionChip(
                label: '승인',
                count: snapshot.pendingApprovalCount,
                onTap: onTapPending,
              ),
              _ActionChip(
                label: '주문예정',
                count: snapshot.plannedOrderCount,
                onTap: onTapOrders,
              ),
              _ActionChip(
                label: '억제',
                count: snapshot.suppressedCount,
                onTap: onTapSuppressed,
                emphasize: true,
              ),
              _ActionChip(
                label: '배당',
                count: snapshot.dividendReminderCount,
                onTap: onTapDividend,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 긴급 정지(HALT) 요소. "운용" 탭이 통제 센터인데 정작 가장 중요한 안전
/// 레버(실주문 전량 차단)가 설정 탭에만 있어 발견하기 어려웠던 결함을
/// 메운다. **트립만 가능** — 해제는 ADR-0005 정책대로 설정 화면의 명시
/// 토글만 허용하므로, 이미 트립된 상태면 설정 탭으로 보내는 링크만 준다.
class OperationsSafetyBar extends ConsumerWidget {
  const OperationsSafetyBar({super.key, this.onOpenSettings});

  final VoidCallback? onOpenSettings;

  Future<void> _confirmAndTrip(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('긴급 정지(HALT)'),
        content: const Text(
          '모든 전략의 실주문을 즉시 전량 차단합니다. 해제는 설정 탭에서만 '
          '가능합니다. 계속할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              '정지',
              style: TextStyle(color: AppColors.statusError),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(haltSwitchProvider).trip('운용 탭에서 수동 차단');
    ref.invalidate(haltTrippedProvider);
    ref.invalidate(haltReasonProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tripped = ref.watch(haltTrippedProvider).valueOrNull ?? false;

    if (!tripped) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          key: const ValueKey('today-snapshot-halt-trip'),
          onPressed: () => _confirmAndTrip(context, ref),
          icon: const Icon(
            Icons.pan_tool_outlined,
            size: 14,
            color: AppColors.statusError,
          ),
          label: const Text(
            '긴급 정지',
            style: TextStyle(color: AppColors.statusError, fontSize: 12),
          ),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: AppColors.statusError),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      );
    }

    final reason = ref.watch(haltReasonProvider).valueOrNull;
    return Container(
      key: const ValueKey('today-snapshot-halt-banner'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.statusError.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(DsRadius.xs),
        border: Border.all(color: AppColors.statusError.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.pan_tool_outlined,
            size: 16,
            color: AppColors.statusError,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              reason == null ? 'HALT 발동 중 — 실주문 전량 차단' : 'HALT 발동 중 — $reason',
              style: const TextStyle(
                color: AppColors.statusError,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (onOpenSettings != null)
            TextButton(
              key: const ValueKey('today-snapshot-halt-open-settings'),
              onPressed: onOpenSettings,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                '설정에서 해제',
                style: TextStyle(color: AppColors.statusError, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class _CapitalRow extends StatelessWidget {
  const _CapitalRow({required this.snapshot});

  final PortfolioSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final totalCapital = snapshot.totalCapital;
    final pnl = snapshot.evalPnl;
    final pnlPct = snapshot.evalPnlPct;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          totalCapital != null
              ? '총자본 \$${totalCapital.toStringAsFixed(0)}'
              : '총자본 확인 불가',
          style: DsTextStyles.value.copyWith(fontSize: 16),
        ),
        const SizedBox(width: 10),
        if (snapshot.pnlSource == PortfolioPnlSource.unavailable)
          const Text('평가손익 확인 불가', style: DsTextStyles.caption)
        else if (pnl != null)
          Text(
            pnlPct != null
                ? '${pnl >= 0 ? '+' : ''}\$${pnl.toStringAsFixed(0)} '
                      '(${pnl >= 0 ? '+' : ''}${pnlPct.toStringAsFixed(1)}%)'
                : '${pnl >= 0 ? '+' : ''}\$${pnl.toStringAsFixed(0)}',
            style: TextStyle(
              color: pnl >= 0 ? AppColors.positive : AppColors.negative,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.label,
    required this.count,
    required this.onTap,
    this.emphasize = false,
  });

  final String label;
  final int count;
  final VoidCallback? onTap;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final active = count > 0;
    final color = active && emphasize
        ? AppColors.warning
        : (active ? AppColors.textPrimary : AppColors.textMuted);
    return InkWell(
      key: ValueKey('today-snapshot-chip-$label'),
      borderRadius: BorderRadius.circular(999),
      onTap: active ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? color.withValues(alpha: 0.12)
              : AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? color.withValues(alpha: 0.4) : AppColors.border,
          ),
        ),
        child: Text(
          '$label $count',
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
