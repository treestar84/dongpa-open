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
import '../../domain/backtest/backtest_engine_version.dart';
import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_data_contract.dart';
import '../../domain/backtest/backtest_series.dart';
import '../../domain/backtest/backtest_stat_reliability.dart';
import '../../domain/backtest/backtest_stats.dart';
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
import '../widgets/korean_text.dart';
import '../widgets/metric_sentiment.dart';
import '../widgets/money_text.dart' show formatUsd;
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
        subtitle: '단순 보유와 수익·낙폭 비교 · 추가 비용 검증',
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
  String? _historyError;
  CostCalibration? _calibration;
  PreparedBacktestRun? _prepared;
  int _inputRevision = 0;

  List<BacktestRunHistoryEntry> _history = const [];
  final Set<String> _selectedHistoryIds = {};

  @override
  void initState() {
    super.initState();
    _symbolCtrl = TextEditingController(text: 'SOXL');
    _slippageCtrl = TextEditingController(text: '0');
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
      if (mounted) setState(() => _historyError = '기기에서 실행 기록을 불러오지 못했습니다.');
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
      // Prepared configs already include the one-way surcharge.
      engineConfigSnapshot: switch (scenario.strategy) {
        BacktestStrategy.dongpa => dongpaBaseConfig!.toJson(),
        BacktestStrategy.dongpaV2 => dongpaV2Settings!.toJson(),
        BacktestStrategy.breakout => breakoutBaseConfig!.toJson(),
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
      if (mounted) {
        setState(() {
          _history = updated;
          _historyError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _historyError = '계산은 끝났지만 이 기기에 실행 기록을 저장하지 못했습니다.');
      }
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
    try {
      final updated = await store.delete(id);
      if (!mounted) return;
      setState(() {
        _history = updated;
        _selectedHistoryIds.remove(id);
        _historyError = null;
      });
    } catch (_) {
      if (mounted) setState(() => _historyError = '실행 기록을 삭제하지 못했습니다.');
    }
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
    _symbolCtrl.dispose();
    _slippageCtrl.dispose();
    super.dispose();
  }

  void _invalidatePrepared({bool clearCostSource = false}) {
    ref.read(backtestLabResultProvider.notifier).state = null;
    setState(() {
      _inputRevision++;
      _prepared = null;
      _message = null;
      if (clearCostSource) _calibration = null;
    });
  }

  String get _symbol => _symbolCtrl.text.trim().toUpperCase();

  BacktestScenario _buildScenario() {
    final symbol = _symbol;
    if (!validBacktestSymbol(symbol)) {
      throw const FormatException('종목 기호를 확인하세요. 예) SOXL 또는 BRK-B');
    }
    final text = _slippageCtrl.text.trim();
    final extraCost = double.tryParse(text);
    if (extraCost == null ||
        !RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$').hasMatch(text) ||
        !extraCost.isFinite ||
        extraCost > 1000) {
      throw const FormatException('편도 추가 비용은 0~1,000bp 사이의 숫자로 입력하세요.');
    }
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
      calibration: _calibration,
    );
  }

  Future<void> _applyCalibratedCost() async {
    if (_calibratingCost || _running || _symbol != 'SOXL') return;
    final revision = _inputRevision;
    setState(() {
      _calibratingCost = true;
      _message = null;
    });
    try {
      final recommendation = await ref.read(
        executionCostRecommendationProvider(_symbol).future,
      );
      if (!mounted || revision != _inputRevision) return;
      if (recommendation == null) {
        setState(() {
          _message = '실전 계좌의 매수·매도 완전 체결이 각각 10건 이상 필요합니다.';
        });
        return;
      }
      _slippageCtrl.text = recommendation.recommendedPerSideBps.toStringAsFixed(
        1,
      );
      _calibration = (
        buys: recommendation.buySamples,
        sells: recommendation.sellSamples,
        buyP75: recommendation.buyP75Bps,
        sellP75: recommendation.sellP75Bps,
        atUtc: recommendation.calculatedAtUtc,
      );
      _invalidatePrepared();
    } catch (_) {
      if (mounted && revision == _inputRevision) {
        setState(() => _message = '비용을 조회할 수 없습니다. 체결 기록을 확인하세요.');
      }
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
    if (mounted && picked != null) {
      _startDate = picked;
      _invalidatePrepared();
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
    if (mounted && picked != null) {
      _endDate = picked;
      _invalidatePrepared();
    }
  }

  /// 1차 클릭은 불변 입력을 준비하고, 2차 클릭만 그 입력을 실행한다.
  /// 준비 뒤에는 네트워크/캐시를 재조회하지 않으므로 화면에 표시한 범위와
  /// 실제 엔진 입력이 달라질 수 없다.
  Future<void> _prepareOrExecute() async {
    if (_running || _calibratingCost) return;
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
        final config = ref.read(dongpaEffectiveConfigProvider.future);
        final breakout = ref.read(breakoutConfigProvider.future);
        final prices = ref.read(dongpaPriceDataProvider.future);
        final v2 = scenario.strategy == BacktestStrategy.dongpaV2
            ? ref.read(dongpaV2SettingsProvider.future)
            : Future<DongpaV2Settings?>.value();
        final (
          dongpaBaseConfig,
          breakoutBaseConfig,
          dongpaPriceData,
          dongpaV2BaseSettings,
        ) = await (
          config,
          breakout,
          prices,
          v2,
        ).wait;
        if (!mounted) return;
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
      if (!mounted) return;
      await _recordPreparedHistory(prepared, result);
      if (mounted) HapticFeedback.mediumImpact();
    } on FormatException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } on StateError catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = '백테스트를 완료하지 못했습니다. 종목·기간·시세 연결을 확인하고 다시 시도하세요.',
        );
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(backtestLabResultProvider);
    final prepared = _prepared;
    final blocked = prepared != null && !prepared.canExecute;
    final stale =
        prepared != null &&
        prepared.coverage.issues.any(
          (i) =>
              i.code == 'LATEST_SESSION_NOT_COVERED' ||
              i.code == 'END_NOT_COVERED',
        );
    final ready = prepared != null && !blocked;
    final calibration = _calibration;

    return Column(
      key: const ValueKey('backtest-lab-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const KoreanText(
          '과거 종가로 모의 계산합니다. 주문이나 운용 설정은 변경되지 않습니다.',
          style: _note,
        ),
        const SizedBox(height: 8),
        DsSegmentedTabs(
          items: const ['동파 V1', '동파 V2', '돌파'],
          selectedIndex: _strategyIndex,
          onChanged: (i) {
            if (_running || _strategyIndex == i) return;
            if (i == 1) _symbolCtrl.text = 'SOXL';
            _strategyIndex = i;
            _invalidatePrepared(clearCostSource: true);
          },
        ),
        const SizedBox(height: 16),
        _FieldPair(
          first: TextField(
            key: const ValueKey('backtest-lab-symbol-field'),
            controller: _symbolCtrl,
            enabled: !_running,
            readOnly: _strategyIndex == 1,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            onChanged: (_) => _invalidatePrepared(clearCostSource: true),
            decoration: InputDecoration(
              labelText: _strategyIndex == 1 ? '종목 · 고정' : '미국 종목',
            ),
          ),
          second: TextField(
            key: const ValueKey('backtest-lab-slippage-field'),
            controller: _slippageCtrl,
            enabled: !_running,
            onChanged: (_) => _invalidatePrepared(clearCostSource: true),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '편도 추가 비용',
              suffixText: 'bp',
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text('10bp는 매수와 매도 때마다 수수료에 0.10%p를 더합니다.', style: _note),
        if (_symbol == 'SOXL')
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('backtest-lab-calibrate-cost-button'),
              onPressed: _calibratingCost || _running
                  ? null
                  : _applyCalibratedCost,
              icon: const Icon(Icons.tune, size: 18),
              label: Text(_calibratingCost ? '실체결 표본 확인 중…' : '실체결 비용 적용'),
            ),
          ),
        if (calibration != null)
          Text(
            '매수 ${calibration.buys}건 · 매도 ${calibration.sells}건의 종가 대비 불리한 비용 중 양쪽 75백분위의 큰 값을 적용했습니다.',
            style: _note,
          ),
        const SizedBox(height: 8),
        _FieldPair(
          first: _DateField(
            key: const ValueKey('backtest-lab-start-date-button'),
            label: '시작',
            value: dateDash(_startDate),
            onTap: _running ? null : _pickStartDate,
          ),
          second: _DateField(
            key: const ValueKey('backtest-lab-end-date-button'),
            label: '종료',
            value: _endDate == null ? '최신' : dateDash(_endDate!),
            onTap: _running ? null : _pickEndDate,
          ),
        ),
        if (_endDate != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const ValueKey('backtest-lab-latest'),
              onPressed: _running
                  ? null
                  : () {
                      _endDate = null;
                      _invalidatePrepared();
                    },
              child: const Text('최신 마감일까지'),
            ),
          ),
        if (prepared != null && result == null) ...[
          const SizedBox(height: 12),
          _PreflightPanel(coverage: prepared.coverage),
          if (stale && !prepared.coverage.effectiveEnd.isBefore(_startDate))
            TextButton(
              key: const ValueKey('backtest-lab-use-available-end'),
              onPressed: _running
                  ? null
                  : () {
                      _endDate = prepared.coverage.effectiveEnd;
                      _invalidatePrepared();
                    },
              child: Text('${dateDash(prepared.coverage.effectiveEnd)}까지로 변경'),
            ),
        ],
        const SizedBox(height: 12),
        if (_running)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (prepared != null && result != null)
          OutlinedButton.icon(
            onPressed: () => _invalidatePrepared(),
            icon: const Icon(Icons.restart_alt),
            label: const Text('범위 다시 점검하기'),
          )
        else
          FilledButton.icon(
            key: const ValueKey('backtest-lab-run-button'),
            onPressed: _calibratingCost
                ? null
                : () {
                    if (blocked) {
                      ref.invalidate(dongpaPriceDataProvider);
                      _invalidatePrepared();
                    }
                    _prepareOrExecute();
                  },
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
              backgroundColor: AppColors.accentLight,
              foregroundColor: AppColors.background,
            ),
            icon: Icon(
              ready ? Icons.play_arrow_rounded : Icons.fact_check_outlined,
              size: 20,
            ),
            label: Text(
              ready
                  ? '백테스트 실행'
                  : blocked
                  ? '시세 다시 점검'
                  : '데이터 범위 점검',
            ),
          ),
        if (_message != null || _historyError != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              _message ?? _historyError!,
              key: const ValueKey('backtest-lab-error-message'),
              style: _note.copyWith(color: AppColors.indicatorDanger),
            ),
          ),
        ],
        if (result != null) ...[
          const SizedBox(height: 16),
          if (prepared == null)
            const Text('이전 실행 결과 · 현재 입력과 다를 수 있습니다.', style: _note),
          _ResultBasisBanner(result: result),
          if (prepared != null && identical(result.scenario, prepared.scenario))
            _CostCheck(
              key: ObjectKey(result),
              prepared: prepared,
              result: result,
            ),
          const SizedBox(height: 8),
          const Text(
            'USD 일봉 종가 기준입니다. 전략은 설정 수수료와 SEC 수수료, 편도 추가 비용을 반영합니다. '
            '단순 보유는 첫 종가에 매수하고 거래 비용을 빼지 않습니다. 배당·세금·환율 변동은 제외합니다.',
            key: ValueKey('backtest-lab-calculation-basis'),
            style: _note,
          ),
          const SizedBox(height: 12),
          _PerformanceCharts(result: result),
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

const _note = TextStyle(
  color: AppColors.textSecondary,
  fontSize: 13,
  height: 1.45,
);

class _FieldPair extends StatelessWidget {
  const _FieldPair({required this.first, required this.second});
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      if (bounds.maxWidth < 283 * scale) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 12), second],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 10),
          Expanded(child: second),
        ],
      );
    },
  );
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
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: _note),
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

