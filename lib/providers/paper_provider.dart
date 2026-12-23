import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/paper/paper_deviation.dart';
import '../data/paper/paper_session_models.dart';
import '../data/paper/paper_session_store.dart';
import '../data/strategy/strategy_settings_store.dart';
import '../domain/broker/broker_types.dart';
import '../core/date_format.dart';
import '../domain/orders/us_order_session.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';
import 'kis_provider.dart';
import 'regime_provider.dart';

/// 페이퍼 세션 저장소(모듈 E, broker-scoped). 최초 지갑 생성 시 초기 현금은
/// 동파 config의 초기자본을 사용한다. 수수료율은 동파 엔진과 동일 기본값.
final paperSessionStoreProvider = FutureProvider<PaperSessionStore>((
  ref,
) async {
  final scope = ref.watch(selectedBrokerProvider).storageKey;
  final config = await ref.watch(dongpaEffectiveConfigProvider.future);
  return PaperSessionStore(
    brokerScope: scope,
    commissionRate: config.commissionRate,
    secFeeRate: config.secFeeRate,
    initialCashUsd: config.initialCapital,
  );
});

/// 앱 진입 시 1회 트리거되는 페이퍼 체결 정산. dongpa 모드가
/// `paper_enabled`가 아니면 아무 것도 하지 않는다(기본 off). 대상 거래일의
/// SOXL 종가로 정산하며 [PaperSessionStore.settleDay]가 날짜 멱등이므로
/// 하루에 여러 번 앱을 열어도 중복 체결이 없다. 반환값은 신규 체결 건수.
final paperSettleOnEntryProvider = FutureProvider.autoDispose<int>((ref) async {
  final runStates = await ref.watch(strategyRunStatesProvider.future);
  if (strategyRunModeOf(runStates, 'dongpa_soxl') != 'paper_enabled') return 0;

  final state = await ref.watch(dongpaStateProvider.future);
  final store = await ref.watch(paperSessionStoreProvider.future);
  final openSession = dateCompact(
    nextUsOrderSession(ref.watch(orderClockProvider)()),
  );
  try {
    final targets = (await store.loadQueue())
        .where(
          (o) => o.symbol == 'SOXL' && o.status == PaperOrderStatus.pending,
        )
        .map((o) => dateCompact(nextUsOrderSession(o.submittedAt)))
        .toSet();
    final bars = state.prices.where((b) {
      final day = dateCompact(b.date);
      return targets.contains(day) && day.compareTo(openSession) < 0;
    }).toList()..sort((a, b) => a.date.compareTo(b.date));
    var count = 0;
    for (final bar in bars) {
      count += (await store.settleDay(bar.date, bar.close)).length;
    }
    return count;
  } catch (e, st) {
    debugPrint('paperSettleOnEntryProvider: 페이퍼 정산 실패 — $e\n$st');
    return 0;
  }
});

/// 페이퍼 지갑(현금 + 보유) 현재 상태. 지갑 카드/모달이 소비한다.
final paperWalletProvider = FutureProvider.autoDispose<PaperWallet>((
  ref,
) async {
  // 앱 진입 정산이 끝난 뒤의 지갑을 읽도록 정산 트리거를 먼저 대기한다.
  await ref.watch(paperSettleOnEntryProvider.future);
  final store = await ref.watch(paperSessionStoreProvider.future);
  return store.loadWallet();
});

/// 페이퍼 미체결 큐. 카드의 미체결 건수 표시에 쓴다.
final paperQueueProvider = FutureProvider.autoDispose<List<PaperOrder>>((
  ref,
) async {
  await ref.watch(paperSettleOnEntryProvider.future);
  final store = await ref.watch(paperSessionStoreProvider.future);
  return store.loadQueue();
});

/// 페이퍼 체결 이력(오래된→최신 적재 순서). 카드는 최근 N건을 역순으로 쓴다.
final paperFillHistoryProvider =
    FutureProvider.autoDispose<List<PaperFillReport>>((ref) async {
      await ref.watch(paperSettleOnEntryProvider.future);
      final store = await ref.watch(paperSessionStoreProvider.future);
      return store.loadFillHistory();
    });

/// 페이퍼 체결가 vs 실계좌 체결가 편차 리포트. 같은 날짜의 실계좌 체결을
/// 기준으로 비교하며, 실계좌 스냅샷이 없거나 체결이 없으면 빈 리포트를
/// 반환한다(모달에서 편차 섹션을 생략하는 조건).
final paperDeviationProvider = FutureProvider.autoDispose<DeviationReport>((
  ref,
) async {
  final fills = await ref.watch(paperFillHistoryProvider.future);
  if (fills.isEmpty) return const DeviationReport();

  final snapshot = await ref.watch(accountSnapshotProvider.future);
  if (snapshot == null ||
      snapshot.environment != 'real' ||
      snapshot.errors.isNotEmpty) {
    return const DeviationReport();
  }
  final actualFills = snapshot.filledOrders;
  if (actualFills.isEmpty) return const DeviationReport();

  // Compare the latest settled US trading date to the broker's explicit date.
  // An unverified, partial or ambiguous execution cannot identify a pair.
  final latestFillDate = fills
      .map((f) => f.order.filledAt)
      .whereType<DateTime>()
      .fold<DateTime?>(
        null,
        (acc, d) => acc == null || d.isAfter(acc) ? d : acc,
      );
  final sameDayPaper = latestFillDate == null
      ? const <PaperOrder>[]
      : fills
            .where((f) => f.filledQty == f.order.qty)
            .map((f) => f.order)
            .where(
              (o) =>
                  o.filledAt != null && _sameDay(o.filledAt!, latestFillDate),
            )
            .toList();

  return comparePaperVsActual(
    paperFills: sameDayPaper,
    actualFills: latestFillDate == null
        ? const []
        : actualFills
              .where((f) => f.tradingDate == dateCompact(latestFillDate))
              .toList(),
  );
});

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
