// 리스크 X-ray 레이어. 백테스트가 산출한 일별 수익률(`dailyReturns`)과
// 트레이드별 손익(`tradePnls`)만 소비하는 순수 함수 — 시뮬레이터·계산 엔진은
// 절대 참조하지 않는다. VaR/ES/다운사이드 변동성 등은 리스크 관리에서 널리
// 쓰이는 공개 표준 지표이며, 특정 오픈소스 코드를 참조/복사하지 않았다.
// 모든 결과는 report-only — 파라미터 자동 적용 없음.
import 'dart:math' as math;

/// 리스크 X-ray 산출 결과. 모든 필드는 유한값(NaN/Infinity 없음).
class RiskXrayResult {
  const RiskXrayResult({
    required this.var95,
    required this.var99,
    required this.es95,
    required this.es99,
    required this.downsideDeviation,
    required this.annualVolatility,
    required this.tradesPerYear,
  });

  /// 95% 신뢰수준 역사적 VaR(손실을 양수 분율로 표현, 0 이상).
  final double var95;

  /// 99% 신뢰수준 역사적 VaR(손실을 양수 분율로 표현, 0 이상).
  final double var99;

  /// 95% 신뢰수준 기대손실(ES/CVaR, 양수 분율, 0 이상).
  final double es95;

  /// 99% 신뢰수준 기대손실(ES/CVaR, 양수 분율, 0 이상).
  final double es99;

  /// 하방편차 = sqrt(mean(min(수익률,0)^2)) * sqrt(252).
  final double downsideDeviation;

  /// 연환산 변동성 = 표본표준편차(ddof=1) * sqrt(252).
  final double annualVolatility;

  /// 연간 환산 트레이드 빈도 = tradePnls.length / (dailyReturns.length/252).
  /// 명목 거래대금 데이터가 없어 회전율 자체는 계산하지 않는다.
  final double tradesPerYear;
}

/// 정렬된 [sorted] 오름차순 리스트에서 분위수 [q](0~1)를 선형보간 없이 뽑는다.
double _percentile(List<double> sorted, double q) {
  final idx = (q * (sorted.length - 1)).round().clamp(0, sorted.length - 1);
  return sorted[idx];
}

/// [dailyReturns]와 [tradePnls]로 역사적 VaR/ES, 하방편차, 연환산 변동성,
/// 연간 트레이드 빈도를 계산한다.
///
/// `dailyReturns.length < 20`이면 통계적으로 무의미하므로 `null`을 반환한다.
/// 모든 출력은 유한값으로 클램프되며, 비유한값이 발생하면 0.0으로 처리한다.
RiskXrayResult? computeRiskXray({
  required List<double> dailyReturns,
  required List<double> tradePnls,
  required double initialCapital,
}) {
  final n = dailyReturns.length;
  if (n < 20) return null;

  final sorted = List<double>.from(dailyReturns)..sort();

  double safe(double value) => value.isFinite ? value : 0.0;

  final cutoff95 = _percentile(sorted, 0.05);
  final cutoff99 = _percentile(sorted, 0.01);

  final var95 = safe(math.max(0.0, -cutoff95));
  final var99 = safe(math.max(0.0, -cutoff99));

  double expectedShortfall(double cutoff, double varValue) {
    final tail = sorted.where((r) => r <= cutoff).toList();
    if (tail.length < 2) return varValue;
    final meanTail = tail.reduce((a, b) => a + b) / tail.length;
    return safe(math.max(0.0, -meanTail));
  }

  final es95 = math.max(var95, expectedShortfall(cutoff95, var95));
  final es99 = math.max(var99, expectedShortfall(cutoff99, var99));

  final mean = dailyReturns.reduce((a, b) => a + b) / n;
  final variance =
      dailyReturns
          .map((r) => (r - mean) * (r - mean))
          .reduce((a, b) => a + b) /
      (n - 1);
  // 부동소수점 합산 오차로 완전히 동일한 값들의 분산이 극미량으로 나올 수
  // 있어 절대 임계값으로 사실상 0을 판정한다.
  final annualVolatility = variance < 1e-18
      ? 0.0
      : safe(math.sqrt(variance) * math.sqrt(252));

  final downsideMeanSq =
      dailyReturns
          .map((r) => math.min(r, 0.0) * math.min(r, 0.0))
          .reduce((a, b) => a + b) /
      n;
  final downsideDeviation = downsideMeanSq < 1e-18
      ? 0.0
      : safe(math.sqrt(downsideMeanSq) * math.sqrt(252));

  final years = n / 252.0;
  final tradesPerYear = years > 0
      ? safe(tradePnls.length / years)
      : 0.0;

  return RiskXrayResult(
    var95: var95,
    var99: var99,
    es95: es95,
    es99: es99,
    downsideDeviation: downsideDeviation,
    annualVolatility: annualVolatility,
    tradesPerYear: tradesPerYear,
  );
}
