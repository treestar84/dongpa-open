import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

double _sumMetrics(Map<String, double> metrics, List<String> keys) {
  return keys.fold(0.0, (sum, key) => sum + metrics[key]!);
}

double _weightedFollowThrough(Map<String, double> metrics) {
  return (metrics['squeezeFollowThroughChangeScore']! * 0.18) +
      (metrics['squeezeFollowThroughBasisScore']! * 0.16) +
      (metrics['squeezeFollowThroughRangeScore']! * 0.18) +
      (metrics['squeezeFollowThroughBandScore']! * 0.18) +
      (metrics['squeezeFollowThroughTimingScore']! * 0.12) +
      (metrics['squeezeFollowThroughAlignmentScore']! * 0.12) +
      (metrics['squeezeFollowThroughFireScore']! * 0.06);
}

void main() {
  group('Squeeze Momentum LazyBear parity', () {
    test('matches Bollinger/Keltner squeeze and linreg momentum formula', () {
      final bars = _squeezeBars();
      final oracle = _LazyBearOracle(bars);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['momentum'], closeTo(oracle.momentum(), 1e-10));
      expect(
        status.metrics['previousMomentum'],
        closeTo(oracle.previousMomentum(), 1e-10),
      );
      expect(status.metrics['bbUpper'], closeTo(oracle.bbUpper(), 1e-10));
      expect(status.metrics['bbLower'], closeTo(oracle.bbLower(), 1e-10));
      expect(status.metrics['kcUpper'], closeTo(oracle.kcUpper(), 1e-10));
      expect(status.metrics['kcLower'], closeTo(oracle.kcLower(), 1e-10));
      expect(status.metrics['squeezeOn'], oracle.squeezeOn() ? 1 : 0);
      expect(status.metrics['squeezeOff'], oracle.squeezeOff() ? 1 : 0);
      expect(status.metrics['noSqueeze'], oracle.noSqueeze() ? 1 : 0);
      expect(
        status.metrics['squeezeCompressionRatio'],
        closeTo(oracle.compressionRatio(), 1e-10),
      );
      expect(
        status.metrics['squeezeCompressionPercent'],
        closeTo(oracle.compressionPercent(), 1e-10),
      );
      expect(status.metrics['squeezeCompressionDepth'], oracle.depth());
      expect(status.metrics['squeezeOnBars'], oracle.squeezeOnBars());
      expect(status.metrics['squeezeReleaseBars'], oracle.squeezeReleaseBars());
      expect(status.metrics['squeezeFireDirection'], oracle.fireDirection());
      expect(status.metrics['squeezeFireScore'], oracle.fireScore());
      expect(
        status.metrics['squeezeSetupQualityScore'],
        closeTo(oracle.setupQualityScore(), 1e-10),
      );
      expect(
        status.metrics['squeezeSetupQualityScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'squeezeSetupCompressionScore',
            'squeezeSetupDepthScore',
            'squeezeSetupDurationScore',
            'squeezeSetupPhaseScore',
            'squeezeSetupAccelerationScore',
            'squeezeSetupStateScore',
          ]),
          1e-10,
        ),
      );
      expect(
        status.metrics['squeezeFailureRiskScore'],
        closeTo(oracle.failureRiskScore(), 1e-10),
      );
      expect(
        status.metrics['squeezeFailureRiskScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'squeezeFailureShallowCompressionRisk',
            'squeezeFailureStaleCompressionRisk',
            'squeezeFailureReleaseRisk',
            'squeezeFailureMomentumRisk',
            'squeezeFailureAccelerationRisk',
            'squeezeFailureZeroCrossRisk',
          ]),
          1e-10,
        ),
      );
      expect(
        status.metrics['momentumDelta'],
        closeTo(oracle.momentumDelta(), 1e-10),
      );
      expect(
        status.metrics['previousMomentumDelta'],
        closeTo(oracle.previousMomentumDelta()!, 1e-10),
      );
      expect(
        status.metrics['momentumAcceleration'],
        closeTo(oracle.momentumAcceleration()!, 1e-10),
      );
      expect(status.metrics['momentumPhase'], oracle.momentumPhase());
      expect(status.metrics['momentumZeroCross'], oracle.zeroCross());
      expect(status.metrics['squeezeClose'], closeTo(bars.last.close, 1e-10));
      expect(
        status.metrics['squeezePreviousClose'],
        closeTo(bars[bars.length - 2].close, 1e-10),
      );
      expect(
        status.metrics['squeezeCloseChangePct'],
        closeTo(oracle.closeChangePct(), 1e-10),
      );
      expect(status.metrics['squeezeBasis'], closeTo(oracle.basis(), 1e-10));
      expect(
        status.metrics['squeezeBasisDistancePct'],
        closeTo(oracle.basisDistancePct(), 1e-10),
      );
      expect(
        status.metrics['squeezePriceRangeHigh20'],
        closeTo(oracle.rangeHigh20(), 1e-10),
      );
      expect(
        status.metrics['squeezePriceRangeLow20'],
        closeTo(oracle.rangeLow20(), 1e-10),
      );
      expect(
        status.metrics['squeezePricePosition20Pct'],
        closeTo(oracle.rangePosition20Pct(), 1e-10),
      );
      expect(
        status.metrics['squeezeUpperBreakPct'],
        closeTo(oracle.upperBreakPct(), 1e-10),
      );
      expect(
        status.metrics['squeezeLowerBreakPct'],
        closeTo(oracle.lowerBreakPct(), 1e-10),
      );
      expect(status.metrics['squeezePriceDirection'], oracle.priceDirection());
      expect(status.metrics['squeezePriceAlignment'], oracle.priceAlignment());
      expect(
        status.metrics['squeezeFollowThroughScore'],
        closeTo(oracle.followThroughScore(), 1e-10),
      );
      expect(
        status.metrics['squeezeFollowThroughScore'],
        closeTo(_weightedFollowThrough(status.metrics), 1e-10),
      );
    });

    test(
      'reports squeeze-on with positive momentum as healthy compression',
      () {
        final bars = _squeezeOnPositiveMomentumBars();

        final status = calculateIndicatorStatuses(
          bars: bars,
          benchmarkBars: const [],
        ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

        expect(status.metrics['squeezeOn'], 1);
        expect(status.metrics['momentum'], greaterThan(0));
        expect(status.state, IndicatorSignalState.healthy);
        expect(status.reason, contains('Squeeze On'));
      },
    );

    test('scores flat zero momentum as unconfirmed rather than aligned', () {
      final bars = _flatSqueezeBars();

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

      expect(status.metrics['momentum'], closeTo(0, 1e-10));
      expect(status.metrics['momentumDelta'], closeTo(0, 1e-10));
      expect(status.metrics['momentumAcceleration'], closeTo(0, 1e-10));
      expect(status.metrics['momentumPhase'], 0);
      expect(
        status.metrics['squeezeSetupQualityScore'],
        closeTo(_LazyBearOracle(bars).setupQualityScore(), 1e-10),
      );
      expect(
        status.metrics['squeezeFailureRiskScore'],
        closeTo(_LazyBearOracle(bars).failureRiskScore(), 1e-10),
      );
      expect(status.metrics['squeezeSetupQualityScore'], lessThan(80));
      expect(status.metrics['squeezeFailureRiskScore'], greaterThan(25));
      expect(status.metrics['squeezePriceAlignment'], 0);
      expect(status.metrics['squeezeFollowThroughScore'], 0);
    });

    test('does not score price follow-through before squeeze-off release', () {
      final bars = _squeezeOnPositiveMomentumBars();

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

      expect(status.metrics['squeezeOn'], 1);
      expect(status.metrics['squeezeReleaseBars'], 0);
      expect(status.metrics['squeezeFireDirection'], 0);
      expect(status.metrics['squeezePriceAlignment'], 0);
      expect(status.metrics['squeezeFollowThroughScore'], 0);
    });

    test('keeps squeeze unavailable until nested LazyBear windows exist', () {
      final bars = _squeezeBars().take(38).toList();

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('39개 필요'));
    });

    test('calculates the first valid LazyBear momentum at 39 bars', () {
      final bars = _squeezeBars().take(39).toList();
      final oracle = _LazyBearOracle(bars);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['momentum'], closeTo(oracle.momentum(), 1e-10));
      expect(status.metrics['previousMomentum'], 0);
      expect(status.metrics['previousMomentumDelta'], isNull);
      expect(status.metrics['momentumAcceleration'], isNull);
    });

    test('rejects non-finite OHLC data before LazyBear windows run', () {
      final bars = _squeezeBars();
      bars[bars.length - 1] = MarketChartBar(
        time: bars.last.time,
        open: double.nan,
        high: bars.last.high,
        low: bars.last.low,
        close: bars.last.close,
        volume: bars.last.volume,
      );

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('비정상'));
    });

    test('rejects malformed high-low candles before calculation', () {
      final bars = _squeezeBars();
      bars[bars.length - 1] = MarketChartBar(
        time: bars.last.time,
        open: bars.last.open,
        high: bars.last.low - 1,
        low: bars.last.low,
        close: bars.last.close,
        volume: bars.last.volume,
      );

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.squeezeMomentum);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('비정상'));
    });
  });
}

