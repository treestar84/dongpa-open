// 세션 타임라인(모듈 F) providers — 오늘 체크리스트 + 성과 스냅샷 자동 기록.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/time.dart';
import '../domain/dongpa/dongpa_sell_logic.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../data/orders/session_checklist_store.dart';
import '../data/persistence/paths.dart';
import '../data/performance/daily_performance_store.dart';
import '../domain/broker/broker_types.dart';
import '../domain/orders/session_timeline.dart';
import '../domain/performance/daily_performance.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';

/// 세션 슬롯 판정 전용 "지금"(ET). [dongpaNowProvider]는 로컬 시각이므로
/// 여기서 ET로 변환한다 — [currentSlot]/[isTradingDay]는 항상 ET 기준.
final sessionNowEtProvider = Provider<DateTime>((ref) {
  return toEt(ref.watch(dongpaNowProvider).toUtc());
});

/// ET 기준 오늘 날짜(시각 제거) — 체크리스트/성과 스냅샷의 날짜 키 기준.
final sessionTradingDateProvider = Provider<DateTime>((ref) {
  final nowEt = ref.watch(sessionNowEtProvider);
  return DateTime(nowEt.year, nowEt.month, nowEt.day);
});

/// 오늘이 거래일인지(주말·NYSE 휴장일 아님).
final sessionIsTradingDayProvider = Provider<bool>((ref) {
  final tradingDate = ref.watch(sessionTradingDateProvider);
  return isTradingDay(tradingDate, NyseCalendarStore.holidays);
});

/// 지금 활성 세션 슬롯(시간창 밖이거나 휴장일이면 null).
final sessionCurrentSlotProvider = Provider<SessionSlot?>((ref) {
  return currentSlot(ref.watch(sessionNowEtProvider));
});

String sessionDateKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

final sessionChecklistStoreProvider = Provider<SessionChecklistStore>((ref) {
  final broker = ref.watch(confirmedBrokerProvider.future);
  final scope = ref.watch(orderAccountScopeProvider.future);
  return SessionChecklistStore(
    pathResolver: () async =>
        AppPaths.sessionChecklistFile(brokerScope: (await broker).storageKey),
    account: () async => (await scope)?.key,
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

/// 체크리스트 항목의 수동 완료 상태를 토글하고 [sessionChecklistProvider]를
/// 다시 계산한다.
Future<void> toggleSessionChecklistItem(
  WidgetRef ref,
  String itemId,
  bool done,
) async {
  final tradingDate = ref.read(sessionTradingDateProvider);
  final store = ref.read(sessionChecklistStoreProvider);
  await store.setDone(sessionDateKey(tradingDate), itemId, done);
  ref.invalidate(sessionChecklistProvider);
}

/// dongpaState 로드가 성공할 때마다 오늘 자 [DailyPerformance]를 upsert한다
/// (같은 날짜 키라 여러 번 호출해도 멱등). 계산 로직에는 개입하지 않고,
/// 이미 계산된 하루치 결과를 그대로 받아 적재만 한다 — Today 탭에서
/// `ref.watch`하는 것으로 배선한다.
final sessionPerformanceAutoRecordProvider = FutureProvider.autoDispose<void>((
  ref,
) async {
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
