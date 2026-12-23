import 'advisory_scorecard.dart';

/// Describes existing category scores. It adds no trading signal or forecast.
class AdvisoryReading {
  const AdvisoryReading(this.opinion);
  final AdvisoryOpinion opinion;

  bool get hasConflict =>
      opinion.categoryScores.values.any((s) => s > 0) &&
      opinion.categoryScores.values.any((s) => s < 0);
  bool get isPartial =>
      opinion.categoryScores.length < AdvisoryCategory.values.length;

  String get headline {
    if (opinion.isOnHold) return '판단을 보류합니다';
    if (hasConflict) return '신호가 엇갈립니다';
    if (opinion.compositeScore > 0) return '우호적인 신호가 우세합니다';
    if (opinion.compositeScore < 0) return '방어적인 신호가 우세합니다';
    return '뚜렷한 방향이 없습니다';
  }

  String get explanation {
    if (opinion.isOnHold) return '유효한 근거가 부족합니다. 데이터 상태를 먼저 확인하세요.';
    if (hasConflict) return '우호적인 근거와 부담이 되는 근거가 함께 있습니다. 상반된 근거를 확인하세요.';
    if (isPartial) return '일부 범주의 근거가 부족합니다. 빠진 지표를 확인한 뒤 배분을 검토하세요.';
    return '현재 지표의 규칙 기반 요약입니다. 배분 변경은 큰루프에서 직접 결정합니다.';
  }

  String get coverageLabel => switch (opinion.confidenceBand) {
    'high' => '충분',
    'medium' => '일부 충족',
    _ => '부족',
  };

  static String stanceLabel(double? value) => value == null
      ? '확인 불가'
      : value > 0
      ? '우호'
      : value < 0
      ? '부담'
      : '중립';
}
