import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/dongpa/dongpa_simulator.dart';
import '../../data/strategy/strategy_settings_store.dart';
import '../../domain/account/account_models.dart';
import '../../domain/config/kis_config.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/dongpa_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/async_value_view.dart';
import 'ops_shared.dart';

class DiagnosticsParityPanel extends ConsumerWidget {
  const DiagnosticsParityPanel({
    super.key,
    required this.state,
    required this.priceData,
    required this.kisConfig,
    required this.accountSnapshot,
  });

  final DongpaState state;
  final DongpaPriceData? priceData;
  final KisConfig? kisConfig;
  final AccountSnapshot? accountSnapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policyValue = ref.watch(formulaRoutePolicyProvider);
    return AdvancedPanel(
      title: '진단 · 수식 정책',
      child: AsyncValueView<FormulaRoutePolicy>(
        value: policyValue,
        onRetry: () => ref.invalidate(formulaRoutePolicyProvider),
        data: (policy) => _DiagnosticsParityBody(
          state: state,
          priceData: priceData,
          kisConfig: kisConfig,
          accountSnapshot: accountSnapshot,
          policy: policy,
        ),
      ),
    );
  }
}

class _DiagnosticsParityBody extends ConsumerStatefulWidget {
  const _DiagnosticsParityBody({
    required this.state,
    required this.priceData,
    required this.kisConfig,
    required this.accountSnapshot,
    required this.policy,
  });

  final DongpaState state;
  final DongpaPriceData? priceData;
  final KisConfig? kisConfig;
  final AccountSnapshot? accountSnapshot;
  final FormulaRoutePolicy policy;

  @override
  ConsumerState<_DiagnosticsParityBody> createState() =>
      _DiagnosticsParityBodyState();
}

