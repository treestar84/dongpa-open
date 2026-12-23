import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backtest/backtest_price_service.dart';
import '../data/bondsgov/bond_sgov_store.dart';
import '../domain/dongpa/dongpa_sell_logic.dart' show prevTradingDay;
import '../domain/nyse/nyse_calendar_store.dart';
import '../domain/bondsgov/bond_sgov_config.dart';
import '../domain/bondsgov/bond_sgov_types.dart';
import '../domain/broker/broker_types.dart';
import '../data/bondsgov/bond_sgov_calc.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';

/// bond_sgov(채권/현금 전환 루프, §9.2) provider 배선. 동파/돌파의 config·state
/// provider 구조를 대칭으로 따른다. 이 루프는 자체 매매 신호가 없어(리밸런싱만)
/// 리플레이·Isolate 오프로드가 필요 없다.
final bondSgovStoreProvider = Provider<BondSgovStore>((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return BondSgovStore(brokerScope: brokerScope);
});

final bondSgovConfigProvider = FutureProvider<BondSgovConfig>((ref) async {
  return ref.watch(bondSgovStoreProvider).loadConfig();
});

final bondSgovLedgerProvider = FutureProvider<List<BondSgovLedgerEntry>>((
  ref,
) async {
  return ref.watch(bondSgovStoreProvider).loadLedger();
});

final bondSgovDividendReminderProvider =
    FutureProvider<BondSgovDividendReminderState>((ref) async {
      return ref.watch(bondSgovStoreProvider).loadDividendReminderState();
    });

final backtestPriceServiceProvider = Provider<BacktestPriceService>(
  (_) => BacktestPriceService(),
);

/// SGOV 종가 캐시. 마지막 캐시일이 오늘보다 이전이면 증분 갱신을 시도하고,
/// 실패해도 캐시를 그대로 반환한다(신선도 판정은 [bondSgovStateProvider]가
/// 별도로 담당 — 여기서 예외로 카드 전체를 죽이지 않는다).
final bondSgovPriceDataProvider = FutureProvider<List<(String, double)>>((
  ref,
) async {
  final store = ref.watch(bondSgovStoreProvider);
  final config = await ref.watch(bondSgovConfigProvider.future);
  final cached = await store.loadPriceCache();
  final now = ref.watch(dongpaNowProvider);
  final today = DateTime(now.year, now.month, now.day);

  final lastCachedDate = cached.isEmpty ? null : _parseDate(cached.last.$1);
  if (lastCachedDate != null && !lastCachedDate.isBefore(today)) {
    return cached;
  }

  final start = lastCachedDate ?? today.subtract(const Duration(days: 90));
  try {
    final fresh = await ref
        .watch(backtestPriceServiceProvider)
        .fetchDailyCloses(symbol: config.symbol, start: start, end: today);
    final byDate = <String, double>{for (final row in cached) row.$1: row.$2};
    for (final row in fresh) {
      byDate[row.$1] = row.$2;
    }
    final merged = byDate.entries.map((e) => (e.key, e.value)).toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    await store.savePriceCache(merged);
    return merged;
  } catch (_) {
    return cached;
  }
});

