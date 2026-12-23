/// Explicit offline execution facts. Capital sizing changes do not move cash.
/// No store, provider, clock or broker access.
class ReplayExecution {
  ReplayExecution({
    Map<DateTime, double> cashMovements = const {},
    Set<DateTime> blockedBuyDates = const {},
    Map<DateTime, double> reservedCash = const {},
  }) : cashMovements = Map.unmodifiable(cashMovements),
       blockedBuyDates = Set.unmodifiable(blockedBuyDates),
       reservedCash = Map.unmodifiable(reservedCash) {
    for (final e in [...cashMovements.entries, ...reservedCash.entries]) {
      if (!e.value.isFinite || e.key != day(e.key)) {
        throw ArgumentError(
          'Replay cash requires finite amounts and date-only keys',
        );
      }
    }
    if (reservedCash.values.any((v) => v < 0) ||
        blockedBuyDates.any((d) => d != day(d))) {
      throw ArgumentError('Invalid replay execution constraint');
    }
  }
  final Map<DateTime, double> cashMovements;
  final Set<DateTime> blockedBuyDates;
  final Map<DateTime, double> reservedCash;
  static DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);

  void validateDates(Iterable<DateTime> sessions) {
    final valid = sessions.toSet();
    if ([
      ...cashMovements.keys,
      ...blockedBuyDates,
      ...reservedCash.keys,
    ].any((d) => !valid.contains(d))) {
      throw ArgumentError('Replay fact outside supplied trading sessions');
    }
  }

  double openingCash(DateTime date, double cash) {
    final next = cash + (cashMovements[date] ?? 0);
    if (!next.isFinite || next < -0.000001) {
      throw StateError('Unfunded replay cash movement on $date: $next');
    }
    return next.abs() < 0.000001 ? 0 : next;
  }

  double spendableCash(DateTime date, double cash) {
    final next = cash - (reservedCash[date] ?? 0);
    if (!next.isFinite || next < -0.000001) {
      throw StateError('Replay reserve exceeds cash on $date');
    }
    return next.abs() < 0.000001 ? 0 : next;
  }
}
