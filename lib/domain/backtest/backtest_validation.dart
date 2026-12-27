// 백테스트 통계 검증 레이어. 백테스트가 산출한 일별 수익률(`dailyReturns`)만
// 소비하는 순수 함수 — 시뮬레이터·계산 엔진은 절대 참조하지 않는다.
// 순열검정(permutation test)·부트스트랩 신뢰구간·워크포워드 일관성을 검증하며,
// 모든 결과는 report-only(파라미터 자동 적용 없음)다.
import 'dart:isolate';
import 'dart:math' as math;

/// 순열검정(부호 뒤집기) 결과.
class PermutationTestResult {
  const PermutationTestResult({
    required this.observedSharpe,
    required this.observedCumulativeReturn,
    required this.pValue,
    required this.permutations,
  });

  /// 관측 연환산 샤프.
  final double observedSharpe;

  /// 관측 복리 누적수익률.
  final double observedCumulativeReturn;

  /// (1 + 관측 이상 순열 수) / (1 + 순열 수) — add-one 스무딩 p-value.
  final double pValue;

  /// 실행된 순열 수.
  final int permutations;
}

/// 부트스트랩 샤프 신뢰구간 결과.
class BootstrapSharpeResult {
  const BootstrapSharpeResult({
    required this.observedSharpe,
    required this.ci95Low,
    required this.ci95High,
    required this.probPositive,
    required this.resamples,
  });

  /// 관측 연환산 샤프.
  final double observedSharpe;

  /// 재표집 분포의 경험적 2.5분위.
  final double ci95Low;

  /// 재표집 분포의 경험적 97.5분위.
  final double ci95High;

  /// 재표집 중 샤프 > 0인 비율(0~1).
  final double probPositive;

  /// 요청된 재표집 수.
  final int resamples;
}

/// 같은 표본을 시간순으로 나눈 구간별 통계. 학습·검증 분리는 하지 않는다.
class WalkForwardResult {
  const WalkForwardResult({
    required this.segmentSharpes,
    required this.consistencyRate,
    required this.segments,
  });

  /// 분산이 0인 구간은 null로 보존한다.
  final List<double?> segmentSharpes;

  /// 샤프를 계산할 수 있는 구간 중 양수인 비율(0~1).
  final double consistencyRate;

  /// 실제 사용된 구간 수.
  final int segments;
}

/// 표본표준편차(ddof=1) 기준 연환산 샤프. std==0이면 null(정의 불가).
double? _annualizedSharpe(List<double> returns) {
  final n = returns.length;
  if (n < 2) return null;
  final mean = returns.reduce((a, b) => a + b) / n;
  final variance =
      returns.map((r) => (r - mean) * (r - mean)).reduce((a, b) => a + b) /
      (n - 1);
  // 부동소수점 합산 오차로 완전히 동일한 값들의 분산이 정확히 0이 아닌
  // 극미량(예: 1e-34)으로 나올 수 있어 절대 임계값으로 사실상 0을 판정한다.
  if (variance < 1e-18) return null;
  final std = math.sqrt(variance);
  if (!std.isFinite) return null;
  final sharpe = (mean / std) * math.sqrt(252);
  return sharpe.isFinite ? sharpe : null;
}

double _cumulativeReturn(List<double> returns) {
  var wealth = 1.0;
  for (final r in returns) {
    wealth *= (1 + r);
  }
  final result = wealth - 1;
  return result.isFinite ? result : 0.0;
}

/// [dailyReturns]의 부호를 무작위(±1)로 뒤집는 순열검정으로 관측 샤프가
/// 우연히 나올 확률을 추정한다.
///
/// 방법: 순열마다 각 일별 수익률에 독립적으로 +1/-1을 곱해(드리프트는 파괴,
/// 절댓값 분포는 보존) 순열 샤프를 구하고, 관측 샤프 이상인 순열의 비율로
/// p-value를 add-one 스무딩해 계산한다. `dailyReturns.length < 20`이거나
/// 관측 표준편차가 0이면 `null`을 반환한다.
PermutationTestResult? runPermutationTest({
  required List<double> dailyReturns,
  int permutations = 1000,
  int seed = 42,
}) {
  if (dailyReturns.length < 20 || permutations < 1) return null;
  final observedSharpe = _annualizedSharpe(dailyReturns);
  if (observedSharpe == null) return null;
  final observedCumulativeReturn = _cumulativeReturn(dailyReturns);

  final random = math.Random(seed);
  final n = dailyReturns.length;
  var extremeCount = 0;
  var validCount = 0;
  final permuted = List<double>.filled(n, 0.0);
  for (var p = 0; p < permutations; p++) {
    for (var i = 0; i < n; i++) {
      final sign = random.nextBool() ? 1.0 : -1.0;
      permuted[i] = dailyReturns[i] * sign;
    }
    final permutedSharpe = _annualizedSharpe(permuted);
    if (permutedSharpe == null) continue;
    validCount++;
    if (permutedSharpe >= observedSharpe) extremeCount++;
  }

  if (validCount == 0) return null;
  final pValue = (1 + extremeCount) / (1.0 + validCount);

  return PermutationTestResult(
    observedSharpe: observedSharpe,
    observedCumulativeReturn: observedCumulativeReturn,
    pValue: pValue,
    permutations: validCount,
  );
}

