import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/trading_date.dart';
import '../data/dongpa/dongpa_execution_exception_store.dart';
import '../data/dongpa/dongpa_market_data.dart';
import '../data/dongpa/dongpa_price_store.dart';
import '../data/dongpa/dongpa_state_builder.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../data/strategy/strategy_settings_store.dart';
import '../data/repositories/dongpa_config_repository.dart';
import '../core/us_market_hours.dart';
import '../domain/dongpa/dongpa_capital_adjustment.dart';
import '../domain/dongpa/dongpa_config.dart';
import '../domain/dongpa/dongpa_execution_exception.dart';
import '../domain/broker/broker_types.dart';
import '../domain/dongpa/dongpa_data_health.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/dongpa/dongpa_sell_logic.dart' show prevTradingDay;
import 'bigloop_provider.dart';
import 'broker_provider.dart';
import 'regime_provider.dart';

// dongpaConfigRepositoryProvider / strategySettingsStoreProvider는 선택된
// 브로커(selectedBrokerProvider)를 watch해 계좌별로 분리된 저장소 인스턴스를
// 만든다. KIS 스코프(기본값)는 AppPaths의 기존(레거시) 파일명을 그대로 사용해
// 리팩터 이전 데이터를 100% 그대로 읽는다 — 새 파일이 생기는 건 키움
// 스코프뿐이다.
final dongpaConfigRepositoryProvider = Provider((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return DongpaConfigRepository(brokerScope: brokerScope);
});
final dongpaPriceStoreProvider = Provider((_) => DongpaPriceStore());
final dongpaMarketDataFetcherProvider = Provider(
  (_) => DongpaMarketDataFetcher(),
);
final dongpaNowProvider = Provider<DateTime>((_) => DateTime.now());
final usEquityOrderSessionProvider = Provider<UsEquityOrderSession>((ref) {
  return usEquityOrderSession(ref.watch(dongpaNowProvider));
});
final usEquityMarketClosedDateProvider = Provider<bool>((ref) {
  return isUsEquityMarketClosedDate(ref.watch(dongpaNowProvider));
});
final strategySettingsStoreProvider = Provider((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return StrategySettingsStore(
    brokerScope: brokerScope,
    documents: ref.watch(accountPolicyDocumentsProvider),
  );
});

/// 자전가드 설정(ADR-0008). 파일 없음·손상은 store가 기본값(전부 OFF)으로
/// fail-closed 처리한다.
final kisSelfTradeGuardProvider = FutureProvider<KisSelfTradeGuardSettings>((
  ref,
) async {
  return ref.watch(strategySettingsStoreProvider).loadKisSelfTradeGuard();
});

final dongpaExecutionExceptionStoreProvider = Provider((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return DongpaExecutionExceptionStore(brokerScope: brokerScope);
});

/// 집행예외 원장(dongpa_soxl 필터). 기록/삭제 후 이 provider와
/// [dongpaStateProvider]를 함께 invalidate한다.
final dongpaExecutionExceptionsProvider =
    FutureProvider<List<DongpaExecutionException>>((ref) async {
      final all = await ref
          .watch(dongpaExecutionExceptionStoreProvider)
          .loadAll();
      return all
          .where((e) => e.strategyId == 'dongpa_soxl')
          .toList(growable: false);
    });

DateTime? _parseSimCutoffDate(String? value) {
  if (value == null || value.isEmpty) return null;
  final datePart = value.length >= 10 ? value.substring(0, 10) : value;
  final parts = datePart.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  return DateTime(year, month, day);
}

DateTime dongpaOperatingDate(DongpaConfig config, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final date = DateTime(current.year, current.month, current.day);
  if (config.changeDateAt6am && current.hour < 6) {
    return shiftCivilDate(date, -1);
  }
  return date;
}

