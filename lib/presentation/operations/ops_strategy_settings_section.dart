import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/strategy/strategy_settings_store.dart';
import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../providers/dongpa_provider.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import 'ops_shared.dart';

class StrategySettingsPanel extends ConsumerWidget {
  const StrategySettingsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allocationsValue = ref.watch(strategyAllocationsProvider);
    final store = ref.watch(strategySettingsStoreProvider);
    final runStatesValue = ref.watch(strategyRunStatesProvider);

    return AdvancedPanel(
      title: '전략 배분과 실행 모드',
      child: AsyncValueView<List<StrategyAllocation>>(
        value: allocationsValue,
        skipLoadingOnReload: false,
        onRetry: () => ref.invalidate(strategyAllocationsProvider),
        data: (allocations) => AsyncValueView<List<StrategyRunState>>(
          value: runStatesValue,
          skipLoadingOnReload: false,
          onRetry: () => ref.invalidate(strategyRunStatesProvider),
          data: (runStates) => _StrategySettingsEditor(
            key: ObjectKey(store),
            allocations: allocations,
            runStates: runStates,
          ),
        ),
      ),
    );
  }
}

class _StrategySettingsEditor extends ConsumerStatefulWidget {
  const _StrategySettingsEditor({
    super.key,
    required this.allocations,
    required this.runStates,
  });

  final List<StrategyAllocation> allocations;
  final List<StrategyRunState> runStates;

  @override
  ConsumerState<_StrategySettingsEditor> createState() =>
      _StrategySettingsEditorState();
}

