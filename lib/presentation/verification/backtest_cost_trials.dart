import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_stats.dart';
import '../../providers/backtest_lab_provider.dart';
import '../design_system/ds_motion.dart';
import '../theme/colors.dart';
import 'lab_metrics.dart';

String _bp(double value) => value.toString().replaceFirst(RegExp(r'\.0$'), '');
String _suffix(double step) => step.toInt().toString();

enum _Phase { waiting, running, done, failed, stopped, overLimit }

typedef _Trial = ({_Phase phase, BacktestStats? stats});
_Trial _pending(_Phase phase) => (phase: phase, stats: null);

/// A comparison is local to this result. It cannot append history, access
/// configuration providers, prepare prices or replace the original result.
class BacktestCostTrials extends ConsumerStatefulWidget {
  BacktestCostTrials({Key? key, required this.prepared, required this.result})
    : super(key: key ?? ObjectKey(result));
  final PreparedBacktestRun prepared;
  final BacktestRunResult result;

  @override
  ConsumerState<BacktestCostTrials> createState() => _TrialsState();
}

class _TrialsState extends ConsumerState<BacktestCostTrials> {
  final _trials = <double, _Trial>{};
  bool _busy = false;
  bool _stop = false;
  double get _base => widget.prepared.costModel.extraCostPerSideBps;
  bool _eligible(double step) => _base + step <= maxAdditionalCostBps;
  bool get _matches =>
      widget.prepared.canExecute &&
      identical(widget.result.scenario, widget.prepared.scenario) &&
      widget.result.scenario.extraCostPerSideBps == _base &&
      identical(widget.result.costModel, widget.prepared.costModel) &&
      identical(widget.result.coverage, widget.prepared.coverage) &&
      widget.result.series.equity.firstOrNull?.equity ==
          widget.prepared.initialCapital &&
      (widget.prepared.scenario.strategy != BacktestStrategy.dongpaV2 ||
          widget.prepared.v2CostBasis != null) &&
      _base.isFinite &&
      _base >= 0 &&
      _base <= maxAdditionalCostBps;

  void _markStopped() {
    _stop = true;
    _trials.updateAll(
      (_, trial) => switch (trial.phase) {
        _Phase.running || _Phase.waiting => _pending(_Phase.stopped),
        _ => trial,
      },
    );
  }

  Future<void> _run(List<double> steps, {bool retry = false}) async {
    if (_busy ||
        !_matches ||
        !identical(ref.read(backtestLabResultProvider), widget.result)) {
      return;
    }
    final runner = ref.read(backtestLabRunnerProvider);
    final current = ref.read(backtestActivityProvider).observe();
    final prepared = widget.prepared;
    bool active() =>
        mounted &&
        !_stop &&
        current() &&
        identical(prepared, widget.prepared) &&
        identical(ref.read(backtestLabResultProvider), widget.result);

    setState(() {
      _busy = true;
      _stop = false;
      if (!retry) _trials.clear();
      for (final step in steps) {
        _trials[step] = _pending(
          _eligible(step) ? _Phase.waiting : _Phase.overLimit,
        );
      }
    });
    try {
      for (final step in steps) {
        if (!active()) break;
        if (!_eligible(step)) continue;
        setState(() => _trials[step] = _pending(_Phase.running));
        _Trial trial;
        try {
          final stats = await runner.stressCosts(prepared, additionalBps: step);
          if (!(stats.totalReturnRate * 100).isFinite ||
              stats.totalReturnRate < -1 ||
              !stats.maxDrawdownRate.isFinite ||
              stats.maxDrawdownRate < 0 ||
              stats.maxDrawdownRate > 1 ||
              stats.tradeCount < 0 ||
              stats.cashBlockedBuys < 0) {
            throw StateError('비교 수치를 확인할 수 없습니다.');
          }
          trial = (phase: _Phase.done, stats: stats);
        } catch (_) {
          trial = _pending(_Phase.failed);
        }
        if (!active()) break;
        setState(() => _trials[step] = trial);
      }
    } finally {
      if (mounted) {
        final interrupted = !active();
        setState(() {
          if (interrupted) _markStopped();
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_matches) {
      return const Text('실행 조건과 비용 기준이 일치하지 않아 추가 비교를 보류했습니다.', style: labNote);
    }
    final baseline = widget.result.stats;
    final limit = _trials.values.fold<double>(
      baseline.totalReturnRate.abs(),
      (value, trial) =>
          math.max(value, trial.stats?.totalReturnRate.abs() ?? 0),
    );
    final finished = _trials.values
        .where((trial) => trial.phase == _Phase.done)
        .length;
    final failed = _trials.values
        .where((trial) => trial.phase == _Phase.failed)
        .length;
    final skipped = _trials.values
        .where((trial) => trial.phase == _Phase.overLimit)
        .length;
    final stopped = _trials.values
        .where((trial) => trial.phase == _Phase.stopped)
        .length;
    final canRun = costStressSteps.any(_eligible);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('편도 추가 비용 비교', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '기준 ${_bp(_base)}bp에 비용을 더해 매수와 매도에 각각 반영합니다. 1bp는 0.01%포인트입니다.',
            style: labNote,
          ),
          const Text(
            '같은 시세와 설정으로 다시 계산합니다. 결과는 실행 기록과 운용 설정에 저장하지 않습니다.',
            style: labNote,
          ),
          const SizedBox(height: 8),
          if (!_eligible(costStressBps))
            Text(
              canRun
                  ? '편도 1,000bp 한도 안에서 +5bp만 비교합니다.'
                  : '편도 1,000bp 한도 안에서 추가할 수 있는 조건이 없습니다.',
              style: labNote,
            ),
          if (canRun)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (_eligible(costStressBps))
                  OutlinedButton(
                    key: const ValueKey('backtest-lab-stress-button'),
                    onPressed: _busy ? null : () => _run(const [costStressBps]),
                    child: const Text('편도 +10bp 비교'),
                  ),
                OutlinedButton(
                  key: const ValueKey('backtest-lab-stress-all'),
                  onPressed: _busy ? null : () => _run(costStressSteps),
                  child: const Text('+5·10·25·50bp 비교'),
                ),
                if (_busy)
                  TextButton(
                    key: const ValueKey('backtest-lab-stress-stop'),
                    onPressed: _stop ? null : () => setState(_markStopped),
                    child: Text(_stop ? '중지 중…' : '비교 중지'),
                  ),
              ],
            ),
          if (_trials.isNotEmpty) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                [
                  if (_stop)
                    _busy ? '중지 요청 · 진행 중인 결과는 반영하지 않습니다' : '비교 중지됨'
                  else if (_busy)
                    '비교 중',
                  '완료 $finished / ${_trials.length}',
                  if (failed > 0) '실패 $failed',
                  if (skipped > 0) '한도 초과 $skipped',
                  if (stopped > 0 && !_stop) '중지 $stopped',
                ].join(' · '),
                style: labNote,
                key: const ValueKey('backtest-lab-stress-progress'),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '시간가중 수익률 · 가운데가 0%입니다. 각 조건을 펼치면 낙폭과 거래 건수를 볼 수 있습니다.',
              style: labNote,
            ),
            _RateRow(
              key: const ValueKey('backtest-lab-stress-baseline'),
              title: '기준 ${_bp(_base)}bp',
              stats: baseline,
              limit: limit,
            ),
            for (final entry in _trials.entries)
              _row(entry.key, entry.value, limit),
          ],
        ],
      ),
    );
  }

  Widget _row(double step, _Trial trial, double limit) {
    final title = '+${_bp(step)} → ${_bp(_base + step)}bp';
    final stats = trial.stats;
    if (stats != null) {
      return _RateRow(
        key: step == costStressBps
            ? const ValueKey('backtest-lab-stress-result')
            : ValueKey('backtest-lab-stress-result-${_suffix(step)}'),
        title: title,
        stats: stats,
        limit: limit,
        baseline: widget.result.stats,
      );
    }
    final message = switch (trial.phase) {
      _Phase.waiting => '대기 중',
      _Phase.running => '계산 중',
      _Phase.stopped => '중지됨',
      _Phase.overLimit => '1,000bp 한도 초과로 건너뜀',
      _Phase.failed => '이 조건을 계산하지 못했습니다.',
      _Phase.done => throw StateError('비교 결과 누락'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '$title · $message',
            key: ValueKey('lab-trial-${_suffix(step)}-${trial.phase.name}'),
            style: labNote,
          ),
          if (trial.phase == _Phase.failed || trial.phase == _Phase.stopped)
            TextButton(
              key: ValueKey('lab-trial-retry-${_suffix(step)}'),
              onPressed: _busy ? null : () => _run([step], retry: true),
              child: Text('+${_bp(step)}bp 다시 계산'),
            ),
        ],
      ),
    );
  }
}

