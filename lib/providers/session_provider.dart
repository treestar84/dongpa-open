// 세션 타임라인(모듈 F) providers — 오늘 체크리스트 + 성과 스냅샷 자동 기록.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/time.dart';
import '../core/date_format.dart';
import '../data/orders/session_checklist_store.dart';
import '../data/persistence/paths.dart';
import '../data/performance/daily_performance_store.dart';
import '../domain/broker/broker_types.dart';
import '../domain/orders/session_timeline.dart';
import '../domain/performance/daily_performance.dart';
import '../domain/performance/session_performance.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';

/// Only the presentation clock is invalidated on minute boundaries. It must
/// never invalidate strategy calculations, quotes or account observations.
final sessionNowEtProvider = Provider<DateTime>((ref) {
  return toEt(ref.watch(orderClockProvider)().toUtc());
});

final sessionTradingDateProvider = Provider<DateTime>((ref) {
  return ref.watch(
    sessionNowEtProvider.select(
      (now) => DateTime(now.year, now.month, now.day),
    ),
  );
});

final sessionIsTradingDayProvider = Provider<bool>(
  (ref) =>
      sessionDay(ref.watch(sessionTradingDateProvider)) == SessionDay.trading,
);

final sessionCurrentSlotProvider = Provider<SessionSlot?>(
  (ref) => currentSlot(ref.watch(sessionNowEtProvider)),
);

String sessionDateKey(DateTime date) => dateDash(date);

/// A completed null scope is the offline user. A pending/failed identity
/// lookup must never select that user's key or a default broker file.
final sessionIdentityProvider =
    FutureProvider<({BrokerId broker, String? accountKey})>((ref) async {
      final selected = ref.watch(selectedBrokerProvider);
      final (broker, scope) = await (
        ref.watch(confirmedBrokerProvider.future),
        ref.watch(orderAccountScopeProvider.future),
      ).wait;
      if (broker != selected ||
          (scope != null &&
              (scope.broker != broker ||
                  scope.accountId.trim().isEmpty ||
                  !const {'live', 'mock'}.contains(scope.environment)))) {
        throw StateError('계좌 변경을 확인 중입니다.');
      }
      return (broker: broker, accountKey: scope?.key);
    });

final sessionChecklistStoreProvider = Provider<SessionChecklistStore>((ref) {
  final identity = ref.watch(sessionIdentityProvider.future);
  final clock = ref.watch(orderClockProvider);
  var active = true;
  ref.onDispose(() => active = false);
  return SessionChecklistStore(
    pathResolver: () async => AppPaths.sessionChecklistFile(
      brokerScope: (await identity).broker.storageKey,
    ),
    account: () async => (await identity).accountKey,
    isCurrent: (key) {
      if (!active) return false;
      final now = toEt(clock().toUtc());
      return dateDash(now) == key && sessionDay(now) == SessionDay.trading;
    },
  );
});

/// History is broker-scoped, independent of account checkmarks. Do not read
/// the default broker's file while selection restoration is in progress.
final dailyPerformanceStoreProvider = Provider<DailyPerformanceStore>((ref) {
  final selected = ref.watch(selectedBrokerProvider);
  final confirmed = ref.watch(confirmedBrokerProvider.future);
  return DailyPerformanceStore(
    brokerScope: selected.storageKey,
    pathResolver: () async {
      final broker = await confirmed;
      if (broker != selected) throw StateError('증권사 선택을 확인 중입니다.');
      return AppPaths.dailyPerformanceFile(brokerScope: broker.storageKey);
    },
  );
});

final dailyPerformanceHistoryProvider =
    FutureProvider.autoDispose<List<DailyPerformance>>(
      (ref) => ref.watch(dailyPerformanceStoreProvider).loadAll(),
    );

/// 오늘(거래일) 체크리스트. 휴장일이면 빈 리스트를 반환한다 — 호출측(UI)은
/// 빈 리스트를 카드 자체 미표시 신호로 취급한다(ADR-0001: 빈 상태 문구 금지).
///
/// '성과 스냅샷' 항목은 오늘 자 [DailyPerformance] 기록이 이미 있으면 수동
/// 입력 없이 같은 계좌의 완료 표시를 저장한다([sessionPerformanceAutoRecordProvider]).
final sessionChecklistProvider =
    FutureProvider.autoDispose<List<SessionChecklistItem>>((ref) async {
      if (!ref.watch(sessionIsTradingDayProvider)) return const [];

      final tradingDate = ref.watch(sessionTradingDateProvider);
      final dateKey = sessionDateKey(tradingDate);
      final doneIds = await ref
          .watch(sessionChecklistStoreProvider)
          .loadDone(dateKey);

      return buildDailyChecklist(
        tradingDate,
      ).map((item) => item.copyWith(done: doneIds.contains(item.id))).toList();
    });