final class _LazyBearOracle {
  const _LazyBearOracle(this.bars);

  static const length = 20;
  static const mult = 2.0;
  static const lengthKC = 20;
  static const multKC = 1.5;

  final List<MarketChartBar> bars;

  double momentum() => _momentumAt(bars.length - 1);

  double previousMomentum() =>
      bars.length <= length ? 0 : _momentumAt(bars.length - 2);

  double bbUpper() {
    final closes = _windowCloses(bars.length - 1, length);
    final basis = _average(closes);
    return basis + _standardDeviation(closes, basis) * mult;
  }

  double bbLower() {
    final closes = _windowCloses(bars.length - 1, length);
    final basis = _average(closes);
    return basis - _standardDeviation(closes, basis) * mult;
  }

  double kcUpper() => _kcMiddle() + _rangeAverage() * multKC;

  double kcLower() => _kcMiddle() - _rangeAverage() * multKC;

  bool squeezeOn() => bbLower() > kcLower() && bbUpper() < kcUpper();

  bool squeezeOff() => bbLower() < kcLower() && bbUpper() > kcUpper();

  bool noSqueeze() => !squeezeOn() && !squeezeOff();

  double compressionRatio() {
    final width = kcUpper() - kcLower();
    if (width == 0) return 0;
    return (bbUpper() - bbLower()) / width;
  }

