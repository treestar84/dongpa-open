/// 백테스트 입력 데이터의 범위·출처·비용 정책 계약.
///
/// 이 모델은 라이브 주문이나 동파 전략 계산 경로에 사용하지 않는다.
enum BacktestIssueSeverity { warning, blocking }

/// 백테스트 입력이 어떤 범위까지 엄격하게 검증되어야 하는지를 고정한다.
///
/// 새 전략은 [strict]를 사용하는 것이 기본이다. [legacyCompatible]은
/// 이미 검증된 기존 전략의 수치 결과를 바꾸지 않기 위한 명시적 호환
/// 경로로만 사용한다.
class BacktestDataValidationPolicy {
  const BacktestDataValidationPolicy({
    required this.rejectFuturePriceBars,
    required this.requireEngineInputContinuity,
    required this.requireLatestSessionCoverage,
  });

  final bool rejectFuturePriceBars;
  final bool requireEngineInputContinuity;
  final bool requireLatestSessionCoverage;

  static const strict = BacktestDataValidationPolicy(
    rejectFuturePriceBars: true,
    requireEngineInputContinuity: true,
    requireLatestSessionCoverage: true,
  );

  static const legacyCompatible = BacktestDataValidationPolicy(
    rejectFuturePriceBars: false,
    requireEngineInputContinuity: false,
    requireLatestSessionCoverage: false,
  );
}

class BacktestDataIssue {
  const BacktestDataIssue({
    required this.code,
    required this.severity,
    required this.message,
  });

  final String code;
  final BacktestIssueSeverity severity;
  final String message;

  bool get isBlocking => severity == BacktestIssueSeverity.blocking;
}

class BacktestDataCoverage {
  const BacktestDataCoverage({
    required this.requestedStart,
    required this.requestedEnd,
    required this.availableStart,
    required this.availableEnd,
    required this.effectiveStart,
    required this.effectiveEnd,
    required this.baselineDate,
    required this.engineInputBarCount,
    required this.warmupBarCount,
    required this.resultBarCount,
    required this.largestGapCalendarDays,
    this.issues = const [],
  });

  final DateTime requestedStart;
  final DateTime? requestedEnd;
  final DateTime availableStart;
  final DateTime availableEnd;
  final DateTime effectiveStart;
  final DateTime effectiveEnd;
  final DateTime baselineDate;
  final int engineInputBarCount;
  final int warmupBarCount;
  final int resultBarCount;
  final int largestGapCalendarDays;
  final List<BacktestDataIssue> issues;

  bool get canExecute => !issues.any((issue) => issue.isBlocking);
}

class BacktestDataProvenance {
  const BacktestDataProvenance({
    required this.source,
    required this.sourceVersion,
    required this.fetchedAtUtc,
    required this.marketDataSha256,
    required this.engineVersion,
  });

  final String source;
  final String? sourceVersion;
  final DateTime? fetchedAtUtc;
  final String marketDataSha256;
  final String engineVersion;
}

class BacktestCostModelSnapshot {
  const BacktestCostModelSnapshot({
    required this.model,
    required this.baseCommissionRate,
    required this.extraCostPerSideBps,
    required this.effectiveCommissionRate,
    required this.secFeeRate,
    required this.valueSource,
    this.calibrationId,
    this.calibrationPolicyVersion,
    this.calibrationBrokerScope,
    this.calibrationSymbol,
    this.calibrationBuySamples,
    this.calibrationSellSamples,
    this.calibrationBuyP75Bps,
    this.calibrationSellP75Bps,
    this.calibrationQuantile,
    this.calibratedAtUtc,
  });

  final String model;
  final double baseCommissionRate;
  final double extraCostPerSideBps;
  final double effectiveCommissionRate;
  final double secFeeRate;
  final String valueSource;
  final String? calibrationId;
  final String? calibrationPolicyVersion;
  final String? calibrationBrokerScope;
  final String? calibrationSymbol;
  final int? calibrationBuySamples;
  final int? calibrationSellSamples;
  final double? calibrationBuyP75Bps;
  final double? calibrationSellP75Bps;
  final double? calibrationQuantile;
  final DateTime? calibratedAtUtc;
}
