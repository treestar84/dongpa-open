/// 리스크 예산 패널. 위험 전략별 성과 반영 스위치와 변동성을 보여 준다.
/// 표본 부족 시 시드값을 쓰고 있음을 보조 텍스트로 알린다.
///
/// [operationsModeProvider]가 [OperationsMode.custom]일 때만 자신을 보여
/// 준다 — 부모가 조건부로 마운트하지 않아도 되도록 스스로 표시 여부를
/// 판단한다.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/bigloop/bigloop_models.dart';
import '../../domain/bigloop/performance_stats.dart' show performanceMinSamples;
import '../../providers/bigloop_provider.dart';
import '../design_system/ds_tokens.dart';
import '../shell/nav_state.dart';
import '../theme/colors.dart';
import 'portfolio_header_card.dart' show strategyDisplayLabel;

class RiskBudgetPanel extends ConsumerStatefulWidget {
  const RiskBudgetPanel({super.key});

  @override
  ConsumerState<RiskBudgetPanel> createState() => _RiskBudgetPanelState();
}

class _RiskBudgetPanelState extends ConsumerState<RiskBudgetPanel> {
  bool _busy = false;
  String? _saveError;

  /// 전략별 "성과 반영" 스위치 토글(§12). tiltEnabled만 바꾸고 budget 값은
  /// 그대로 둔다. off→on/on→off 전환은 REQ-083 감사용 큐에 사유를 남겨,
  /// 가장 가까운 다음 플랜 제안의 rationale에 옮겨 담기게 한다.
  Future<void> _toggleTilt(
    String strategyId,
    bool value,
    List<RiskBudget> current,
  ) async {
    if (_busy) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final store = container.read(bigLoopStoreProvider);
    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      final next = [
        for (final b in current)
          if (b.strategyId == strategyId)
            RiskBudget(
              strategyId: b.strategyId,
              budget: b.budget,
              tiltEnabled: value,
            )
          else
            b,
      ];
      final label = strategyDisplayLabel(strategyId);
      final transition = value ? 'off→on 전환' : 'on→off 전환';
      await store.saveRiskBudgets(next);
      if (!identical(store, container.read(bigLoopStoreProvider))) return;
      container
          .read(bigloopPendingRationaleProvider.notifier)
          .update((notes) => [...notes, '성과 틸트 $label: $transition']);
      container.invalidate(bigloopRiskBudgetsProvider);
      container.invalidate(bigloopProposedPlanProvider);
    } catch (_) {
      if (mounted) {
        setState(() => _saveError = '성과 반영 설정을 저장하지 못했습니다. 다시 시도하세요.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _sigmaLabel(
    String strategyId,
    Map<String, StrategyPerformanceStats>? perfStats,
    Map<String, double>? sigmaByStrategy,
  ) {
    final sigma = sigmaByStrategy?[strategyId];
    if (sigma == null) return '';
    final sampleCount = perfStats?[strategyId]?.dailyReturns.length ?? 0;
    final seeded = sampleCount < performanceMinSamples;
    final pct = (sigma * 100).toStringAsFixed(1);
    return seeded ? 'σ $pct%(표본 부족, 시드값)' : 'σ $pct%';
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(operationsModeProvider);
    if (mode != OperationsMode.custom) {
      return const SizedBox.shrink();
    }

    final state = ref.watch(bigloopRiskBudgetsProvider);
    if (state.isLoading) {
      return const LinearProgressIndicator(semanticsLabel: '위험 예산 조회 중');
    }
    if (state.hasError) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('위험 예산을 읽지 못해 새 배분을 보류했습니다.'),
          TextButton.icon(
            onPressed: () => ref.invalidate(bigloopRiskBudgetsProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('다시 읽기'),
          ),
        ],
      );
    }
    final budgets = state.requireValue;
    final perfStats = ref.watch(bigloopPerfStatsProvider).valueOrNull;
    final sigmaByStrategy = ref
        .watch(bigloopSigmaByStrategyProvider)
        .valueOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('리스크 예산', style: DsTextStyles.sectionLabel),
        const SizedBox(height: DsSpacing.sm),
        if (_saveError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _saveError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        for (final b in budgets)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        strategyDisplayLabel(b.strategyId),
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Text('성과 반영', style: DsTextStyles.caption),
                    Switch(
                      key: ValueKey('bigloop-tilt-toggle-${b.strategyId}'),
                      value: b.tiltEnabled,
                      onChanged: _busy
                          ? null
                          : (v) => _toggleTilt(b.strategyId, v, budgets),
                    ),
                  ],
                ),
                Text(
                  _sigmaLabel(b.strategyId, perfStats, sigmaByStrategy),
                  style: DsTextStyles.caption,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