  double compressionPercent() => (1 - compressionRatio()) * 100;

  double depth() {
    final ratio = compressionRatio();
    if (ratio < 0.50) return 3;
    if (ratio < 0.75) return 2;
    if (ratio < 1.00) return 1;
    return 0;
  }

  double momentumDelta() => momentum() - previousMomentum();

  double? previousMomentumDelta() {
    final latestIndex = bars.length - 1;
    if (latestIndex < 40) return null;
    return _momentumAt(latestIndex - 1) - _momentumAt(latestIndex - 2);
  }

  double? momentumAcceleration() {
    final previousDelta = previousMomentumDelta();
    if (previousDelta == null) return null;
    return momentumDelta() - previousDelta;
  }

  double zeroCross() {
    final previous = previousMomentum();
    final current = momentum();
    if (previous <= 0 && current > 0) return 1;
    if (previous >= 0 && current < 0) return -1;
    return 0;
  }

  double fireDirection() {
    if (squeezeReleaseBars() <= 0) return 0;
    if (momentum() > 0 && momentumDelta() > 0) return 1;
    if (momentum() < 0 && momentumDelta() < 0) return -1;
    return 0;
  }

  double fireScore() {
    final releaseBars = squeezeReleaseBars();
    final direction = fireDirection();
    if (releaseBars <= 0 || releaseBars > 5 || direction == 0) return 0;
    final timingScore = releaseBars <= 3 ? 30 : 10;
    final phase = momentumPhase();
    final phaseScore = phase == 2 || phase == -2 ? 45 : 25;
    final cross = zeroCross();
    final crossScore =
        (direction > 0 && cross > 0) || (direction < 0 && cross < 0) ? 25 : 10;
    return (timingScore + phaseScore + crossScore).toDouble();
  }