class _DiagnosticsParityBodyState
    extends ConsumerState<_DiagnosticsParityBody> {
  late FormulaRoutePolicy _draft = widget.policy;
  String? _loadedSignature;
  String? _message;
  bool _messageOk = true;
  bool _saving = false;

  void _syncDraft() {
    final signature =
        '${widget.policy.enabled}:${widget.policy.allowPaperRoute}:${widget.policy.allowKisMockRoute}:${widget.policy.blockers.join(',')}';
    if (_loadedSignature == signature) return;
    _loadedSignature = signature;
    _draft = widget.policy;
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await ref
          .read(strategySettingsStoreProvider)
          .saveFormulaRoutePolicy(_draft);
      ref.invalidate(formulaRoutePolicyProvider);
      if (!mounted) return;
      setState(() {
        _messageOk = true;
        _message = '수식 라우트 정책 저장됨';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messageOk = false;
        _message = '수식 라우트 정책 저장 실패: $e';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncDraft();
    final state = widget.state;
    final priceData = widget.priceData;
    final orderCount = state.orderLines.length;
    final formulaGenerated = orderCount;
    final formulaBlocked =
        (priceData?.symbolPrices['TQQQ']?.isNotEmpty == true ? 0 : 1) + 1;
    final adapterBlockers = [
      if (!_draft.enabled) 'formula_route_policy_disabled',
      'formula_adapter_read_only',
      if (orderCount == 0) 'order_intent_missing',
    ];
    final operationItems = {
      '주문 현황':
          '주문 ${state.orderLines.length}건 · 대기 ${state.mobileView.pendingPositions.length}건',
      '운용 원장': '전체 기록 ${state.records.length}건',
      '손익': '실현 ${state.totalRealizedPnl.toStringAsFixed(2)}',
      '가격 이력':
          '가격 ${priceData?.prices.length ?? 0}일 · RSI ${priceData?.rsiPrices.length ?? 0}건',
      '운용 기간':
          '시즌 ${state.mobileView.season} · ${state.mobileView.tradingDay}일차',
      '주문 후보': '브로커 후보 ${state.orderLines.length}건',
      '합산 주문': '합산 ${state.mergedOrderLines.length}건',
    };

    return Column(
      key: const ValueKey('diagnostics-parity-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '운영 상태 요약',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        AdvancedMetricRow('상태', orderCount > 0 ? '정상' : '주문 후보 없음'),
        AdvancedMetricRow(
          '다음 액션',
          orderCount > 0 ? 'Paper/KIS dry-run 또는 live gate 확인' : '데이터 갱신',
        ),
        const Divider(height: 18, color: AppColors.border),
        const Text(
          'KIS 조회 상태',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        AdvancedMetricRow(
          '설정',
          widget.kisConfig?.isConfigured == true ? '설정됨' : '미설정',
        ),
        AdvancedMetricRow('환경', widget.kisConfig?.environment ?? '-'),
        AdvancedMetricRow(
          '스냅샷',
          widget.accountSnapshot == null
              ? '없음'
              : '${widget.accountSnapshot!.balance.positions.length}개 포지션 · ${widget.accountSnapshot!.pendingOrders.length}개 미체결',
        ),
        const Divider(height: 18, color: AppColors.border),
        const Text(
          '동파 수식 미리보기',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        AdvancedMetricRow(
          'Generated',
          '$formulaGenerated개 · blocked $formulaBlocked개 · read-only',
        ),
        AdvancedMetricRow(
          'SOXL formula',
          orderCount > 0
              ? 'candidate ${state.orderLines.first.qty} @ ${formatDongpaUnit(state.orderLines.first)}'
              : 'blocked',
        ),
        const Divider(height: 18, color: AppColors.border),
        const Text(
          '수식 어댑터 감사',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        AdvancedMetricRow(
          'route policy',
          '${_draft.enabled ? 'enabled' : 'disabled'} · ${_draft.blockers.join(', ')}',
        ),
        AdvancedMetricRow('route blockers', adapterBlockers.join(', ')),
        const Divider(height: 18, color: AppColors.border),
        const Text(
          '운용 내역 상세',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        for (final item in operationItems.entries)
          AdvancedMetricRow(item.key, item.value),
        const Divider(height: 18, color: AppColors.border),
        const Text(
          '수식 라우트 정책',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        _PolicyCheckboxRow(
          key: const ValueKey('formula-route-policy-enabled'),
          value: _draft.enabled,
          title: const Text('Formula route policy 활성화'),
          subtitle: _draft.enabled ? 'enabled' : 'disabled',
          onChanged: (value) {
            setState(() => _draft = _draft.copyWith(enabled: value ?? false));
          },
        ),
        _PolicyCheckboxRow(
          key: const ValueKey('formula-route-policy-paper'),
          value: _draft.allowPaperRoute,
          title: const Text('Formula Paper route 허용'),
          onChanged: _draft.enabled
              ? (value) {
                  setState(
                    () => _draft = _draft.copyWith(
                      allowPaperRoute: value ?? false,
                    ),
                  );
                }
              : null,
        ),
        _PolicyCheckboxRow(
          key: const ValueKey('formula-route-policy-kis-mock'),
          value: _draft.allowKisMockRoute,
          title: const Text('Formula KIS mock route 허용'),
          onChanged: _draft.enabled
              ? (value) {
                  setState(
                    () => _draft = _draft.copyWith(
                      allowKisMockRoute: value ?? false,
                    ),
                  );
                }
              : null,
        ),
        AdvancedMetricRow('Live route', 'locked'),
        OutlinedButton.icon(
          key: const ValueKey('formula-route-policy-save'),
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.policy_outlined, size: 18),
          label: const Text('수식 라우트 정책 저장'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.accentLight,
            side: const BorderSide(color: AppColors.border),
          ),
        ),
        if (_message != null) ...[
          const SizedBox(height: 8),
          ResultBanner(message: _message!, isOk: _messageOk),
        ],
      ],
    );
  }
}

class _PolicyCheckboxRow extends StatelessWidget {
  const _PolicyCheckboxRow({
    super.key,
    required this.value,
    required this.title,
    this.subtitle,
    required this.onChanged,
  });

  final bool value;
  final Widget title;
  final String? subtitle;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Checkbox(value: value, onChanged: onChanged),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DefaultTextStyle.merge(
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    child: title,
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReplaySimulationPanel extends StatefulWidget {
  const ReplaySimulationPanel({
    super.key,
    required this.state,
    required this.config,
  });

  final DongpaState state;
  final DongpaConfig? config;

  @override
  State<ReplaySimulationPanel> createState() => _ReplaySimulationPanelState();
}

class _ReplaySimulationPanelState extends State<ReplaySimulationPanel> {
  final _candidateSeedSplitCtrl = TextEditingController();
  DongpaReplayResult? _replayResult;
  DongpaReplayComparison? _comparison;
  String? _replayMessage;
  int? _loadedSeedSplit;

  @override
  void dispose() {
    _candidateSeedSplitCtrl.dispose();
    super.dispose();
  }

  void _syncCandidateInput() {
    final config = widget.config;
    if (config == null || _loadedSeedSplit == config.seedSplit) return;
    _loadedSeedSplit = config.seedSplit;
    _candidateSeedSplitCtrl.text = '${config.seedSplit + 1}';
  }

  DongpaReplayConfigSnapshot? _currentSnapshot() {
    final config = widget.config;
    if (config == null) return null;
    return DongpaReplayConfigSnapshot.fromConfig('current config', config);
  }

  DongpaReplayConfigSnapshot? _candidateSnapshot() {
    final config = widget.config;
    if (config == null) return null;
    final seedSplit =
        int.tryParse(_candidateSeedSplitCtrl.text.trim()) ?? config.seedSplit;
    return DongpaReplayConfigSnapshot.fromConfig(
      'edited candidate config',
      config,
    ).copyWith(seedSplit: seedSplit <= 0 ? config.seedSplit : seedSplit);
  }

  void _runReplay() {
    final snapshot = _currentSnapshot();
    if (snapshot == null) {
      setState(() => _replayMessage = '동파 설정을 불러온 뒤 replay를 실행할 수 있습니다');
      return;
    }
    if (widget.state.records.isEmpty) {
      setState(() => _replayMessage = '운용 원장이 비어 있어 재계산할 수 없습니다');
      return;
    }
    setState(() {
      _replayResult = buildDongpaReplayResult(
        records: widget.state.records,
        snapshot: snapshot,
      );
      _replayMessage = widget.state.records.length > 250
          ? 'Unbounded replay blocked · latest 250 rows used'
          : 'Bounded replay ready';
    });
  }

  void _runComparison() {
    final current = _currentSnapshot();
    final candidate = _candidateSnapshot();
    if (current == null || candidate == null) {
      setState(() => _replayMessage = '동파 설정을 불러온 뒤 비교할 수 있습니다');
      return;
    }
    if (widget.state.records.isEmpty) {
      setState(() => _replayMessage = '원장 기록이 없어 비교할 수 없습니다');
      return;
    }
    setState(() {
      _comparison = DongpaReplayComparison(
        current: buildDongpaReplayResult(
          records: widget.state.records,
          snapshot: current,
        ),
        candidate: buildDongpaReplayResult(
          records: widget.state.records,
          snapshot: candidate,
        ),
      );
      _replayMessage = 'Backtest comparison ready';
    });
  }

  @override
  Widget build(BuildContext context) {
    _syncCandidateInput();
    final latest = widget.state.records.isEmpty
        ? null
        : widget.state.records.last;
    final cappedRows = widget.state.records.length > 250
        ? widget.state.records.length - 250
        : 0;
    final rowCount = widget.state.records.length > 250
        ? 250
        : widget.state.records.length;
    final currentSnapshot = _currentSnapshot();
    return AdvancedPanel(
      title: '리플레이 · 시뮬레이션',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdvancedMetricRow(
            'Replay 범위',
            latest == null
                ? '-'
                : '${widget.state.records[cappedRows].date} ~ ${latest.date}',
          ),
          AdvancedMetricRow('Replay 행', '$rowCount행 · bounded latest 250 계산'),
          AdvancedMetricRow(
            'Config snapshot',
            currentSnapshot?.label ?? 'config loading',
          ),
          AdvancedMetricRow(
            '마지막 상태',
            latest == null
                ? '-'
                : '${latest.date} · S${latest.season} D${latest.tradingDay} · ${latest.mode}',
          ),
          AdvancedMetricRow(
            '다음 주문 미리보기',
            widget.state.orderLines.isEmpty
                ? '주문 후보 없음'
                : widget.state.orderLines
                      .map(
                        (line) =>
                            '${orderTypeLabel(line.orderType)} ${formatDongpaUnit(line)} × ${line.qty}',
                      )
                      .join(' / '),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('replay-candidate-seed-split'),
            controller: _candidateSeedSplitCtrl,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
            decoration: inputDeco(hint: 'edited candidate seed split'),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('replay-run-button'),
                  onPressed: _runReplay,
                  icon: const Icon(Icons.play_arrow_outlined, size: 18),
                  label: const Text('Replay 실행'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accentLight,
                    side: const BorderSide(color: AppColors.border),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('backtest-compare-button'),
                  onPressed: _runComparison,
                  icon: const Icon(Icons.compare_arrows_outlined, size: 18),
                  label: const Text('Backtest 비교'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accentLight,
                    side: const BorderSide(color: AppColors.border),
                  ),
                ),
              ),
            ],
          ),
          if (_replayMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _replayMessage!,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ],
          if (_replayResult != null) ...[
            const SizedBox(height: 10),
            _ReplayResultCard(title: 'Replay result', result: _replayResult!),
          ],
          if (_comparison != null) ...[
            const SizedBox(height: 10),
            _ReplayComparisonCard(comparison: _comparison!),
          ],
          const SizedBox(height: 8),
          const Text(
            '전체 운용 원장는 전략 › 감사에서 확인',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _ReplayResultCard extends StatelessWidget {
  const _ReplayResultCard({required this.title, required this.result});

  final String title;
  final DongpaReplayResult result;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('replay-result-$title-${result.snapshot.name}'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.accentLight,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          AdvancedMetricRow('Snapshot', result.snapshot.name),
          AdvancedMetricRow(
            'Input',
            '${result.startDate} ~ ${result.endDate} · ${result.rowCount}행',
          ),
          AdvancedMetricRow('Final assets', money(result.finalAssets)),
          AdvancedMetricRow('Realized PnL', money(result.realizedPnl)),
          AdvancedMetricRow('Unrealized PnL', money(result.unrealizedPnl)),
          AdvancedMetricRow(
            'Worst asset PnL',
            percent(result.worstAssetPnlRate),
          ),
          AdvancedMetricRow(
            'Generated orders',
            '${result.generatedOrderCount}개',
          ),
          AdvancedMetricRow('Stop-loss count', '${result.stopLossCount}개'),
        ],
      ),
    );
  }
}

class _ReplayComparisonCard extends StatelessWidget {
  const _ReplayComparisonCard({required this.comparison});

  final DongpaReplayComparison comparison;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('backtest-comparison-result'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Backtest comparison',
            style: TextStyle(
              color: AppColors.accentLight,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          _ReplayResultCard(
            title: 'current config',
            result: comparison.current,
          ),
          const SizedBox(height: 8),
          _ReplayResultCard(
            title: 'edited candidate config',
            result: comparison.candidate,
          ),
          const SizedBox(height: 8),
          AdvancedMetricRow(
            'Delta final assets',
            signedMoney(comparison.finalAssetsDelta),
          ),
          AdvancedMetricRow(
            'Delta realized PnL',
            signedMoney(comparison.realizedPnlDelta),
          ),
          AdvancedMetricRow(
            'Delta unrealized PnL',
            signedMoney(comparison.unrealizedPnlDelta),
          ),
          AdvancedMetricRow(
            'Delta worst PnL',
            signedPercent(comparison.worstAssetPnlRateDelta),
          ),
          AdvancedMetricRow(
            'Delta generated orders',
            signedInt(comparison.generatedOrderCountDelta),
          ),
          AdvancedMetricRow(
            'Delta stop-loss count',
            signedInt(comparison.stopLossCountDelta),
          ),
        ],
      ),
    );
  }
}
