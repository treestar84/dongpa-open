import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/account/account_evidence.dart';
import '../domain/account/account_models.dart';
import 'account_display_provider.dart';
import 'broker_provider.dart';
import 'kis_provider.dart';

enum AccountReadStatus {
  loading,
  disconnected,
  unavailable,
  future,
  expired,
  partial,
  current,
}

/// Only rows from this account may survive as explicitly historical data.
/// A display observation never authorizes a broker action.
class AccountRead {
  const AccountRead(this.status, [this.snapshot]);
  final AccountReadStatus status;
  final AccountSnapshot? snapshot;

  bool get current => status == AccountReadStatus.current;

  bool isCurrent(AccountSnapshot basis, DateTime now) =>
      current &&
      identical(snapshot, basis) &&
      accountEvidenceRemaining(basis.fetchedAt, now) != Duration.zero;
}

final accountReadProvider = Provider.autoDispose<AccountRead>((ref) {
  final display = ref.watch(accountDisplayProvider);
  final result = ref.watch(accountSnapshotProvider);
  if (result.isLoading || display.visibility == AccountVisibility.checking) {
    return const AccountRead(AccountReadStatus.loading);
  }
  if (display.visibility == AccountVisibility.disconnected &&
      result.asData?.value == null &&
      !result.hasError) {
    return const AccountRead(AccountReadStatus.disconnected);
  }
  final snapshot = result.asData?.value;
  if (result.hasError ||
      snapshot == null ||
      !display.connected ||
      !display.accepts(snapshot.environment) ||
      display.scope!.key != snapshot.scopeKey) {
    return const AccountRead(AccountReadStatus.unavailable);
  }
  final now = ref.watch(orderClockProvider)();
  if (snapshot.fetchedAt.isAfter(now)) {
    return const AccountRead(AccountReadStatus.future);
  }
  if (!ref.watch(accountEvidenceFreshProvider(snapshot.fetchedAt)) ||
      accountEvidenceRemaining(snapshot.fetchedAt, now) == Duration.zero) {
    return AccountRead(AccountReadStatus.expired, snapshot);
  }
  return AccountRead(
    isCompleteAccountSnapshot(snapshot)
        ? AccountReadStatus.current
        : AccountReadStatus.partial,
    snapshot,
  );
});
