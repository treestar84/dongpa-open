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
import '../../core/record_search.dart';
import '../../data/backtest/backtest_history_comparison.dart';
import '../../data/backtest/backtest_price_inputs.dart';
import '../../data/backtest/backtest_run_history_store.dart';
import '../../domain/backtest/backtest_engine_version.dart';
import '../../domain/backtest/backtest_result_review.dart';
import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_data_contract.dart';
import '../../domain/backtest/backtest_series.dart';
import '../../domain/backtest/backtest_trade_book.dart';
import '../../domain/backtest/backtest_stat_reliability.dart';
import '../../domain/backtest/monte_carlo.dart';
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
import 'backtest_cash_review.dart';
import 'backtest_cost_trials.dart';
import 'backtest_history_session.dart';
import 'backtest_timeline_card.dart';
import 'backtest_trades_card.dart';
import 'lab_metrics.dart';
import 'validation_panel.dart';

part 'backtest_history_panel.dart';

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

enum _FormProblem implements Exception {
  symbol('종목 기호를 확인하세요. 예) SOXL 또는 BRK-B'),
  cost('편도 추가 비용은 0~1,000bp 사이의 숫자로 입력하세요.');

  const _FormProblem(this.message);
  final String message;
}

String _sourceNotice(BacktestInputError error) {
  final source = switch (error.sourceKind) {
    BacktestInputSource.price => '일봉',
    BacktestInputSource.qqq => 'QQQ 일봉',
    BacktestInputSource.weeklyRsi => 'QQQ 주간 RSI',
  };
  final issue = switch (error.issue) {
    BacktestInputIssue.date => '날짜를 확인할 수 없습니다.',
    BacktestInputIssue.close => '종가를 확인할 수 없습니다.',
    BacktestInputIssue.order => '날짜가 앞선 행과 같거나 더 이릅니다.',
    BacktestInputIssue.interval => '기간이 역순이거나 다른 기간과 겹칩니다.',
    BacktestInputIssue.rsi => '지표가 0~100 범위를 벗어났습니다.',
  };
  return '$source ${error.row}번째 행의 $issue 시세를 다시 불러오고 범위를 점검하세요.';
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
  BacktestRunResult? _saveFailedFor;
  CostCalibration? _calibration;
  PreparedBacktestRun? _prepared;
  BacktestRunResult? _executedResult;
  int _inputRevision = 0;

  late final BacktestHistorySession _history;

  @override
  void initState() {
    super.initState();
    _symbolCtrl = TextEditingController(text: 'SOXL');
    _slippageCtrl = TextEditingController(text: '0');
    final now = DateTime.now();
    _startDate = DateTime(now.year - 1, now.month, now.day);
    _history = BacktestHistorySession(ref.read(backtestRunHistoryStoreProvider))
      ..reload();
  }

  Future<void> _recordPreparedHistory(
    PreparedBacktestRun prepared,
    BacktestRunResult result,
  ) async {
    try {
      final entry = BacktestRunHistoryEntry.fromPrepared(
        prepared,
        result,
        now: DateTime.now(),
      );
      if (await _history.append(entry)) return;
    } catch (_) {
      // Keep the calculation visible without exposing storage details.
    }
    if (mounted && identical(result, ref.read(backtestLabResultProvider))) {
      setState(() => _saveFailedFor = result);
    }
  }

  @override
  void dispose() {
    _history.dispose();
    _symbolCtrl.dispose();
    _slippageCtrl.dispose();
    super.dispose();
  }

  void _invalidatePrepared({bool clearCostSource = false}) {
    ref.read(backtestActivityProvider).supersede();
    ref.read(backtestLabResultProvider.notifier).state = null;
    setState(() {
      _inputRevision++;
      _prepared = null;
      _executedResult = null;
      _saveFailedFor = null;
      _message = null;
      if (clearCostSource) _calibration = null;
    });
  }

  String get _symbol => _symbolCtrl.text.trim().toUpperCase();

  BacktestScenario _buildScenario() {
    final symbol = _symbol;
    if (!validBacktestSymbol(symbol)) {
      throw _FormProblem.symbol;
    }
    final text = _slippageCtrl.text.trim();
    final extraCost = double.tryParse(text);
    if (extraCost == null ||
        !RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$').hasMatch(text) ||
        !extraCost.isFinite ||
        extraCost > 1000) {
      throw _FormProblem.cost;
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
    final preparing = _prepared == null;
    if (preparing) {
      ref.read(backtestLabResultProvider.notifier).state = null;
    }
    setState(() {
      _running = true;
      _message = null;
    });
    // await 전에 캡처 — 실행 도중 위젯이 dispose돼도 전역 provider인
    // notifier는 유효하며, dispose 후 ref를 사용하는 경로를 막는다.
    final resultNotifier = ref.read(backtestLabResultProvider.notifier);
    final isLatest = ref.read(backtestActivityProvider).begin();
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
        if (!mounted || !isLatest()) return;
        final prepared = await runner.prepare(
          scenario: scenario,
          dongpaBaseConfig: dongpaBaseConfig,
          breakoutBaseConfig: breakoutBaseConfig,
          dongpaPriceData: dongpaPriceData,
          dongpaV2BaseSettings: dongpaV2BaseSettings,
        );
        if (!mounted) return;
        if (!isLatest() || inputRevision != _inputRevision) {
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
      if (!isLatest() || inputRevision != _inputRevision) {
        if (mounted) {
          setState(() {
            _prepared = null;
            _message = '입력이 변경되어 실행 결과를 폐기했습니다. 다시 점검하세요.';
          });
        }
        return;
      }
      _executedResult = result;
      resultNotifier.state = result;
      if (!mounted) return;
      if (!result.review.comparable ||
          !result.tradeBook.matchesSummary(result.stats.tradeCount)) {
        return;
      }
      await _recordPreparedHistory(prepared, result);
      if (mounted) HapticFeedback.mediumImpact();
    } catch (error) {
      if (!mounted || !isLatest() || inputRevision != _inputRevision) return;
      // A provider or simulator can throw a FormatException or StateError
      // containing a source field or file path. Only display known notices.
      final message = switch (error) {
        _FormProblem() => error.message,
        BacktestInputError() => _sourceNotice(error),
        BacktestV2SignalError() => error.message,
        _ when preparing => '자료를 준비하지 못했습니다. 종목·기간·시세를 확인하고 다시 시도하세요.',
        _ => '백테스트를 완료하지 못했습니다. 설정과 계산 범위를 확인하고 다시 시도하세요.',
      };
      setState(() => _message = message);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(backtestLabResultProvider);
    final review = result?.review;
    final trades = result?.tradeBook;
    final tradesVerified =
        result != null &&
        trades != null &&
        trades.matchesSummary(result.stats.tradeCount);
    final saveNotice = result == null || !identical(result, _executedResult)
        ? null
        : !review!.comparable
        ? '대조에 필요한 자료가 부족해 이번 결과는 실행 기록에 저장하지 않았습니다.'
        : !tradesVerified
        ? '거래 기록과 요약을 대조할 수 없어 이번 결과를 저장하지 않았습니다.'
        : identical(result, _saveFailedFor)
        ? '계산은 끝났지만 이 기기에 실행 기록을 저장하지 못했습니다.'
        : null;
    final notice = _message ?? saveNotice;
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
        if (notice != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              notice,
              key: const ValueKey('backtest-lab-error-message'),
              style: _note.copyWith(color: AppColors.indicatorDanger),
            ),
          ),
        ],
        if (review?.strategyIssue case final problem?) ...[
          const SizedBox(height: 16),
          Text(
            '${pathIssueMessage(problem)} 이번 성과와 그래프를 표시할 수 없습니다. 입력과 시세를 다시 점검하세요.',
            key: const ValueKey('backtest-lab-invalid-path'),
            style: _note.copyWith(color: AppColors.focusAmber),
          ),
        ] else if (result != null && review != null && trades != null) ...[
          const SizedBox(height: 16),
          if (!identical(result, _executedResult) || prepared == null)
            const Text('이전 실행 결과 · 현재 입력과 다를 수 있습니다.', style: _note),
          _ResultBasisBanner(result: result, review: review, trades: trades),
          if (tradesVerified &&
              prepared != null &&
              identical(result, _executedResult) &&
              identical(result.scenario, prepared.scenario))
            BacktestCostTrials(prepared: prepared, result: result),
          const SizedBox(height: 8),
          const Text(
            'USD 일봉 종가 기준입니다. 전략은 설정 수수료와 SEC 수수료, 편도 추가 비용을 반영합니다. '
            '단순 보유는 첫 종가에 매수하고 거래 비용을 빼지 않습니다. 배당·세금·환율 변동은 제외합니다.',
            key: ValueKey('backtest-lab-calculation-basis'),
            style: _note,
          ),
          const SizedBox(height: 12),
          _PerformanceCharts(result: result, aligned: review.comparable),
          const SizedBox(height: 16),
          AccountPerformance(
            key: ValueKey(('cash', result)),
            result: result,
            cash: review.cash!,
          ),
          const SizedBox(height: 16),
          BacktestTimelineCard(result: result),
          const SizedBox(height: 16),
          if (tradesVerified)
            _StatsGrid(result: result)
          else
            const Text(
              '거래 원본과 요약을 확인해야 합니다. 아래 목록에서 거래를 확인하세요. 거래 통계와 추가 분석은 보류했습니다.',
              key: ValueKey('lab-trades-unverified'),
              style: labNote,
            ),
          if (trades.dueCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              '종료일 현재 강제청산 예정일이 도래했지만 미청산인 포지션 '
              '${trades.dueCount}건이 있습니다.',
              key: const ValueKey('backtest-lab-pending-forced-exit-warning'),
              style: const TextStyle(
                color: AppColors.statusError,
                fontSize: 12,
              ),
            ),
          ],
          if (tradesVerified) ...[
            const SizedBox(height: 16),
            ValidationPanel(result: result),
          ],
          const SizedBox(height: 16),
          BacktestTradesCard(key: ValueKey(('trades', result)), book: trades),
          if (tradesVerified && result.monteCarlo != null) ...[
            const SizedBox(height: 16),
            _MonteCarloSection(result: result.monteCarlo!),
          ],
        ],
        const SizedBox(height: 16),
        _HistoryPanel(session: _history, running: _running),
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
  const _ResultBasisBanner({
    required this.result,
    required this.review,
    required this.trades,
  });
  final BacktestTradeBook trades;
  final BacktestReview review;

  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final coverage = result.coverage;
    final provenance = result.provenance;
    final stats = result.stats;
    final hold = result.benchmark;
    final compare = review.comparable;
    final start = coverage?.effectiveStart ?? result.scenario.startDate;
    final end =
        coverage?.effectiveEnd ??
        result.performanceSeries.equity.lastOrNull?.date;
    final cost = result.costModel;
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
            Text(
              '단순 보유 비교 보류 · ${pathIssueMessage(review.benchmarkIssue!)}',
              key: const ValueKey('backtest-lab-benchmark-unavailable'),
              style: _note,
            ),
          const Divider(height: 22, color: AppColors.border),
          _FactLine([
            '청산 ${trades.closedCount}건',
            '미청산 ${trades.openCount}건',
            if (trades.unverifiedCount > 0) '확인 필요 ${trades.unverifiedCount}건',
            '보유일 비중 ${_pct(stats.exposureTimeRate)}',
          ]),
          if (stats.cashBlockedBuys > 0)
            KoreanText(
              '가용 현금·분할 한도 부족으로 매수 ${stats.cashBlockedBuys}건 제외',
              key: const ValueKey('backtest-lab-cash-blocked'),
              style: _note.copyWith(color: AppColors.focusAmber),
            ),
          if (limits != null && trades.matchesSummary(stats.tradeCount))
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
double _axisStep(double target) {
  final base = math.pow(10, (math.log(target) / math.ln10).floor()).toDouble();
  return [1, 2, 5, 10]
      .map((n) => base * n)
      .firstWhere((step) => step >= target, orElse: () => base * 10);
}

class _PerformanceCharts extends StatelessWidget {
  const _PerformanceCharts({required this.result, required this.aligned});
  final BacktestRunResult result;
  final bool aligned;

  @override
  Widget build(BuildContext context) {
    final points = result.performanceSeries.equity;
    if (points.length < 2 || points.first.equity <= 0) {
      return const SizedBox.shrink();
    }
    final base = points.first.equity;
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
    final closed = s.tradeCount > 0;
    final rows = <(String, String)>[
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
        const Text('거래와 위험 통계', style: _sectionHeading),
        const SizedBox(height: 10),
        LabMetrics(rows: rows),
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
        LabMetrics(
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

String _pct(double v) {
  if (!v.isFinite) return '산출 제외';
  if (v == 0) return '0.00%';
  return '${(v * 100).toStringAsFixed(2)}%';
}

String _num(double v) {
  if (!v.isFinite) return '산출 제외';
  return v.toStringAsFixed(2);
}