  double setupQualityScore() {
    final compressionScore =
        (compressionPercent().clamp(0.0, 50.0) / 50.0) * 30;
    final depthScore = (depth() / 3.0).clamp(0.0, 1.0) * 20;
    final durationScore = (squeezeOnBars() / 8.0).clamp(0.0, 1.0) * 20;
    final acceleration = momentumAcceleration();
    final accelerationScore = acceleration == null
        ? 5.0
        : _sameNonZeroSign(acceleration, momentumDelta())
        ? 10.0
        : 0.0;
    final phaseScore = momentumDelta() == 0
        ? 0.0
        : momentumPhase() == 2 || momentumPhase() == -2
        ? 15.0
        : 8.0;
    final stateScore = squeezeOn()
        ? momentumDelta() != 0
              ? 5.0
              : 0.0
        : fireScore() * 0.05;
    return (compressionScore +
            depthScore +
            durationScore +
            phaseScore +
            accelerationScore +
            stateScore)
        .clamp(0.0, 100.0);
  }

  double failureRiskScore() {
    final shallowCompressionRisk = (1.0 - (depth() / 3.0).clamp(0.0, 1.0)) * 25;
    final staleCompressionRisk = squeezeOnBars() > 8
        ? ((squeezeOnBars() - 8.0) / 8.0).clamp(0.0, 1.0) * 20
        : squeezeOnBars() > 0
        ? 8.0
        : 0.0;
    final releaseRisk = squeezeReleaseBars() > 0
        ? ((100.0 - fireScore()) / 100.0) * 25
        : squeezeOn()
        ? 10.0
        : 12.0;
    final momentumRisk = fireDirection() == 0 && squeezeReleaseBars() > 0
        ? 15.0
        : _sameNonZeroSign(momentumDelta(), momentum())
        ? 0.0
        : 10.0;
    final acceleration = momentumAcceleration();
    final accelerationRisk = acceleration == null
        ? 5.0
        : _sameNonZeroSign(acceleration, momentumDelta())
        ? 0.0
        : 10.0;
    final zeroCrossRisk = zeroCross() == 0 && squeezeReleaseBars() > 0
        ? 5.0
        : 0.0;
    return (shallowCompressionRisk +
            staleCompressionRisk +
            releaseRisk +
            momentumRisk +
            accelerationRisk +
            zeroCrossRisk)
        .clamp(0.0, 100.0);
  }

  bool _sameNonZeroSign(double left, double right) {
    return left != 0 && right != 0 && left.sign == right.sign;
  }

  double momentumPhase() {
    final latest = momentum();
    final previous = previousMomentum();
    if (latest == 0) return 0;
    if (latest > 0 && latest >= previous) return 2;
    if (latest > 0) return 1;
    if (latest < previous) return -2;
    return -1;
  }

  double squeezeOnBars() {
    var count = 0;
    for (var index = bars.length - 1; index >= 38; index -= 1) {
      if (!_squeezeOnAt(index)) break;
      count += 1;
    }
    return count.toDouble();
  }

  double squeezeReleaseBars() {
    if (squeezeOn() || !squeezeOff()) return 0;
    for (var index = bars.length - 2; index >= 38; index -= 1) {
      if (_squeezeOnAt(index)) {
        return (bars.length - 1 - index).toDouble();
      }
    }
    return 0;
  }

