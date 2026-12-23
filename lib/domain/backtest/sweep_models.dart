// 구성 스윕(그리드 서치 + 랜덤 서치)을 표현하는 순수 데이터 모델. `expandGrid`/
// `sampleRandomCandidates`는 `DongpaConfig.copyWith`만 사용해 후보를 만든다 —
// 엔진(dongpa_simulator.dart, dongpa_config.dart)은 무변경.
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'dart:convert';

import '../dongpa/dongpa_config.dart';
import 'backtest_stats.dart';

/// 그리드 스윕의 목적함수. 값이 클수록 좋은 방향으로 정규화한
/// `objectiveScore`를 산출하는 데 쓰인다(참조: [sweep_driver.dart]).
enum SweepObjective { calmar, maxDrawdown, totalReturn, sqn, multiMetric }

/// 결정론적 그리드 스윕 스펙. 각 필드는 스윕할 값의 목록이며, **빈 리스트는
/// 해당 축을 base 설정값으로 고정**한다는 뜻이다.
class SweepSpec {
  const SweepSpec({
    this.seedSplits = const [],
    this.safeBuyRates = const [],
    this.aggressiveBuyRates = const [],
    this.safeHoldDaysList = const [],
    this.aggressiveHoldDaysList = const [],
    this.safeSellRates = const [],
    this.aggressiveSellRates = const [],
    this.renewalPeriods = const [],
    this.objective = SweepObjective.calmar,
  });

  final List<int> seedSplits;
  final List<double> safeBuyRates;
  final List<double> aggressiveBuyRates;
  final List<int> safeHoldDaysList;
  final List<int> aggressiveHoldDaysList;
  final List<double> safeSellRates;
  final List<double> aggressiveSellRates;
  final List<int> renewalPeriods;
  final SweepObjective objective;
}

/// 그리드의 한 후보 구성. [changedParams]는 base 대비 스윕 대상이었던 축과
/// 그 값만 담는다(스윕하지 않은 축은 키 자체가 없음).
class SweepCandidate {
  const SweepCandidate({required this.config, required this.changedParams});

  final DongpaConfig config;
  final Map<String, Object> changedParams;

  /// startDate와 무관한 8개 스윕 축의 결정론 식별자.
  String get id {
    final c = config;
    final canonical = [
      c.seedSplit.toString(),
      c.safeBuyRate.toStringAsFixed(8),
      c.aggressiveBuyRate.toStringAsFixed(8),
      c.safeHoldDays.toString(),
      c.aggressiveHoldDays.toString(),
      c.safeSellRate.toStringAsFixed(8),
      c.aggressiveSellRate.toStringAsFixed(8),
      c.renewalPeriod.toString(),
    ].join('|');
    return sha256.convert(utf8.encode(canonical)).toString();
  }
}

enum SweepSearchKind { grid, random }

/// 실제 실행한 dedupe 후보군과 목적함수의 불변 스냅샷.
class SweepExperiment {
  const SweepExperiment({
    required this.searchKind,
    required this.baseConfig,
    required this.candidates,
    required this.objective,
    required this.objectiveVersion,
    this.marketDataSha256,
    this.randomSeed,
  });

  final SweepSearchKind searchKind;
  final DongpaConfig baseConfig;
  final List<SweepCandidate> candidates;
  final SweepObjective objective;
  final String objectiveVersion;
  final String? marketDataSha256;
  final int? randomSeed;
}

/// 후보 1개에 대한 리플레이 통계 + 목적함수 점수(높을수록 좋음으로 정규화됨).
class SweepResultRow {
  const SweepResultRow({
    required this.candidate,
    required this.stats,
    required this.objectiveScore,
    this.rankingEligible = true,
    this.permutationPValue,
    this.significantAfterAdjustment,
  });

  final SweepCandidate candidate;
  final BacktestStats stats;
  final double objectiveScore;

  /// 표본 기준을 만족해 추천·워크포워드 선택에 쓸 수 있는지 여부.
  final bool rankingEligible;

  /// 순열검정(부호 뒤집기) p-value — 이 후보의 일별 수익률 드리프트가 우연히
  /// 나올 확률. 표본 부족 시 null(0으로 채우지 않는다).
  final double? permutationPValue;

  /// Benjamini-Hochberg(FDR 5%) 다중검정 보정 후에도 유의한지. 스윕은 후보를
  /// 많이 시도할수록 우연히 좋은 결과가 섞이므로 보정 전 p-value만 보면
  /// 위양성이 과다하다. p-value가 null이면 판정 불가(null). report-only.
  final bool? significantAfterAdjustment;

