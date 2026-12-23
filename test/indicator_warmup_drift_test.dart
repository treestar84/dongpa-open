// 지표 재귀 워밍업 수렴성 결정론적 회귀 테스트.
//
// calculateIndicatorStatuses()를 전체 합성 히스토리(~800봉)와 최근 400봉만
// 잘라낸 절단본으로 각각 돌려, 두 실행의 "현재값"이 일치하는지 지표별로
// 검증한다. EMA/RSI/ATR 계열처럼 과거 전체를 재귀적으로 누적해 현재값을
// 만드는 지표는 워밍업 구간이 충분하면(400봉) 초기 시드값의 영향이 감쇠해
// 거의 같은 값에 수렴해야 한다 — 그렇지 않다면 위험한 워밍업 드리프트다.
//
// 반대로 "누적 합"이나 "전체 히스토리 기준 아카이브"처럼 원래부터 관측
// 시작점에 의존하는 구조적 지표는 절단하면 값이 다른 게 당연하다. 그런
// 지표는 [_structurallyWindowDependent]에 사유를 남기고 제외한다(경고
// 회피가 아니라 지표 정의상 당연한 차이라는 것을 검증/문서화하기 위함).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

/// 지표 정의상 "관측 시작점"에 근본적으로 의존해 절단 시 값이 달라지는
/// 것이 당연한 지표. drift 버그가 아니라 지표의 구조적 성질이다.
///
/// - OBV(On-Balance Volume): 정의상 obv[0] = 0에서 시작해 부호 있는 거래량을
///   끝없이 누적하는 러닝 합계다. 절단본은 더 짧은 구간에서 누적을 다시
///   시작하므로 절대값이 전체 실행과 전혀 다른 스케일이 된다(수렴 대상이
///   아니라 애초에 다른 값을 내는 게 정의다).
/// - RS(상대강도, relativeStrength): `relativeStrengthSeries()`의 line은
///   `(ratio / ratios.first.ratio) * 100`으로, 시리즈의 *첫 번째 관측치*를
///   100으로 리베이스한다(lib/domain/indicators/relative_strength_calculators.dart).
///   절단본은 리베이스 기준일 자체가 다르므로 값이 다른 스케일이 되는 게
///   정의다. 이 지표의 `value`가 바로 그 raw line이라 가족 전체를 제외한다.
const _structurallyWindowDependent = <IndicatorFamily>{
  IndicatorFamily.onBalanceVolume,
  IndicatorFamily.relativeStrength,
};

/// Mansfield RS(`mansfieldRelativeStrength`)는 `value`(52주 평균 대비
/// 편차%, IndicatorStatus.value)만 리베이스 상수가 나눗셈으로 상쇄되어
/// 절단에 안정적이다(그래서 이 지표는 위 [_structurallyWindowDependent]에
/// 없고 `value` 비교는 통과한다). 하지만 `metrics` 맵의 대부분은 여전히
/// 문제의 raw 리베이스 스케일에 물려 있다:
/// - `rsLine`/`rsAverage`/`rsLineSlope`/`rsAverageSlope`/
///   `rsDistanceFromAverage`/`mansfieldHigh52w`/`mansfieldPriorHigh52w`/
///   `mansfieldLow52w`: relativeStrengthSeries의 raw rebase 값 그 자체 —
///   relativeStrength 가족과 같은 이유로 절단 시점마다 스케일이 다르다.
/// - `mansfieldWeeks`: 값이 아니라 "정렬된 주봉 데이터 개수" 메타데이터.
/// - `mansfieldPositionPercent`/`mansfieldHighBreakoutDistance`/
///   `mansfieldHighBreakout`: 정규화된 `value`를 위 raw 스케일 high/low와
///   직접 섞어 계산하므로(`_mansfieldPosition` 등) drift를 그대로 물려받음.
/// - `mansfieldLeadershipScore`/`mansfieldLeadershipRiskScore`/
///   `mansfieldLeadershipPersistenceScore`/`mansfieldExhaustionRiskScore`/
///   `mansfieldBreakoutConfirmationScore`: 모두 위의 `position`/
///   `highBreakoutDistance`/`highBreakout`을 입력으로 받는 합성 점수라
///   drift가 한 단계 더 전파된다.
/// 이 정도로 metrics 맵 전체가 raw 리베이스 아티팩트에 얽혀 있어, 이
/// 지표는 (안정적인) `value`만 비교하고 `metrics` 맵 비교는 통째로
/// 건너뛴다.
const _skipMetricsComparison = <IndicatorFamily>{
  IndicatorFamily.mansfieldRelativeStrength,
};