class _RateRow extends StatelessWidget {
  const _RateRow({
    required super.key,
    required this.title,
    required this.stats,
    required this.limit,
    this.baseline,
  });
  final String title;
  final BacktestStats stats;
  final BacktestStats? baseline;
  final double limit;
  @override
  Widget build(BuildContext context) {
    final rate = stats.totalReturnRate;
    final original = baseline;
    final delta = original == null ? null : rate - original.totalReturnRate;
    final amount = labPercent(rate, signed: true);
    final width = limit > 0 ? rate.abs() / limit * .5 : 0.0;
    String count(int value, int? old) =>
        old == null ? '$value건' : '$old → $value건';
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      expansionAnimationStyle: DsMotion.sheet(context),
      title: Semantics(
        excludeSemantics: true,
        label: '$title 시간가중 수익률 $amount',
        child: Wrap(
          spacing: 10,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(title, style: labNote),
            Text(
              amount,
              style: labNote.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (delta != null)
            Text('기준 대비 ${labPercent(delta, signed: true)}p', style: labNote),
          const SizedBox(height: 6),
          SizedBox(
            height: 10,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final middle = bounds.maxWidth / 2;
                final length = width * bounds.maxWidth;
                return Stack(
                  children: [
                    const Positioned.fill(
                      top: 2,
                      bottom: 2,
                      child: ColoredBox(color: AppColors.surfaceVariant),
                    ),
                    Positioned(
                      left: rate < 0 ? middle - length : middle,
                      width: length,
                      top: 2,
                      bottom: 2,
                      child: ColoredBox(
                        color: rate < 0
                            ? AppColors.marketDown
                            : AppColors.marketUp,
                      ),
                    ),
                    Positioned(
                      left: middle - .5,
                      width: 1,
                      top: 0,
                      bottom: 0,
                      child: const ColoredBox(color: AppColors.textSecondary),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      childrenPadding: const EdgeInsets.only(bottom: 12),
      children: [
        LabMetrics(
          rows: [
            ('최대 낙폭', labPercent(-stats.maxDrawdownRate)),
            ('청산', count(stats.tradeCount, original?.tradeCount)),
            (
              '자금·한도 부족 매수 제외',
              count(stats.cashBlockedBuys, original?.cashBlockedBuys),
            ),
          ],
        ),
      ],
    );
  }
}