  SweepResultRow withSignificance(bool? significant) => SweepResultRow(
    candidate: candidate,
    stats: stats,
    objectiveScore: objectiveScore,
    rankingEligible: rankingEligible,
    permutationPValue: permutationPValue,
    significantAfterAdjustment: significant,
  );
}

class SweepStabilityRecommendation {
  const SweepStabilityRecommendation({
    required this.row,
    required this.stabilityScore,
    required this.neighbors,
    required this.ranges,
  });

  final SweepResultRow row;
  final double stabilityScore;
  final List<SweepResultRow> neighbors;
  final Map<String, ({double min, double max})> ranges;
}

/// 스윕 실행 결과. [rows]는 [SweepResultRow.objectiveScore] 내림차순으로
/// 정렬되어 있다.
class SweepResult {
  const SweepResult({
    required this.rows,
    required this.baseRow,
    required this.elapsed,
    this.experiment,
    this.stableRecommendations = const [],
  });

  final List<SweepResultRow> rows;
  final SweepResultRow baseRow;
  final Duration elapsed;
  final SweepExperiment? experiment;
  final List<SweepStabilityRecommendation> stableRecommendations;
}

/// 스윕 그리드가 감당할 수 없이 커지는 것을 막는 상한. 초과 시
/// [expandGrid]가 [ArgumentError]를 던진다.
const int kSweepGridMaxCandidates = 500;

/// [spec]과 [base]로부터 카티전 곱 후보 목록을 만든다. 축이 비어있으면 해당
/// 축은 [base]의 현재값 1개로 고정된다. 후보 순서는 필드 선언 순서대로 중첩된
/// 결정론적 순서(seedSplits → safeBuyRates → aggressiveBuyRates →
/// safeHoldDaysList → aggressiveHoldDaysList → safeSellRates →
/// aggressiveSellRates → renewalPeriods)다.
List<SweepCandidate> expandGrid(SweepSpec spec, DongpaConfig base) {
  final seedSplits = spec.seedSplits.isEmpty
      ? [base.seedSplit]
      : spec.seedSplits;
  final safeBuyRates = spec.safeBuyRates.isEmpty
      ? [base.safeBuyRate]
      : spec.safeBuyRates;
  final aggressiveBuyRates = spec.aggressiveBuyRates.isEmpty
      ? [base.aggressiveBuyRate]
      : spec.aggressiveBuyRates;
  final safeHoldDaysList = spec.safeHoldDaysList.isEmpty
      ? [base.safeHoldDays]
      : spec.safeHoldDaysList;
  final aggressiveHoldDaysList = spec.aggressiveHoldDaysList.isEmpty
      ? [base.aggressiveHoldDays]
      : spec.aggressiveHoldDaysList;
  final safeSellRates = spec.safeSellRates.isEmpty
      ? [base.safeSellRate]
      : spec.safeSellRates;
  final aggressiveSellRates = spec.aggressiveSellRates.isEmpty
      ? [base.aggressiveSellRate]
      : spec.aggressiveSellRates;
  final renewalPeriods = spec.renewalPeriods.isEmpty
      ? [base.renewalPeriod]
      : spec.renewalPeriods;

  final total =
      seedSplits.length *
      safeBuyRates.length *
      aggressiveBuyRates.length *
      safeHoldDaysList.length *
      aggressiveHoldDaysList.length *
      safeSellRates.length *
      aggressiveSellRates.length *
      renewalPeriods.length;
  if (total > kSweepGridMaxCandidates) {
    throw ArgumentError(
      'Sweep grid size $total exceeds the $kSweepGridMaxCandidates-candidate cap.',
    );
  }

  final candidates = <SweepCandidate>[];
  for (final seedSplit in seedSplits) {
    for (final safeBuyRate in safeBuyRates) {
      for (final aggressiveBuyRate in aggressiveBuyRates) {
        for (final safeHoldDays in safeHoldDaysList) {
          for (final aggressiveHoldDays in aggressiveHoldDaysList) {
            for (final safeSellRate in safeSellRates) {
              for (final aggressiveSellRate in aggressiveSellRates) {
                for (final renewalPeriod in renewalPeriods) {
                  final changed = <String, Object>{};
                  if (spec.seedSplits.isNotEmpty) {
                    changed['seedSplit'] = seedSplit;
                  }
                  if (spec.safeBuyRates.isNotEmpty) {
                    changed['safeBuyRate'] = safeBuyRate;
                  }
                  if (spec.aggressiveBuyRates.isNotEmpty) {
                    changed['aggressiveBuyRate'] = aggressiveBuyRate;
                  }
                  if (spec.safeHoldDaysList.isNotEmpty) {
                    changed['safeHoldDays'] = safeHoldDays;
                  }
                  if (spec.aggressiveHoldDaysList.isNotEmpty) {
                    changed['aggressiveHoldDays'] = aggressiveHoldDays;
                  }
                  if (spec.safeSellRates.isNotEmpty) {
                    changed['safeSellRate'] = safeSellRate;
                  }
                  if (spec.aggressiveSellRates.isNotEmpty) {
                    changed['aggressiveSellRate'] = aggressiveSellRate;
                  }
                  if (spec.renewalPeriods.isNotEmpty) {
                    changed['renewalPeriod'] = renewalPeriod;
                  }
                  candidates.add(
                    SweepCandidate(
                      config: base.copyWith(
                        seedSplit: seedSplit,
                        safeBuyRate: safeBuyRate,
                        aggressiveBuyRate: aggressiveBuyRate,
                        safeHoldDays: safeHoldDays,
                        aggressiveHoldDays: aggressiveHoldDays,
                        safeSellRate: safeSellRate,
                        aggressiveSellRate: aggressiveSellRate,
                        renewalPeriod: renewalPeriod,
                      ),
                      changedParams: changed,
                    ),
                  );
                }
              }
            }
          }
        }
      }
    }
  }
  return candidates;
}

