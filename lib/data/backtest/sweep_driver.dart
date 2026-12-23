// 구성 스윕 + 워크포워드 드라이버. `simulate()`(lib/data/dongpa/dongpa_simulator.dart)를
// 후보마다 `Isolate.run`으로 병렬 호출만 한다 — 시뮬레이터 자체는 무변경.
// 자동 파라미터 적용은 하지 않는다: 결과는 항상 반환만(report-only).
import 'dart:isolate';

import '../dongpa/dongpa_simulator.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/backtest/backtest_series.dart';
import '../../domain/backtest/backtest_stats.dart';
import '../../domain/backtest/backtest_validation.dart';
import '../../domain/backtest/backtest_engine_version.dart';
import '../../domain/backtest/backtest_stat_reliability.dart';
import '../../domain/backtest/sweep_models.dart';
import '../../domain/backtest/sweep_stability.dart';

/// 워크포워드 한 창(train/validate 구간)의 결과.
class WalkForwardWindow {
  const WalkForwardWindow({
    required this.trainRange,
    required this.validateRange,
    required this.bestInTrain,
    required this.bestValidateStats,
    required this.baseValidateStats,
    this.bestValidateObjectiveScore,
    this.baseValidateObjectiveScore,
  });

  final (DateTime start, DateTime end) trainRange;
  final (DateTime start, DateTime end) validateRange;

  /// train 구간에서 [SweepSpec.objective] 기준 최적이었던 후보.
  final SweepCandidate bestInTrain;

  /// [bestInTrain]을 validate 구간에 적용했을 때의 성적(out-of-sample).
  final BacktestStats bestValidateStats;

  /// base 설정을 동일 validate 구간에 적용했을 때의 성적(비교 기준선).
  final BacktestStats baseValidateStats;

  /// validate 풀에서 같은 목적함수로 계산한 점수. multiMetric도 총수익
  /// 대리값이 아니라 동일 가중식이다.
  final double? bestValidateObjectiveScore;
  final double? baseValidateObjectiveScore;
}

class WalkForwardResult {
  const WalkForwardResult({required this.windows});

  final List<WalkForwardWindow> windows;
}

class _SimulateArgs {
  const _SimulateArgs({
    required this.config,
    required this.prices,
    required this.weekModes,
    required this.holidays,
    required this.today,
  });

  final DongpaConfig config;
  final List<(DateTime, double)> prices;
  final List<WeekMode> weekModes;
  final Set<DateTime> holidays;
  final DateTime today;
}

List<SimRow> _simulateIsolate(_SimulateArgs args) => simulate(
  args.config,
  args.prices,
  args.weekModes,
  args.holidays,
  args.today,
);

Future<List<SimRow>> _simulateInIsolate(
  DongpaConfig config,
  List<(DateTime, double)> prices,
  List<WeekMode> weekModes,
  Set<DateTime> holidays,
  DateTime today,
) => Isolate.run(
  () => _simulateIsolate(
    _SimulateArgs(
      config: config,
      prices: prices,
      weekModes: weekModes,
      holidays: holidays,
      today: today,
    ),
  ),
);

/// [items]를 최대 [limit]개씩 동시에 처리하며 [task]를 실행한다. 결과 순서는
/// [items] 순서와 동일하게 보존된다.
Future<List<R>> _runWithConcurrencyLimit<T, R>(
  List<T> items,
  int limit,
  Future<R> Function(T item) task,
) async {
  if (items.isEmpty) return const [];
  final results = List<R?>.filled(items.length, null);
  var next = 0;

  Future<void> worker() async {
    while (true) {
      final idx = next;
      if (idx >= items.length) return;
      next++;
      results[idx] = await task(items[idx]);
    }
  }

  final workerCount = limit < 1
      ? 1
      : (limit > items.length ? items.length : limit);
  await Future.wait(List.generate(workerCount, (_) => worker()));
  return results.cast<R>();
}

