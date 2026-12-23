import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/orders/execution_cost_store.dart';
import 'broker_provider.dart';

final executionCostStoreProvider = Provider<ExecutionCostStore>((ref) {
  final scope = ref.watch(orderAccountScopeProvider.future);
  return ExecutionCostStore(
    database: ref.watch(orderDatabaseOpenerProvider),
    scope: () => scope,
  );
});
final executionCostCandidatesProvider =
    FutureProvider.autoDispose<List<ExecutionCostCandidate>>(
      (ref) => ref.watch(executionCostStoreProvider).load(),
    );