class _StrategySettingsEditorState
    extends ConsumerState<_StrategySettingsEditor> {
  List<StrategyAllocation> _allocationDraft = const [];
  List<StrategyRunState> _runStateDraft = const [];
  String? _allocationSignature;
  String? _runStateSignature;
  String? _saveMessage;
  bool _saveOk = true;
  bool _showAllocationResult = false;
  bool _savingAllocations = false;
  bool _savingRunStates = false;

  void _syncDrafts() {
    final allocationSignature = widget.allocations
        .map(
          (item) =>
              '${item.strategyId}:${item.enabled}:${item.maxNotional}:${item.maxSingleOrderNotional}',
        )
        .join('|');
    if (_allocationSignature != allocationSignature) {
      _allocationSignature = allocationSignature;
      _allocationDraft = List.of(widget.allocations);
    }

    final runStateSignature = widget.runStates
        .map((item) => '${item.strategyId}:${item.mode}')
        .join('|');
    if (_runStateSignature != runStateSignature) {
      _runStateSignature = runStateSignature;
      _runStateDraft = List.of(widget.runStates);
    }
  }

  void _updateAllocation(
    String strategyId,
    StrategyAllocation Function(StrategyAllocation) update,
  ) {
    setState(() {
      _allocationDraft = [
        for (final item in _allocationDraft)
          item.strategyId == strategyId ? update(item) : item,
      ];
      _saveMessage = null;
    });
  }

  void _updateRunState(String strategyId, String mode) {
    setState(() {
      _runStateDraft = [
        for (final item in _runStateDraft)
          item.strategyId == strategyId ? item.copyWith(mode: mode) : item,
      ];
      _saveMessage = null;
    });
  }

  bool get _invalidLimits => _allocationDraft.any(
    (a) =>
        !a.maxNotional.isFinite ||
        !a.maxSingleOrderNotional.isFinite ||
        a.maxNotional < 0 ||
        a.maxSingleOrderNotional < 0,
  );

  Future<void> _saveAllocations() async {
    if (_savingAllocations || _savingRunStates || _invalidLimits) return;
    setState(() {
      _showAllocationResult = true;
      _savingAllocations = true;
      _saveMessage = null;
    });
    try {
      await ref
          .read(strategySettingsStoreProvider)
          .saveAllocations(_allocationDraft);
      if (!mounted) return;
      ref.invalidate(strategyAllocationsProvider);
      setState(() {
        _saveOk = true;
        _saveMessage = '전략 배분 저장됨';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saveOk = false;
        _saveMessage = '전략 배분 저장 실패: $e';
      });
    } finally {
      if (mounted) setState(() => _savingAllocations = false);
    }
  }

  Future<void> _saveRunStates() async {
    if (_savingAllocations || _savingRunStates) return;
    setState(() {
      _savingRunStates = true;
      _showAllocationResult = false;
      _saveMessage = null;
    });
    try {
      await ref
          .read(strategySettingsStoreProvider)
          .saveRunStates(_runStateDraft);
      if (!mounted) return;
      ref.invalidate(strategyRunStatesProvider);
      setState(() {
        _saveOk = true;
        _saveMessage = '전략 실행 상태 저장됨';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saveOk = false;
        _saveMessage = '전략 실행 상태 저장 실패: $e';
      });
    } finally {
      if (mounted) setState(() => _savingRunStates = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncDrafts();
    final totalCapital = _allocationDraft.fold<double>(
      0,
      (sum, item) => item.enabled ? sum + item.maxNotional : sum,
    );
    final invalidLimits = _invalidLimits;
    final activeCount = _allocationDraft.where((item) => item.enabled).length;
    final paperCount = _runStateDraft
        .where((item) => item.mode == 'paper_enabled')
        .length;
    final mockCount = _runStateDraft
        .where((item) => item.mode == 'mock_eligible')
        .length;

    return Column(
      key: const ValueKey('strategy-settings-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '현재 계좌의 모의·실전 환경별로 저장합니다. 한도를 저장해도 주문은 전송되지 않습니다.\n'
          '실전 매수는 계좌 평가액의 80% 한도와 매수대금의 0.5% 비용 여유금을 확인합니다. 실제 원장이 연결된 동파 SOXL V1만 실전 전송 대상입니다.',
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        AdvancedMetricRow(
          '배분 총한도',
          invalidLimits ? '입력 확인 필요' : money(totalCapital),
        ),
        AdvancedMetricRow('활성 전략', '$activeCount개 · 실주문 전송 없음'),
        const SizedBox(height: 8),
        for (final allocation in _allocationDraft)
          if (allocation.strategyId != 'legacy_accumulation') ...[
            _StrategyAllocationRow(
              key: ValueKey((allocation.strategyId, _allocationSignature)),
              allocation: allocation,
              onEnabledChanged: (value) => _updateAllocation(
                allocation.strategyId,
                (item) => item.copyWith(enabled: value),
              ),
              onMaxNotionalChanged: (value) => _updateAllocation(
                allocation.strategyId,
                (item) => item.copyWith(maxNotional: _parseMoney(value)),
              ),
              onSingleOrderChanged: (value) => _updateAllocation(
                allocation.strategyId,
                (item) =>
                    item.copyWith(maxSingleOrderNotional: _parseMoney(value)),
              ),
            ),
            const SizedBox(height: 8),
          ],
        OutlinedButton.icon(
          key: const ValueKey('strategy-allocation-save'),
          onPressed: invalidLimits || _savingAllocations || _savingRunStates
              ? null
              : _saveAllocations,
          icon: _savingAllocations
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined, size: 18),
          label: const Text('전략 배분 저장'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.accentLight,
            side: const BorderSide(color: AppColors.border),
          ),
        ),
        if (invalidLimits)
          const Text(
            '한도 입력 오류를 수정해야 배분을 저장할 수 있습니다.',
            style: TextStyle(color: AppColors.warning),
          )
        else if (_showAllocationResult && _saveMessage != null) ...[
          const SizedBox(height: 8),
          ResultBanner(message: _saveMessage!, isOk: _saveOk),
        ],
        const Divider(height: 22, color: AppColors.border),
        AdvancedMetricRow('실행 상태', '가상 지갑 $paperCount개 · 모의 연동 $mockCount개'),
        const SizedBox(height: 8),
        for (final runState in _runStateDraft)
          if (runState.strategyId != 'legacy_accumulation') ...[
            _StrategyRunStateRow(
              key: ValueKey((runState.strategyId, _runStateSignature)),
              runState: runState,
              onChanged: (mode) => _updateRunState(runState.strategyId, mode),
            ),
            const SizedBox(height: 8),
          ],
        OutlinedButton.icon(
          key: const ValueKey('strategy-run-state-save'),
          onPressed: _savingRunStates || _savingAllocations
              ? null
              : _saveRunStates,
          icon: _savingRunStates
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_as_outlined, size: 18),
          label: const Text('전략 실행 상태 저장'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.accentLight,
            side: const BorderSide(color: AppColors.border),
          ),
        ),
        if (!_showAllocationResult && _saveMessage != null) ...[
          const SizedBox(height: 8),
          ResultBanner(message: _saveMessage!, isOk: _saveOk),
        ],
      ],
    );
  }
}