/// Trend Template은 metrics 대부분(SMA/52주 밴드/조건 불리언/정규화 %류)이
/// 절단에 안정적이지만, `relativeStrengthSeries`의 raw rebase 값을 그대로
/// 노출하는 4개 필드는 위와 같은 이유로 절단에 따라 달라진다:
/// `trendTemplateRsLine`/`trendTemplateRsAverage`(raw rebase 값 자체),
/// `trendTemplateRsSlope`/`trendTemplateRsDistance`(두 raw 값의 차 — 나눗셈이
/// 아니라 스케일 상수가 상쇄되지 않음). 반면 `trendTemplateRsDistancePct`는
/// `(rsLine/rsAverage - 1) * 100`이라 상수가 나눗셈으로 상쇄되어 안정적이다.
/// `trendTemplateStage2RsScore`는 그 raw `rsSlope`를 직접 입력으로 받는
/// 합성 점수(`_trendTemplateStage2QualityComponents`)라 drift를 물려받는다.
const _structurallyWindowDependentMetricKeys = <IndicatorFamily, Set<String>>{
  IndicatorFamily.trendTemplate: {
    'trendTemplateRsLine',
    'trendTemplateRsAverage',
    'trendTemplateRsSlope',
    'trendTemplateRsDistance',
    'trendTemplateStage2RsScore',
  },
  // anchoredVwapAnchorIndex는 "주어진 bars 배열 안에서의 절대 인덱스"라서
  // 배열 길이가 다르면 같은 날짜를 가리켜도 인덱스 숫자 자체가 다르다
  // (실측: full 782 vs truncated 382, 차이는 정확히 배열 길이 차 400 —
  // 즉 같은 상대 위치를 가리키는 정상 동작이며 drift가 아니다). 앵커
  // 자체가 "최근 60봉 중 최저 저가"로 항상 배열 끝에서 상대적으로
  // 정해지므로(lib/domain/indicators/indicator_calculators.dart의
  // `_anchoredVwap`), VWAP 값·밴드 등 실제 계산 결과는 이 테스트에서
  // 정상적으로 수렴을 검증받는다(이 인덱스 메타데이터만 제외).
  IndicatorFamily.anchoredVwap: {
    'anchoredVwapAnchorIndex',
    'anchoredVwapAutoPeriodAnchorIndex',
  },
};

/// 사인파(변동성) + 완만한 트렌드 + 거래량 진동으로 만든 결정론적 OHLCV
/// 시계열. 실제 시세처럼 상승/하락을 반복해 EMA/RSI/ATR 재귀 지표가 여러
/// 번 수렴-역전을 겪도록 한다.
List<MarketChartBar> _syntheticBars({
  required int count,
  required double baseClose,
  required double trendPerBar,
  required double amplitude,
  required double phase,
}) {
  return [
    for (var i = 0; i < count; i += 1)
      _barAt(
        index: i,
        baseClose: baseClose,
        trendPerBar: trendPerBar,
        amplitude: amplitude,
        phase: phase,
      ),
  ];
}

MarketChartBar _barAt({
  required int index,
  required double baseClose,
  required double trendPerBar,
  required double amplitude,
  required double phase,
}) {
  final close =
      baseClose +
      trendPerBar * index +
      amplitude * math.sin(index * 0.11 + phase) +
      (amplitude * 0.35) * math.sin(index * 0.037 + phase * 1.7);
  final prevClose =
      baseClose +
      trendPerBar * (index - 1) +
      amplitude * math.sin((index - 1) * 0.11 + phase) +
      (amplitude * 0.35) * math.sin((index - 1) * 0.037 + phase * 1.7);
  final high = math.max(close, prevClose) + amplitude * 0.06 + 0.2;
  final low = math.max(1.0, math.min(close, prevClose) - amplitude * 0.06 - 0.2);
  final volume =
      500000 + (200000 * math.sin(index * 0.05 + phase)).abs().round();
  return MarketChartBar(
    time: _tradingDate(index),
    open: prevClose,
    high: high,
    low: low,
    close: math.max(1.0, close),
    volume: volume,
  );
}

