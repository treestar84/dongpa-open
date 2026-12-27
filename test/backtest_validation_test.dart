// backtest_validation.dart 회귀 테스트.
// - 결정론(동일 시드 -> 동일 결과)
// - 데이터 부족 -> null
// - 강한 드리프트 합성 시리즈 -> 낮은 p-value, 높은 probPositive
// - 무드리프트 대칭 시리즈 -> 높은 p-value
// - 단조 시리즈의 워크포워드 일관성 = 1.0
// - 비유한값(NaN/Infinity) 미발생
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_validation.dart';

List<double> _strongDriftSeries({int length = 100, int seed = 1}) {
  final random = math.Random(seed);
  return [
    for (var i = 0; i < length; i++)
      0.005 + (random.nextDouble() - 0.5) * 0.001,
  ];
}

List<double> _zeroDriftSymmetricSeries({int length = 100}) {
  return [for (var i = 0; i < length; i++) (i.isEven ? 0.01 : -0.01)];
}

List<double> _monotonicPositiveSeries({int length = 40, int seed = 7}) {
  final random = math.Random(seed);
  return [
    for (var i = 0; i < length; i++) 0.01 + (random.nextDouble() - 0.5) * 0.001,
  ];
}

void main() {
  group('runPermutationTest', () {
    test('20건 미만이면 null', () {
      expect(runPermutationTest(dailyReturns: List.filled(19, 0.001)), isNull);
    });

    test('동일 시드는 동일 결과(결정론)', () {
      final series = _strongDriftSeries();
      final a = runPermutationTest(dailyReturns: series, seed: 42);
      final b = runPermutationTest(dailyReturns: series, seed: 42);
      expect(a!.pValue, b!.pValue);
      expect(a.observedSharpe, b.observedSharpe);
      expect(a.observedCumulativeReturn, b.observedCumulativeReturn);
    });

    test('강한 드리프트 시리즈는 낮은 p-value', () {
      final series = _strongDriftSeries();
      final result = runPermutationTest(
        dailyReturns: series,
        permutations: 500,
      );
      expect(result, isNotNull);
      expect(result!.pValue, lessThan(0.05));
      expect(result.observedSharpe.isFinite, isTrue);
      expect(result.observedCumulativeReturn.isFinite, isTrue);
    });

    test('무드리프트 대칭 시리즈는 높은 p-value', () {
      final series = _zeroDriftSymmetricSeries();
      final result = runPermutationTest(
        dailyReturns: series,
        permutations: 500,
      );
      expect(result, isNotNull);
      expect(result!.pValue, greaterThan(0.1));
    });

    test('표준편차 0인 시리즈(모두 동일값)는 null', () {
      expect(runPermutationTest(dailyReturns: List.filled(30, 0.01)), isNull);
    });

    test('결과에 NaN/Infinity가 없다', () {
      final series = _strongDriftSeries();
      final result = runPermutationTest(dailyReturns: series);
      expect(result!.pValue.isFinite, isTrue);
      expect(result.observedSharpe.isFinite, isTrue);
      expect(result.observedCumulativeReturn.isFinite, isTrue);
    });
  });

  group('runBootstrapSharpeCi', () {
    test('20건 미만이면 null', () {
      expect(
        runBootstrapSharpeCi(dailyReturns: List.filled(19, 0.001)),
        isNull,
      );
    });

    test('동일 시드는 동일 결과(결정론)', () {
      final series = _strongDriftSeries();
      final a = runBootstrapSharpeCi(dailyReturns: series, seed: 42);
      final b = runBootstrapSharpeCi(dailyReturns: series, seed: 42);
      expect(a!.ci95Low, b!.ci95Low);
      expect(a.ci95High, b.ci95High);
      expect(a.probPositive, b.probPositive);
    });

    test('강한 드리프트 시리즈는 probPositive가 0.9 초과', () {
      final series = _strongDriftSeries();
      final result = runBootstrapSharpeCi(dailyReturns: series, resamples: 500);
      expect(result, isNotNull);
      expect(result!.probPositive, greaterThan(0.9));
      expect(result.ci95Low, lessThanOrEqualTo(result.ci95High));
    });

    test('표준편차 0인 시리즈는 null', () {
      expect(runBootstrapSharpeCi(dailyReturns: List.filled(30, 0.01)), isNull);
    });

    test('결과에 NaN/Infinity가 없다', () {
      final series = _strongDriftSeries();
      final result = runBootstrapSharpeCi(dailyReturns: series);
      expect(result!.ci95Low.isFinite, isTrue);
      expect(result.ci95High.isFinite, isTrue);
      expect(result.probPositive.isFinite, isTrue);
      expect(result.observedSharpe.isFinite, isTrue);
    });
  });

  group('runWalkForward', () {
    test('40건 미만이면 null', () {
      expect(runWalkForward(dailyReturns: List.filled(39, 0.001)), isNull);
    });

    test('단조 양의 수익률 시리즈의 일관성은 1.0', () {
      final series = _monotonicPositiveSeries();
      final result = runWalkForward(dailyReturns: series, segments: 4);
      expect(result, isNotNull);
      expect(result!.consistencyRate, 1.0);
      expect(result.segmentSharpes.every((s) => s != null && s > 0), isTrue);
    });

    test('무변동 구간은 음수 구간으로 세지 않고, 두 구간 미만이면 비교하지 않는다', () {
      final mixed = runWalkForward(
        dailyReturns: [
          ...List.filled(20, 0.0),
          ..._monotonicPositiveSeries(length: 40),
        ],
        segments: 3,
      )!;
      expect(mixed.segmentSharpes.first, isNull);
      expect(mixed.consistencyRate, 1);
      expect(runWalkForward(dailyReturns: List.filled(80, .001)), isNull);
    });

    test('구간이 20건 미만이 되지 않도록 segments를 자동으로 줄인다', () {
      final series = _monotonicPositiveSeries(length: 45, seed: 3);
      final result = runWalkForward(dailyReturns: series, segments: 10);
      expect(result, isNotNull);
      expect(result!.segments, greaterThanOrEqualTo(2));
      expect(result.segmentSharpes.length, result.segments);
    });

    test('결과에 NaN/Infinity가 없다', () {
      final series = _monotonicPositiveSeries();
      final result = runWalkForward(dailyReturns: series);
      for (final s in result!.segmentSharpes) {
        expect(s?.isFinite, isTrue);
      }
      expect(result.consistencyRate.isFinite, isTrue);
    });
  });

  group('Isolate 래퍼', () {
    test('runPermutationTestInIsolate는 동기 버전과 동일한 결과', () async {
      final series = _strongDriftSeries();
      final sync = runPermutationTest(dailyReturns: series);
      final async = await runPermutationTestInIsolate(dailyReturns: series);
      expect(async!.pValue, sync!.pValue);
      expect(async.observedSharpe, sync.observedSharpe);
    });

    test('runBootstrapSharpeCiInIsolate는 동기 버전과 동일한 결과', () async {
      final series = _strongDriftSeries();
      final sync = runBootstrapSharpeCi(dailyReturns: series);
      final async = await runBootstrapSharpeCiInIsolate(dailyReturns: series);
      expect(async!.ci95Low, sync!.ci95Low);
      expect(async.ci95High, sync.ci95High);
    });
  });

  group('경계 입력', () {
    test('전부 0인 수익률은 null(표준편차 0)', () {
      expect(runPermutationTest(dailyReturns: List.filled(30, 0.0)), isNull);
      expect(runBootstrapSharpeCi(dailyReturns: List.filled(30, 0.0)), isNull);
    });
  });
}
