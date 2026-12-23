// metric_sentiment.dart 순수 판정 테스트. 지표별 임계·방향이 의미대로
// 동작하는지 검증한다.
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/widgets/metric_sentiment.dart';

void main() {
  test('수익률류는 부호로 판정한다', () {
    expect(metricSentiment(MetricKind.totalReturn, 0.1), MetricSentiment.positive);
    expect(metricSentiment(MetricKind.totalReturn, -0.1), MetricSentiment.negative);
    expect(metricSentiment(MetricKind.totalReturn, 0), MetricSentiment.neutral);
  });

  test('샤프류는 1 이상 긍정·0 미만 부정·그 사이 중립', () {
    expect(metricSentiment(MetricKind.sharpe, 1.2), MetricSentiment.positive);
    expect(metricSentiment(MetricKind.sharpe, 0.5), MetricSentiment.neutral);
    expect(metricSentiment(MetricKind.sharpe, -0.1), MetricSentiment.negative);
  });

  test('최대낙폭은 클수록 부정(방향 반전)', () {
    expect(metricSentiment(MetricKind.maxDrawdown, 0.25), MetricSentiment.negative);
    expect(metricSentiment(MetricKind.maxDrawdown, 0.08), MetricSentiment.positive);
    expect(metricSentiment(MetricKind.maxDrawdown, 0.15), MetricSentiment.neutral);
  });

  test('p-value는 낮을수록 긍정', () {
    expect(
      metricSentiment(MetricKind.permutationPValue, 0.02),
      MetricSentiment.positive,
    );
    expect(
      metricSentiment(MetricKind.permutationPValue, 0.3),
      MetricSentiment.negative,
    );
  });

  test('비유한값은 중립', () {
    expect(metricSentiment(MetricKind.sharpe, double.nan), MetricSentiment.neutral);
    expect(
      metricSentiment(MetricKind.sharpe, double.infinity),
      MetricSentiment.neutral,
    );
  });

  test('higherIsBetter는 낙폭·p-value만 false', () {
    expect(metricHigherIsBetter(MetricKind.maxDrawdown), isFalse);
    expect(metricHigherIsBetter(MetricKind.permutationPValue), isFalse);
    expect(metricHigherIsBetter(MetricKind.sharpe), isTrue);
    expect(metricHigherIsBetter(MetricKind.totalReturn), isTrue);
  });

  test('델타는 지표 방향에 맞춰 판정한다', () {
    // 샤프는 클수록 좋음: 증가=긍정.
    expect(
      metricDeltaSentiment(MetricKind.sharpe, 1.0, 1.4),
      MetricSentiment.positive,
    );
    expect(
      metricDeltaSentiment(MetricKind.sharpe, 1.4, 1.0),
      MetricSentiment.negative,
    );
    // 낙폭은 작을수록 좋음: 증가=부정.
    expect(
      metricDeltaSentiment(MetricKind.maxDrawdown, 0.1, 0.2),
      MetricSentiment.negative,
    );
    expect(
      metricDeltaSentiment(MetricKind.maxDrawdown, 0.2, 0.1),
      MetricSentiment.positive,
    );
    // 동일하면 중립.
    expect(
      metricDeltaSentiment(MetricKind.sharpe, 1.0, 1.0),
      MetricSentiment.neutral,
    );
  });
}
