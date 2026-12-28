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

final dailyPerformanceStoreProvider = Provider<DailyPerformanceStore>((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return DailyPerformanceStore(brokerScope: brokerScope);
});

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

/// dongpaState 로드가 성공할 때마다 오늘 자 [DailyPerformance]를 upsert한다
/// (같은 날짜 키라 여러 번 호출해도 멱등). 계산 로직에는 개입하지 않고,
/// 이미 계산된 하루치 결과를 그대로 받아 적재만 한다 — Today 탭에서
/// `ref.watch`하는 것으로 배선한다.
final sessionPerformanceAutoRecordProvider = FutureProvider.autoDispose<void>((
  ref,
) async {
  if (!ref.watch(sessionIsTradingDayProvider)) return;
  final checklist = ref.watch(sessionChecklistStoreProvider);
  final state = await ref.watch(dongpaStateProvider.future);
  final dateKey = sessionDateKey(ref.watch(sessionTradingDateProvider));
  final store = ref.watch(dailyPerformanceStoreProvider);

  final history = await store.loadAll();
  final priorPeak = history.isEmpty
      ? state.totalAssets
      : history.map((e) => e.totalAssets).reduce((a, b) => a > b ? a : b);
  final peak = priorPeak > state.totalAssets ? priorPeak : state.totalAssets;
  final drawdownRate = peak > 0 ? (state.totalAssets - peak) / peak : 0.0;

  // 성과 스냅샷 적재는 부작용(멱등 upsert)이라, 실패해도 조용히 삼키지 않고
  // 로깅만 남긴다 — Today 탭 렌더는 이 기록에 의존하지 않는다.
  try {
    await store.upsert(
      DailyPerformance(
        date: dateKey,
        totalAssets: state.totalAssets,
        cashBalance: state.cashBalance,
        holdingQty: state.holdingQty,
        realizedPnlToDate: state.totalRealizedPnl,
        unrealizedPnl: state.mobileSummary.unrealizedPnl,
        drawdownRate: drawdownRate,
      ),
    );
    await checklist.setDone(dateKey, 'performance_snapshot', true);
  } catch (e, st) {
    debugPrint('sessionPerformanceAutoRecordProvider: 성과 스냅샷 적재 실패 — $e\n$st');
  }
});