/// 스윕/워크포워드도 일반 백테스트와 같은 초기자본 기준점을 사용한다.
/// 첫 시뮬레이션 봉보다 앞선 실제 가격 봉이 있을 때만 기준점을 넣는다. 이는
/// 시뮬레이터의 봉 수나 체결 규칙을 바꾸지 않고 수익률·기간 정의만 통일한다.
BacktestStats _statsFromRows(
  List<SimRow> rows,
  List<(DateTime, double)> prices,
  double initialCapital,
) => _evalFromRows(rows, prices, initialCapital).stats;

/// [_statsFromRows] + 순열검정 p-value. p-value는 메인 스윕 후보 비교에서만
/// 소비된다 — 워크포워드 내부 구간은 기존대로 stats만 쓴다.
({BacktestStats stats, double? permutationPValue}) _evalFromRows(
  List<SimRow> rows,
  List<(DateTime, double)> prices,
  double initialCapital, {
  bool computePValue = false,
}) {
  final raw = seriesFromSimRows(rows);
  if (raw.equity.isEmpty) {
    return (stats: computeStatsFromSeries(raw), permutationPValue: null);
  }
  DateTime? baseline;
  for (final (date, _) in prices) {
    if (date.isBefore(raw.equity.first.date)) baseline = date;
    if (!date.isBefore(raw.equity.first.date)) break;
  }
  final series = baseline == null
      ? raw
      : prependInitialEquityPoint(
          raw,
          date: baseline,
          initialCapital: initialCapital,
        );
  final stats = computeStatsFromSeries(series, totalBars: rows.length);
  double? pValue;
  if (computePValue) {
    final dailyReturns = <double>[];
    for (var i = 1; i < series.equity.length; i++) {
      final prev = series.equity[i - 1].equity;
      if (prev > 0) dailyReturns.add(series.equity[i].equity / prev - 1);
    }
    // 후보당 500 순열 — 시뮬레이션 비용 대비 무시 가능한 수준으로 제한한다.
    pValue = runPermutationTest(
      dailyReturns: dailyReturns,
      permutations: 500,
    )?.pValue;
  }
  return (stats: stats, permutationPValue: pValue);
}

/// Benjamini-Hochberg(FDR [fdr]) 다중검정 보정. p-value가 있는 행들만
/// 순위 기반으로 판정하고, 없는 행은 null 유지. 순수 함수 — 행 순서 보존.
List<SweepResultRow> applyMultipleTestingAdjustment(
  List<SweepResultRow> rows, {
  double fdr = 0.05,
}) {
  final indexed = <(int, double)>[];
  for (var i = 0; i < rows.length; i++) {
    final p = rows[i].permutationPValue;
    if (p != null) indexed.add((i, p));
  }
  if (indexed.isEmpty) return rows;
  indexed.sort((a, b) => a.$2.compareTo(b.$2));
  final m = indexed.length;
  var cut = 0;
  for (var k = 1; k <= m; k++) {
    if (indexed[k - 1].$2 <= fdr * k / m) cut = k;
  }
  final significant = <int>{for (var k = 0; k < cut; k++) indexed[k].$1};
  return [
    for (var i = 0; i < rows.length; i++)
      rows[i].permutationPValue == null
          ? rows[i]
          : rows[i].withSignificance(significant.contains(i)),
  ];
}

double _normalize(double value, double min, double max) {
  if (!value.isFinite) return value > 0 ? 1.0 : 0.0;
  if (max == min) return 0.5;
  return (value - min) / (max - min);
}

