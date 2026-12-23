// 백테스트 랩 카드(모듈 E-1). 시나리오(전략/심볼/기간/슬리피지)를 구성해
// BacktestLabRunner를 실행하고 결과(BacktestRunResult)를 렌더한다.
// 실행은 사용자가 누른 버튼에서만 일어나며 결과는 report-only — 파라미터
// 자동 적용은 없다. 각 접힘 요소는 독립 PageStorage(bucket:)로 격리한다.
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../data/backtest/backtest_run_history_store.dart';
import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_data_contract.dart';
import '../../domain/backtest/backtest_series.dart';
import '../../domain/backtest/backtest_stat_reliability.dart';
import '../../domain/backtest/monte_carlo.dart';
import '../../domain/breakout/breakout_config.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../domain/strategy/decay_state_machine.dart';
import '../../domain/strategy/run_history_decay.dart';
import '../../providers/backtest_lab_provider.dart';
import '../../providers/breakout_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/dongpa_v2_provider.dart';
import '../../providers/execution_cost_calibration_provider.dart';
import '../../providers/regime_provider.dart';
import '../design_system/ds_components.dart';
import '../theme/colors.dart';
import '../widgets/metric_sentiment.dart';
import 'validation_panel.dart';

class BacktestLabCard extends StatelessWidget {
  const BacktestLabCard({super.key});

  @override
  Widget build(BuildContext context) {
    // 다른 접힘 카드(ExpansionTile bool 저장)와 이 카드 내부 위젯 상태가
    // 같은 PageStorageBucket을 공유하지 않게 격리한다.
    return PageStorage(
      bucket: PageStorageBucket(),
      child: const DsExpandable(
        title: '백테스트 랩',
        subtitle: '전략 리플레이 · Buy&Hold 비교 · 몬테카를로',
        children: [_BacktestLabPanel()],
      ),
    );
  }
}

class _BacktestLabPanel extends ConsumerStatefulWidget {
  const _BacktestLabPanel();

  @override
  ConsumerState<_BacktestLabPanel> createState() => _BacktestLabPanelState();
}

class _BacktestLabPanelState extends ConsumerState<_BacktestLabPanel> {
  int _strategyIndex = 0; // 0=동파 V1, 1=동파 V2, 2=돌파
  late final TextEditingController _symbolCtrl;
  late final TextEditingController _slippageCtrl;
  late DateTime _startDate;
  DateTime? _endDate; // null = 최신

  bool _running = false;
  bool _calibratingCost = false;
  String? _message;
  PreparedBacktestRun? _prepared;
  int _inputRevision = 0;

  List<BacktestRunHistoryEntry> _history = const [];
  final Set<String> _selectedHistoryIds = {};