DateTime? _fetchedOperatingDate(DongpaConfig config, String? fetchedAt) {
  if (fetchedAt == null) return null;
  try {
    final fetched = DateTime.parse(fetchedAt).toLocal();
    return dongpaOperatingDate(config, now: fetched);
  } catch (_) {
    return null;
  }
}

DateTime? _lastPriceDate(DongpaPriceData data) {
  if (data.prices.isEmpty) return null;
  return _parseSimCutoffDate(data.prices.last.$1);
}

bool _shouldRefreshPriceData(
  DongpaPriceData? cached,
  DongpaConfig config,
  DateTime operatingToday,
) {
  if (cached == null || cached.isEmpty) return true;
  // A stale source version (e.g. an older static snapshot) must always
  // be discarded so the app re-fetches live data.
  if (cached.sourceVersion != dongpaMarketDataSourceVersion) return true;
  if (cached.isStale) return true;

  final lastPriceDate = _lastPriceDate(cached);
  final expected = prevTradingDay(operatingToday, NyseCalendarStore.holidays);
  if (lastPriceDate == null ||
      lastPriceDate.isBefore(expected) ||
      cached.rsiPrices.isEmpty ||
      (_parseSimCutoffDate(cached.rsiPrices.last.$1)?.isBefore(expected) ??
          true)) {
    return true;
  }
  if (!lastPriceDate.isBefore(operatingToday)) return false;

  final fetchedDate = _fetchedOperatingDate(config, cached.fetchedAt);
  if (fetchedDate == null) return true;

  return fetchedDate.isBefore(operatingToday);
}

final dongpaConfigProvider = FutureProvider<DongpaConfig>((ref) async {
  final repo = ref.watch(dongpaConfigRepositoryProvider);
  return await repo.load() ?? DongpaConfig.defaultConfig;
});

final strategyAllocationsProvider = FutureProvider<List<StrategyAllocation>>((
  ref,
) async {
  final config = await ref.watch(dongpaConfigProvider.future);
  return ref
      .watch(strategySettingsStoreProvider)
      .loadAllocations(totalCapital: config.initialCapital);
});

final strategyRunStatesProvider = FutureProvider<List<StrategyRunState>>((
  ref,
) async {
  return ref.watch(strategySettingsStoreProvider).loadRunStates();
});

final formulaRoutePolicyProvider = FutureProvider<FormulaRoutePolicy>((
  ref,
) async {
  return ref.watch(strategySettingsStoreProvider).loadFormulaRoutePolicy();
});

final dongpaPriceDataProvider = FutureProvider<DongpaPriceData>((ref) async {
  final store = ref.watch(dongpaPriceStoreProvider);
  final config = await ref.watch(dongpaConfigProvider.future);
  final fetcher = ref.watch(dongpaMarketDataFetcherProvider);

  var cached = await store.load();
  final operatingToday = dongpaOperatingDate(
    config,
    now: ref.watch(dongpaNowProvider),
  );

  if (_shouldRefreshPriceData(cached, config, operatingToday)) {
    try {
      final result = await fetcher.fetchPriceData(
        startDate: config.startDate,
        existingSimCutoff: cached?.simCutoff,
      );
      await store.save(result);
      cached = result;
    } catch (e) {
      // On fetch failure, only fall back to a cache that is itself live-source.
      // A stale-version cache (e.g. an older static snapshot) must NOT
      // be served — that would resurface months-old prices/orders. Fail instead.
      if (cached == null ||
          cached.isEmpty ||
          cached.sourceVersion != dongpaMarketDataSourceVersion) {
        rethrow;
      }
    }
  }

  if (cached == null) {
    throw StateError('동파 가격 데이터가 없습니다');
  }
  return cached;
});