/// Keep a date, a quantity and its unit together when text is enlarged.
class _FactLine extends StatelessWidget {
  const _FactLine(this.items, {this.style = _note});
  final List<String> items;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 2,
    children: [for (final item in items) Text(item, style: style)],
  );
}

class _PreflightPanel extends StatelessWidget {
  const _PreflightPanel({required this.coverage});

  final BacktestDataCoverage coverage;

  @override
  Widget build(BuildContext context) {
    final issues = coverage.issues;
    final hasBlocking = !coverage.canExecute;
    final color = hasBlocking
        ? AppColors.indicatorDanger
        : AppColors.seriesPrimary;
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
        style: _note,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hasBlocking ? '실행 보류 · 시세 확인 필요' : '데이터 범위 점검 완료',
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            _FactLine(
              [
                '실제 ${dateDash(coverage.effectiveStart)}',
                '~ ${dateDash(coverage.effectiveEnd)}',
              ],
              style: _note.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            _FactLine([
              '계산 ${coverage.resultBarCount}거래일',
              '준비 ${coverage.warmupBarCount}거래일',
            ]),
            if (coverage.requestedStart != coverage.effectiveStart ||
                coverage.requestedEnd != coverage.effectiveEnd)
              _FactLine([
                '요청 ${dateDash(coverage.requestedStart)}',
                '~ $requestEnd',
              ]),
            if (issues.isNotEmpty) ...[
              const SizedBox(height: 4),
              for (final issue in issues)
                Text(
                  '${issue.isBlocking ? '차단' : '경고'} · ${issue.message}',
                  style: TextStyle(
                    color: issue.isBlocking
                        ? AppColors.indicatorDanger
                        : AppColors.focusAmber,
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
    final stats = result.stats;
    final hold = result.benchmark;
    final compare = result.hasAlignedBenchmark;
    final start = coverage?.effectiveStart ?? result.scenario.startDate;
    final end =
        coverage?.effectiveEnd ??
        result.performanceSeries.equity.lastOrNull?.date;
    final cost = result.costModel;
    final open = result.series.trades.where((t) => t.exitDate == null).length;
    final limits = switch (backtestStatReliability(stats).overall) {
      SampleStatus.insufficient => '청산 10건 미만 · 승률과 평균손익을 일반화하기 어렵습니다.',
      SampleStatus.preliminary => '청산 30건 미만 · 거래 통계는 예비 결과입니다.',
      SampleStatus.analyzable => null,
    };
    return Container(
      key: const ValueKey('backtest-lab-result-basis'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${_strategyLabel(result.scenario.strategy)} · ${result.scenario.symbol.toUpperCase()}',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          _FactLine([
            dateDash(start),
            '~ ${end == null ? '종료일 미확인' : dateDash(end)}',
            if (coverage != null) '${coverage.resultBarCount}거래일',
          ]),
          const SizedBox(height: 14),
          _FieldPair(
            first: _Headline(
              label: '기간 수익률',
              value: _pct(stats.totalReturnRate),
              baseline: compare ? _pct(hold.totalReturnRate) : null,
              difference: _points(stats.totalReturnRate - hold.totalReturnRate),
            ),
            second: _Headline(
              label: '최대 낙폭',
              value: _pct(-stats.maxDrawdownRate),
              baseline: compare ? _pct(-hold.maxDrawdownRate) : null,
              difference: _depthDelta(
                stats.maxDrawdownRate,
                hold.maxDrawdownRate,
              ),
            ),
          ),
          if (!compare)
            const Text(
              '비교 기준일 또는 초기자본이 달라 단순 보유 대비 수치는 제외했습니다.',
              key: ValueKey('backtest-lab-benchmark-unavailable'),
              style: _note,
            ),
          const Divider(height: 22, color: AppColors.border),
          _FactLine([
            '청산 ${stats.tradeCount}건',
            '미청산 $open건',
            '보유일 비중 ${_pct(stats.exposureTimeRate)}',
          ]),
          if (stats.cashBlockedBuys > 0)
            KoreanText(
              '가용 현금·분할 한도 부족으로 매수 ${stats.cashBlockedBuys}건 제외',
              key: const ValueKey('backtest-lab-cash-blocked'),
              style: _note.copyWith(color: AppColors.focusAmber),
            ),
          if (limits != null)
            KoreanText(
              limits,
              style: _note.copyWith(color: AppColors.focusAmber),
            ),
          if (coverage != null)
            for (final warning in coverage.issues)
              Text(
                warning.message,
                style: _note.copyWith(color: AppColors.focusAmber),
              ),
          if (result.series.cashFlows.isNotEmpty)
            const Text('입출금을 제외한 시간가중수익률로 수익과 낙폭을 계산했습니다.', style: _note),
          if (cost != null)
            _FactLine([
              '편도 추가 ${_bp(cost.extraCostPerSideBps)}bp${cost.valueSource == 'fillsP75' ? ' · 실체결 보정' : ''}',
              '시작 수수료 합계 ${_bp(cost.effectiveCommissionRate * 10000)}bp',
            ]),
          if (provenance != null)
            _FactLine([
              provenance.engineVersion.replaceFirst('backtest-engine-', '엔진 '),
              '데이터 ${_dataId(provenance)}',
            ]),
        ],
      ),
    );
  }
}

String _points(double rate) {
  final rounded = (rate * 100).toStringAsFixed(2);
  return double.parse(rounded) == 0
      ? '0.00%p'
      : '${rate > 0 ? '+' : ''}$rounded%p';
}

String _depthDelta(double depth, double benchmark) {
  final delta = ((depth - benchmark).abs() * 100).toStringAsFixed(2);
  return double.parse(delta) == 0
      ? '같은 낙폭'
      : '$delta%p ${depth < benchmark ? '작음' : '큼'}';
}

String _bp(double bps) =>
    bps.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

class _Headline extends StatelessWidget {
  const _Headline({
    required this.label,
    required this.value,
    required this.baseline,
    required this.difference,
  });
  final String label, value, difference;
  final String? baseline;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: _note),
      Text(
        value,
        style: const TextStyle(
          color: AppColors.seriesPrimary,
          fontSize: 23,
          fontFeatures: [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w800,
        ),
      ),
      if (baseline != null) ...[
        Text(
          '단순 보유 $baseline',
          style: _note.copyWith(color: AppColors.seriesBenchmark),
        ),
        Text(
          '보유 대비 $difference',
          style: _note.copyWith(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ],
  );
}

/// This calculation is local to the displayed result. Editing inputs or
/// replacing the result disposes the pending comparison.
class _CostCheck extends ConsumerStatefulWidget {
  const _CostCheck({super.key, required this.prepared, required this.result});
  final PreparedBacktestRun prepared;
  final BacktestRunResult result;

  @override
  ConsumerState<_CostCheck> createState() => _CostCheckState();
}

class _CostCheckState extends ConsumerState<_CostCheck> {
  bool _running = false;
  bool _failed = false;
  BacktestStats? _stress;

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _failed = false;
    });
    try {
      final stats = await ref
          .read(backtestLabRunnerProvider)
          .stressCosts(widget.prepared);
      if (mounted) setState(() => _stress = stats);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.prepared.costModel.extraCostPerSideBps + costStressBps;
    if (total > 1000) return const SizedBox.shrink();
    final stats = _stress;
    if (stats != null) {
      final diff = _points(
        stats.totalReturnRate - widget.result.stats.totalReturnRate,
      );
      final skipped = stats.cashBlockedBuys == 0
          ? ''
          : '\n가용 현금·분할 한도 부족으로 매수 ${stats.cashBlockedBuys}건 제외';
      return Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: KoreanText(
            '편도 추가 비용을 ${_bp(total)}bp로 높이면\n'
            '수익률 ${_pct(stats.totalReturnRate)} ($diff) · 최대 낙폭 ${_pct(-stats.maxDrawdownRate)} · 청산 ${stats.tradeCount}건$skipped',
            key: const ValueKey('backtest-lab-stress-result'),
            style: _note.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      key: const ValueKey('backtest-lab-stress-button'),
      onPressed: _running ? null : _run,
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
      icon: const Icon(Icons.compare_arrows_rounded),
      label: Text(
        _running
            ? '비용 비교 중…'
            : _failed
            ? '비교 재시도'
            : '편도 +${_bp(costStressBps)}bp 비교',
      ),
    );
  }
}

double _axisStep(double target) {
  final base = math.pow(10, (math.log(target) / math.ln10).floor()).toDouble();
  return [1, 2, 5, 10]
      .map((n) => base * n)
      .firstWhere((step) => step >= target, orElse: () => base * 10);
}

class _PerformanceCharts extends StatelessWidget {
  const _PerformanceCharts({required this.result});
  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final points = result.performanceSeries.equity;
    if (points.length < 2 || points.first.equity <= 0) {
      return const SizedBox.shrink();
    }
    final base = points.first.equity;
    final aligned = result.hasAlignedBenchmark;
    final strategy = <FlSpot>[];
    final hold = <FlSpot>[];
    final losses = <FlSpot>[];
    var peak = base;
    for (final (i, point) in points.indexed) {
      final x = i.toDouble();
      strategy.add(FlSpot(x, point.equity / base - 1));
      if (aligned) {
        hold.add(FlSpot(x, result.benchmarkEquity[i].equity / base - 1));
      }
      peak = math.max(peak, point.equity);
      losses.add(FlSpot(x, point.equity / peak - 1));
    }
    final drawdown = summarizeDrawdown(points);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('누적 수익률', style: _sectionHeading),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            Text('━ 전략', style: _note.copyWith(color: AppColors.seriesPrimary)),
            if (aligned)
              Text(
                '┄ 단순 보유',
                style: _note.copyWith(color: AppColors.seriesBenchmark),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _plot(context, points, strategy, comparison: hold),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Text('기준 ${dateDash(points.first.date)}', style: _note),
            Text(dateDash(points.last.date), style: _note),
          ],
        ),
        const SizedBox(height: 16),
        const Text('고점 대비 낙폭', style: _sectionHeading),
        if (drawdown.trough != null) ...[
          _FactLine([
            '고점 ${dateDash(drawdown.peak!)}',
            '저점 ${dateDash(drawdown.trough!)}',
          ]),
          KoreanText(
            drawdown.recovered == null
                ? '종료일까지 위 고점 미회복'
                : '${dateDash(drawdown.recovered!)}에 위 고점 회복',
            style: _note,
          ),
          _FactLine([
            '최장 미회복 ${drawdown.longestUnderwater}거래일',
            if (drawdown.stillUnderwater > 0)
              '종료 시점 ${drawdown.stillUnderwater}거래일째',
          ]),
        ] else
          const Text('이 구간에는 종가 기준 낙폭이 없습니다.', style: _note),
        const SizedBox(height: 10),
        _plot(context, points, losses, drawdown: true),
      ],
    );
  }

  Widget _plot(
    BuildContext context,
    List<EquityPoint> points,
    List<FlSpot> series, {
    List<FlSpot> comparison = const [],
    bool drawdown = false,
  }) {
    final values = series.followedBy(comparison).map((e) => e.y);
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final pad = math.max((high - low) * .08, .005);
    final range = high - low + (drawdown ? pad : 2 * pad);
    final interval = _axisStep(range / (drawdown ? 3 : 4));
    final color = drawdown ? AppColors.marketDown : AppColors.seriesPrimary;
    final scale = MediaQuery.textScalerOf(context).scale(12);
    const hidden = AxisTitles(sideTitles: SideTitles(showTitles: false));
    return Semantics(
      label: drawdown
          ? '가장 깊은 낙폭 ${_pct(low)}'
          : '기간 종료 시 전략 수익률 ${_pct(series.last.y)}',
      child: SizedBox(
        key: ValueKey(
          drawdown
              ? 'backtest-lab-drawdown-chart'
              : 'backtest-lab-equity-chart',
        ),
        height: drawdown ? 114 : 180,
        child: LineChart(
          LineChartData(
            minX: 0,
            maxX: series.last.x,
            minY: low - pad,
            maxY: drawdown ? 0 : high + pad,
            borderData: FlBorderData(show: false),
            gridData: FlGridData(
              drawVerticalLine: false,
              horizontalInterval: interval,
              getDrawingHorizontalLine: (value) => FlLine(
                color: value == 0 ? AppColors.textMuted : AppColors.border,
                strokeWidth: value == 0 ? 1 : .6,
              ),
            ),
            titlesData: FlTitlesData(
              bottomTitles: hidden,
              topTitles: hidden,
              rightTitles: hidden,
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: interval,
                  minIncluded: false,
                  maxIncluded: drawdown,
                  reservedSize: scale * 4.25,
                  getTitlesWidget: (v, info) => Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${(v * 100).toStringAsFixed(info.appliedInterval < .01 ? 1 : 0)}%',
                      maxLines: 1,
                      style: _note.copyWith(fontSize: 12),
                    ),
                  ),
                ),
              ),
            ),
            lineTouchData: LineTouchData(
              touchSpotThreshold: double.infinity,
              touchTooltipData: LineTouchTooltipData(
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                getTooltipColor: (_) => AppColors.surfaceVariant,
                getTooltipItems: (spots) => [
                  for (final (index, spot) in spots.indexed)
                    LineTooltipItem(
                      '${index == 0 ? '${dateDash(points[spot.spotIndex].date)}\n' : ''}'
                      '${drawdown
                          ? '낙폭'
                          : spot.barIndex == 0
                          ? '전략'
                          : '단순 보유'} ${_pct(spot.y)}',
                      TextStyle(
                        color: spot.barIndex == 0
                            ? color
                            : AppColors.seriesBenchmark,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                ],
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: series,
                color: color,
                barWidth: 2,
                dotData: const FlDotData(show: false),
                aboveBarData: BarAreaData(
                  show: drawdown,
                  color: color.withValues(alpha: .12),
                ),
              ),
              if (comparison.isNotEmpty)
                LineChartBarData(
                  spots: comparison,
                  color: AppColors.seriesBenchmark,
                  barWidth: 1.6,
                  dashArray: const [5, 3],
                  dotData: const FlDotData(show: false),
                ),
            ],
          ),
          duration: Duration.zero,
        ),
      ),
    );
  }
}