/// [objective]에 따라 [statsList]의 각 항목에 "높을수록 좋음"으로 정규화된
/// 점수를 부여한다. multiMetric은 스윕 결과 내부의 min-max로 정규화한
/// calmar×0.5 + totalReturn×0.3 − maxDrawdown×0.2 가중합이다.
List<double> scoreObjectivePool(
  SweepObjective objective,
  List<BacktestStats> statsList, {
  List<bool>? eligible,
}) {
  final included = eligible ?? List<bool>.filled(statsList.length, true);
  if (included.length != statsList.length) {
    throw ArgumentError.value(eligible, 'eligible', '통계 목록과 길이가 같아야 합니다');
  }
  if (!included.any((value) => value)) {
    return List<double>.filled(statsList.length, 0);
  }
  List<double> raw(double Function(BacktestStats) select) => List.generate(
    statsList.length,
    (i) => included[i] ? select(statsList[i]) : 0,
  );
  switch (objective) {
    case SweepObjective.calmar:
      return raw((s) => s.calmar);
    case SweepObjective.maxDrawdown:
      return raw((s) => -s.maxDrawdownRate);
    case SweepObjective.totalReturn:
      return raw((s) => s.totalReturnRate);
    case SweepObjective.sqn:
      return raw((s) => s.sqn);
    case SweepObjective.multiMetric:
      final calmars = statsList.map((s) => s.calmar).toList();
      final returns = statsList.map((s) => s.totalReturnRate).toList();
      final drawdowns = statsList.map((s) => s.maxDrawdownRate).toList();
      final finiteCalmars = [
        for (var i = 0; i < calmars.length; i++)
          if (included[i] && calmars[i].isFinite) calmars[i],
      ];
      final calmarMin = finiteCalmars.isEmpty
          ? 0.0
          : finiteCalmars.reduce((a, b) => a < b ? a : b);
      final calmarMax = finiteCalmars.isEmpty
          ? 0.0
          : finiteCalmars.reduce((a, b) => a > b ? a : b);
      final eligibleReturns = [
        for (var i = 0; i < returns.length; i++)
          if (included[i]) returns[i],
      ];
      final eligibleDrawdowns = [
        for (var i = 0; i < drawdowns.length; i++)
          if (included[i]) drawdowns[i],
      ];
      final returnMin = eligibleReturns.reduce((a, b) => a < b ? a : b);
      final returnMax = eligibleReturns.reduce((a, b) => a > b ? a : b);
      final ddMin = eligibleDrawdowns.reduce((a, b) => a < b ? a : b);
      final ddMax = eligibleDrawdowns.reduce((a, b) => a > b ? a : b);
      return List.generate(statsList.length, (i) {
        if (!included[i]) return 0;
        final calmarNorm = _normalize(calmars[i], calmarMin, calmarMax);
        final returnNorm = _normalize(returns[i], returnMin, returnMax);
        final ddNorm = _normalize(drawdowns[i], ddMin, ddMax);
        return calmarNorm * 0.5 + returnNorm * 0.3 - ddNorm * 0.2;
      });
  }
}

