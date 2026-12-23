import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/relative_strength_calculators.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('Mansfield RS weekly Stage Analysis parity', () {
    test(
      'aggregates daily bars to weekly closes before 52 period Mansfield',
      () {
        final bars = _dailyBars(
          firstMonday: DateTime.utc(2025, 1, 6),
          weeks: 60,
          closeAt: (week, day) => 80 + week * 1.8 + day * 0.15,
        );
        final benchmark = _dailyBars(
          firstMonday: DateTime.utc(2025, 1, 6),
          weeks: 60,
          closeAt: (week, day) => 300 + week * 0.75 + day * 0.05,
        );
        final expected = _weeklyMansfieldOracle(bars, benchmark);

        final status =
            calculateIndicatorStatuses(
              bars: bars,
              benchmarkBars: benchmark,
            ).singleWhere(
              (item) =>
                  item.family == IndicatorFamily.mansfieldRelativeStrength,
            );

        expect(status.availability, IndicatorAvailability.available);
        expect(status.metrics['mansfield'], closeTo(expected.value, 1e-10));
        expect(status.metrics['rsLine'], closeTo(expected.rsLine, 1e-10));
        expect(status.metrics['rsAverage'], closeTo(expected.average, 1e-10));
        expect(
          status.metrics['previousMansfield'],
          closeTo(expected.previousValue, 1e-10),
        );
        expect(
          status.metrics['mansfieldSlope'],
          closeTo(expected.value - expected.previousValue, 1e-10),
        );
        expect(status.metrics['mansfieldZeroCross'], expected.zeroCross);
        expect(status.metrics['mansfieldPeriod'], 52);
        expect(
          status.metrics['rsLineSlope'],
          closeTo(expected.rsLine - expected.previousRsLine, 1e-10),
        );
        expect(
          status.metrics['rsAverageSlope'],
          closeTo(expected.average - expected.previousAverage, 1e-10),
        );
        expect(
          status.metrics['rsDistanceFromAverage'],
          closeTo(expected.rsLine - expected.average, 1e-10),
        );
        expect(status.metrics['rsAveragePosition'], 1);
        expect(
          status.metrics['weeklyRsRatio'],
          closeTo(expected.weeklyRatio, 1e-10),
        );
        expect(status.metrics['mansfieldWeeks'], 60);
        expect(
          status.metrics['mansfieldDistancePct'],
          closeTo(expected.value, 1e-10),
        );
        expect(
          status.metrics['mansfieldAboveZeroWeeks'],
          closeTo(expected.aboveZeroWeeks, 1e-10),
        );
        if (expected.change13 == null) {
          expect(status.metrics['mansfield13WeekChange'], isNull);
        } else {
          expect(
            status.metrics['mansfield13WeekChange'],
            closeTo(expected.change13!, 1e-10),
          );
        }
        if (expected.change26 == null) {
          expect(status.metrics['mansfield26WeekChange'], isNull);
        } else {
          expect(
            status.metrics['mansfield26WeekChange'],
            closeTo(expected.change26!, 1e-10),
          );
        }
        expect(
          status.metrics['mansfieldHigh52w'],
          closeTo(expected.high52w, 1e-10),
        );
        expect(
          status.metrics['mansfieldLow52w'],
          closeTo(expected.low52w, 1e-10),
        );
        expect(
          status.metrics['mansfieldPositionPercent'],
          closeTo(expected.position, 1e-10),
        );
        expect(
          status.metrics['mansfieldLeadershipScore'],
          closeTo(expected.leadershipScore, 1e-10),
        );
        expect(
          status.metrics['mansfieldLeadershipPersistenceScore'],
          closeTo(expected.persistenceScore, 1e-10),
        );
        expect(
          status.metrics['mansfieldExhaustionRiskScore'],
          closeTo(expected.exhaustionRiskScore, 1e-10),
        );
        expect(status.reason, contains('52주'));
        expect(status.reason, contains('리더십'));
        expect(status.reason, contains('지속성'));
        expect(status.reason, contains('소진위험'));
      },
    );

    test('flags high-zone Mansfield rollover as exhaustion risk', () {
      final bars = _dailyBars(
        firstMonday: DateTime.utc(2025, 1, 6),
        weeks: 90,
        closeAt: (week, day) {
          final acceleration = week <= 45
              ? 0.0
              : (week - 45) * (week - 45) * 0.18;
          final rollover = week == 89 ? 10.0 : 0.0;
          final trend = week * 1.0 + acceleration - rollover;
          return 90 + trend + day * 0.05;
        },
      );
      final benchmark = _dailyBars(
        firstMonday: DateTime.utc(2025, 1, 6),
        weeks: 90,
        closeAt: (week, day) => 250 + day * 0.02,
      );

      final status =
          calculateIndicatorStatuses(
            bars: bars,
            benchmarkBars: benchmark,
          ).singleWhere(
            (item) => item.family == IndicatorFamily.mansfieldRelativeStrength,
          );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['mansfieldPositionPercent'], greaterThan(80));
      expect(status.metrics['mansfieldSlope'], lessThan(0));
      expect(status.metrics['mansfieldExhaustionRiskScore'], greaterThan(55));
      expect(
        status.metrics['mansfieldLeadershipPersistenceScore'],
        lessThan(90),
      );
    });

    test('requires 52 aligned weekly closes instead of 52 daily bars', () {
      final bars = _dailyBars(
        firstMonday: DateTime.utc(2025, 1, 6),
        weeks: 51,
        closeAt: (week, day) => 100 + week + day * 0.1,
      );
      final benchmark = _dailyBars(
        firstMonday: DateTime.utc(2025, 1, 6),
        weeks: 51,
        closeAt: (week, day) => 200 + week * 0.5 + day * 0.1,
      );

      final status =
          calculateIndicatorStatuses(
            bars: bars,
            benchmarkBars: benchmark,
          ).singleWhere(
            (item) => item.family == IndicatorFamily.mansfieldRelativeStrength,
          );

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('정렬된 주봉 데이터 부족: 52주 필요'));
    });

    test('reports unavailable when target weekly close data is non-finite', () {
      final bars = _dailyBars(
        firstMonday: DateTime.utc(2025, 1, 6),
        weeks: 60,
        closeAt: (week, day) => 100 + week + day * 0.1,
      );
      final badBars = [...bars];
      badBars[badBars.length - 1] = _bar(badBars.last.time, double.nan);
      final benchmark = _dailyBars(
        firstMonday: DateTime.utc(2025, 1, 6),
        weeks: 60,
        closeAt: (week, day) => 200 + week * 0.5 + day * 0.1,
      );

      final status =
          calculateIndicatorStatuses(
            bars: badBars,
            benchmarkBars: benchmark,
          ).singleWhere(
            (item) => item.family == IndicatorFamily.mansfieldRelativeStrength,
          );

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('비정상 차트 데이터 포함'));
    });

    test(
      'reports unavailable when benchmark close is non-finite or non-positive',
      () {
        final bars = _dailyBars(
          firstMonday: DateTime.utc(2025, 1, 6),
          weeks: 60,
          closeAt: (week, day) => 100 + week + day * 0.1,
        );

        for (final badClose in [double.infinity, 0.0]) {
          final benchmark = _dailyBars(
            firstMonday: DateTime.utc(2025, 1, 6),
            weeks: 60,
            closeAt: (week, day) => 200 + week * 0.5 + day * 0.1,
          );
          benchmark[benchmark.length - 1] = _bar(benchmark.last.time, badClose);

          final status =
              calculateIndicatorStatuses(
                bars: bars,
                benchmarkBars: benchmark,
              ).singleWhere(
                (item) =>
                    item.family == IndicatorFamily.mansfieldRelativeStrength,
              );

          expect(status.availability, IndicatorAvailability.unavailable);
          expect(status.reason, contains('비정상 벤치마크 데이터 포함'));
        }
      },
    );

    test(
      'weekly relative strength uses the final daily close in each week',
      () {
        final bars = _dailyBars(
          firstMonday: DateTime.utc(2025, 1, 6),
          weeks: 2,
          closeAt: (week, day) => 10.0 + week * 10 + day,
        );

        final weekly = weeklyCloseBars(bars);

        expect(weekly.map((bar) => bar.close), [14, 24]);
        expect(weekly.map((bar) => bar.time), [
          DateTime.utc(2025, 1, 10),
          DateTime.utc(2025, 1, 17),
        ]);
      },
    );

    test('aligns selected and benchmark closes by calendar week', () {
      final selected = [
        _bar(DateTime.utc(2026, 3, 2), 10),
        _bar(DateTime.utc(2026, 3, 6), 15),
      ];
      final benchmark = [
        _bar(DateTime.utc(2026, 3, 2), 20),
        _bar(DateTime.utc(2026, 3, 5), 25),
      ];

      final series = weeklyRelativeStrengthSeries(
        bars: selected,
        benchmarkBars: benchmark,
      );

      expect(series.points, hasLength(1));
      expect(series.latest.ratio, closeTo(15 / 25, 1e-12));
      expect(series.latest.date, DateTime.utc(2026, 3, 6));
    });
  });
}