  double closeChangePct() {
    final previous = bars[bars.length - 2].close;
    if (previous == 0) return 0;
    return ((bars.last.close / previous) - 1) * 100;
  }

  double basis() => _average(_windowCloses(bars.length - 1, length));

  double basisDistancePct() {
    final basisValue = basis();
    if (basisValue == 0) return 0;
    return ((bars.last.close / basisValue) - 1) * 100;
  }

  double rangeHigh20() => _highest(bars.length - 1, length);

  double rangeLow20() => _lowest(bars.length - 1, length);

  double rangePosition20Pct() {
    final rangeWidth = rangeHigh20() - rangeLow20();
    if (rangeWidth == 0) return 50;
    return ((bars.last.close - rangeLow20()) / rangeWidth * 100).clamp(
      0.0,
      100.0,
    );
  }

  double upperBreakPct() {
    final upper = bbUpper();
    if (upper == 0) return 0;
    return ((bars.last.close / upper) - 1) * 100;
  }

  double lowerBreakPct() {
    final lower = bbLower();
    if (lower == 0) return 0;
    return ((bars.last.close / lower) - 1) * 100;
  }

  double priceDirection() {
    final change = closeChangePct();
    if (change > 0) return 1;
    if (change < 0) return -1;
    return 0;
  }

  double priceAlignment() {
    final direction = fireDirection();
    final price = priceDirection();
    if (squeezeReleaseBars() <= 0 || direction == 0 || price == 0) return 0;
    return direction == price ? 1 : -1;
  }

  double followThroughScore() {
    final releaseBars = squeezeReleaseBars();
    final releaseDirection = releaseBars > 0 ? fireDirection() : 0.0;
    if (releaseBars <= 0 || releaseDirection == 0) return 0;
    final directionalChange = closeChangePct() * releaseDirection;
    final changeScore = ((directionalChange + 0.25) / 2.25 * 100).clamp(
      0.0,
      100.0,
    );
    final basisScore =
        ((basisDistancePct() * releaseDirection + 1.0) / 3.0 * 100).clamp(
          0.0,
          100.0,
        );
    final rangeScore = releaseDirection > 0
        ? ((rangePosition20Pct() - 50.0) / 35.0 * 100).clamp(0.0, 100.0)
        : ((50.0 - rangePosition20Pct()) / 35.0 * 100).clamp(0.0, 100.0);
    final bandMargin = releaseDirection > 0
        ? upperBreakPct()
        : -lowerBreakPct();
    final bandScore = ((bandMargin + 1.0) / 2.0 * 100).clamp(0.0, 100.0);
    final timingScore = releaseBars <= 3
        ? 100.0
        : releaseBars <= 5
        ? 70.0
        : 30.0;
    final alignment = priceAlignment();
    final alignmentScore = alignment > 0
        ? 100.0
        : alignment < 0
        ? 0.0
        : 45.0;
    final fireScore = fireDirection() == releaseDirection ? 100.0 : 45.0;
    return (changeScore * 0.18) +
        (basisScore * 0.16) +
        (rangeScore * 0.18) +
        (bandScore * 0.18) +
        (timingScore * 0.12) +
        (alignmentScore * 0.12) +
        (fireScore * 0.06);
  }

  bool _squeezeOnAt(int endIndex) {
    final closes = _windowCloses(endIndex, length);
    final basis = _average(closes);
    final deviation = _standardDeviation(closes, basis);
    final bbUpper = basis + deviation * mult;
    final bbLower = basis - deviation * mult;
    final kcMiddle = _average(_windowCloses(endIndex, lengthKC));
    final rangeAverage = _average([
      for (var index = endIndex - lengthKC + 1; index <= endIndex; index += 1)
        _trueRange(index),
    ]);
    final kcUpper = kcMiddle + rangeAverage * multKC;
    final kcLower = kcMiddle - rangeAverage * multKC;
    return bbLower > kcLower && bbUpper < kcUpper;
  }