class _StrategyAllocationRow extends StatelessWidget {
  const _StrategyAllocationRow({
    super.key,
    required this.allocation,
    required this.onEnabledChanged,
    required this.onMaxNotionalChanged,
    required this.onSingleOrderChanged,
  });

  final StrategyAllocation allocation;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<String> onMaxNotionalChanged;
  final ValueChanged<String> onSingleOrderChanged;

  @override
  Widget build(BuildContext context) {
    final id = allocation.strategyId;
    final label = strategyLabel(id);
    final locked = id == dongpaV2StrategyId;
    Widget amount({required bool single}) {
      final limit = single
          ? allocation.maxSingleOrderNotional
          : allocation.maxNotional;
      final name = single ? '주문 한도' : '전략 한도';
      final suffix = single ? 'single-order' : 'max-notional';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$name · USD',
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: '$label $name 미국 달러',
            child: TextFormField(
              key: ValueKey('strategy-allocation-$suffix-$id'),
              initialValue: limit.isFinite
                  ? limit.toString().replaceFirst(RegExp(r'\.0$'), '')
                  : '',
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 16,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: inputDeco(hint: '0.00').copyWith(errorMaxLines: 3),
              autovalidateMode: AutovalidateMode.onUserInteraction,
              validator: (value) =>
                  _parseMoney(value ?? '').isFinite ? null : '0 이상 숫자로 입력하세요.',
              onChanged: single ? onSingleOrderChanged : onMaxNotionalChanged,
            ),
          ),
        ],
      );
    }

    return _StrategyRowFrame(
      key: ValueKey('strategy-allocation-row-$id'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (locked)
            Text('$label · 관찰 전용, 배분 잠김')
          else ...[
            Row(
              children: [
                Checkbox(
                  key: ValueKey('strategy-allocation-enabled-$id'),
                  semanticLabel: '$label 자금 배분',
                  value: allocation.enabled,
                  onChanged: (value) => onEnabledChanged(value ?? false),
                ),
                Expanded(
                  child: Text(
                    label,
                    key: ValueKey('strategy-allocation-label-$id'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            LayoutBuilder(
              builder: (context, bounds) {
                final stack =
                    bounds.maxWidth <
                    MediaQuery.textScalerOf(context).scale(16) * 18;
                return Flex(
                  direction: stack ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: stack
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.start,
                  children: [
                    if (stack)
                      amount(single: false)
                    else
                      Expanded(child: amount(single: false)),
                    const SizedBox(width: 12, height: 12),
                    if (stack)
                      amount(single: true)
                    else
                      Expanded(child: amount(single: true)),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _StrategyRunStateRow extends StatelessWidget {
  const _StrategyRunStateRow({
    super.key,
    required this.runState,
    required this.onChanged,
  });

  final StrategyRunState runState;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final id = runState.strategyId;
    final label = strategyLabel(id);
    return _StrategyRowFrame(
      key: ValueKey('strategy-run-state-row-$id'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            key: ValueKey('strategy-run-state-label-$id'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          if (id == dongpaV2StrategyId)
            const Text('관찰 전용 · 주문 전송 잠김')
          else
            Semantics(
              label: '$label 실행 모드',
              child: DropdownButtonFormField<String>(
                key: ValueKey('strategy-run-state-mode-$id'),
                initialValue: runState.mode,
                isExpanded: true,
                isDense: false,
                itemHeight: null,
                decoration: inputDeco(hint: '실행 모드').copyWith(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                dropdownColor: AppColors.surface,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 14,
                ),
                items: [
                  for (final mode in strategyRunModes)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(strategyRunModeLabel(mode)),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) onChanged(value);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _StrategyRowFrame extends StatelessWidget {
  const _StrategyRowFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.border),
    ),
    child: child,
  );
}

double _parseMoney(String value) {
  final text = value.trim();
  if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(text)) return double.nan;
  final amount = double.tryParse(text);
  return amount != null && amount.isFinite ? amount : double.nan;
}