const _sectionHeading = TextStyle(
  color: AppColors.textPrimary,
  fontSize: 15,
  fontWeight: FontWeight.w700,
);

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.result});

  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final s = result.stats;
    final reliability = backtestStatReliability(s);
    final account = result.series.equity;
    final closed = s.tradeCount > 0;
    final rows = <(String, String)>[
      if (account.isNotEmpty) ...[
        ('초기자본', formatUsd(account.first.equity)),
        ('종료 평가액', formatUsd(account.last.equity)),
        if (result.series.cashFlows.isNotEmpty) ...[
          ('추가 입금', formatUsd(result.cumulativeContributions)),
          ('누적 출금', formatUsd(result.cumulativeWithdrawals)),
        ],
        (
          '입출금 제외 손익',
          formatUsd(
            account.last.equity -
                account.first.equity +
                result.cumulativeWithdrawals -
                result.cumulativeContributions,
          ),
        ),
      ],
      if (s.isAnnualized) ('연복리 수익률', _pct(s.cagr)),
      ('연 변동성', _pct(s.annualVolatility)),
      ('샤프 비율', s.annualVolatility > 0 ? _num(s.sharpe) : '변동 없음'),
      ('소르티노 비율', s.maxDrawdownRate > 0 ? _num(s.sortino) : '하락 없음'),
      if (s.isAnnualized && s.maxDrawdownRate > 0) ('칼마 비율', _num(s.calmar)),
      if (closed) ...[
        ('청산 승률', _pct(s.winRate)),
        ('총이익 / 총손실', s.lossCount == 0 ? '손실 없음' : _num(s.profitFactor)),
        ('평균 보유 기간', '${s.avgHoldingDays.toStringAsFixed(1)}일'),
        ('거래당 평균손익', formatUsd(s.expectancy)),
        ('최고 거래손익', formatUsd(s.bestTradePnl)),
        ('최저 거래손익', formatUsd(s.worstTradePnl)),
        ('최대 연속 손실', '${s.maxConsecutiveLosses}건'),
        (
          'SQN',
          reliability.sqnUsable
              ? _num(s.sqn)
              : s.tradeCount < 30
              ? '청산 30건 미만'
              : '산출 제외',
        ),
        (
          '켈리 비율',
          reliability.kellyUsable
              ? _pct(s.kellyFraction)
              : s.tradeCount < 30
              ? '청산 30건 미만'
              : '승·패 각 5건 필요',
        ),
      ],
    ];
    return Column(
      key: const ValueKey('backtest-lab-stats-grid'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('자산과 거래 통계', style: _sectionHeading),
        const SizedBox(height: 10),
        _MetricList(rows: rows),
        const SizedBox(height: 8),
        Text(
          closed
              ? '평가액은 보유분을 포함합니다. 거래 통계는 청산분 기준이며 켈리 비율은 투자 비중 제안이 아닙니다.'
              : '아직 청산한 거래가 없어 승률과 거래당 손익을 계산하지 않았습니다.',
          style: _note,
        ),
      ],
    );
  }
}

