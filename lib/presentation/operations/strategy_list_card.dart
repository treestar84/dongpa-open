/// 전략 목록 카드(운용 탭 재설계 실행 순서 3번). 기존 캐러셀
/// (`_StrategySelectionHeader`, 가로 스크롤)을 대체할 세로 균일 카드 목록 —
/// 전략이 늘어나도 위치 감각이 깨지지 않도록 고정 순서로 렌더한다.
///
/// 대상은 실제 운용 경로가 있는 7개 전략(동파·돌파·dongpa_tqqq·bond_sgov·
/// bond_ief·gold_gld·동파V2)뿐이다.
/// `legacy_accumulation`는 이전 모바일 전략 잔재로 항상 preview_only·배분 0
/// 상태이며(`defaultAllocations`/`defaultRunStates` 참고) 운용 목록에는
/// 올리지 않는다.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/strategy/strategy_settings_store.dart';
import '../../domain/bigloop/order_coordinator.dart';
import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../providers/bigloop_provider.dart';
import '../../providers/bondief_provider.dart';
import '../../providers/bondsgov_provider.dart';
import '../../providers/breakout_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/dongpa_tqqq_provider.dart';
import '../../providers/gold_gld_provider.dart';
import '../../providers/order_coordinator_provider.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';
import 'portfolio_header_card.dart' show strategyDisplayLabel;

const List<String> strategyListOrder = [
  'dongpa_soxl',
  'dongpa_tqqq',
  'breakout_soxl',
  'bond_sgov',
  'bond_ief',
  'gold_gld',
  dongpaV2StrategyId,
];

class StrategyListCard extends ConsumerWidget {
  const StrategyListCard({super.key, this.onTap});

  final ValueChanged<String>? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allocationState = ref.watch(strategyAllocationsProvider);
    final runState = ref.watch(strategyRunStatesProvider);
    final allocations = allocationState.valueOrNull;
    final runStates = runState.valueOrNull;
    final totalCapital = ref.watch(bigLoopTotalCapitalProvider).valueOrNull;
    final coordination = ref.watch(bigloopCoordinationProvider).valueOrNull;
    final dongpaState = ref.watch(dongpaStateProvider).valueOrNull;
    final dongpaTqqqState = ref.watch(dongpaTqqqStateProvider).valueOrNull;
    final breakoutState = ref.watch(breakoutStateProvider).valueOrNull;
    final bondSgovState = ref.watch(bondSgovStateProvider).valueOrNull;
    final bondIefState = ref.watch(bondIefStateProvider).valueOrNull;
    final goldGldState = ref.watch(goldGldStateProvider).valueOrNull;

    if (allocationState.hasError || runState.hasError) {
      return SectionCard(
        title: '전략 상태를 확인하지 못했습니다',
        child: TextButton(
          onPressed: () {
            ref.invalidate(strategyAllocationsProvider);
            ref.invalidate(strategyRunStatesProvider);
          },
          child: const Text('다시 시도'),
        ),
      );
    }
    if (allocationState.isLoading || runState.isLoading) {
      return const SectionCard(
        title: '전략 상태 확인 중',
        child: LinearProgressIndicator(),
      );
    }

    final allocationById = {
      for (final a in allocations ?? const <StrategyAllocation>[])
        a.strategyId: a,
    };
    final todayCountById = {
      'dongpa_soxl': dongpaState?.orderLines.length,
      'dongpa_tqqq': dongpaTqqqState?.orderLines.length,
      'breakout_soxl': breakoutState?.orderLines.length,
      'bond_sgov': bondSgovState?.orderLines.length,
      'bond_ief': bondIefState?.orderLines.length,
      'gold_gld': goldGldState?.orderLines.length,
    };

    return SectionCard(
      key: const ValueKey('strategy-list-card'),
      title: '나의 전략',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < strategyListOrder.length; i++) ...[
            if (i > 0) const SizedBox(height: DsSpacing.sm),
            _StrategyListTile(
              strategyId: strategyListOrder[i],
              allocation: allocationById[strategyListOrder[i]],
              runMode: strategyRunModeOf(runStates, strategyListOrder[i]),
              totalCapital: totalCapital,
              todayCount: todayCountById[strategyListOrder[i]],
              warningReason: _warningReason(coordination, strategyListOrder[i]),
              onTap: onTap,
            ),
          ],
        ],
      ),
    );
  }

  static String? _warningReason(
    CoordinationResult? coordination,
    String strategyId,
  ) {
    if (coordination == null) return null;
    for (final suppressed in coordination.suppressedLines) {
      if (suppressed.line.strategyIds.contains(strategyId)) {
        return suppressed.reason;
      }
    }
    return null;
  }
}

