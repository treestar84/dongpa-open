import '../../core/date_format.dart';
import '../../core/time.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';

/// Display-only snapshots. Execution always reads its own fresh broker evidence.
class AccountSectionHistory {
  final _parts = <AccountQueryPart, AccountSnapshot>{};

  AccountSnapshot? last(AccountQueryPart part) => _parts[part];

  AccountSnapshot? remember(AccountSnapshot? snapshot) {
    if (snapshot != null) {
      for (final part in AccountQueryPart.values.where(snapshot.hasPart)) {
        final previous = _parts[part];
        if (previous == null ||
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
    final now = DateTime.now();
    final et = toEt(now);
    final day = DateTime.utc(et.year, et.month, et.day);
    var balance = basis.balance;
    var pending = basis.pendingOrders;
    var fills = basis.filledOrders;
    switch (part) {
      case AccountQueryPart.balance:
        balance = await repo.getBalance();
      case AccountQueryPart.pending:
        pending = await repo.getPendingOrders();
      case AccountQueryPart.fills:
        fills = await repo.getFilledOrders(
          fromDate: dateCompact(day.subtract(const Duration(days: 30))),
          toDate: dateCompact(day),
        );
    }
    remember(
      AccountSnapshot(
        environment: basis.environment,
        fetchedAt: now,
        balance: balance,
        pendingOrders: pending,
        filledOrders: fills,
        verifiedParts: {part},
      ),
    );
  }
}