/// [spec]과 [baseConfig]로 만든 그리드(또는 [candidates]가 주어졌다면 그
/// 후보 목록) 전체를 리플레이하고 목적함수 기준으로 정렬한 결과를 반환한다.
/// [candidates]를 넘기면 [spec]의 그리드 축은 무시되고(카티전 곱을 만들지
/// 않음) [spec.objective]만 채점에 쓰인다 — 랜덤 서치([sampleRandomCandidates])
/// 등 그리드 외 후보 생성기를 재사용하기 위한 확장점. 기존 호출자(그리드
/// 전용)는 이 파라미터를 생략하면 동작이 그대로다. 자동 적용은 하지 않는다 —
/// 결과는 참고용.
Future<SweepResult> runSweep({
  required SweepSpec spec,
  required DongpaConfig baseConfig,
  required List<(DateTime, double)> prices,
  required List<WeekMode> weekModes,
  required Set<DateTime> holidays,
  required DateTime today,
  int maxConcurrent = 4,
  List<SweepCandidate>? candidates,
  String? marketDataSha256,
  void Function(int completed, int total)? onCandidateDone,
}) async {
  final stopwatch = Stopwatch()..start();
  final requestedCandidates = candidates ?? expandGrid(spec, baseConfig);
  final seen = <String>{};
  final resolvedCandidates = requestedCandidates
      .where((candidate) => seen.add(candidate.id))
      .toList(growable: false);

  final baseRows = await _simulateInIsolate(
    baseConfig,
    prices,
    weekModes,
    holidays,
    today,
  );
  final baseEval = _evalFromRows(
    baseRows,
    prices,
    baseConfig.initialCapital,
    computePValue: true,
  );
  final baseStats = baseEval.stats;

  // 진행 콜백은 메인 isolate에서 순차 증가한다(_runWithConcurrencyLimit의
  // 워커는 async 동시성일 뿐 별도 isolate가 아니므로 카운터 경합 없음).
  var completedCandidates = 0;
  final evalList = await _runWithConcurrencyLimit(
    resolvedCandidates,
    maxConcurrent,
    (candidate) async {
      final rows = await _simulateInIsolate(
        candidate.config,
        prices,
        weekModes,
        holidays,
        today,
      );
      final eval = _evalFromRows(
        rows,
        prices,
        candidate.config.initialCapital,
        computePValue: true,
      );
      completedCandidates++;
      onCandidateDone?.call(completedCandidates, resolvedCandidates.length);
      return eval;
    },
  );
  final statsList = [for (final e in evalList) e.stats];

  // base와 후보를 **동일 min-max 풀**로 정규화한다 — 그래야 baseRow 점수와
  // 후보 점수가 같은 척도 위에서 비교 가능하다(multiMetric은 풀 내부 정규화라
  // base를 홀로 정규화하면 0.5 고정값이 되어 왜곡된다). 앞 원소를 base로,
  // 나머지를 후보로 분리한다.
  final combinedStats = [baseStats, ...statsList];
  final combinedScores = scoreObjectivePool(
    spec.objective,
    combinedStats,
    eligible: [
      for (final stats in combinedStats) _isEligible(spec.objective, stats),
    ],
  );
  final baseObjectiveScore = combinedScores.first;
  final objectiveScores = combinedScores.sublist(1);

  var baseRow = SweepResultRow(
    candidate: SweepCandidate(config: baseConfig, changedParams: const {}),
    stats: baseStats,
    objectiveScore: baseObjectiveScore,
    rankingEligible: _isEligible(spec.objective, baseStats),
    permutationPValue: baseEval.permutationPValue,
  );

  var rows = List.generate(
    resolvedCandidates.length,
    (i) => SweepResultRow(
      candidate: resolvedCandidates[i],
      stats: statsList[i],
      objectiveScore: objectiveScores[i],
      rankingEligible: _isEligible(spec.objective, statsList[i]),
      permutationPValue: evalList[i].permutationPValue,
    ),
  );

  // 다중검정 보정은 base+후보 전체(시도된 가설 전부)를 한 풀로 판정한다.
  final adjusted = applyMultipleTestingAdjustment([baseRow, ...rows]);
  baseRow = adjusted.first;
  rows = adjusted.sublist(1);
  rows.sort((a, b) {
    if (a.rankingEligible != b.rankingEligible) {
      return a.rankingEligible ? -1 : 1;
    }
    final score = b.objectiveScore.compareTo(a.objectiveScore);
    return score != 0 ? score : a.candidate.id.compareTo(b.candidate.id);
  });

  stopwatch.stop();
  return SweepResult(
    rows: rows,
    baseRow: baseRow,
    elapsed: stopwatch.elapsed,
    experiment: SweepExperiment(
      searchKind: candidates == null
          ? SweepSearchKind.grid
          : SweepSearchKind.random,
      baseConfig: baseConfig,
      candidates: resolvedCandidates,
      objective: spec.objective,
      objectiveVersion: sweepObjectiveVersion,
      marketDataSha256: marketDataSha256,
    ),
    stableRecommendations: computeSweepStability(rows),
  );
}

bool _isEligible(SweepObjective objective, BacktestStats stats) {
  final reliability = backtestStatReliability(stats);
  return objective == SweepObjective.sqn
      ? reliability.sqnRankingEligible
      : reliability.generalRankingEligible;
}

