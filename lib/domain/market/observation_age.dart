import '../indicators/indicator_models.dart';
import '../macro/macro_models.dart';

/// Display policy for the market report. Dates refer to observations, not to
/// API retrievals. These grace periods are not publication schedules or order
/// cutoffs. The raw historical observation remains inspectable.
enum ObservationAge {
  current('확인'),
  missing('자료 없음'),
  undated('날짜 미확인'),
  future('미래 날짜'),
  old('기준일 경과');

  const ObservationAge(this.label);
  final String label;
}

ObservationAge observationAge(DateTime? date, DateTime asOf, {int limit = 7}) {
  if (date == null) return ObservationAge.undated;
  final point = DateTime.utc(date.year, date.month, date.day);
  final now = asOf.toUtc();
  final age = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(point).inDays;
  if (age < 0) return ObservationAge.future;
  return age >= limit ? ObservationAge.old : ObservationAge.current;
}

int macroAgeLimit(MacroIndicatorId id) => switch (id) {
  MacroIndicatorId.economicCalendarRisk => 1,
  MacroIndicatorId.financialConditions ||
  MacroIndicatorId.fedLiquidity ||
  MacroIndicatorId.laborMomentum => 21,
  MacroIndicatorId.growthCycle ||
  MacroIndicatorId.consumerExpectationStress ||
  MacroIndicatorId.sahmRule ||
  MacroIndicatorId.moneySupply ||
  MacroIndicatorId.semiconductorCycle ||
  MacroIndicatorId.capexCycle => 93,
  _ => 7,
};

ObservationAge macroAge(MacroIndicatorStatus? status, DateTime asOf) =>
    status == null || !status.isAvailable
    ? ObservationAge.missing
    : observationAge(status.updatedAt, asOf, limit: macroAgeLimit(status.id));

ObservationAge indicatorAge(IndicatorStatus? status, DateTime asOf) {
  if (status == null ||
      status.availability != IndicatorAvailability.available ||
      status.state == null) {
    return ObservationAge.missing;
  }
  final context = status.dataContext;
  final age = observationAge(context?.priceAsOf, asOf);
  if (age != ObservationAge.current) return age;
  if (const {
    IndicatorFamily.relativeStrength,
    IndicatorFamily.mansfieldRelativeStrength,
    IndicatorFamily.rollingBeta252,
    IndicatorFamily.trendTemplate,
  }.contains(status.family)) {
    if (context == null || context.benchmarkFailed) {
      return ObservationAge.missing;
    }
    return observationAge(context.benchmarkAsOf, asOf);
  }
  return age;
}