DateTime? _parseDate(String value) {
  final parts = value.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

/// 원장(append-only)에서 보유 주수·평단가·배당 누계를 집계한다. 가중평균
/// 원가법: 매수는 수량·매입대금을 더하고, 매도는 그 시점 평단가로 원가를
/// 비례 차감한다.
class BondSgovLedgerAggregate {
  const BondSgovLedgerAggregate({
    required this.holdingQty,
    required this.avgCost,
    required this.totalDividends,
    this.lastRebalanceDate,
  });

  final int holdingQty;
  final double avgCost;
  final double totalDividends;
  final String? lastRebalanceDate;
}

BondSgovLedgerAggregate aggregateBondSgovLedger(
  List<BondSgovLedgerEntry> ledger,
) {
  var qty = 0;
  var totalCost = 0.0;
  var totalDividends = 0.0;
  String? lastRebalanceDate;

  for (final entry in ledger) {
    switch (entry.type) {
      case BondSgovLedgerEntryType.buy:
        qty += entry.qty;
        totalCost += entry.amount;
        lastRebalanceDate = entry.date;
      case BondSgovLedgerEntryType.sell:
        final sellQty = entry.qty.abs();
        final avgCost = qty > 0 ? totalCost / qty : 0.0;
        qty -= sellQty;
        totalCost -= avgCost * sellQty;
        if (qty <= 0) {
          qty = 0;
          totalCost = 0;
        }
        lastRebalanceDate = entry.date;
      case BondSgovLedgerEntryType.dividend:
        totalDividends += entry.amount;
    }
  }

  return BondSgovLedgerAggregate(
    holdingQty: qty,
    avgCost: qty > 0 ? totalCost / qty : 0.0,
    totalDividends: totalDividends,
    lastRebalanceDate: lastRebalanceDate,
  );
}

/// bond_sgov 루프 상태 요약. 자본 배분·가격 데이터·원장을 조합해 보유/평가액과
/// 다음 예정 주문(0~1건)을 산출한다. 가격이 stale이면 산출을 거부하고
/// orderLines를 빈 목록으로 반환한다(REQ-065, fail-closed).
final bondSgovStateProvider = FutureProvider.autoDispose<BondSgovState>((
  ref,
) async {
  final config = await ref.watch(bondSgovConfigProvider.future);
  final ledger = await ref.watch(bondSgovLedgerProvider.future);
  final priceData = await ref.watch(bondSgovPriceDataProvider.future);
  final allocations = await ref.watch(strategyAllocationsProvider.future);
  final reminder = await ref.watch(bondSgovDividendReminderProvider.future);

  final aggregate = aggregateBondSgovLedger(ledger);

  final lastPriceDate = priceData.isEmpty ? null : priceData.last.$1;
  final lastClose = priceData.isEmpty ? null : priceData.last.$2;

  final now = ref.watch(dongpaNowProvider);
  final today = DateTime(now.year, now.month, now.day);
  final holidays = NyseCalendarStore.holidays;
  final expectedLastTradingDay = prevTradingDay(today, holidays);
  final lastPriceDateParsed = lastPriceDate == null
      ? null
      : _parseDate(lastPriceDate);
  final isStale =
      lastPriceDateParsed == null ||
      lastPriceDateParsed.isBefore(expectedLastTradingDay);

  final allocation = allocations
      .where((a) => a.strategyId == 'bond_sgov')
      .toList();
  final allocationEnabled = allocation.isNotEmpty && allocation.first.enabled;
  final allocatedNotional = allocationEnabled
      ? allocation.first.maxNotional
      : 0.0;

  var orderLines = const <BondSgovOrderLine>[];
  if (allocationEnabled && !isStale && lastClose != null) {
    final plan = computeBondSgovRebalance(
      allocatedNotional: allocatedNotional,
      currentQty: aggregate.holdingQty,
      latestClose: lastClose,
      date: today,
      holidays: holidays,
      cashBufferRate: config.cashBufferRate,
      bandShares: config.bandShares,
    );
    if (plan != null && plan.action != BondSgovRebalanceAction.hold) {
      final isBuy = plan.action == BondSgovRebalanceAction.buy;
      orderLines = [
        BondSgovOrderLine(
          orderType: isBuy ? 'LOC 매수' : 'LOC 매도',
          price: plan.referencePrice,
          qty: plan.diffQty.abs(),
          reason: plan.isImmediateReduction
              ? '배분 축소 즉시 매도(REQ-064)'
              : '주간 리밸런싱',
          sourceDate: lastPriceDate!,
        ),
      ];
    }
  }

  final currentMonth = monthKey(now);
  // 보유 수량이 0이면(한 번도 SGOV를 산 적 없음) 받을 배당 자체가 없으므로
  // "이번 달 배당 확인했나요?" 리마인더를 매달 오탐으로 띄우지 않는다.
  final pendingDividendReminder =
      aggregate.holdingQty > 0 && reminder.lastNotifiedMonth != currentMonth;

  return BondSgovState(
    holdingQty: aggregate.holdingQty,
    avgCost: aggregate.avgCost,
    evaluationAmount: lastClose == null
        ? 0.0
        : aggregate.holdingQty * lastClose,
    totalDividends: aggregate.totalDividends,
    orderLines: orderLines,
    lastPriceDate: lastPriceDate,
    lastClose: lastClose,
    lastRebalanceDate: aggregate.lastRebalanceDate,
    pendingDividendReminder: pendingDividendReminder,
  );
});