/// 정수 범위(양끝 포함). `min > max`면 [expandGrid]와 동일하게 base 고정으로
/// 취급하려는 호출부가 있을 수 있으니 [sampleRandomCandidates]에서 방어한다.
typedef IntRange = ({int min, int max});

/// 실수 범위(양끝 포함).
typedef DoubleRange = ({double min, double max});

/// 랜덤 서치 스펙. 그리드([SweepSpec])의 8축과 동일한 축들에 대해 **연속
/// 범위**를 받는다 — `null`은 해당 축을 base 값으로 고정한다는 뜻(그리드의
/// "빈 리스트=고정"과 동일한 의미론). 범위 기본값(수집: base×0.5~×1.5)은
/// UI 쪽 책임이며 이 모델은 이미 계산된 범위만 받는다.
class RandomSweepSpec {
  const RandomSweepSpec({
    this.sampleCount = 100,
    this.seed = 42,
    this.seedSplitRange,
    this.safeBuyRateRange,
    this.aggressiveBuyRateRange,
    this.safeHoldDaysRange,
    this.aggressiveHoldDaysRange,
    this.safeSellRateRange,
    this.aggressiveSellRateRange,
    this.renewalPeriodRange,
    this.objective = SweepObjective.calmar,
  });

  /// 생성할 표본 수(중복 제거 전). 기본 100, 상한은 [kSweepGridMaxCandidates]와
  /// 동일한 500(그리드와 동일 상한을 공유).
  final int sampleCount;

  /// `math.Random(seed)` 결정론 시드. 기본 42.
  final int seed;

  final IntRange? seedSplitRange;
  final DoubleRange? safeBuyRateRange;
  final DoubleRange? aggressiveBuyRateRange;
  final IntRange? safeHoldDaysRange;
  final IntRange? aggressiveHoldDaysRange;
  final DoubleRange? safeSellRateRange;
  final DoubleRange? aggressiveSellRateRange;
  final IntRange? renewalPeriodRange;
  final SweepObjective objective;
}

double _round4(double v) => (v * 10000).roundToDouble() / 10000;

/// [range]에서 정수 1개를 균등 표본추출한다(양끝 포함). `min>=max`가 아니어도
/// 결과는 항상 1 이상으로 클램프된다(동파 config 축은 0 이하가 무의미).
int _sampleInt(math.Random rng, IntRange range) {
  final lo = math.min(range.min, range.max);
  final hi = math.max(range.min, range.max);
  final clampedLo = lo < 1 ? 1 : lo;
  final clampedHi = hi < 1 ? 1 : hi;
  if (clampedHi <= clampedLo) return clampedLo;
  return clampedLo + rng.nextInt(clampedHi - clampedLo + 1);
}