({
  double rsLine,
  double average,
  double previousRsLine,
  double previousAverage,
  double previousValue,
  double weeklyRatio,
  double value,
  double zeroCross,
  double aboveZeroWeeks,
  double? change13,
  double? change26,
  double high52w,
  double low52w,
  double position,
  double leadershipScore,
  double persistenceScore,
  double exhaustionRiskScore,
})
_weeklyMansfieldOracle(
  List<MarketChartBar> bars,
  List<MarketChartBar> benchmark,
) {
  final targetWeeks = _weeklyCloses(bars);
  final benchmarkWeeks = {
    for (final bar in _weeklyCloses(benchmark)) bar.weekKey: bar.close,
  };
  final ratios = <double>[];
  for (final bar in targetWeeks) {
    final benchmark = benchmarkWeeks[bar.weekKey];
    if (benchmark == null || benchmark == 0) continue;
    ratios.add(bar.close / benchmark);
  }
  final firstRatio = ratios.first;
  final rsLines = [
    for (final ratio in ratios)
      firstRatio == 0 ? 0.0 : (ratio / firstRatio) * 100,
  ];
  final window = rsLines.sublist(rsLines.length - 52);
  final average = window.reduce((left, right) => left + right) / window.length;
  final latest = window.last;
  final previousWindow = rsLines.sublist(
    rsLines.length - 53,
    rsLines.length - 1,
  );
  final previousAverage =
      previousWindow.reduce((left, right) => left + right) /
      previousWindow.length;
  final previousLatest = previousWindow.last;
  final previousValue = previousAverage == 0
      ? 0.0
      : ((previousLatest / previousAverage) - 1) * 100;
  final value = average == 0 ? 0.0 : ((latest / average) - 1) * 100;
  final values = <double>[];
  for (var index = 51; index < rsLines.length; index += 1) {
    final valueWindow = rsLines.sublist(index - 51, index + 1);
    final valueAverage =
        valueWindow.reduce((left, right) => left + right) / valueWindow.length;
    values.add(
      valueAverage == 0 ? 0.0 : ((valueWindow.last / valueAverage) - 1) * 100,
    );
  }
  var aboveZeroWeeks = 0;
  for (var index = values.length - 1; index >= 0; index -= 1) {
    if (values[index] <= 0) break;
    aboveZeroWeeks += 1;
  }
  double? changeFor(int weeks) {
    if (values.length <= weeks) return null;
    return values.last - values[values.length - weeks - 1];
  }

  final lookback = values.length <= 52
      ? values
      : values.sublist(values.length - 52);
  final high52w = lookback.reduce((left, right) => left > right ? left : right);
  final low52w = lookback.reduce((left, right) => left < right ? left : right);
  final position = high52w == low52w
      ? 50.0
      : ((value - low52w) / (high52w - low52w)) * 100;
  final slope = value - previousValue;
  final rsLineSlope = latest - previousLatest;
  final rsAverageSlope = average - previousAverage;
  final leadershipScore = _leadershipScore(
    value: value,
    slope: slope,
    rsLineSlope: rsLineSlope,
    rsAverageSlope: rsAverageSlope,
    aboveZeroWeeks: aboveZeroWeeks.toDouble(),
    position: position,
  );
  final exhaustionRiskScore = _exhaustionRiskScore(
    slope: slope,
    rsLineSlope: rsLineSlope,
    change13: changeFor(13),
    change26: changeFor(26),
    position: position,
  );
  final persistenceScore = _persistenceScore(
    value: value,
    rsLineSlope: rsLineSlope,
    rsAverageSlope: rsAverageSlope,
    aboveZeroWeeks: aboveZeroWeeks.toDouble(),
    change13: changeFor(13),
    change26: changeFor(26),
    position: position,
    exhaustionRisk: exhaustionRiskScore,
  );
  return (
    rsLine: latest,
    average: average,
    previousRsLine: previousLatest,
    previousAverage: previousAverage,
    previousValue: previousValue,
    weeklyRatio: ratios.last,
    value: value,
    zeroCross: previousValue <= 0 && value > 0
        ? 1.0
        : previousValue >= 0 && value < 0
        ? -1.0
        : 0.0,
    aboveZeroWeeks: aboveZeroWeeks.toDouble(),
    change13: changeFor(13),
    change26: changeFor(26),
    high52w: high52w,
    low52w: low52w,
    position: position,
    leadershipScore: leadershipScore,
    persistenceScore: persistenceScore,
    exhaustionRiskScore: exhaustionRiskScore,
  );
}