  @override
  void initState() {
    super.initState();
    _symbolCtrl = TextEditingController(text: 'SOXL');
    _slippageCtrl = TextEditingController(text: '0');
    _symbolCtrl.addListener(_invalidatePrepared);
    _slippageCtrl.addListener(_invalidatePrepared);
    final now = DateTime.now();
    _startDate = DateTime(now.year - 1, now.month, now.day);
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final loaded = await ref.read(backtestRunHistoryStoreProvider).load();
      if (!mounted) return;
      setState(() => _history = loaded);
    } catch (_) {
      // 기록 로드 실패는 조용히 무시 — 실행 기록은 참고용 report-only 데이터.
    }
  }

  /// 백테스트 실행 성공 시 파라미터+통계 요약을 기록에 자동 저장한다.
  /// series(에쿼티/트레이드 전체)는 담지 않는다.
  Future<void> _recordHistory(
    BacktestScenario scenario,
    DongpaConfig? dongpaBaseConfig,
    DongpaV2Settings? dongpaV2Settings,
    BreakoutConfig? breakoutBaseConfig,
    BacktestRunResult result,
  ) async {
    final configSnapshot = switch (scenario.strategy) {
      BacktestStrategy.dongpa => dongpaConfigSnapshot(
        seedSplit: dongpaBaseConfig!.seedSplit,
        initialCapital: dongpaBaseConfig.initialCapital,
        safeBuyRate: dongpaBaseConfig.safeBuyRate,
        safeSellRate: dongpaBaseConfig.safeSellRate,
        safeHoldDays: dongpaBaseConfig.safeHoldDays,
        aggressiveBuyRate: dongpaBaseConfig.aggressiveBuyRate,
        aggressiveSellRate: dongpaBaseConfig.aggressiveSellRate,
        aggressiveHoldDays: dongpaBaseConfig.aggressiveHoldDays,
        renewalPeriod: dongpaBaseConfig.renewalPeriod,
        profitCompoundRate: dongpaBaseConfig.profitCompoundRate,
        lossCompoundRate: dongpaBaseConfig.lossCompoundRate,
        commissionRate: dongpaBaseConfig.commissionRate,
      ),
      BacktestStrategy.dongpaV2 => _dongpaV2ConfigSnapshot(
        dongpaV2Settings!,
        scenario.startDate,
      ),
      BacktestStrategy.breakout => breakoutConfigSnapshot(
        initialCapital: breakoutBaseConfig!.initialCapital,
        entryChannelDays: breakoutBaseConfig.entryChannelDays,
        exitChannelDays: breakoutBaseConfig.exitChannelDays,
        atrPeriod: breakoutBaseConfig.atrPeriod,
        riskPerTradeRate: breakoutBaseConfig.riskPerTradeRate,
        stopLossAtrMultiple: breakoutBaseConfig.stopLossAtrMultiple,
        maxUnits: breakoutBaseConfig.maxUnits,
        pyramidSpacingAtrMultiple: breakoutBaseConfig.pyramidSpacingAtrMultiple,
        commissionRate: breakoutBaseConfig.commissionRate,
      ),
    };
    final now = DateTime.now();
    final entry = BacktestRunHistoryEntry(
      id: now.microsecondsSinceEpoch.toString(),
      executedAt: now,
      strategy: scenario.strategy,
      symbol: scenario.symbol,
      startDate: scenario.startDate,
      endDate: scenario.endDate,
      slippageBps: scenario.extraCostPerSideBps,
      configSnapshot: configSnapshot,
      configHash: computeBacktestConfigHash(
        symbol: scenario.symbol,
        startDate: scenario.startDate,
        endDate: scenario.endDate,
        slippageBps: scenario.extraCostPerSideBps,
        configSnapshot: configSnapshot,
      ),
      stats: result.stats,
      benchmark: result.benchmark,
      monteCarlo: result.monteCarlo == null
          ? null
          : BacktestHistoryMonteCarloSummary.fromResult(result.monteCarlo!),
      schemaVersion:
          result.coverage != null &&
              result.provenance != null &&
              result.costModel != null
          ? 3
          : 1,
      engineConfigSnapshot: switch (scenario.strategy) {
        BacktestStrategy.dongpa =>
          dongpaBaseConfig!
              .copyWith(
                startDate: scenario.startDate,
                commissionRate:
                    dongpaBaseConfig.commissionRate +
                    scenario.extraCostPerSideBps / 10000,
              )
              .toJson(),
        BacktestStrategy.dongpaV2 => dongpaV2Settings!.toJson(),
        BacktestStrategy.breakout =>
          breakoutBaseConfig!
              .copyWith(
                startDate: scenario.startDate,
                commissionRate:
                    breakoutBaseConfig.commissionRate +
                    scenario.extraCostPerSideBps / 10000,
              )
              .toJson(),
      },
      coverage: result.coverage,
      provenance: result.provenance,
      costModel: result.costModel,
      totalWealthStats: result.totalWealthStats,
      cumulativeContributions: result.cumulativeContributions,
      cumulativeWithdrawals: result.cumulativeWithdrawals,
      pendingForcedExitCount: result.pendingForcedExitCount,
    );
    try {
      final updated = await ref
          .read(backtestRunHistoryStoreProvider)
          .append(entry);
      if (mounted) setState(() => _history = updated);
    } catch (_) {
      // 기록 저장 실패는 조용히 무시 — 백테스트 결과 자체는 이미 화면에
      // 반영됐으므로 실행 자체를 실패로 취급하지 않는다.
    }
  }

  Future<void> _recordPreparedHistory(
    PreparedBacktestRun prepared,
    BacktestRunResult result,
  ) => _recordHistory(
    prepared.scenario,
    prepared.dongpaConfig,
    prepared.dongpaV2Settings,
    prepared.breakoutConfig,
    result,
  );

  void _toggleHistorySelection(String id) {
    setState(() {
      if (_selectedHistoryIds.contains(id)) {
        _selectedHistoryIds.remove(id);
      } else if (_selectedHistoryIds.length < 3) {
        _selectedHistoryIds.add(id);
      }
    });
  }

  Future<void> _deleteHistoryEntry(String id) async {
    final store = ref.read(backtestRunHistoryStoreProvider);
    final updated = await store.delete(id);
    if (!mounted) return;
    setState(() {
      _history = updated;
      _selectedHistoryIds.remove(id);
    });
  }

  void _openCompareModal() {
    final selected =
        _history.where((e) => _selectedHistoryIds.contains(e.id)).toList()
          ..sort((a, b) => a.executedAt.compareTo(b.executedAt));
    showDialog<void>(
      context: context,
      builder: (_) => _CompareDialog(entries: selected),
    );
  }

  @override
  void dispose() {
    _symbolCtrl.removeListener(_invalidatePrepared);
    _slippageCtrl.removeListener(_invalidatePrepared);
    _symbolCtrl.dispose();
    _slippageCtrl.dispose();
    super.dispose();
  }

  void _invalidatePrepared() {
    _inputRevision++;
    ref.read(backtestLabResultProvider.notifier).state = null;
    if (_running) return;
    setState(() {
      _prepared = null;
      _message = null;
    });
  }

  BacktestScenario _buildScenario() {
    final symbol = _symbolCtrl.text.trim().isEmpty
        ? 'SOXL'
        : _symbolCtrl.text.trim();
    final extraCost = (double.tryParse(_slippageCtrl.text.trim()) ?? 0.0).clamp(
      0.0,
      1000.0,
    );
    return BacktestScenario(
      strategy: switch (_strategyIndex) {
        0 => BacktestStrategy.dongpa,
        1 => BacktestStrategy.dongpaV2,
        _ => BacktestStrategy.breakout,
      },
      symbol: symbol,
      startDate: _startDate,
      endDate: _endDate,
      extraCostPerSideBps: extraCost,
    );
  }

  Future<void> _applyCalibratedCost() async {
    if (_calibratingCost) return;
    setState(() => _calibratingCost = true);
    try {
      final symbol = _symbolCtrl.text.trim().isEmpty
          ? 'SOXL'
          : _symbolCtrl.text.trim();
      final recommendation = await ref.read(
        executionCostRecommendationProvider(symbol).future,
      );
      if (!mounted) return;
      if (recommendation == null) {
        setState(() {
          _message = '비용 보정 표본이 부족합니다. 매수·매도 각각 완전체결 10건이 필요합니다.';
        });
        return;
      }
      _slippageCtrl.text = recommendation.recommendedPerSideBps.toStringAsFixed(
        1,
      );
      setState(() {
        _message =
            '실체결 보정값 ${recommendation.recommendedPerSideBps.toStringAsFixed(1)}bps를 적용했습니다 '
            '(매수 ${recommendation.buySamples}건 · 매도 ${recommendation.sellSamples}건, p75).';
      });
    } catch (e) {
      if (mounted) setState(() => _message = '비용 보정 조회 실패: $e');
    } finally {
      if (mounted) setState(() => _calibratingCost = false);
    }
  }

  Future<void> _pickStartDate() async {
    if (_running) return;
    final lastDate = _endDate ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate.isAfter(lastDate) ? lastDate : _startDate,
      firstDate: DateTime(2000),
      lastDate: lastDate,
    );
    if (picked != null) {
      ref.read(backtestLabResultProvider.notifier).state = null;
      setState(() {
        _inputRevision++;
        _startDate = picked;
        _prepared = null;
        _message = null;
      });
    }
  }

  Future<void> _pickEndDate() async {
    if (_running) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? DateTime.now(),
      firstDate: _startDate,
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      ref.read(backtestLabResultProvider.notifier).state = null;
      setState(() {
        _inputRevision++;
        _endDate = picked;
        _prepared = null;
        _message = null;
      });
    }
  }

  /// 1차 클릭은 불변 입력을 준비하고, 2차 클릭만 그 입력을 실행한다.
  /// 준비 뒤에는 네트워크/캐시를 재조회하지 않으므로 화면에 표시한 범위와
  /// 실제 엔진 입력이 달라질 수 없다.
  Future<void> _prepareOrExecute() async {
    final inputRevision = _inputRevision;
    if (_prepared == null) {
      ref.read(backtestLabResultProvider.notifier).state = null;
    }
    setState(() {
      _running = true;
      _message = null;
    });
    // await 전에 캡처 — 실행 도중 위젯이 dispose돼도 전역 provider인
    // notifier는 유효하며, dispose 후 ref를 사용하는 경로를 막는다.
    final resultNotifier = ref.read(backtestLabResultProvider.notifier);
    try {
      final runner = ref.read(backtestLabRunnerProvider);
      if (_prepared == null) {
        final scenario = _buildScenario();
        final dongpaBaseConfig = await ref.read(
          dongpaEffectiveConfigProvider.future,
        );
        final breakoutBaseConfig = await ref.read(
          breakoutConfigProvider.future,
        );
        final dongpaPriceData = await ref.read(dongpaPriceDataProvider.future);
        final dongpaV2BaseSettings =
            scenario.strategy == BacktestStrategy.dongpaV2
            ? await ref.read(dongpaV2SettingsProvider.future)
            : null;
        final prepared = await runner.prepare(
          scenario: scenario,
          dongpaBaseConfig: dongpaBaseConfig,
          breakoutBaseConfig: breakoutBaseConfig,
          dongpaPriceData: dongpaPriceData,
          dongpaV2BaseSettings: dongpaV2BaseSettings,
        );
        if (!mounted) return;
        if (inputRevision != _inputRevision) {
          setState(() {
            _prepared = null;
            _message = '입력이 변경되어 준비 결과를 폐기했습니다. 다시 점검하세요.';
          });
          return;
        }
        setState(() {
          _prepared = prepared;
          _message = prepared.canExecute
              ? '입력 범위를 점검했습니다. 아래 범위로 실행할 수 있습니다.'
              : '차단 오류를 해결해야 실행할 수 있습니다.';
        });
        return;
      }
      final prepared = _prepared!;
      if (!prepared.canExecute) return;
      final result = await runner.execute(prepared);
      if (inputRevision != _inputRevision) {
        if (mounted) {
          setState(() {
            _prepared = null;
            _message = '입력이 변경되어 실행 결과를 폐기했습니다. 다시 점검하세요.';
          });
        }
        return;
      }
      resultNotifier.state = result;
      await _recordPreparedHistory(prepared, result);
      if (mounted) HapticFeedback.mediumImpact();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '백테스트 실패: $e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(backtestLabResultProvider);

    return Column(
      key: const ValueKey('backtest-lab-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsSegmentedTabs(
          items: const ['동파 V1', '동파 V2', '돌파'],
          selectedIndex: _strategyIndex,
          onChanged: (i) {
            if (_running) return;
            if (i == 1) _symbolCtrl.text = 'SOXL';
            ref.read(backtestLabResultProvider.notifier).state = null;
            setState(() {
              _inputRevision++;
              _strategyIndex = i;
              _prepared = null;
              _message = null;
            });
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('backtest-lab-symbol-field'),
                controller: _symbolCtrl,
                enabled: !_running,
                readOnly: _strategyIndex == 1,
                inputFormatters: [_UpperAlnumFormatter()],
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: '심볼',
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('backtest-lab-slippage-field'),
                controller: _slippageCtrl,
                enabled: !_running,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: '편도 체결비용 근사(bps)',
                  helperText: '매수·매도 각각 수수료율에 가산',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const ValueKey('backtest-lab-calibrate-cost-button'),
            onPressed: _calibratingCost || _running
                ? null
                : _applyCalibratedCost,
            icon: const Icon(Icons.tune, size: 14),
            label: Text(_calibratingCost ? '실체결 표본 확인 중…' : '실체결 p75 비용 적용'),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _DateField(
                key: const ValueKey('backtest-lab-start-date-button'),
                label: '시작',
                value: dateDash(_startDate),
                onTap: _running ? null : _pickStartDate,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _DateField(
                key: const ValueKey('backtest-lab-end-date-button'),
                label: '종료',
                value: _endDate == null ? '최신' : dateDash(_endDate!),
                onTap: _running ? null : _pickEndDate,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _running
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Center(child: CircularProgressIndicator()),
              )
            : OutlinedButton.icon(
                key: const ValueKey('backtest-lab-run-button'),
                onPressed: _prepared != null && !_prepared!.canExecute
                    ? null
                    : _prepareOrExecute,
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(_prepared == null ? '데이터 범위 점검' : '이 범위로 백테스트 실행'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accentLight,
                  side: const BorderSide(color: AppColors.border),
                ),
              ),
        if (_prepared != null) ...[
          const SizedBox(height: 10),
          _PreflightPanel(coverage: _prepared!.coverage),
        ],
        if (_message != null) ...[
          const SizedBox(height: 8),
          Text(
            _message!,
            key: const ValueKey('backtest-lab-error-message'),
            style: const TextStyle(color: AppColors.statusError, fontSize: 12),
          ),
        ],
        if (result != null) ...[
          const SizedBox(height: 16),
          _ResultBasisBanner(result: result),
          const SizedBox(height: 8),
          const Text(
            '계산 기준: USD 일봉 종가 가격수익 · 배당·세금·원/달러 환산 미포함 · '
            '전략 비용은 설정 수수료·SEC fee·편도 체결비용만 반영',
            key: ValueKey('backtest-lab-calculation-basis'),
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 8),
          _EquityCurveChart(result: result),
          const SizedBox(height: 8),
          _DrawdownChart(result: result),
          const SizedBox(height: 16),
          _StatsGrid(result: result),
          if (result.pendingForcedExitCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              '종료일 현재 강제청산 예정일이 도래했지만 미청산인 포지션 '
              '${result.pendingForcedExitCount}건이 있습니다.',
              key: const ValueKey('backtest-lab-pending-forced-exit-warning'),
              style: const TextStyle(
                color: AppColors.statusError,
                fontSize: 12,
              ),
            ),
          ],
          const SizedBox(height: 16),
          ValidationPanel(result: result),
          const SizedBox(height: 16),
          PageStorage(
            bucket: PageStorageBucket(),
            child: DsExpandable(
              title: '트레이드 목록',
              subtitle: '최근 ${math.min(result.series.trades.length, 50)}건',
              children: [_TradesTable(trades: result.series.trades)],
            ),
          ),
          if (result.monteCarlo != null) ...[
            const SizedBox(height: 16),
            _MonteCarloSection(result: result.monteCarlo!),
          ],
        ],
        const SizedBox(height: 16),
        PageStorage(
          bucket: PageStorageBucket(),
          child: DsExpandable(
            title: '실행 기록',
            subtitle: _history.isEmpty
                ? '기록 없음'
                : '최근 ${_history.length}건 · 2~3건 선택해 비교',
            children: [
              _HistoryList(
                history: _history,
                selectedIds: _selectedHistoryIds,
                onToggle: _toggleHistorySelection,
                onDelete: _deleteHistoryEntry,
                onCompare: _openCompareModal,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 10,
                  ),
                ),
                Text(
                  value,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const Icon(
              Icons.calendar_today,
              size: 14,
              color: AppColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _PreflightPanel extends StatelessWidget {
  const _PreflightPanel({required this.coverage});

  final BacktestDataCoverage coverage;

  @override
  Widget build(BuildContext context) {
    final issues = coverage.issues;
    final hasBlocking = !coverage.canExecute;
    final color = hasBlocking ? AppColors.statusError : AppColors.textMuted;
    final requestEnd = coverage.requestedEnd == null
        ? '최신'
        : dateDash(coverage.requestedEnd!);
    return Container(
      key: const ValueKey('backtest-lab-preflight'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(
          color: hasBlocking ? AppColors.statusError : AppColors.border,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hasBlocking ? '실행 차단: 데이터 범위 점검' : '데이터 범위 점검 완료',
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              '요청 ${dateDash(coverage.requestedStart)} ~ $requestEnd · '
              '가용 ${dateDash(coverage.availableStart)} ~ ${dateDash(coverage.availableEnd)}',
            ),
            Text(
              '실제 ${dateDash(coverage.effectiveStart)} ~ ${dateDash(coverage.effectiveEnd)} · '
              '결과 ${coverage.resultBarCount}봉 · 워밍업 ${coverage.warmupBarCount}봉 · '
              '엔진입력 ${coverage.engineInputBarCount}봉',
            ),
            if (issues.isNotEmpty) ...[
              const SizedBox(height: 4),
              for (final issue in issues)
                Text(
                  '${issue.isBlocking ? '차단' : '경고'} · ${issue.message}',
                  style: TextStyle(
                    color: issue.isBlocking
                        ? AppColors.statusError
                        : AppColors.textMuted,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ResultBasisBanner extends StatelessWidget {
  const _ResultBasisBanner({required this.result});

  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final coverage = result.coverage;
    final provenance = result.provenance;
    final strategy = switch (result.scenario.strategy) {
      BacktestStrategy.dongpa => '동파 V1',
      BacktestStrategy.dongpaV2 => '동파 V2',
      BacktestStrategy.breakout => '돌파',
    };
    final start = coverage?.effectiveStart ?? result.scenario.startDate;
    final end = coverage?.effectiveEnd ?? result.scenario.endDate;
    final digest = provenance?.marketDataSha256;
    final shortDigest = digest?.substring(0, math.min(12, digest.length));
    return Container(
      key: const ValueKey('backtest-lab-result-basis'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$strategy · ${result.scenario.symbol.toUpperCase()} · '
        '${dateDash(start)} ~ ${end == null ? '\uCD5C\uC2E0' : dateDash(end)}'
        '${shortDigest == null ? '' : ' · 데이터 $shortDigest'}',
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _EquityCurveChart extends StatelessWidget {
  const _EquityCurveChart({required this.result});

  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final equity = result.series.equity;
    if (equity.length < 2) return const SizedBox.shrink();

    final n = equity.length;
    final strategySpots = [
      for (var i = 0; i < n; i++) FlSpot(i.toDouble(), equity[i].equity),
    ];

    // Buy&Hold 실측 곡선. series.equity와 날짜가 1:1 대응하므로 같은 x축
    // 인덱스에 그대로 겹쳐 그릴 수 있다.
    final benchmarkEquity = result.benchmarkEquity;
    final buyHoldSpots = [
      for (var i = 0; i < n && i < benchmarkEquity.length; i++)
        FlSpot(i.toDouble(), benchmarkEquity[i].equity),
    ];

    final ys = [
      ...strategySpots.map((s) => s.y),
      ...buyHoldSpots.map((s) => s.y),
    ];
    final minY = ys.reduce((a, b) => a < b ? a : b);
    final maxY = ys.reduce((a, b) => a > b ? a : b);
    final pad = (maxY - minY).abs() * 0.08 + 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          key: const ValueKey('backtest-lab-equity-chart'),
          height: 200,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: (n - 1).toDouble(),
              minY: minY - pad,
              maxY: maxY + pad,
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                getDrawingHorizontalLine: (value) =>
                    FlLine(color: AppColors.border, strokeWidth: 0.5),
              ),
              titlesData: const FlTitlesData(
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                rightTitles: AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                topTitles: AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
              ),
              borderData: FlBorderData(
                show: true,
                border: const Border(
                  bottom: BorderSide(color: AppColors.border, width: 0.5),
                  left: BorderSide(color: AppColors.border, width: 0.5),
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: strategySpots,
                  isCurved: false,
                  color: AppColors.accentLight,
                  barWidth: 1.5,
                  dotData: const FlDotData(show: false),
                ),
                LineChartBarData(
                  spots: buyHoldSpots,
                  isCurved: false,
                  color: AppColors.info,
                  barWidth: 1.2,
                  dashArray: const [4, 3],
                  dotData: const FlDotData(show: false),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Row(
          children: [
            _LegendDot(color: AppColors.accentLight, label: '전략'),
            SizedBox(width: 14),
            _LegendDot(color: AppColors.info, label: 'Buy & Hold'),
          ],
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
      ],
    );
  }
}

class _DrawdownChart extends StatelessWidget {
  const _DrawdownChart({required this.result});

  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final equity = result.series.equity;
    if (equity.length < 2) return const SizedBox.shrink();

    final n = equity.length;
    var peak = equity.first.equity;
    final spots = <FlSpot>[];
    for (var i = 0; i < n; i++) {
      final e = equity[i].equity;
      if (e > peak) peak = e;
      final dd = peak == 0 ? 0.0 : (e - peak) / peak;
      spots.add(FlSpot(i.toDouble(), dd));
    }
    final minY = spots.map((s) => s.y).reduce((a, b) => a < b ? a : b);

    return SizedBox(
      key: const ValueKey('backtest-lab-drawdown-chart'),
      height: 100,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: (n - 1).toDouble(),
          minY: minY == 0 ? -0.01 : minY * 1.1,
          maxY: 0,
          extraLinesData: minY < 0
              ? ExtraLinesData(
                  horizontalLines: [
                    HorizontalLine(
                      y: minY,
                      color: AppColors.negative.withValues(alpha: 0.7),
                      strokeWidth: 0.8,
                      dashArray: const [4, 3],
                      label: HorizontalLineLabel(
                        show: true,
                        alignment: Alignment.topRight,
                        style: const TextStyle(
                          color: AppColors.negative,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                        labelResolver: (_) =>
                            '최대낙폭 ${(minY * 100).toStringAsFixed(1)}%',
                      ),
                    ),
                  ],
                )
              : const ExtraLinesData(),
          gridData: const FlGridData(show: false),
          titlesData: const FlTitlesData(
            leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
            topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
          ),
          borderData: FlBorderData(
            show: true,
            border: const Border(
              bottom: BorderSide(color: AppColors.border, width: 0.5),
              left: BorderSide(color: AppColors.border, width: 0.5),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: false,
              color: AppColors.negative,
              barWidth: 1,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                color: AppColors.negative.withValues(alpha: 0.16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.result});

  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final s = result.stats;
    final b = result.benchmark;
    final reliability = backtestStatReliability(s);
    final tiles = <Widget>[
      DsMetricTile(
        label: '총수익률',
        value: _pct(s.totalReturnRate),
        accent: metricValueColor(MetricKind.totalReturn, s.totalReturnRate),
      ),
      DsMetricTile(
        label: s.isAnnualized ? 'CAGR' : '기간수익률(<1년)',
        value: _pct(s.cagr),
        accent: metricValueColor(MetricKind.cagr, s.cagr),
      ),
      DsMetricTile(
        label: 'Sharpe',
        value: _num(s.sharpe),
        accent: metricValueColor(MetricKind.sharpe, s.sharpe),
      ),
      DsMetricTile(
        label: 'Sortino',
        value: _num(s.sortino),
        accent: metricValueColor(MetricKind.sortino, s.sortino),
      ),
      DsMetricTile(
        label: s.isAnnualized ? 'Calmar' : '기간수익/MDD(<1년)',
        value: _num(s.calmar),
        accent: metricValueColor(MetricKind.calmar, s.calmar),
      ),
      DsMetricTile(
        label: '최대낙폭',
        value: _pct(-s.maxDrawdownRate),
        accent: metricValueColor(MetricKind.maxDrawdown, s.maxDrawdownRate),
      ),
      DsMetricTile(
        label: '승률',
        value: _pct(s.winRate),
        accent: metricValueColor(MetricKind.winRate, s.winRate),
      ),
      DsMetricTile(
        label: 'Profit Factor',
        value: _num(s.profitFactor),
        accent: metricValueColor(MetricKind.profitFactor, s.profitFactor),
      ),
      DsMetricTile(
        label: '거래 수',
        value: '${s.tradeCount}건',
        accent: AppColors.info,
      ),
      DsMetricTile(
        label: '변동성',
        value: _pct(s.annualVolatility),
        accent: AppColors.info,
      ),
      DsMetricTile(
        label: '노출시간',
        value: _pct(s.exposureTimeRate),
        accent: AppColors.info,
      ),
      DsMetricTile(
        label: '평균보유일',
        value: '${s.avgHoldingDays.toStringAsFixed(1)}일',
        accent: AppColors.info,
      ),
      DsMetricTile(
        label: '최고 트레이드',
        value: _money(s.bestTradePnl),
        accent: AppColors.positive,
      ),
      DsMetricTile(
        label: '최악 트레이드',
        value: _money(s.worstTradePnl),
        accent: AppColors.negative,
      ),
      DsMetricTile(
        label: '기대값',
        value: _money(s.expectancy),
        accent: metricValueColor(MetricKind.expectancy, s.expectancy),
      ),
      DsMetricTile(
        label: 'Kelly',
        value: reliability.kellyUsable
            ? _pct(s.kellyFraction)
            : '표본 부족 (${s.tradeCount}/30)',
        accent: AppColors.info,
      ),
      DsMetricTile(
        label: 'SQN',
        value: reliability.sqnUsable
            ? _num(s.sqn)
            : '표본 부족 (${s.tradeCount}/30)',
        accent: AppColors.info,
      ),
      DsMetricTile(
        label: 'Buy&Hold 총수익',
        value: _pct(b.totalReturnRate),
        accent: AppColors.info,
      ),
      DsMetricTile(
        label: 'Buy&Hold 최대낙폭',
        value: _pct(-b.maxDrawdownRate),
        accent: AppColors.info,
      ),
      if (result.totalWealthStats case final wealth?) ...[
        DsMetricTile(
          label: '출금 포함 총수익률',
          value: _pct(wealth.totalReturnRate),
          accent: wealth.totalReturnRate >= 0
              ? AppColors.positive
              : AppColors.negative,
        ),
        DsMetricTile(
          label: '누적 출금',
          value: _money(result.cumulativeWithdrawals),
          accent: AppColors.info,
        ),
        DsMetricTile(
          label: '추가 입금',
          value: _money(result.cumulativeContributions),
          accent: AppColors.info,
        ),
      ],
    ];
    return Wrap(
      key: const ValueKey('backtest-lab-stats-grid'),
      spacing: 8,
      runSpacing: 8,
      children: [for (final t in tiles) SizedBox(width: 150, child: t)],
    );
  }
}

class _TradesTable extends StatelessWidget {
  const _TradesTable({required this.trades});

  final List<TradeRecord> trades;

  @override
  Widget build(BuildContext context) {
    final rows = trades.reversed.take(50).toList(growable: false);
    if (rows.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          '트레이드 없음',
          style: TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
      );
    }
    return Container(
      key: const ValueKey('backtest-lab-trades-table'),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _TradesHeader(),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, color: AppColors.border),
            _TradeRow(
              key: ValueKey('backtest-lab-trade-row-$i'),
              trade: rows[i],
            ),
          ],
        ],
      ),
    );
  }
}

class _TradesHeader extends StatelessWidget {
  const _TradesHeader();

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: AppColors.textMuted,
      fontSize: 10,
      fontWeight: FontWeight.w700,
    );
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Expanded(flex: 2, child: Text('진입일', style: style)),
          Expanded(flex: 2, child: Text('청산일', style: style)),
          Expanded(
            child: Text('수량', textAlign: TextAlign.right, style: style),
          ),
          Expanded(
            flex: 2,
            child: Text('손익', textAlign: TextAlign.right, style: style),
          ),
          Expanded(
            child: Text('보유일', textAlign: TextAlign.right, style: style),
          ),
          Expanded(
            child: Text('태그', textAlign: TextAlign.right, style: style),
          ),
        ],
      ),
    );
  }
}

class _TradeRow extends StatelessWidget {
  const _TradeRow({super.key, required this.trade});

  final TradeRecord trade;

  @override
  Widget build(BuildContext context) {
    final pnl = trade.pnl;
    final pnlText = pnl == null ? '보유중' : _money(pnl);
    final exitText = trade.exitDate != null
        ? dateDash(trade.exitDate!)
        : trade.scheduledExitDate != null
        ? '예정 ${dateDash(trade.scheduledExitDate!)}'
        : '-';
    final pnlColor = pnl == null
        ? AppColors.textMuted
        : (pnl >= 0 ? AppColors.positive : AppColors.negative);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              dateDash(trade.entryDate),
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              exitText,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11,
              ),
            ),
          ),
          Expanded(
            child: Text(
              '${trade.qty}',
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 11,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              pnlText,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: pnlColor,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              trade.holdingDays == null ? '-' : '${trade.holdingDays}',
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11,
              ),
            ),
          ),
          Expanded(
            child: Text(
              trade.tag,
              textAlign: TextAlign.right,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonteCarloSection extends StatelessWidget {
  const _MonteCarloSection({required this.result});

  final MonteCarloResult result;

  @override
  Widget build(BuildContext context) {
    final t = result.totalReturn;
    final d = result.maxDrawdown;
    return Column(
      key: const ValueKey('backtest-lab-monte-carlo-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '몬테카를로',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          '청산 트레이드의 절대손익을 복원추출한 1차 근사입니다. '
          '자본 규모 변화와 복리에 따른 손익 크기 변화는 재현하지 않습니다.',
          key: ValueKey('backtest-lab-monte-carlo-limit'),
          style: TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SizedBox(
              width: 150,
              child: DsMetricTile(
                label: '수익률 p05',
                value: _pct(t.p05),
                accent: AppColors.negative,
              ),
            ),
            SizedBox(
              width: 150,
              child: DsMetricTile(
                label: '수익률 p50',
                value: _pct(t.p50),
                accent: AppColors.info,
              ),
            ),
            SizedBox(
              width: 150,
              child: DsMetricTile(
                label: '수익률 p95',
                value: _pct(t.p95),
                accent: AppColors.positive,
              ),
            ),
            SizedBox(
              width: 150,
              child: DsMetricTile(
                label: 'MDD p05',
                value: _pct(d.p05),
                accent: AppColors.info,
              ),
            ),
            SizedBox(
              width: 150,
              child: DsMetricTile(
                label: 'MDD p50',
                value: _pct(d.p50),
                accent: AppColors.info,
              ),
            ),
            SizedBox(
              width: 150,
              child: DsMetricTile(
                label: 'MDD p95',
                value: _pct(d.p95),
                accent: AppColors.negative,
              ),
            ),
            SizedBox(
              width: 150,
              child: DsMetricTile(
                label: '손실확률',
                value: _pct(result.lossProbability),
                accent: result.lossProbability > 0.3
                    ? AppColors.negative
                    : AppColors.info,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 실행 기록 목록. 체크박스로 2~3건 선택해 비교할 수 있다.
class _HistoryList extends StatelessWidget {
  const _HistoryList({
    required this.history,
    required this.selectedIds,
    required this.onToggle,
    required this.onDelete,
    required this.onCompare,
  });

  final List<BacktestRunHistoryEntry> history;
  final Set<String> selectedIds;
  final ValueChanged<String> onToggle;
  final ValueChanged<String> onDelete;
  final VoidCallback onCompare;

  @override
  Widget build(BuildContext context) {
    if (history.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          '실행 기록 없음',
          style: TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
      );
    }
    // 같은 configHash를 2건 이상 공유하는 그룹만 감쇠 상태를 파생한다
    // (반복 실행 성과 추이). report-only 표시용.
    final groups = <String, List<BacktestRunHistoryEntry>>{};
    for (final e in history) {
      final hash = e.configHash;
      if (hash != null) groups.putIfAbsent(hash, () => []).add(e);
    }
    final decayByHash = <String, DecayState>{};
    groups.forEach((hash, list) {
      if (list.length < 2) return;
      final state = deriveRunHistoryDecayState([
        for (final e in list)
          RunHistoryDecayPoint(executedAt: e.executedAt, sharpe: e.stats.sharpe),
      ]);
      if (state != null) decayByHash[hash] = state;
    });

    return Column(
      key: const ValueKey('backtest-lab-history-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in history)
          _HistoryRow(
            key: ValueKey('backtest-lab-history-row-${entry.id}'),
            entry: entry,
            selected: selectedIds.contains(entry.id),
            decayState: entry.configHash == null
                ? null
                : decayByHash[entry.configHash],
            onToggle: () => onToggle(entry.id),
            onDelete: () => onDelete(entry.id),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('backtest-lab-history-compare-button'),
          onPressed: selectedIds.length >= 2 ? onCompare : null,
          icon: const Icon(Icons.compare_arrows, size: 16),
          label: Text('비교 (${selectedIds.length}/3)'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.accentLight,
            side: const BorderSide(color: AppColors.border),
          ),
        ),
      ],
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    super.key,
    required this.entry,
    required this.selected,
    required this.decayState,
    required this.onToggle,
    required this.onDelete,
  });

  final BacktestRunHistoryEntry entry;
  final bool selected;

  /// 같은 configHash 그룹(2건 이상)에서 파생한 감쇠 상태. 단일 실행이거나
  /// 기준선이 무의미하면 null(칩 미표시).
  final DecayState? decayState;

  final VoidCallback onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final strategyLabel = _strategyLabel(entry.strategy);
    final period = entry.endDate == null
        ? '${dateDash(entry.startDate)} ~ 최신'
        : '${dateDash(entry.startDate)} ~ ${dateDash(entry.endDate!)}';
    final hash = entry.configHash;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Checkbox(value: selected, onChanged: (_) => onToggle()),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$strategyLabel · ${entry.symbol} · $period',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (decayState != null) ...[
                      const SizedBox(width: 6),
                      _DecayChip(state: decayState!),
                    ],
                  ],
                ),
                Row(
                  children: [
                    Text(
                      '${_dateTime(entry.executedAt)} · 총수익 ${_pct(entry.stats.totalReturnRate)} · MDD ${_pct(-entry.stats.maxDrawdownRate)}',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                    if (hash != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        '#${hash.substring(0, 8)}',
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 11,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            key: ValueKey('backtest-lab-history-delete-${entry.id}'),
            icon: const Icon(Icons.delete_outline, size: 18),
            color: AppColors.textMuted,
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

/// 반복 실행 성과의 감쇠 상태 칩(report-only 표시). 색은 상태 심각도에 따라
/// 초록(활성)→주황(관찰)→진주황(감쇠)→빨강(중지)으로 강해진다.
class _DecayChip extends StatelessWidget {
  const _DecayChip({required this.state});

  final DecayState state;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state) {
      DecayState.active => ('활성', AppColors.statusOk),
      DecayState.monitoring => ('관찰', AppColors.warning),
      DecayState.decayed => ('감쇠', AppColors.indicatorCaution),
      DecayState.disabled => ('중지', AppColors.statusError),
    };
    return Container(
      key: ValueKey('backtest-lab-decay-chip-${state.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// 선택한 2~3건의 파라미터 차이 + 통계를 나란히 보여주는 비교 모달.
/// 파라미터는 모든 선택 건에서 값이 같으면 표시하지 않는다(ADR-0001 — 같은
/// 정보 중복 표시 금지).
class _CompareDialog extends StatelessWidget {
  const _CompareDialog({required this.entries});

  final List<BacktestRunHistoryEntry> entries;

  @override
  Widget build(BuildContext context) {
    final header = ['항목', for (final e in entries) _dateTime(e.executedAt)];
    final diffRows = _buildParamDiffRows(entries);
    return Dialog(
      key: const ValueKey('backtest-lab-compare-dialog'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '시나리오 비교',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                if (diffRows.isNotEmpty) ...[
                  const Text(
                    '파라미터 차이',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _CompareTable(
                    key: const ValueKey('backtest-lab-compare-params-table'),
                    header: header,
                    rows: diffRows,
                  ),
                  const SizedBox(height: 16),
                ],
                const Text(
                  '통계',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                _CompareTable(
                  key: const ValueKey('backtest-lab-compare-stats-table'),
                  header: header,
                  rows: _buildStatsRows(entries),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('닫기'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 비교 표의 셀 한 칸. [color]가 null이면 기본색으로 렌더한다(델타 방향
/// 강조가 필요한 통계 셀만 색을 채운다).
class _CompareCell {
  const _CompareCell(this.text, [this.color]);
  final String text;
  final Color? color;
}

List<List<_CompareCell>> _buildParamDiffRows(
  List<BacktestRunHistoryEntry> entries,
) {
  final rows = <List<_CompareCell>>[];
  void addIfDiffers(String label, List<String> values) {
    if (values.toSet().length > 1) {
      rows.add([_CompareCell(label), for (final v in values) _CompareCell(v)]);
    }
  }

  addIfDiffers('전략', [for (final e in entries) _strategyLabel(e.strategy)]);
  addIfDiffers('심볼', [for (final e in entries) e.symbol]);
  addIfDiffers('시작일', [for (final e in entries) dateDash(e.startDate)]);
  addIfDiffers('종료일', [
    for (final e in entries) e.endDate == null ? '최신' : dateDash(e.endDate!),
  ]);
  addIfDiffers('추가비용(bps)', [
    for (final e in entries) e.slippageBps.toStringAsFixed(1),
  ]);

  final allKeys = <String>{};
  for (final e in entries) {
    allKeys.addAll(e.configSnapshot.keys);
  }
  for (final key in allKeys) {
    addIfDiffers(key, [
      for (final e in entries) '${e.configSnapshot[key] ?? '-'}',
    ]);
  }
  return rows;
}

Map<String, num> _dongpaV2ConfigSnapshot(
  DongpaV2Settings settings,
  DateTime startDate,
) {
  final period = settings.effectiveAt(startDate);
  return {
    'initialCapital': settings.initialCapital,
    'maxHorses': period.maxHorses,
    'safeBuyRate': period.safeBuyRate,
    'safeSellRate': period.safeSellRate,
    'safeHoldDays': period.safeHoldDays,
    'aggressiveBuyRate': period.aggressiveBuyRate,
    'aggressiveSellRate': period.aggressiveSellRate,
    'aggressiveHoldDays': period.aggressiveHoldDays,
    'renewalPeriod': period.renewalPeriod,
    'profitCompoundRate': period.profitCompoundRate,
    'lossCompoundRate': period.lossCompoundRate,
    'monthlyWithdrawalRate': period.monthlyWithdrawalRate,
    'commissionRate': period.commissionRate,
    'secFeeRate': period.secFeeRate,
  };
}

String _strategyLabel(BacktestStrategy strategy) => switch (strategy) {
  BacktestStrategy.dongpa => '동파 V1',
  BacktestStrategy.dongpaV2 => '동파 V2',
  BacktestStrategy.breakout => '돌파',
};

/// 통계 비교 행. 첫 열은 기준선(중립), 이후 열은 기준선 대비 델타를 지표
/// 방향([metricHigherIsBetter])에 맞춰 색으로 강조한다. 방향이 무의미한
/// 지표([kind]=null)는 색을 채우지 않는다.
List<_CompareCell> _statRow(
  List<BacktestRunHistoryEntry> entries,
  String label,
  MetricKind? kind,
  double Function(BacktestRunHistoryEntry) value,
  String Function(double) fmt,
) {
  final baseline = value(entries.first);
  return [
    _CompareCell(label),
    for (var i = 0; i < entries.length; i++)
      _CompareCell(
        fmt(value(entries[i])),
        (i == 0 || kind == null)
            ? null
            : metricSentimentColor(
                metricDeltaSentiment(kind, baseline, value(entries[i])),
              ),
      ),
  ];
}

List<List<_CompareCell>> _buildStatsRows(
  List<BacktestRunHistoryEntry> entries,
) {
  return [
    _statRow(
      entries,
      '총수익률',
      MetricKind.totalReturn,
      (e) => e.stats.totalReturnRate,
      _pct,
    ),
    _statRow(entries, 'CAGR', MetricKind.cagr, (e) => e.stats.cagr, _pct),
    _statRow(entries, 'Sharpe', MetricKind.sharpe, (e) => e.stats.sharpe, _num),
    // 최대낙폭은 크기(양수)로 방향을 판정하고, 표기는 음수로 보여준다.
    _statRow(
      entries,
      '최대낙폭',
      MetricKind.maxDrawdown,
      (e) => e.stats.maxDrawdownRate,
      (v) => _pct(-v),
    ),
    _statRow(
      entries,
      'Profit Factor',
      MetricKind.profitFactor,
      (e) => e.stats.profitFactor,
      _num,
    ),
    _statRow(entries, '승률', MetricKind.winRate, (e) => e.stats.winRate, _pct),
    _statRow(
      entries,
      '거래 수',
      null,
      (e) => e.stats.tradeCount.toDouble(),
      (v) => '${v.toInt()}건',
    ),
    if (entries.any((entry) => entry.totalWealthStats != null))
      _statRow(
        entries,
        '출금 포함 수익률',
        MetricKind.totalReturn,
        (e) => e.totalWealthStats?.totalReturnRate ?? double.nan,
        (v) => v.isNaN ? '-' : _pct(v),
      ),
    if (entries.any((entry) => entry.cumulativeWithdrawals != 0))
      _statRow(
        entries,
        '누적 출금',
        null,
        (e) => e.cumulativeWithdrawals,
        _money,
      ),
  ];
}

class _CompareTable extends StatelessWidget {
  const _CompareTable({super.key, required this.header, required this.rows});

  final List<String> header;
  final List<List<_CompareCell>> rows;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        border: TableBorder.all(color: AppColors.border, width: 0.5),
        columnWidths: {
          0: const FixedColumnWidth(110),
          for (var i = 1; i < header.length; i++)
            i: const FixedColumnWidth(120),
        },
        children: [
          TableRow(
            decoration: const BoxDecoration(color: AppColors.surfaceVariant),
            children: [
              for (final h in header)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Text(
                    h,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          for (final row in rows)
            TableRow(
              children: [
                for (var i = 0; i < row.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Text(
                      row[i].text,
                      style: TextStyle(
                        color:
                            row[i].color ??
                            (i == 0
                                ? AppColors.textPrimary
                                : AppColors.textSecondary),
                        fontSize: 11,
                        fontWeight: i == 0
                            ? FontWeight.w600
                            : FontWeight.normal,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

String _dateTime(DateTime d) =>
    '${dateDash(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// 심볼 입력을 대문자 영문·숫자만 허용하도록 필터링한다.
class _UpperAlnumFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final filtered = newValue.text.toUpperCase().replaceAll(
      RegExp('[^A-Z0-9]'),
      '',
    );
    return TextEditingValue(
      text: filtered,
      selection: TextSelection.collapsed(offset: filtered.length),
    );
  }
}

String _pct(double v) {
  if (!v.isFinite) return v > 0 ? '∞' : '-∞';
  return '${(v * 100).toStringAsFixed(2)}%';
}

String _num(double v) {
  if (!v.isFinite) return v > 0 ? '∞' : '-∞';
  return v.toStringAsFixed(2);
}

String _money(double v) => '\$${v.toStringAsFixed(2)}';
