import '../../domain/account/account_fill_window.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';

/// Display-only snapshots. Execution always reads its own fresh broker evidence.
class AccountSectionHistory {
  AccountSectionHistory({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;
  final _parts = <AccountQueryPart, AccountSnapshot>{};

  AccountSnapshot? last(AccountQueryPart part) {
    final snapshot = _parts[part];
    return snapshot == null || snapshot.fetchedAt.isAfter(_clock())
        ? null
        : snapshot;
  }

  AccountSnapshot? remember(AccountSnapshot? snapshot) {
    if (snapshot != null && !snapshot.fetchedAt.isAfter(_clock())) {
      for (final part in AccountQueryPart.values.where(snapshot.hasPart)) {
        final previous = _parts[part];
        if (previous == null ||
            previous.fetchedAt.isAfter(_clock()) ||
            !snapshot.fetchedAt.isBefore(previous.fetchedAt)) {
          _parts[part] = snapshot;
        }
      }
    }
    return snapshot;
  }

  Future<void> refresh(
    AccountQueryPart part,
    BrokerAccountRepository repo,
    AccountSnapshot basis,
  ) async {
    final now = _clock();
    var balance = basis.balance;
    var pending = basis.pendingOrders;
    var fills = basis.filledOrders;
    switch (part) {
      case AccountQueryPart.balance:
        balance = await repo.getBalance();
      case AccountQueryPart.pending:
        pending = await repo.getPendingOrders();
      case AccountQueryPart.fills:
        final window = AccountFillWindow.at(now);
        fills = await repo.getFilledOrders(
          fromDate: window.fromDate,
          toDate: window.toDate,
        );
    }
    remember(
      AccountSnapshot(
        environment: basis.environment,
        scopeKey: basis.scopeKey,
        fetchedAt: now,
        balance: balance,
        pendingOrders: pending,
        filledOrders: fills,
        verifiedParts: {part},
      ),
    );
  }
}
