import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/date_format.dart';
import '../core/error.dart';
import '../core/trading_date.dart';
import '../core/time.dart';
import '../data/dongpa/dongpa_market_data.dart';
import '../data/dongpa/dongpa_mode.dart';
import '../data/dongpa/dongpa_operating_store.dart';
import '../domain/dongpa/dongpa_operating_state.dart';
import '../domain/dongpa/dongpa_sell_logic.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';
import 'regime_provider.dart';

final dongpaOperatingCheckpointProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(dongpaOperatingStoreProvider).latest(),
);

final dongpaPendingArchivedPlanProvider = FutureProvider.autoDispose((
  ref,
) async {
  final store = ref.watch(dongpaOperatingStoreProvider);
  if (await ref.watch(dongpaOperatingCheckpointProvider.future) == null) {
    return null;
  }
  return store.pendingArchivedPlan();
});

class DongpaOperatingPlanView {
  const DongpaOperatingPlanView(this.checkpoint, this.tradingDate, this.lines);
  final DongpaOperatingCheckpoint checkpoint;
  final String tradingDate;
  final List<DongpaOperatingLine> lines;
}

final dongpaOperatingPlanProvider =
    FutureProvider.autoDispose<DongpaOperatingPlanView?>((ref) async {
      final store = ref.watch(dongpaOperatingStoreProvider);
      if (await ref.watch(dongpaOperatingCheckpointProvider.future) == null) {
        return null;
      }
      await ref.watch(dongpaEffectiveConfigProvider.future);
      await ref.watch(dongpaPriceDataProvider.future);
      return prepareDongpaOperatingPlan(ref, store);
    });

Future<DongpaOperatingPlanView> prepareDongpaOperatingPlan(
  Ref ref,
  DongpaOperatingStore store,
) async {
  final checkpoint = await store.latest();
  if (checkpoint == null) throw const BusinessError('실제 회차·잔액을 먼저 확인하세요.');
  final config = await ref.read(dongpaEffectiveConfigProvider.future);
  final data = await ref.read(dongpaPriceDataProvider.future);
  final asOf = parseTradingDate(checkpoint.state.asOf);
  final nextDate = nextTradingDay(asOf, NyseCalendarStore.holidays);
  // WeekMode uses civil dates, while persisted YYYYMMDD parses as UTC.
  // Compare the same civil representation, not two different instants.
  final date = DateTime(nextDate.year, nextDate.month, nextDate.day);
  final cutoff = dateDash(asOf);
  final fetchedAt = data.fetchedAt == null
      ? null
      : DateTime.tryParse(data.fetchedAt!);
  final fetchedEt = fetchedAt == null ? null : toEt(fetchedAt);
  final closeKnown =
      fetchedEt != null &&
      !fetchedEt.isAfter(store.clock()) &&
      (dateCompact(fetchedEt).compareTo(checkpoint.state.asOf) > 0 ||
          (dateCompact(fetchedEt) == checkpoint.state.asOf &&
              fetchedEt.hour * 60 + fetchedEt.minute >=
                  NyseCalendarStore.closeMinute(asOf)));
  final prices = data.prices.where((p) => p.$1.compareTo(cutoff) <= 0).toList();
  if (data.sourceVersion != dongpaMarketDataSourceVersion ||
      data.referenceToday != null ||
      !closeKnown ||
      prices.isEmpty ||
      prices.last.$1 != cutoff) {
    throw const BusinessError('마지막 완료 거래일의 실제 종가 데이터가 필요합니다. 시세를 새로고침하세요.');
  }
  final modes = computeWeekModes(
    prices,
    data.rsiPrices.where((p) => p.$1.compareTo(cutoff) <= 0).toList(),
    config.startDate,
    weeklyRsiValues: data.weeklyRsiValues
        .where((r) => r.$2.compareTo(cutoff) <= 0)
        .toList(),
  );
  final monday = mondayOfWeek(date);
  final covered = modes
      .where(
        (m) =>
            (!date.isBefore(m.start) && !date.isAfter(m.end)) ||
            (mondayOfWeek(m.start) == monday && date.isAfter(m.end)),
      )
      .toList();
  if (covered.length != 1) {
    throw const BusinessError('다음 거래일의 주간 모드를 확정할 자료가 부족합니다.');
  }
  final lines = await store.savePlan(
    config: config,
    tradingDate: dateCompact(date),
    previousClose: prices.last.$2,
    mode: covered.single.mode,
    marketDataDigest: operatingDigest(data.toJson()),
  );
  return DongpaOperatingPlanView(checkpoint, dateCompact(date), lines);
}
