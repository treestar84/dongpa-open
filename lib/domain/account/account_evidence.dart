import 'account_models.dart';

/// Planning is never permission to spend. Trading additionally reconciles and
/// reserves funds at submission. All age checks compare absolute instants.
const accountPlanningMaxAge = Duration(minutes: 2);

/// Half-open interval [observedAt, observedAt + 2 min). A clock rollback
/// cannot extend the life of evidence or turn a future record into fresh data.
Duration accountEvidenceRemaining(DateTime observedAt, DateTime now) {
  final age = now.toUtc().difference(observedAt.toUtc());
  if (age.isNegative || age >= accountPlanningMaxAge) return Duration.zero;
  return accountPlanningMaxAge - age;
}

bool isCompleteAccountSnapshot(AccountSnapshot snapshot) =>
    snapshot.errors.isEmpty && AccountQueryPart.values.every(snapshot.hasPart);

double? verifiedAccountCapital(AccountSnapshot? snapshot, DateTime now) {
  if (snapshot == null ||
      !isCompleteAccountSnapshot(snapshot) ||
      !snapshot.balance.cashUsdVerified ||
      accountEvidenceRemaining(snapshot.fetchedAt, now) == Duration.zero) {
    return null;
  }
  final balance = snapshot.balance;
  if (!balance.cashUsd.isFinite ||
      balance.cashUsd < 0 ||
      !balance.totalEvalUsd.isFinite ||
      balance.totalEvalUsd < 0) {
    return null;
  }
  final total = balance.totalAssets;
  return total.isFinite && total > 0 ? total : null;
}