double _leadershipScore({
  required double value,
  required double slope,
  required double rsLineSlope,
  required double rsAverageSlope,
  required double aboveZeroWeeks,
  required double position,
}) {
  final valueScore = ((value + 10) / 20 * 100).clamp(0.0, 100.0);
  final streakScore = (aboveZeroWeeks / 13 * 100).clamp(0.0, 100.0);
  final slopeScore = ((slope + 2) / 4 * 100).clamp(0.0, 100.0);
  final rsSlopeScore = ((rsLineSlope + 2) / 4 * 100).clamp(0.0, 100.0);
  final averageScore = rsAverageSlope > 0
      ? 100.0
      : rsAverageSlope == 0
      ? 50.0
      : 0.0;
  final positionScore = position.clamp(0.0, 100.0);
  return (valueScore * 0.30) +
      (streakScore * 0.20) +
      (slopeScore * 0.20) +
      (rsSlopeScore * 0.10) +
      (averageScore * 0.10) +
      (positionScore * 0.10);
}

double _persistenceScore({
  required double value,
  required double rsLineSlope,
  required double rsAverageSlope,
  required double aboveZeroWeeks,
  required double? change13,
  required double? change26,
  required double position,
  required double exhaustionRisk,
}) {
  final zeroLineScore = value <= 0 ? 0.0 : (value.clamp(0.0, 8.0) / 8.0) * 20.0;
  final streakScore = (aboveZeroWeeks.clamp(0.0, 26.0) / 26.0) * 20.0;
  final change13Score = change13 == null
      ? 7.5
      : (((change13 + 6.0) / 12.0).clamp(0.0, 1.0)) * 15.0;
  final change26Score = change26 == null
      ? 7.5
      : (((change26 + 10.0) / 20.0).clamp(0.0, 1.0)) * 15.0;
  final rsLineSlopeScore = (((rsLineSlope + 2.0) / 4.0).clamp(0.0, 1.0)) * 10.0;
  final averageSlopeScore = rsAverageSlope > 0
      ? 10.0
      : rsAverageSlope == 0
      ? 5.0
      : 0.0;
  final positionScore = (position.clamp(0.0, 100.0) / 100.0) * 10.0;
  return (zeroLineScore +
          streakScore +
          change13Score +
          change26Score +
          rsLineSlopeScore +
          averageSlopeScore +
          positionScore -
          exhaustionRisk * 0.20)
      .clamp(0.0, 100.0);
}