  double _momentumAt(int endIndex) {
    final source = <double>[
      for (var index = endIndex - lengthKC + 1; index <= endIndex; index += 1)
        bars[index].close -
            _average([
              _average([_highest(index, lengthKC), _lowest(index, lengthKC)]),
              _average(_windowCloses(index, lengthKC)),
            ]),
    ];
    return _linearRegression(source);
  }

  double _kcMiddle() => _average(_windowCloses(bars.length - 1, lengthKC));

  double _rangeAverage() {
    return _average([
      for (var index = bars.length - lengthKC; index < bars.length; index += 1)
        _trueRange(index),
    ]);
  }

  double _trueRange(int index) {
    if (index == 0) return bars[index].high - bars[index].low;
    return _max(
      bars[index].high - bars[index].low,
      _max(
        (bars[index].high - bars[index - 1].close).abs(),
        (bars[index].low - bars[index - 1].close).abs(),
      ),
    );
  }

  List<double> _windowCloses(int endIndex, int period) {
    return [
      for (var index = endIndex - period + 1; index <= endIndex; index += 1)
        bars[index].close,
    ];
  }

  double _highest(int endIndex, int period) {
    return [
      for (var index = endIndex - period + 1; index <= endIndex; index += 1)
        bars[index].high,
    ].reduce(_max);
  }

  double _lowest(int endIndex, int period) {
    return [
      for (var index = endIndex - period + 1; index <= endIndex; index += 1)
        bars[index].low,
    ].reduce((left, right) => left < right ? left : right);
  }

  double _linearRegression(List<double> values) {
    final xAverage = (values.length - 1) / 2;
    final yAverage = _average(values);
    var numerator = 0.0;
    var denominator = 0.0;
    for (var index = 0; index < values.length; index += 1) {
      final xDelta = index - xAverage;
      numerator += xDelta * (values[index] - yAverage);
      denominator += xDelta * xDelta;
    }
    final slope = denominator == 0 ? 0.0 : numerator / denominator;
    final intercept = yAverage - slope * xAverage;
    return intercept + slope * (values.length - 1);
  }

  double _standardDeviation(List<double> values, double averageValue) {
    final variance =
        values
            .map((value) {
              final delta = value - averageValue;
              return delta * delta;
            })
            .reduce((left, right) => left + right) /
        values.length;
    return math.sqrt(variance);
  }

  double _average(List<double> values) {
    return values.reduce((left, right) => left + right) / values.length;
  }

  double _max(double left, double right) => left > right ? left : right;
}

List<MarketChartBar> _squeezeBars() {
  return [
    for (var index = 0; index < 45; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 1, 2).add(Duration(days: index)),
        open: 90 + index * 0.45 + math.sin(index / 3) * 0.4,
        high: 92 + index * 0.48 + math.sin(index / 2) * 1.1,
        low: 88 + index * 0.42 - math.cos(index / 4) * 0.9,
        close: 90 + index * 0.50 + math.sin(index / 5) * 1.6,
        volume: 1000000 + index * 12000,
      ),
  ];
}

List<MarketChartBar> _squeezeOnPositiveMomentumBars() {
  return [
    for (var index = 0; index < 45; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 3, 2).add(Duration(days: index)),
        open: 100 + index * 0.08,
        high: 105 + index * 0.09,
        low: 95 + index * 0.07,
        close:
            100 +
            index * 0.12 +
            math.max(0, index - 35) * 0.35 +
            math.sin(index / 2) * 0.25,
        volume: 900000 + index * 8000,
      ),
  ];
}

List<MarketChartBar> _flatSqueezeBars() {
  return [
    for (var index = 0; index < 45; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 4, 2).add(Duration(days: index)),
        open: 100,
        high: 101,
        low: 99,
        close: 100,
        volume: 800000 + index * 1000,
      ),
  ];
}