class _StrategyListTile extends ConsumerWidget {
  const _StrategyListTile({
    required this.strategyId,
    required this.allocation,
    required this.runMode,
    required this.totalCapital,
    required this.todayCount,
    required this.warningReason,
    required this.onTap,
  });

  final String strategyId;
  final StrategyAllocation? allocation;
  final String runMode;
  final double? totalCapital;
  final int? todayCount;
  final String? warningReason;
  final ValueChanged<String>? onTap;

  bool get _isV2 => strategyId == dongpaV2StrategyId;

  String _allocationLabel() {
    final maxNotional = allocation?.maxNotional ?? 0;
    if (maxNotional <= 0) return '배분 없음';
    final total = totalCapital;
    if (total != null && total > 0) {
      return '${(maxNotional / total * 100).toStringAsFixed(1)}%';
    }
    return NumberFormat.currency(
      symbol: r'$',
      decimalDigits: 0,
    ).format(maxNotional);
  }

  String _todayLabel() {
    if (_isV2) return '검증 중(Shadow)';
    final count = todayCount;
    if (count == null) return '계획 확인 필요';
    return '계산 계획 $count건';
  }

  /// 배분은 됐는데 아직 완전 운용(operating)이 아닌 전략에 "사다리 승격
  /// 검토" 신호를 준다 — 새 판정 기준을 만들지 않고 기존 runMode/배분 신호만
  /// 조합한 최소 규칙이다.
  String? _actionNeeded() {
    if (_isV2) return null;
    final hasAllocation = (allocation?.maxNotional ?? 0) > 0;
    if (hasAllocation &&
        (runMode == 'paper_enabled' || runMode == 'mock_eligible')) {
      return '사다리 승격 검토 가능';
    }
    return null;
  }

  /// 전략 1개만 일시정지(preview_only로 강등)한다 — 설정 탭 "모든 주문 정지"
  /// 킬스위치와 동일한 안전 방향 단방향 패턴(재개는 상세 화면 설정에서 직접
  /// 모드를 선택해야 함, 원클릭 재개는 두지 않는다). 운용 탭이 통제 센터인데
  /// 개별 전략을 즉시 멈추는 수단이 상세 화면 깊숙이 숨어 있던 걸 메운다.
  Future<void> _pause(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('전략 일시정지'),
        content: Text(
          '${strategyDisplayLabel(strategyId)} 전략을 미리보기 전용으로 '
          '전환합니다. 재개는 상세 화면의 설정에서 모드를 다시 선택하세요. '
          '계속할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              '일시정지',
              style: TextStyle(color: AppColors.statusError),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final store = ref.read(strategySettingsStoreProvider);
    final states = await store.loadRunStates();
    final next = [
      for (final s in states)
        if (s.strategyId == strategyId) s.copyWith(mode: 'preview_only') else s,
    ];
    await store.saveRunStates(next);
    ref.invalidate(strategyRunStatesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Material(
      color: AppColors.surface,
      child: InkWell(
        key: ValueKey('strategy-list-tile-$strategyId'),
        onTap: onTap == null ? null : () => onTap!(strategyId),
        borderRadius: BorderRadius.circular(DsRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      strategyDisplayLabel(strategyId),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (!_isV2 && runMode != 'preview_only')
                    IconButton(
                      key: ValueKey('strategy-list-tile-pause-$strategyId'),
                      tooltip: '전략 일시정지',
                      onPressed: () => _pause(context, ref),
                      icon: const Icon(Icons.pause_circle_outline),
                    ),
                  const Icon(Icons.chevron_right, color: AppColors.textMuted),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusChip(
                    label: switch (runMode) {
                      'operating' => '운용 중',
                      'paper_enabled' => '계산 운용',
                      'mock_eligible' => '모의 확인',
                      _ => '대기',
                    },
                    status: _runModeChipStatus(runMode),
                  ),
                  Text(_allocationLabel(), style: DsTextStyles.body),
                  Text(_todayLabel(), style: DsTextStyles.body),
                ],
              ),
              if (warningReason != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        key: ValueKey('strategy-list-tile-warning-icon'),
                        color: AppColors.warning,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          warningReason!,
                          style: const TextStyle(
                            color: AppColors.warning,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_actionNeeded() != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_actionNeeded()!, style: DsTextStyles.caption),
                ),
              const SizedBox(height: 16),
              const Divider(),
            ],
          ),
        ),
      ),
    );
  }
}

ChipStatus _runModeChipStatus(String mode) => switch (mode) {
  'operating' => ChipStatus.ok,
  'paper_enabled' || 'mock_eligible' => ChipStatus.info,
  _ => ChipStatus.neutral,
};
