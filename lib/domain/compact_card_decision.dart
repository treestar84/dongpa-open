final class CompactCardMetric {
  const CompactCardMetric({required this.label, required this.value});

  final String label;
  final String value;
}

final class CompactCardDecision {
  const CompactCardDecision({
    required this.stateOrScore,
    required this.primaryMetric,
    required this.confirmationMetric,
    required this.blockerRiskMetric,
    required this.freshnessAvailabilityLabel,
  });

  factory CompactCardDecision.available({
    required String stateOrScore,
    required String primaryValue,
    required String confirmationValue,
    required String blockerRiskValue,
    String freshnessAvailabilityLabel = '사용 가능',
  }) {
    return CompactCardDecision(
      stateOrScore: stateOrScore,
      primaryMetric: CompactCardMetric(label: '주요', value: primaryValue),
      confirmationMetric: CompactCardMetric(
        label: '확인',
        value: confirmationValue,
      ),
      blockerRiskMetric: CompactCardMetric(
        label: '리스크',
        value: blockerRiskValue,
      ),
      freshnessAvailabilityLabel: freshnessAvailabilityLabel,
    );
  }

  factory CompactCardDecision.unavailable({required String reason}) {
    final blockerRiskValue = reason.trim().isEmpty ? '데이터가 부족합니다.' : reason;

    return CompactCardDecision(
      stateOrScore: '데이터 없음',
      primaryMetric: const CompactCardMetric(label: '주요', value: '데이터 없음'),
      confirmationMetric: const CompactCardMetric(label: '확인', value: '확인 불가'),
      blockerRiskMetric: CompactCardMetric(
        label: '리스크',
        value: blockerRiskValue,
      ),
      freshnessAvailabilityLabel: '데이터 없음',
    );
  }

  final String stateOrScore;
  final CompactCardMetric primaryMetric;
  final CompactCardMetric confirmationMetric;
  final CompactCardMetric blockerRiskMetric;
  final String freshnessAvailabilityLabel;
}