/// [range]에서 실수 1개를 균등 표본추출하고 소수 4자리로 반올림한다(양끝
/// 포함, 그리드 배율 반올림 규칙과 동일).
double _sampleDouble(math.Random rng, DoubleRange range) {
  final lo = math.min(range.min, range.max);
  final hi = math.max(range.min, range.max);
  if (hi <= lo) return _round4(lo);
  return _round4(lo + rng.nextDouble() * (hi - lo));
}

/// [spec]과 [base]로부터 랜덤 서치 후보 목록을 만든다. `math.Random(spec.seed)`
/// 기반이라 같은 spec·base면 항상 같은 후보 목록(결정론). 범위가 지정되지
/// 않은 축은 base 값 고정(=changedParams에 키가 없음). 값 조합이 동일한
/// 중복 후보는 제거한다(첫 등장 순서 유지).
List<SweepCandidate> sampleRandomCandidates(
  RandomSweepSpec spec,
  DongpaConfig base,
) {
  final sampleCount = spec.sampleCount < 1
      ? 1
      : (spec.sampleCount > kSweepGridMaxCandidates
            ? kSweepGridMaxCandidates
            : spec.sampleCount);
  final rng = math.Random(spec.seed);

  final candidates = <SweepCandidate>[];
  final seen = <String>{};

  for (var i = 0; i < sampleCount; i++) {
    final seedSplit = spec.seedSplitRange == null
        ? base.seedSplit
        : _sampleInt(rng, spec.seedSplitRange!);
    final safeBuyRate = spec.safeBuyRateRange == null
        ? base.safeBuyRate
        : _sampleDouble(rng, spec.safeBuyRateRange!);
    final aggressiveBuyRate = spec.aggressiveBuyRateRange == null
        ? base.aggressiveBuyRate
        : _sampleDouble(rng, spec.aggressiveBuyRateRange!);
    final safeHoldDays = spec.safeHoldDaysRange == null
        ? base.safeHoldDays
        : _sampleInt(rng, spec.safeHoldDaysRange!);
    final aggressiveHoldDays = spec.aggressiveHoldDaysRange == null
        ? base.aggressiveHoldDays
        : _sampleInt(rng, spec.aggressiveHoldDaysRange!);
    final safeSellRate = spec.safeSellRateRange == null
        ? base.safeSellRate
        : _sampleDouble(rng, spec.safeSellRateRange!);
    final aggressiveSellRate = spec.aggressiveSellRateRange == null
        ? base.aggressiveSellRate
        : _sampleDouble(rng, spec.aggressiveSellRateRange!);
    final renewalPeriod = spec.renewalPeriodRange == null
        ? base.renewalPeriod
        : _sampleInt(rng, spec.renewalPeriodRange!);

    final changed = <String, Object>{};
    if (spec.seedSplitRange != null) changed['seedSplit'] = seedSplit;
    if (spec.safeBuyRateRange != null) changed['safeBuyRate'] = safeBuyRate;
    if (spec.aggressiveBuyRateRange != null) {
      changed['aggressiveBuyRate'] = aggressiveBuyRate;
    }
    if (spec.safeHoldDaysRange != null) {
      changed['safeHoldDays'] = safeHoldDays;
    }
    if (spec.aggressiveHoldDaysRange != null) {
      changed['aggressiveHoldDays'] = aggressiveHoldDays;
    }
    if (spec.safeSellRateRange != null) {
      changed['safeSellRate'] = safeSellRate;
    }
    if (spec.aggressiveSellRateRange != null) {
      changed['aggressiveSellRate'] = aggressiveSellRate;
    }
    if (spec.renewalPeriodRange != null) {
      changed['renewalPeriod'] = renewalPeriod;
    }

    // 중복 제거 키: 선언 순서 고정이라 changedParams 값만 이어붙여도 충돌 없음.
    final dedupeKey =
        '$seedSplit|$safeBuyRate|$aggressiveBuyRate|$safeHoldDays|'
        '$aggressiveHoldDays|$safeSellRate|$aggressiveSellRate|$renewalPeriod';
    if (!seen.add(dedupeKey)) continue;

    candidates.add(
      SweepCandidate(
        config: base.copyWith(
          seedSplit: seedSplit,
          safeBuyRate: safeBuyRate,
          aggressiveBuyRate: aggressiveBuyRate,
          safeHoldDays: safeHoldDays,
          aggressiveHoldDays: aggressiveHoldDays,
          safeSellRate: safeSellRate,
          aggressiveSellRate: aggressiveSellRate,
          renewalPeriod: renewalPeriod,
        ),
        changedParams: changed,
      ),
    );
  }
  return candidates;
}