double _exhaustionRiskScore({
  required double slope,
  required double rsLineSlope,
  required double? change13,
  required double? change26,
  required double position,
}) {
  final positionRisk = (((position - 80.0) / 20.0).clamp(0.0, 1.0)) * 20.0;
  final slopeRisk = slope < 0
      ? (slope.abs() / 4.0).clamp(0.0, 1.0) * 25.0
      : 0.0;
  final rsLineRisk = rsLineSlope < 0
      ? (rsLineSlope.abs() / 4.0).clamp(0.0, 1.0) * 20.0
      : 0.0;
  final change13Risk = change13 == null
      ? 6.0
      : change13 < 0
      ? (change13.abs() / 8.0).clamp(0.0, 1.0) * 20.0
      : 0.0;
  final change26Risk = change26 == null
      ? 4.0
      : change26 < 0
      ? (change26.abs() / 12.0).clamp(0.0, 1.0) * 15.0
      : 0.0;
  final rolloverBonus =
      position >= 85.0 &&
          (slope < 0 || rsLineSlope < 0 || (change13 ?? 0.0) < 0)
      ? 20.0
      : 0.0;
  return (positionRisk +
          slopeRisk +
          rsLineRisk +
          change13Risk +
          change26Risk +
          rolloverBonus)
      .clamp(0.0, 100.0);
}

List<({String weekKey, double close})> _weeklyCloses(
  List<MarketChartBar> bars,
) {
  final sorted = [...bars]
    ..sort((left, right) => left.time.compareTo(right.time));
  final weeks = <String, MarketChartBar>{};
  for (final bar in sorted) {
    weeks[_weekKey(bar.time)] = bar;
  }
  return [
    for (final entry in weeks.entries)
      (weekKey: entry.key, close: entry.value.close),
  ];
}

String _weekKey(DateTime date) {
  final utc = DateTime.utc(date.year, date.month, date.day);
  final monday = utc.subtract(Duration(days: utc.weekday - DateTime.monday));
  return '${monday.year}-${monday.month}-${monday.day}';
}

List<MarketChartBar> _dailyBars({
  required DateTime firstMonday,
  required int weeks,
  required double Function(int week, int day) closeAt,
}) {
  return [
    for (var week = 0; week < weeks; week += 1)
      for (var day = 0; day < 5; day += 1)
        _bar(
          firstMonday.add(Duration(days: week * 7 + day)),
          closeAt(week, day),
        ),
  ];
}

MarketChartBar _bar(DateTime time, double close) {
  return MarketChartBar(
    time: time,
    open: close - 0.2,
    high: close + 0.6,
    low: close - 0.8,
    close: close,
    volume: 1000000,
  );
}
