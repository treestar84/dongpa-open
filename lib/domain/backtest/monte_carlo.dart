// 몬테카를로 강건성 분석 레이어. 백테스트가 산출한 트레이드별 손익
// (`tradePnls`)만 소비하는 순수 함수 — 시뮬레이터·계산 엔진은 절대 참조하지
// 않는다. 방법론은 트레이드 순서를 무시하고 복원추출(bootstrap)로 경로를
// 재구성해 결과 분포(총수익률/최대낙폭)를 산출하는 표준 통계 기법이다.
// 모든 결과는 report-only — 파라미터 자동 적용 없음.
//
// 한계: 절대 손익 부트스트랩 — 자본 갱신·복리로 트레이드 손익 규모가 시간에
// 따라 커지는 특성(이분산)은 반영하지 않는 1차 근사. 분위수는 참고용.
import 'dart:isolate';
import 'dart:math' as math;

/// 몬테카를로 시뮬레이션 설정.
class MonteCarloSpec {
  const MonteCarloSpec({this.pathCount = 1000, this.seed = 42});

  /// 재표집 경로 수.
  final int pathCount;

  /// 결정론적 난수 시드. 동일 입력+시드는 항상 동일 결과.
  final int seed;
}

/// 분위수 5종(p05/p25/p50/p75/p95) 묶음.
typedef Quantiles = ({
  double p05,
  double p25,
  double p50,
  double p75,
  double p95,
});

/// 몬테카를로 재표집 결과.
class MonteCarloResult {
  const MonteCarloResult({
    required this.pathCount,
    required this.tradeCount,
    required this.totalReturn,
    required this.maxDrawdown,
    required this.lossProbability,
  });

  /// 실제로 생성된 경로 수 (= spec.pathCount).
  final int pathCount;

  /// 재표집 원본이 된 트레이드 수.
  final int tradeCount;

  /// 경로별 총수익률 = (최종자산 - 초기자산) / 초기자산 의 분위수.
  final Quantiles totalReturn;

  /// 경로별 최대낙폭률(피크 대비, 0~1 양수)의 분위수.
  final Quantiles maxDrawdown;

  /// 최종 자산이 초기자산 미만인 경로의 비율 (0~1).
  final double lossProbability;
}

/// [tradePnls](트레이드별 실현손익)를 복원추출로 재표집해 강건성 분포를
/// 산출한다.
///
/// 방법: 경로마다 원 트레이드 수(N)만큼 [tradePnls]에서 복원추출한 뒤
/// [initialCapital]에서 시작해 순서대로 누적, 경로별 총수익률과 최대낙폭률을
/// 구해 분위수를 낸다. 분위수는 선형보간 없이 정렬 후
/// `sorted[(q*(n-1)).round()]`로 단순화한다. `tradePnls`가 2건 미만이면
/// 통계적으로 무의미하므로 `null`을 반환한다.
MonteCarloResult? runMonteCarlo({
  required List<double> tradePnls,
  required double initialCapital,
  MonteCarloSpec spec = const MonteCarloSpec(),
}) {
  final n = tradePnls.length;
  if (n < 2) return null;

  final random = math.Random(spec.seed);
  final totalReturns = <double>[];
  final maxDrawdowns = <double>[];
  var lossCount = 0;

  for (var p = 0; p < spec.pathCount; p++) {
    var equity = initialCapital;
    var peak = initialCapital;
    var maxDd = 0.0;
    var ruined = false;
    for (var i = 0; i < n; i++) {
      final pnl = tradePnls[random.nextInt(n)];
      // 자본은 0 미만으로 내려가지 않는다 — 청산 후 재투자 없는 단순 누적
      // 모델이라 음수 자본은 물리적으로 무의미(전액 소진으로 취급). 0에
      // 도달하면 그 경로는 파산 확정이라 이후 트레이드로 부활하지 않는다.
      equity = math.max(0.0, equity + pnl);
      if (equity > peak) peak = equity;
      if (peak > 0) {
        final dd = math.min(1.0, (peak - equity) / peak);
        if (dd > maxDd) maxDd = dd;
      }
      if (equity == 0.0) {
        ruined = true;
        break;
      }
    }
    final totalReturn = ruined
        ? -1.0
        : (initialCapital == 0
              ? 0.0
              : (equity - initialCapital) / initialCapital);
    totalReturns.add(totalReturn);
    maxDrawdowns.add(ruined ? 1.0 : maxDd);
    if (ruined || equity < initialCapital) lossCount++;
  }

  return MonteCarloResult(
    pathCount: spec.pathCount,
    tradeCount: n,
    totalReturn: _quantiles(totalReturns),
    maxDrawdown: _quantiles(maxDrawdowns),
    lossProbability: lossCount / spec.pathCount,
  );
}

Quantiles _quantiles(List<double> values) {
  final sorted = List<double>.from(values)..sort();
  double pick(double q) {
    final idx = (q * (sorted.length - 1)).round();
    return sorted[idx];
  }

  return (
    p05: pick(0.05),
    p25: pick(0.25),
    p50: pick(0.50),
    p75: pick(0.75),
    p95: pick(0.95),
  );
}

/// [runMonteCarlo]를 별도 Isolate에서 실행하는 래퍼. UI 스레드 블로킹 없이
/// pathCount가 큰 경우에도 부드럽게 처리하기 위함.
Future<MonteCarloResult?> runMonteCarloInIsolate({
  required List<double> tradePnls,
  required double initialCapital,
  MonteCarloSpec spec = const MonteCarloSpec(),
}) {
  return Isolate.run(
    () => runMonteCarlo(
      tradePnls: tradePnls,
      initialCapital: initialCapital,
      spec: spec,
    ),
  );
}
