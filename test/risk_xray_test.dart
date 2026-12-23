// risk_xray.dart 회귀 테스트.
// - 데이터 부족 -> null
// - var99 >= var95, es95 >= var95, es99 >= var99
// - 하방편차/연환산 변동성/트레이드 빈도 계산
// - 비유한값(NaN/Infinity) 미발생, 전부 0인 수익률도 안전 처리
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/risk_xray.dart';

List<double> _volatileSeries({int length = 100, int seed = 5}) {
  final random = math.Random(seed);
  return [
    for (var i = 0; i < length; i++)
      (random.nextDouble() - 0.5) * 0.04 - 0.001, // 약한 음의 드리프트 + 변동성
  ];
}

void main() {
  group('computeRiskXray', () {
    test('20건 미만이면 null', () {
      expect(
        computeRiskXray(
          dailyReturns: List.filled(19, 0.001),
          tradePnls: const [],
          initialCapital: 1000,
        ),
        isNull,
      );
    });

    test('var99는 var95 이상, es는 각 var 이상', () {
      final series = _volatileSeries();
      final result = computeRiskXray(
        dailyReturns: series,
        tradePnls: List.filled(20, 5.0),
        initialCapital: 1000,
      );
      expect(result, isNotNull);
      expect(result!.var99, greaterThanOrEqualTo(result.var95));
      expect(result.es95, greaterThanOrEqualTo(result.var95));
      expect(result.es99, greaterThanOrEqualTo(result.var99));
      expect(result.var95, greaterThanOrEqualTo(0));
      expect(result.var99, greaterThanOrEqualTo(0));
    });

    test('tradesPerYear는 트레이드 수 / (일수/252)', () {
      final series = List.filled(252, 0.001);
      final result = computeRiskXray(
        dailyReturns: series,
        tradePnls: List.filled(50, 1.0),
        initialCapital: 1000,
      );
      expect(result, isNotNull);
      expect(result!.tradesPerYear, closeTo(50, 1e-9));
    });

    test('downsideDeviation은 음의 수익률만 반영한다(전부 양수면 0)', () {
      final series = List.filled(30, 0.01);
      final result = computeRiskXray(
        dailyReturns: series,
        tradePnls: const [],
        initialCapital: 1000,
      );
      expect(result, isNotNull);
      expect(result!.downsideDeviation, 0.0);
      // 표준편차 0이라 annualVolatility도 0.
      expect(result.annualVolatility, 0.0);
    });

    test('전부 0인 수익률도 NaN 없이 안전 처리된다', () {
      final result = computeRiskXray(
        dailyReturns: List.filled(30, 0.0),
        tradePnls: const [],
        initialCapital: 1000,
      );
      expect(result, isNotNull);
      expect(result!.var95, 0.0);
      expect(result.var99, 0.0);
      expect(result.es95, 0.0);
      expect(result.es99, 0.0);
      expect(result.downsideDeviation, 0.0);
      expect(result.annualVolatility, 0.0);
    });

    test('결과에 NaN/Infinity가 없다', () {
      final series = _volatileSeries();
      final result = computeRiskXray(
        dailyReturns: series,
        tradePnls: List.filled(10, -3.0),
        initialCapital: 1000,
      );
      expect(result!.var95.isFinite, isTrue);
      expect(result.var99.isFinite, isTrue);
      expect(result.es95.isFinite, isTrue);
      expect(result.es99.isFinite, isTrue);
      expect(result.downsideDeviation.isFinite, isTrue);
      expect(result.annualVolatility.isFinite, isTrue);
      expect(result.tradesPerYear.isFinite, isTrue);
    });
  });
}
