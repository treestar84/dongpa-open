import 'dart:math' as math;

import 'sweep_models.dart';

/// 후보 수가 작고 축이 없으면 빈 결과를 반환한다. 이는 통계적 신뢰구간이 아니라
/// 동일 탐색공간에서 주변 파라미터가 함께 좋은지를 보는 결정론 휴리스틱이다.
List<SweepStabilityRecommendation> computeSweepStability(
  List<SweepResultRow> rows,
) {
  if (rows.length < 5) return const [];
  const axes = <String>[
    'seedSplit',
    'safeBuyRate',
    'aggressiveBuyRate',
    'safeHoldDays',
    'aggressiveHoldDays',
    'safeSellRate',
    'aggressiveSellRate',
    'renewalPeriod',
  ];
  double value(SweepResultRow row, String axis) {
    final c = row.candidate.config;
    return switch (axis) {
      'seedSplit' => c.seedSplit.toDouble(),
      'safeBuyRate' => c.safeBuyRate,
      'aggressiveBuyRate' => c.aggressiveBuyRate,
      'safeHoldDays' => c.safeHoldDays.toDouble(),
      'aggressiveHoldDays' => c.aggressiveHoldDays.toDouble(),
      'safeSellRate' => c.safeSellRate,
      'aggressiveSellRate' => c.aggressiveSellRate,
      'renewalPeriod' => c.renewalPeriod.toDouble(),
      _ => 0,
    };
  }

  final active = axes
      .where((axis) {
        final values = rows.map((row) => value(row, axis)).toSet();
        return values.length > 1;
      })
      .toList(growable: false);
  if (active.isEmpty) return const [];
  final minByAxis = {
    for (final axis in active)
      axis: rows.map((row) => value(row, axis)).reduce((a, b) => a < b ? a : b),
  };
  final maxByAxis = {
    for (final axis in active)
      axis: rows.map((row) => value(row, axis)).reduce((a, b) => a > b ? a : b),
  };
  final eligible = rows
      .where((row) => row.rankingEligible)
      .toList(growable: false);
  if (eligible.isEmpty) return const [];
  final sortedScores = eligible.map((row) => row.objectiveScore).toList()
    ..sort();
  double percentile(SweepResultRow row) {
    if (!row.rankingEligible) return 0;
    if (eligible.length == 1) return 0.5;
    final same = <int>[];
    for (var i = 0; i < sortedScores.length; i++) {
      if (sortedScores[i] == row.objectiveScore) same.add(i);
    }
    final averageRank = same.reduce((a, b) => a + b) / same.length;
    return averageRank / (eligible.length - 1);
  }

  double distance(SweepResultRow a, SweepResultRow b) {
    var sum = 0.0;
    for (final axis in active) {
      final width = maxByAxis[axis]! - minByAxis[axis]!;
      final delta = width == 0 ? 0 : (value(a, axis) - value(b, axis)) / width;
      sum += delta * delta;
    }
    return math.sqrt(sum / active.length);
  }

  final output = <SweepStabilityRecommendation>[];
  for (final row in eligible) {
    final neighbors = rows.toList()
      ..sort((a, b) {
        final cmp = distance(row, a).compareTo(distance(row, b));
        return cmp != 0 ? cmp : a.candidate.id.compareTo(b.candidate.id);
      });
    final local = neighbors.take(5).toList(growable: false);
    final percentiles = local.map(percentile).toList()..sort();
    final score = percentiles[(0.25 * (percentiles.length - 1)).floor()];
    final ranges = <String, ({double min, double max})>{
      for (final axis in active)
        axis: (
          min: local
              .map((item) => value(item, axis))
              .reduce((a, b) => a < b ? a : b),
          max: local
              .map((item) => value(item, axis))
              .reduce((a, b) => a > b ? a : b),
        ),
    };
    output.add(
      SweepStabilityRecommendation(
        row: row,
        stabilityScore: score,
        neighbors: local,
        ranges: ranges,
      ),
    );
  }
  output.sort((a, b) {
    final stable = b.stabilityScore.compareTo(a.stabilityScore);
    if (stable != 0) return stable;
    final objective = b.row.objectiveScore.compareTo(a.row.objectiveScore);
    return objective != 0
        ? objective
        : a.row.candidate.id.compareTo(b.row.candidate.id);
  });
  return output;
}