final dongpaStateProvider = FutureProvider.autoDispose<DongpaState>((
  ref,
) async {
  // 레짐 브리지의 승인된 override가 반영된 effective config를 읽는다. 승인분이
  // 없으면(approvedOverrideProvider 기본 null) base config와 동일하므로 기존
  // 시뮬레이션 결과는 불변이다(설계도 §3 A, 불변조건 §6-2).
  final config = await ref.watch(dongpaEffectiveConfigProvider.future);
  final priceData = await ref.watch(dongpaPriceDataProvider.future);
  final holidays = NyseCalendarStore.holidays;
  final realToday = dongpaOperatingDate(
    config,
    now: ref.watch(dongpaNowProvider),
  );

  // 큰루프 자본 배선(§8.3, REQ-058). 비활성이면 항상 빈 목록 — 기존 동작
  // 100% 유지가 P1 게이트의 핵심이다.
  final bigLoopEnabled = await ref.watch(bigloopEnabledProvider.future);
  final capitalAdjustments = bigLoopEnabled
      ? (await ref.watch(bigLoopStoreProvider).loadCapitalAdjustments())
            .where((a) => a.strategyId == 'dongpa_soxl')
            .toList()
      : const <DongpaCapitalAdjustment>[];

  // 자전가드 집행예외 배선(ADR-0008). guard 마스터 + 누락보정 토글이 모두
  // 켜졌을 때만 원장을 로드한다 — off면 항상 빈 목록으로 기존 동작 100% 유지
  // (capitalAdjustments의 bigLoopEnabled 게이트와 동일 패턴).
  final guard = await ref.watch(kisSelfTradeGuardProvider.future);
  final executionExceptions = guard.missedActionAdjustActive
      ? await ref.watch(dongpaExecutionExceptionsProvider.future)
      : const <DongpaExecutionException>[];

  // buildDongpaState replays the full simulation over the price history on
  // every call; offload it to an isolate so a large/growing history doesn't
  // jank the UI thread.
  return Isolate.run(
    () => _buildDongpaStateIsolate(
      _BuildDongpaStateArgs(
        config: config,
        priceData: priceData,
        holidays: holidays,
        simCutoff: _parseSimCutoffDate(priceData.simCutoff),
        realToday: realToday,
        capitalAdjustments: capitalAdjustments,
        executionExceptions: executionExceptions,
      ),
    ),
  );
});

class _BuildDongpaStateArgs {
  const _BuildDongpaStateArgs({
    required this.config,
    required this.priceData,
    required this.holidays,
    required this.simCutoff,
    required this.realToday,
    required this.capitalAdjustments,
    required this.executionExceptions,
  });

  final DongpaConfig config;
  final DongpaPriceData priceData;
  final Set<DateTime> holidays;
  final DateTime? simCutoff;
  final DateTime realToday;
  final List<DongpaCapitalAdjustment> capitalAdjustments;
  final List<DongpaExecutionException> executionExceptions;
}

DongpaState _buildDongpaStateIsolate(_BuildDongpaStateArgs args) {
  return buildDongpaState(
    config: args.config,
    priceData: args.priceData,
    holidays: args.holidays,
    simCutoff: args.simCutoff,
    realToday: args.realToday,
    capitalAdjustments: args.capitalAdjustments,
    executionExceptions: args.executionExceptions,
  );
}

final dongpaDataHealthProvider = FutureProvider<DongpaDataHealth>((ref) async {
  final config = await ref.watch(dongpaConfigProvider.future);
  final priceData = await ref.watch(dongpaPriceDataProvider.future);
  final operatingToday = dongpaOperatingDate(
    config,
    now: ref.watch(dongpaNowProvider),
  );

  final priceDates =
      priceData.prices
          .map((e) => _parseSimCutoffDate(e.$1))
          .whereType<DateTime>()
          .toList()
        ..sort();

  return computeDongpaDataHealth(
    priceDates: priceDates,
    holidays: NyseCalendarStore.holidays,
    operatingToday: operatingToday,
    calendarExpiring: NyseCalendarStore.isCoverageExpiring(operatingToday),
    calendarCoverageEnd: NyseCalendarStore.coverageEndDate,
  );
});
