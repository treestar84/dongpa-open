import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/orders/tracked_order_store.dart';
import '../domain/orders/order_lifecycle.dart';
import '../domain/dongpa/dongpa_operating_state.dart';
import '../domain/dongpa/dongpa_config.dart';
import 'broker_provider.dart';
import 'kis_provider.dart';

/// 실경로 주문 생명주기 추적 기록(최신순). 감사 섹션의 주문 생명주기 카드가
/// 소비한다 — 기록이 없으면 빈 리스트이므로 카드가 스스로 접힌다. 실주문
/// 제출 경로에서만 적재되며(모의/페이퍼는 추적하지 않음), SQLite 기록은
/// 전송 전 영속화와 중복·결과불명 차단에도 사용한다.
final trackedOrdersProvider = FutureProvider.autoDispose<List<TrackedOrder>>((
  ref,
) async {
  final store = ref.watch(trackedOrderStoreProvider);
  return store.load();
});

final orderPlanSourceProvider = FutureProvider.autoDispose
    .family<
      ({DongpaOperatingLine line, double previousClose, DongpaMode mode})?,
      String
    >((ref, id) => ref.watch(dongpaOperatingStoreProvider).sourceForOrder(id));

final legacyOrderReviewProvider =
    FutureProvider.autoDispose<LegacyOrderReview?>((ref) {
      return ref.watch(trackedOrderStoreProvider).pendingLegacyReview();
    });

final orderCashReservationsProvider =
    FutureProvider.autoDispose<Map<String, int>>((ref) async {
      await ref.watch(trackedOrdersProvider.future);
      return ref.watch(trackedOrderStoreProvider).heldCashReservations();
    });

/// A complete account refresh triggers reconciliation of open orders against
/// the broker's full history. Only the reconciliation service updates the journal.
final unknownOrderResolutionProvider = FutureProvider.autoDispose<void>((
  ref,
) async {
  var current = true;
  ref.onDispose(() => current = false);
  final service = ref.watch(orderReconciliationServiceProvider);
  final store = ref.watch(trackedOrderStoreProvider);
  final repo = ref.watch(activeBrokerRepositoryProvider).asData?.value;
  final snapshot = await ref.watch(accountSnapshotProvider.future);
  if (!current ||
      repo == null ||
      repo.isMock ||
      snapshot == null ||
      snapshot.environment != 'real' ||
      snapshot.errors.isNotEmpty) {
    return;
  }
  final orders = await store.load();
  if (!current ||
      !orders.any(
        (o) =>
            o.phase == OrderPhase.submitted ||
            o.phase == OrderPhase.partiallyFilled,
      )) {
    return;
  }
  // The account summary may contain partial or older results. Only the full
  // reconciliation service validates cumulative executions and writes the journal.
  final report = await service.run(repo, force: true);
  if (!current ||
      report == null ||
      !identical(service, ref.read(orderReconciliationServiceProvider))) {
    return;
  }
  ref.read(lastReconcileReportProvider.notifier).state = report;
  ref.invalidate(trackedOrdersProvider);
  ref.invalidate(brokerObservationProvider);
  if (report.requiresHalt) ref.invalidate(haltTrippedProvider);
});