/// Stage 1 never watches the checklist. Retrying a failed checkmark must
/// not update the simulation, rewrite the record or invalidate itself.
final sessionPerformanceWriteProvider =
    FutureProvider.autoDispose<PerformanceResult?>((ref) async {
      final date = ref.watch(sessionTradingDateProvider);
      if (sessionDay(date) != SessionDay.trading) return null;
      final clock = ref.watch(orderClockProvider);
      final store = ref.watch(dailyPerformanceStoreProvider);
      final state = ref.watch(dongpaStateProvider.future);
      final identity = ref.watch(sessionIdentityProvider.future);
      var active = true;
      ref.onDispose(() => active = false);

      try {
        final (snapshot, scope) = await (state, identity).wait;
        final now = toEt(clock().toUtc());
        if (!active ||
            dateDash(now) != dateDash(date) ||
            (store.brokerScope != null &&
                store.brokerScope != scope.broker.storageKey)) {
          return const PerformanceResult.deferred(
            PerformanceHold.sessionChanged,
          );
        }
        final basis = performanceBasis(now);
        final input = assessPerformance(snapshot, basis);
        if (input.entry == null) return PerformanceResult.deferred(input.hold!);
        bool stillCurrent() =>
            active && performanceBasis(toEt(clock().toUtc())) == basis;
        try {
          final saved = await store.recordSession(
            input.entry!,
            stillCurrent: stillCurrent,
          );
          if (active && saved != null) {
            ref.invalidate(dailyPerformanceHistoryProvider);
          }
          if (!stillCurrent()) {
            return const PerformanceResult.deferred(
              PerformanceHold.sessionChanged,
            );
          }
          if (saved == null) {
            return const PerformanceResult.deferred(
              PerformanceHold.strongerRecord,
            );
          }
          return PerformanceResult.saved(saved);
        } catch (_) {
          if (!stillCurrent()) {
            return const PerformanceResult.deferred(
              PerformanceHold.sessionChanged,
            );
          }
          return const PerformanceResult.saveFailed();
        }
      } catch (_) {
        return const PerformanceResult.deferred(PerformanceHold.source);
      }
    });

/// Stage 2 is scoped to the active account. Re-check the durable record before
/// marking the item, including on a retry after partial success.
final sessionPerformanceAutoRecordProvider =
    FutureProvider.autoDispose<PerformanceResult?>((ref) async {
      if (!ref.watch(sessionIsTradingDayProvider)) return null;
      final clock = ref.watch(orderClockProvider);
      final store = ref.watch(dailyPerformanceStoreProvider);
      final checklist = ref.watch(sessionChecklistStoreProvider);
      var active = true;
      ref.onDispose(() => active = false);
      // Support a one-shot read of .future as well as the screen subscription.
      // A detached screen releases the link and normal disposal still cancels
      // both stages on invalidation, account changes and container disposal.
      final pending = ref.keepAlive();
      ref.onCancel(pending.close);
      try {
        final result = await ref.watch(sessionPerformanceWriteProvider.future);
        final saved = result?.entry;
        if (!active || saved == null) return result;
        bool stillCurrent() {
          if (!active) return false;
          final basis = performanceBasis(toEt(clock().toUtc()));
          return basis != null &&
              basis.date == saved.date &&
              basis.priceDate == saved.priceDate &&
              basis.phase == saved.phase;
        }

        try {
          final present = (await store.loadAll()).any(
            (row) =>
                row.date == saved.date &&
                mapEquals(row.toJson(), saved.toJson()),
          );
          if (!present || !stillCurrent()) {
            return const PerformanceResult.deferred(
              PerformanceHold.sessionChanged,
            );
          }
          await checklist.markPerformance(
            saved.date,
            stillCurrent: stillCurrent,
          );
          if (active) ref.invalidate(sessionChecklistProvider);
          if (!stillCurrent()) {
            return const PerformanceResult.deferred(
              PerformanceHold.sessionChanged,
            );
          }
          return result;
        } catch (_) {
          // A failed generation/date guard cannot be retried by writing the
          // same checkmark. Re-evaluate the calculation and price basis.
          if (!stillCurrent()) {
            return const PerformanceResult.deferred(
              PerformanceHold.sessionChanged,
            );
          }
          return PerformanceResult.checklistFailed(saved);
        }
      } finally {
        pending.close();
      }
    });
