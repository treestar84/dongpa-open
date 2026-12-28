import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/orders/order_account_scope.dart';
import 'broker_provider.dart';

/// Read-only display boundary. Never use a previous AsyncValue to identify
/// the active account, even when the broker name and masked digits match.
enum AccountVisibility { checking, unavailable, disconnected, live, mock }

class AccountDisplay {
  const AccountDisplay(this.visibility, [this.scope]);

  final AccountVisibility visibility;
  final OrderAccountScope? scope;
  bool get connected => scope != null;
  bool accepts(String? environment) => switch (visibility) {
    AccountVisibility.mock => environment == 'mock',
    AccountVisibility.live => environment == 'real',
    _ => false,
  };
}

final accountDisplayProvider = Provider.autoDispose<AccountDisplay>((ref) {
  final selected = ref.watch(selectedBrokerProvider);
  final confirmed = ref.watch(confirmedBrokerProvider);
  final configuration = ref.watch(activeBrokerConfigStatusProvider);
  final identity = ref.watch(orderAccountScopeProvider);
  if (confirmed.isLoading || configuration.isLoading || identity.isLoading) {
    return const AccountDisplay(AccountVisibility.checking);
  }
  if (confirmed.hasError ||
      configuration.hasError ||
      identity.hasError ||
      confirmed.asData?.value != selected ||
      configuration.asData?.value.brokerId != selected) {
    return const AccountDisplay(AccountVisibility.unavailable);
  }
  final config = configuration.requireValue;
  final scope = identity.asData?.value;
  if (!config.isConfigured && identity.hasValue && scope == null) {
    return const AccountDisplay(AccountVisibility.disconnected);
  }
  if (!config.isConfigured ||
      scope == null ||
      scope.accountId.trim().isEmpty ||
      scope.broker != selected ||
      (config.environment, scope.environment) != ('real', 'live') &&
          (config.environment, scope.environment) != ('mock', 'mock')) {
    return const AccountDisplay(AccountVisibility.unavailable);
  }
  return AccountDisplay(
    config.isMock ? AccountVisibility.mock : AccountVisibility.live,
    scope,
  );
});
