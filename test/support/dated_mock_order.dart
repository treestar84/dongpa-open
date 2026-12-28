import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/providers/broker_provider.dart';

/// The mock submission gateway does not write the live account journal.
/// Still exercise its ownership read on each dispatch check.
class _MockOrderStore extends TrackedOrderStore {
  const _MockOrderStore();

  @override
  Future<List<TrackedOrder>> load() async => const [];
}

const mockOrderDate = '20260609';

List<Override> datedMockOrder() => [
  orderClockProvider.overrideWithValue(
    () => toEt(DateTime.utc(2026, 6, 9, 14)),
  ),
  trackedOrderStoreProvider.overrideWithValue(const _MockOrderStore()),
];
