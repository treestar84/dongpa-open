import 'account_models.dart';

/// Planning is never permission to spend. Trading additionally reconciles and
/// reserves funds at submission. All age checks compare absolute instants.
const accountPlanningMaxAge = Duration(minutes: 2);

double? verifiedAccountCapital(AccountSnapshot? snapshot, DateTime now) {
  if (snapshot == null ||
      snapshot.errors.isNotEmpty ||
      !snapshot.balance.cashUsdVerified) {
    return null;
  }
  final age = now.toUtc().difference(snapshot.fetchedAt.toUtc());
  if (age.isNegative || age > accountPlanningMaxAge) return null;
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
