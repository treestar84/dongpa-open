// 지표 의미색상 헬퍼. "양수=녹색"을 맹목 적용하지 않고 지표별 임계 기반으로
// 긍정/중립/부정을 판정한다. 순수 함수만 담는다 — 위젯·상태·엔진을 참조하지 않는다.
//
// 임계값은 백테스트 리포트에서 통용되는 대략적 경험칙이며 report-only 표시용
// 판정일 뿐 전략 설정이나 주문을 자동 변경하지 않는다.
import 'package:flutter/material.dart';

import '../theme/colors.dart';

/// 지표 판정 결과.
enum MetricSentiment { positive, neutral, negative }

/// 임계·방향이 다른 지표 종류. 방향이 무의미한 순수 카운트/노출 지표는
/// 여기에 넣지 않는다(그런 값은 항상 중립으로 표시한다).
enum MetricKind {
  /// 수익률류(총수익률·CAGR·기대값): 0 초과 긍정, 0 미만 부정.
  totalReturn,
  cagr,
  expectancy,

  /// 위험조정 수익비율(Sharpe·Sortino·Calmar): 1 이상 긍정, 0 미만 부정.
  sharpe,
  sortino,
  calmar,

  /// 최대낙폭. 양수 분율(크기)로 전달한다. 0.2 이상 부정, 0.1 이하 긍정.
  maxDrawdown,

  /// 승률: 0.5 이상 긍정, 0.4 미만 부정.
  winRate,

  /// Profit Factor: 1.5 이상 긍정, 1.0 미만 부정.
  profitFactor,

  /// 순열검정 p-value(낮을수록 좋음): 0.05 이하 긍정, 0.1 초과 부정.
  permutationPValue,

  /// 부트스트랩 양수확률: 0.9 이상 긍정, 0.6 미만 부정.
  probPositive,

  /// 워크포워드 일관성: 0.75 이상 긍정, 0.5 미만 부정.
  consistencyRate,
}

/// 값이 클수록 좋은 지표인지 여부(델타 비교 방향 판정에 쓴다). 최대낙폭과
/// p-value만 낮을수록 좋다.
bool metricHigherIsBetter(MetricKind kind) => switch (kind) {
  MetricKind.maxDrawdown || MetricKind.permutationPValue => false,
  _ => true,
};

/// [kind] 지표의 [value]를 임계 기반으로 판정한다. 비유한값은 중립.
MetricSentiment metricSentiment(MetricKind kind, double value) {
  if (!value.isFinite) return MetricSentiment.neutral;
  switch (kind) {
    case MetricKind.totalReturn:
    case MetricKind.cagr:
    case MetricKind.expectancy:
      if (value > 0) return MetricSentiment.positive;
      if (value < 0) return MetricSentiment.negative;
      return MetricSentiment.neutral;
    case MetricKind.sharpe:
    case MetricKind.sortino:
    case MetricKind.calmar:
      if (value >= 1.0) return MetricSentiment.positive;
      if (value < 0.0) return MetricSentiment.negative;
      return MetricSentiment.neutral;
    case MetricKind.maxDrawdown:
      if (value >= 0.2) return MetricSentiment.negative;
      if (value <= 0.1) return MetricSentiment.positive;
      return MetricSentiment.neutral;
    case MetricKind.winRate:
      if (value >= 0.5) return MetricSentiment.positive;
      if (value < 0.4) return MetricSentiment.negative;
      return MetricSentiment.neutral;
    case MetricKind.profitFactor:
      if (value >= 1.5) return MetricSentiment.positive;
      if (value < 1.0) return MetricSentiment.negative;
      return MetricSentiment.neutral;
    case MetricKind.permutationPValue:
      if (value <= 0.05) return MetricSentiment.positive;
      if (value > 0.1) return MetricSentiment.negative;
      return MetricSentiment.neutral;
    case MetricKind.probPositive:
      if (value >= 0.9) return MetricSentiment.positive;
      if (value < 0.6) return MetricSentiment.negative;
      return MetricSentiment.neutral;
    case MetricKind.consistencyRate:
      if (value >= 0.75) return MetricSentiment.positive;
      if (value < 0.5) return MetricSentiment.negative;
      return MetricSentiment.neutral;
  }
}

/// 두 실행 값의 델타를 지표 방향([metricHigherIsBetter])에 맞춰 판정한다.
/// baseline과 같으면 중립, 방향상 나아졌으면 긍정, 나빠졌으면 부정.
MetricSentiment metricDeltaSentiment(
  MetricKind kind,
  double baseline,
  double value,
) {
  if (!baseline.isFinite || !value.isFinite) return MetricSentiment.neutral;
  if (value == baseline) return MetricSentiment.neutral;
  final improved = metricHigherIsBetter(kind)
      ? value > baseline
      : value < baseline;
  return improved ? MetricSentiment.positive : MetricSentiment.negative;
}

/// 판정을 앱 색상으로 매핑한다. 긍정=positive(핑크), 부정=negative(파랑),
/// 중립=textPrimary. 등락/손익 축과 동일한 단일 색 규칙을 따른다.
Color metricSentimentColor(MetricSentiment sentiment) => switch (sentiment) {
  MetricSentiment.positive => AppColors.positive,
  MetricSentiment.negative => AppColors.negative,
  MetricSentiment.neutral => AppColors.textPrimary,
};

/// [kind]/[value]를 곧바로 색으로 변환하는 단축 헬퍼.
Color metricValueColor(MetricKind kind, double value) =>
    metricSentimentColor(metricSentiment(kind, value));
