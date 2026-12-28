import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/providers/broker_provider.dart';

const liveScope = OrderAccountScope(
  broker: BrokerId.kis,
  accountId: 'fixture',
  environment: 'live',
);
const mockScope = OrderAccountScope(
  broker: BrokerId.kis,
  accountId: 'fixture',
  environment: 'mock',
);

List<Override> accountIdentityFixture({
  required DateTime Function() clock,
  OrderAccountScope scope = mockScope,
  Future<void> Function()? beforeConfig,
}) => [
  confirmedBrokerProvider.overrideWith((_) async => scope.broker),
  activeBrokerConfigStatusProvider.overrideWith((_) async {
    if (beforeConfig != null) await beforeConfig();
    return BrokerConfigStatus(
      brokerId: scope.broker,
      isConfigured: true,
      environment: scope.environment == 'live' ? 'real' : 'mock',
    );
  }),
  orderAccountScopeProvider.overrideWith((_) async => scope),
  orderClockProvider.overrideWithValue(clock),
];
