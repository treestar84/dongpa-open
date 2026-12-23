import '../../domain/account/account_models.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../account/account_reconciliation.dart';
import 'notification_scheduler.dart';

DongpaNotificationProfile profileFromDongpaState(
  DongpaState state, {
  AccountSnapshot? accountSnapshot,
  DongpaAccountReconciliation? reconciliation,
}) {
  final hasOrders = state.orderLines.isNotEmpty;
  final hasBrokerWarnings = state.orderLines.any(
    (line) => line.orderType == 'SELL_MOC' || line.reservationDate != null,
  );
  // An actual ledger/receipt comparison is required. Simulator holdings and
  // unsent candidates cannot diagnose a real-account mismatch.
  final hasAccountReconciliationTarget = reconciliation?.hasMismatch ?? false;
  return DongpaNotificationProfile(
    dailyOrderActive: hasOrders,
    brokerChecklistActive: hasBrokerWarnings,
    accountReconciliationActive: hasAccountReconciliationTarget,
  );
}