class _MetricList extends StatelessWidget {
  const _MetricList({required this.rows});
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final columns = ((bounds.maxWidth + 12) / (145 * scale)).floor().clamp(
        1,
        4,
      );
      final width = (bounds.maxWidth - (columns - 1) * 12) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final (label, value) in rows)
            SizedBox(
              width: width,
              child: Semantics(
                container: true,
                label: '$label $value',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: _note),
                    Text(
                      value,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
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

class _TradeRow extends StatelessWidget {
  const _TradeRow({super.key, required this.trade});

  final TradeRecord trade;

  @override
  Widget build(BuildContext context) {
    final pnl = trade.pnl;
    final exit = trade.exitDate != null
        ? '청산 ${dateDash(trade.exitDate!)}'
        : trade.scheduledExitDate != null
        ? '청산 예정 ${dateDash(trade.scheduledExitDate!)}'
        : '미청산';
    final tag = switch (trade.tag) {
      'SF' => '안전',
      'AG' => '공격',
      'breakout' => '돌파',
      _ => trade.tag,
    };
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text('$tag · ${trade.qty}주', style: _sectionHeading),
              Text(
                pnl == null ? '보유중' : formatUsd(pnl),
                style: _sectionHeading.copyWith(
                  color: pnl == null || pnl == 0
                      ? AppColors.textPrimary
                      : (pnl > 0 ? AppColors.positive : AppColors.negative),
                ),
              ),
            ],
          ),
          Text(
            '진입 ${dateDash(trade.entryDate)} · ${formatUsd(trade.entryPrice)}',
            style: _note,
          ),
          Text(
            '$exit${trade.exitPrice == null ? '' : ' · ${formatUsd(trade.exitPrice!)}'}'
            '${trade.holdingDays == null ? '' : ' · ${trade.holdingDays}일 보유'}',
            style: _note,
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
        const Text('몬테카를로 · 청산 손익 재표본', style: _sectionHeading),
        const SizedBox(height: 6),
        Text(
          '청산 ${result.tradeCount}건의 달러 손익을 중복 허용해 ${result.pathCount}회 다시 뽑았습니다. '
          '거래 순서·복리·미청산 손실이 반영되지 않아 실제 손실 가능성과 다를 수 있습니다.',
          key: const ValueKey('backtest-lab-monte-carlo-limit'),
          style: _note,
        ),
        const SizedBox(height: 10),
        _MetricList(
          rows: [
            ('손실 경로 비율', _pct(result.lossProbability)),
            ('중앙 수익률', _pct(t.p50)),
            ('수익률 하위 5%', _pct(t.p05)),
            ('수익률 상위 5%', _pct(t.p95)),
            ('중앙 최대 낙폭', _pct(-d.p50)),
            ('큰 낙폭 쪽 5%', _pct(-d.p95)),
            ('작은 낙폭 쪽 5%', _pct(-d.p05)),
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
    String? groupKey(BacktestRunHistoryEntry entry) => entry.configHash == null
        ? null
        : '${entry.strategy.name}/${entry.provenance?.engineVersion}/${entry.configHash}';
    final groups = <String, List<BacktestRunHistoryEntry>>{};
    for (final e in history) {
      final hash = groupKey(e);
      if (hash != null) groups.putIfAbsent(hash, () => []).add(e);
    }
    final decayByHash = <String, DecayState>{};
    groups.forEach((hash, list) {
      if (list.length < 2) return;
      final state = deriveRunHistoryDecayState([
        for (final e in list)
          RunHistoryDecayPoint(
            executedAt: e.executedAt,
            sharpe: e.stats.sharpe,
          ),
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
            decayState: decayByHash[groupKey(entry)],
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
    final start = entry.coverage?.effectiveStart ?? entry.startDate;
    final end = entry.coverage?.effectiveEnd ?? entry.endDate;
    final hash = entry.configHash;
    final title = '$strategyLabel · ${entry.symbol}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            semanticLabel: '$title ${_dateTime(entry.executedAt)} 비교 선택',
            value: selected,
            onChanged: (_) => onToggle(),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: _note.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                _FactLine([
                  dateDash(start),
                  end == null ? '~ 종료 미확인' : '~ ${dateDash(end)}',
                ]),
                _FactLine([
                  '수익 ${_pct(entry.stats.totalReturnRate)}',
                  '낙폭 ${_pct(-entry.stats.maxDrawdownRate)}',
                ]),
                _FactLine([
                  '실행 ${_dateTime(entry.executedAt)}',
                  if (hash != null)
                    '#${hash.substring(0, math.min(8, hash.length))}',
                ]),
                if (decayState != null) _DecayChip(state: decayState!),
              ],
            ),
          ),
          IconButton(
            key: ValueKey('backtest-lab-history-delete-${entry.id}'),
            tooltip: '실행 기록 삭제',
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
String _dataId(BacktestDataProvenance? provenance) {
  final hash = provenance?.marketDataSha256 ?? '';
  return hash.isEmpty ? '미확인' : hash.substring(0, math.min(10, hash.length));
}

// Only compare performance across the same inputs. A requested end of
// "latest" can represent different sessions in different runs.
bool _canCompare(List<BacktestRunHistoryEntry> entries) {
  final first = entries.first;
  return entries.every((entry) {
    final provenance = entry.provenance;
    final range = entry.coverage;
    return !entry.isLegacy &&
        entry.symbol == first.symbol &&
        entry.strategy == first.strategy &&
        range != null &&
        range.effectiveStart == first.coverage?.effectiveStart &&
        range.effectiveEnd == first.coverage?.effectiveEnd &&
        range.baselineDate == first.coverage?.baselineDate &&
        provenance != null &&
        provenance.engineVersion.isNotEmpty &&
        provenance.engineVersion == first.provenance?.engineVersion &&
        provenance.marketDataSha256.isNotEmpty &&
        provenance.marketDataSha256 == first.provenance?.marketDataSha256;
  });
}

class _CompareDialog extends StatelessWidget {
  const _CompareDialog({required this.entries});

  final List<BacktestRunHistoryEntry> entries;

  @override
  Widget build(BuildContext context) {
    final comparable = _canCompare(entries);
    final header = ['항목', for (final e in entries) _dateTime(e.executedAt)];
    final diffRows = _buildParamDiffRows(entries);
    return Dialog(
      key: const ValueKey('backtest-lab-compare-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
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
                if (!comparable)
                  KoreanText(
                    '전략·종목·실제 기간·시세·엔진이 다르거나 확인되지 않아 우열을 표시하지 않습니다.',
                    key: const ValueKey('backtest-lab-comparison-warning'),
                    style: _note.copyWith(color: AppColors.focusAmber),
                  )
                else
                  const KoreanText(
                    '같은 시세와 기간입니다. 첫 번째 기록을 기준으로 차이를 표시합니다.',
                    style: _note,
                  ),
                const SizedBox(height: 4),
                const KoreanText('표를 좌우로 밀어 각 기록을 확인하세요.', style: _note),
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
  addIfDiffers('실제 시작', [
    for (final e in entries)
      e.coverage == null ? '미확인' : dateDash(e.coverage!.effectiveStart),
  ]);
  addIfDiffers('실제 종료', [
    for (final e in entries)
      e.coverage == null ? '미확인' : dateDash(e.coverage!.effectiveEnd),
  ]);
  addIfDiffers('기준일', [
    for (final e in entries)
      e.coverage == null ? '미확인' : dateDash(e.coverage!.baselineDate),
  ]);
  addIfDiffers('엔진', [
    for (final e in entries) e.provenance?.engineVersion ?? '미확인',
  ]);
  addIfDiffers('시세 식별자', [for (final e in entries) _dataId(e.provenance)]);
  addIfDiffers('편도 추가(bp)', [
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
  final compare = kind != null && _canCompare(entries);
  return [
    _CompareCell(label),
    for (var i = 0; i < entries.length; i++)
      _CompareCell(
        value(entries[i]).isFinite ? fmt(value(entries[i])) : '산출 제외',
        (i == 0 ||
                !compare ||
                !baseline.isFinite ||
                !value(entries[i]).isFinite)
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
    if (entries.any((e) => e.stats.isAnnualized))
      _statRow(
        entries,
        '연복리 수익률',
        MetricKind.cagr,
        (e) => e.stats.isAnnualized ? e.stats.cagr : double.nan,
        _pct,
      ),
    _statRow(
      entries,
      '샤프 비율',
      MetricKind.sharpe,
      (e) => e.stats.annualVolatility > 0 ? e.stats.sharpe : double.nan,
      _num,
    ),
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
      '총이익 / 총손실',
      MetricKind.profitFactor,
      (e) => e.stats.lossCount > 0 ? e.stats.profitFactor : double.nan,
      _num,
    ),
    _statRow(
      entries,
      '승률',
      MetricKind.winRate,
      (e) => e.stats.tradeCount > 0 ? e.stats.winRate : double.nan,
      _pct,
    ),
    _statRow(
      entries,
      '거래 수',
      null,
      (e) => e.stats.tradeCount.toDouble(),
      (v) => '${v.toInt()}건',
    ),
    if (entries.any((entry) => entry.stats.cashBlockedBuys > 0))
      _statRow(
        entries,
        '자금 부족 매수 제외',
        null,
        (e) =>
            e.provenance?.engineVersion == backtestEngineVersion &&
                e.strategy != BacktestStrategy.breakout
            ? e.stats.cashBlockedBuys.toDouble()
            : double.nan,
        (v) => '${v.toInt()}건',
      ),
    if (entries.any((entry) => entry.totalWealthStats != null))
      _statRow(
        entries,
        '순손익 / 초기자본',
        MetricKind.totalReturn,
        (e) => e.totalWealthStats?.totalReturnRate ?? double.nan,
        _pct,
      ),
    if (entries.any((entry) => entry.cumulativeWithdrawals != 0))
      _statRow(
        entries,
        '누적 출금',
        null,
        (e) => e.cumulativeWithdrawals,
        formatUsd,
      ),
  ];
}

class _CompareTable extends StatelessWidget {
  const _CompareTable({super.key, required this.header, required this.rows});

  final List<String> header;
  final List<List<_CompareCell>> rows;

  @override
  Widget build(BuildContext context) {
    final unit = MediaQuery.textScalerOf(context).scale(13);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        border: TableBorder.all(color: AppColors.border, width: 0.5),
        columnWidths: {
          0: FixedColumnWidth(unit * 8.5),
          for (var i = 1; i < header.length; i++)
            i: FixedColumnWidth(unit * 10.5),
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
                      fontSize: 13,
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
                        fontSize: 13,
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

String _pct(double v) {
  if (!v.isFinite) return '산출 제외';
  if (v == 0) return '0.00%';
  return '${(v * 100).toStringAsFixed(2)}%';
}

String _num(double v) {
  if (!v.isFinite) return '산출 제외';
  return v.toStringAsFixed(2);
}