/// [dailyReturns]를 복원추출(iid bootstrap)로 재표집해 연환산 샤프의 95%
/// 신뢰구간과 양수 확률을 추정한다.
///
/// 제로-분산 재표집은 통계적으로 무의미해 건너뛰되, 유효 표본이 100건
/// 미만이면 `null`을 반환한다. `dailyReturns.length < 20`이면 `null`.
BootstrapSharpeResult? runBootstrapSharpeCi({
  required List<double> dailyReturns,
  int resamples = 1000,
  int seed = 42,
}) {
  if (dailyReturns.length < 20) return null;
  final observedSharpe = _annualizedSharpe(dailyReturns);
  if (observedSharpe == null) return null;

  final random = math.Random(seed);
  final n = dailyReturns.length;
  final sharpes = <double>[];
  final sample = List<double>.filled(n, 0.0);

  for (var r = 0; r < resamples; r++) {
    for (var i = 0; i < n; i++) {
      sample[i] = dailyReturns[random.nextInt(n)];
    }
    final sharpe = _annualizedSharpe(sample);
    if (sharpe != null) sharpes.add(sharpe);
  }

  if (sharpes.length < 100) return null;

  sharpes.sort();
  double pick(double q) {
    final idx = (q * (sharpes.length - 1)).round();
    return sharpes[idx];
  }

  final probPositive =
      sharpes.where((s) => s > 0).length / sharpes.length.toDouble();

  return BootstrapSharpeResult(
    observedSharpe: observedSharpe,
    ci95Low: pick(0.025),
    ci95High: pick(0.975),
    probPositive: probPositive,
    resamples: sharpes.length,
  );
}

/// [dailyReturns]를 [segments]개의 연속 구간으로 나눠(마지막 구간이 나머지를
/// 흡수) 구간별 연환산 샤프와 양수 구간 비율(일관성)을 계산한다.
///
/// 각 구간이 최소 20건을 확보하도록 [segments]를 자동으로 줄이며(최소 2),
/// 전체 길이가 40 미만이면 `null`을 반환한다.
WalkForwardResult? runWalkForward({
  required List<double> dailyReturns,
  int segments = 4,
}) {
  final n = dailyReturns.length;
  if (n < 40) return null;

  final segCount = segments.clamp(2, n ~/ 20);
  final baseLen = n ~/ segCount;
  final segmentSharpes = <double?>[];
  var idx = 0;
  for (var i = 0; i < segCount; i++) {
    final isLast = i == segCount - 1;
    final end = isLast ? n : idx + baseLen;
    final segment = dailyReturns.sublist(idx, end);
    segmentSharpes.add(_annualizedSharpe(segment));
    idx = end;
  }

  final valid = segmentSharpes.whereType<double>();
  if (valid.length < 2) return null;
  final consistencyRate = valid.where((s) => s > 0).length / valid.length;

  return WalkForwardResult(
    segmentSharpes: segmentSharpes,
    consistencyRate: consistencyRate,
    segments: segCount,
  );
}

/// [runPermutationTest]를 별도 Isolate에서 실행하는 래퍼.
Future<PermutationTestResult?> runPermutationTestInIsolate({
  required List<double> dailyReturns,
  int permutations = 1000,
  int seed = 42,
}) {
  return Isolate.run(
    () => runPermutationTest(
      dailyReturns: dailyReturns,
      permutations: permutations,
      seed: seed,
    ),
  );
}

/// [runBootstrapSharpeCi]를 별도 Isolate에서 실행하는 래퍼.
Future<BootstrapSharpeResult?> runBootstrapSharpeCiInIsolate({
  required List<double> dailyReturns,
  int resamples = 1000,
  int seed = 42,
}) {
  return Isolate.run(
    () => runBootstrapSharpeCi(
      dailyReturns: dailyReturns,
      resamples: resamples,
      seed: seed,
    ),
  );
}
