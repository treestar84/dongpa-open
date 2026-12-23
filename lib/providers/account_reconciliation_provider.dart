import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/account/account_reconciliation.dart';
import '../domain/account/account_models.dart';
import 'orders_provider.dart';
import 'dongpa_operating_provider.dart';
import 'kis_provider.dart';

/// Only human-confirmed operating lots and durable submitted receipts are a
/// real-account basis. Simulated holdings and unsent plans are never inputs.
final dongpaAccountReconciliationProvider =
    FutureProvider.autoDispose<DongpaAccountReconciliation?>((ref) async {
      // Register dependencies before the first await. Delayed ref.watch calls
      // can let an auto-disposed checkpoint and order list invalidate each
      // other indefinitely when no other screen is listening to those rows.
      final account = ref.watch(accountSnapshotProvider);
      final snapshot = account.asData?.value;
      if (account.isLoading ||
          account.hasError ||
          snapshot == null ||
          snapshot.environment != 'real' ||
          snapshot.errors.isNotEmpty ||
          !AccountQueryPart.values.every(snapshot.hasPart)) {
        return null;
      }

      // Both providers are bound to the active account and invalidate on a
      // store switch. Use their results directly instead of querying twice.
      final (checkpoint, orders) = await (
        ref.watch(dongpaOperatingCheckpointProvider.future),
        ref.watch(trackedOrdersProvider.future),
      ).wait;
      if (checkpoint == null) return null;
      return reconcileDongpaOperatingAccount(
        state: checkpoint.state,
        snapshot: snapshot,
        trackedOrders: orders,
      );
    });

/// Never present a previous account's comparison during refresh/error.
final dongpaAccountReconciliationViewProvider =
    Provider<DongpaAccountReconciliation?>((ref) {
      final value = ref.watch(dongpaAccountReconciliationProvider);
      return value.isLoading || value.hasError ? null : value.valueOrNull;
    });