DateTime _tradingDate(int index) {
  final firstMonday = DateTime.utc(2022, 1, 3);
  return firstMonday.add(Duration(days: (index ~/ 5) * 7 + index % 5));
}

/// [IndicatorStatus.value]와 [IndicatorStatus.metrics]의 모든 유한 숫자
/// 필드를 상대 오차 0.5%(작은 값은 절대 오차 1e-6) 내로 비교한다.
void _expectCloseEnough({
  required IndicatorFamily family,
  required String label,
  required double expected,
  required double actual,
}) {
  if (!expected.isFinite || !actual.isFinite) {
    expect(
      actual.isFinite,
      expected.isFinite,
      reason: '${family.name}.$label: 유한/비유한 여부가 갈렸다 '
          '(full=$expected, truncated=$actual)',
    );
    return;
  }
  final tolerance = math.max(expected.abs() * 0.005, 1e-6);
  expect(
    (actual - expected).abs(),
    lessThanOrEqualTo(tolerance),
    reason:
        '${family.name}.$label 워밍업 드리프트: full=$expected truncated=$actual '
        '(허용오차=$tolerance)',
  );
}

void main() {
  const fullCount = 800;
  const recentCount = 400;

  final bars = _syntheticBars(
    count: fullCount,
    baseClose: 120,
    trendPerBar: 0.03,
    amplitude: 18,
    phase: 0.4,
  );
  final benchmark = _syntheticBars(
    count: fullCount,
    baseClose: 300,
    trendPerBar: 0.05,
    amplitude: 25,
    phase: 1.1,
  );

  final truncatedBars = bars.sublist(fullCount - recentCount);
  final truncatedBenchmark = benchmark.sublist(fullCount - recentCount);

  test('전체 히스토리 vs 최근 400봉 절단 실행의 현재값이 지표별로 수렴한다', () {
    final fullStatuses = calculateIndicatorStatuses(
      bars: bars,
      benchmarkBars: benchmark,
    );
    final truncatedStatuses = calculateIndicatorStatuses(
      bars: truncatedBars,
      benchmarkBars: truncatedBenchmark,
    );

    expect(fullStatuses, hasLength(IndicatorFamily.values.length));
    expect(truncatedStatuses, hasLength(IndicatorFamily.values.length));

    for (final family in IndicatorFamily.values) {
      final full = fullStatuses.singleWhere((s) => s.family == family);
      final truncated = truncatedStatuses.singleWhere(
        (s) => s.family == family,
      );

      // 두 실행 모두 400봉 이상을 요구하는 지표는 없으므로(최대 requiredBars
      // 260) 둘 다 반드시 available이어야 한다 — 가용성 자체가 갈리면
      // requiredBars 계산이 절단 경계와 상호작용하는 버그다.
      expect(
        truncated.availability,
        full.availability,
        reason: '${family.name}: 절단 시 가용성이 달라짐 '
            '(full=${full.availability}, truncated=${truncated.availability})',
      );
      if (full.availability == IndicatorAvailability.unavailable) continue;

      if (_structurallyWindowDependent.contains(family)) {
        continue;
      }

      if (full.value != null && truncated.value != null) {
        _expectCloseEnough(
          family: family,
          label: 'value',
          expected: full.value!,
          actual: truncated.value!,
        );
      }

      if (_skipMetricsComparison.contains(family)) {
        continue;
      }

      final skippedMetricKeys =
          _structurallyWindowDependentMetricKeys[family] ?? const {};
      for (final key in full.metrics.keys) {
        if (skippedMetricKeys.contains(key)) continue;
        final truncatedValue = truncated.metrics[key];
        if (truncatedValue == null) continue;
        _expectCloseEnough(
          family: family,
          label: 'metrics.$key',
          expected: full.metrics[key]!,
          actual: truncatedValue,
        );
      }
    }
  });
}
