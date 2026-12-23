import '../broker/broker_types.dart';

/// Only the opaque ID may leave secure storage. It includes the account product
/// code, so two KIS subaccounts cannot share an order journal.
class OrderAccountScope {
  const OrderAccountScope({
    required this.broker,
    required this.accountId,
    required this.environment,
  });

  final BrokerId broker;
  final String accountId;
  final String environment;

  String get key => '${broker.storageKey}:$environment:$accountId';
}