DateTime _addMonths(DateTime date, int months) {
  final totalMonths = date.month - 1 + months;
  final year = date.year + totalMonths ~/ 12;
  final month = totalMonths % 12 + 1;
  // 월말 클램프: 1/31 + 1개월은 2/31이 아니라 2월 말일(2/28·2/29)로 맞춘다.
  // (DateTime(year, month, 31)은 다음 달로 롤오버되어 창 경계가 어긋난다.)
  // DateTime(year, month + 1, 0)은 해당 월의 말일이다(day 0 = 전월 마지막 날).
  final lastDayOfMonth = DateTime(year, month + 1, 0).day;
  final day = date.day <= lastDayOfMonth ? date.day : lastDayOfMonth;
  return DateTime(year, month, day);
}

/// [prices]에서 [after]보다 엄격히 뒤에 오는 가장 이른 거래일. 없으면 null.
DateTime? _nextTradingDay(List<(DateTime, double)> prices, DateTime after) {
  DateTime? best;
  for (final (date, _) in prices) {
    if (date.isAfter(after) && (best == null || date.isBefore(best))) {
      best = date;
    }
  }
  return best;
}

/// 롤링 train/validate 창으로 워크포워드 검증을 수행한다. 각 창에서
/// train 구간 내 그리드 최적 후보를 찾고, 그 후보와 base 설정 모두를
/// validate 구간(out-of-sample)에 적용해 성적을 비교한다. **자동 적용
/// 없음** — 반환된 결과는 참고용이며 이 함수는 [baseConfig]를 변경하지
/// 않는다.
Future<WalkForwardResult> runWalkForward({
  required SweepSpec spec,
  required DongpaConfig baseConfig,
  required List<(DateTime, double)> prices,
  required List<WeekMode> weekModes,
  required Set<DateTime> holidays,
  required DateTime today,
  int trainMonths = 24,
  int validateMonths = 6,
  int maxConcurrent = 4,
  List<SweepCandidate>? candidates,
}) async {
  final windows = <WalkForwardWindow>[];
  var trainStart = baseConfig.startDate;

  while (true) {
    final trainBoundary = _addMonths(trainStart, trainMonths);
    // train은 today=trainEnd까지(포함) 시뮬레이션하므로, validate 시작을
    // trainEnd로 두면 trainEnd 봉이 train·validate 양쪽에 중복된다. 경계를
    // 배타로 만들기 위해 validate를 trainEnd 다음 거래일부터 시작한다.
    final validateStart = _nextTradingDay(
      prices,
      trainBoundary.subtract(const Duration(days: 1)),
    );
    if (validateStart == null) break;
    final validateBoundary = _addMonths(validateStart, validateMonths);
    final validateEnd = prices
        .where(
          (p) =>
              !p.$1.isBefore(validateStart) && p.$1.isBefore(validateBoundary),
        )
        .map((p) => p.$1)
        .lastOrNull;
    final hasBoundaryProof = prices.any(
      (p) => !p.$1.isBefore(validateBoundary),
    );
    if (validateEnd == null ||
        !hasBoundaryProof ||
        validateEnd.isAfter(today)) {
      break;
    }
    final trainEnd = prices
        .where(
          (p) => !p.$1.isBefore(trainStart) && p.$1.isBefore(trainBoundary),
        )
        .map((p) => p.$1)
        .lastOrNull;
    if (trainEnd == null) break;

    final trainConfig = baseConfig.copyWith(startDate: trainStart);
    final windowCandidates = (candidates ?? expandGrid(spec, trainConfig))
        .map(
          (candidate) => SweepCandidate(
            config: candidate.config.copyWith(startDate: trainStart),
            changedParams: candidate.changedParams,
          ),
        )
        .toList(growable: false);
    if (windowCandidates.isEmpty) break;
    final baseTrainRows = await _simulateInIsolate(
      trainConfig,
      prices,
      weekModes,
      holidays,
      trainEnd,
    );
    final baseTrainStats = _statsFromRows(
      baseTrainRows,
      prices,
      trainConfig.initialCapital,
    );
    final statsList = await _runWithConcurrencyLimit(
      windowCandidates,
      maxConcurrent,
      (candidate) async {
        final rows = await _simulateInIsolate(
          candidate.config,
          prices,
          weekModes,
          holidays,
          trainEnd,
        );
        return _statsFromRows(rows, prices, candidate.config.initialCapital);
      },
    );

    final trainStats = [baseTrainStats, ...statsList];
    final scores = scoreObjectivePool(
      spec.objective,
      trainStats,
      eligible: [
        for (final stats in trainStats) _isEligible(spec.objective, stats),
      ],
    ).sublist(1);
    final trainRows = List.generate(
      windowCandidates.length,
      (i) => SweepResultRow(
        candidate: windowCandidates[i],
        stats: statsList[i],
        objectiveScore: scores[i],
        rankingEligible: _isEligible(spec.objective, statsList[i]),
      ),
    );
    final eligibleIndexes = [
      for (var i = 0; i < trainRows.length; i++)
        if (trainRows[i].rankingEligible) i,
    ];
    // 적격 후보가 없으면 창 자체를 버리지는 않는다(짧은 워크포워드 창도
    // 진단 정보는 남긴다). 다만 그 경우 UI의 SQN/p-value 등은 표본 부족으로
    // 표시되고 안정 구간 우선 선택도 적용하지 않는다.
    final selectable = eligibleIndexes.isEmpty
        ? List<int>.generate(trainRows.length, (i) => i)
        : eligibleIndexes;
    var bestIdx = selectable.first;
    for (final i in selectable.skip(1)) {
      if (scores[i] > scores[bestIdx] ||
          (scores[i] == scores[bestIdx] &&
              windowCandidates[i].id.compareTo(windowCandidates[bestIdx].id) <
                  0)) {
        bestIdx = i;
      }
    }
    // 단일 최고 목적함수보다 인접 후보도 함께 양호한 안정 구간을 우선한다.
    // 후보/축이 너무 적어 안정성을 계산할 수 없을 때만 위 단일 최고값으로
    // 폴백한다.
    final stable = computeSweepStability(trainRows);
    if (eligibleIndexes.isNotEmpty && stable.isNotEmpty) {
      final stableIdx = trainRows.indexWhere(
        (row) => row.candidate.id == stable.first.row.candidate.id,
      );
      if (stableIdx >= 0) bestIdx = stableIdx;
    }
    final bestCandidate = windowCandidates[bestIdx];

    final bestValidateConfig = bestCandidate.config.copyWith(
      startDate: validateStart,
    );
    final bestValidateRows = await _simulateInIsolate(
      bestValidateConfig,
      prices,
      weekModes,
      holidays,
      validateEnd,
    );
    final bestValidateStats = _statsFromRows(
      bestValidateRows,
      prices,
      bestValidateConfig.initialCapital,
    );

    final baseValidateConfig = baseConfig.copyWith(startDate: validateStart);
    final baseValidateRows = await _simulateInIsolate(
      baseValidateConfig,
      prices,
      weekModes,
      holidays,
      validateEnd,
    );
    final baseValidateStats = _statsFromRows(
      baseValidateRows,
      prices,
      baseValidateConfig.initialCapital,
    );
    final validateStats = [bestValidateStats, baseValidateStats];
    final validateScores = scoreObjectivePool(
      spec.objective,
      validateStats,
      eligible: [
        for (final stats in validateStats) _isEligible(spec.objective, stats),
      ],
    );

    windows.add(
      WalkForwardWindow(
        trainRange: (trainStart, trainEnd),
        validateRange: (validateStart, validateEnd),
        bestInTrain: bestCandidate,
        bestValidateStats: bestValidateStats,
        baseValidateStats: baseValidateStats,
        bestValidateObjectiveScore: validateScores.first,
        baseValidateObjectiveScore: validateScores.last,
      ),
    );

    final nextRequested = _addMonths(trainStart, validateMonths);
    final nextTrainStart = prices
        .where((p) => !p.$1.isBefore(nextRequested))
        .map((p) => p.$1)
        .firstOrNull;
    if (nextTrainStart == null || !nextTrainStart.isAfter(trainStart)) break;
    trainStart = nextTrainStart;
  }

  return WalkForwardResult(windows: windows);
}
