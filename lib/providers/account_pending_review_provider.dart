import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/broker_fields.dart';
import '../domain/account/account_fill_window.dart';
import '../domain/account/account_models.dart';
import '../domain/broker/broker_types.dart';
import '../domain/orders/order_reconciliation.dart';
import '../domain/orders/pending_identity.dart';
import 'account_display_provider.dart';
import 'account_read_provider.dart';
import 'broker_provider.dart';
import 'kis_provider.dart';
import 'orders_provider.dart';

/// A review belongs to one unfiltered snapshot, one originating broker
/// instance and one journal generation. A refresh revokes the old object.
class AccountPendingReview {
  const AccountPendingReview(this.snapshot, this.origin, this.orderId);
  final AccountSnapshot snapshot;
  final BrokerAccountRepository origin;
  final String orderId;
}

final accountPendingReviewProvider = Provider.autoDispose
    .family<AccountPendingReview?, PendingOrder>((ref, order) {
      final read = ref.watch(accountReadProvider);
      final data = read.snapshot;
      if (data == null ||
          !read.isCurrent(data, ref.watch(orderClockProvider)())) {
        return null;
      }
      final broker = ref.watch(activeBrokerRepositoryProvider);
      final origin = broker.asData?.value;
      final scope = ref.watch(accountDisplayProvider).scope;
      if (broker.isLoading ||
          broker.hasError ||
          origin == null ||
          scope == null ||
          scope.key != data.scopeKey ||
          scope.broker != origin.brokerId ||
          origin.isMock != (scope.environment == 'mock') ||
          !identical(data.sourceToken, accountSourceToken(origin))) {
        return null;
      }
      final day = brokerDate(order.tradingDate);
      if (day == null ||
          day.isAfter(AccountFillWindow.at(data.fetchedAt).last) ||
          brokerClockLabel(order.orderTime) == null ||
          !identical(uniquePending(data.pendingOrders, order), order)) {
        return null;
      }
      final journal = ref.watch(trackedOrdersProvider);
      if (journal.isLoading || journal.hasError) return null;
      final orders = journal.requireValue;
      final ownership = pendingOwnership(orders, order);
      final owner = ownership.owner;
      if (!ownership.safe ||
          owner == null ||
          owner.id.trim().isEmpty ||
          !isKnownBrokerPending(orders, order) ||
          orders.where((o) => o.id == owner.id).length != 1) {
        return null;
      }
      return AccountPendingReview(data, origin, owner.id);
    });
