import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/dongpa/dongpa_state_builder.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../data/dongpa_tqqq/dongpa_tqqq_market_data.dart';
import '../data/dongpa_tqqq/dongpa_tqqq_price_store.dart';
import '../data/repositories/dongpa_tqqq_repository.dart';
import '../domain/broker/broker_types.dart';
import '../domain/dongpa/dongpa_capital_adjustment.dart';
import '../domain/dongpa/dongpa_config.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/dongpa/dongpa_sell_logic.dart' show prevTradingDay;
import 'bigloop_provider.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart' show dongpaNowProvider, dongpaOperatingDate;

/// 동파법 TQQQ(위험 슬리브 다변화) provider 배선.
/// `dongpa_provider.dart`의 V1 구조를 대칭으로 따르되, **레짐 오버라이드
/// (DongpaParamOverride/ApprovedOverrideNotifier)는 이번 범위에서 의도적으로
/// 적용하지 않는다** — base config를 그대로 쓴다.
/// 도메인 계산 엔진(`buildDongpaState` 등)은 V1과 완전히 동일한
/// 순수 함수를 그대로 재사용한다 — 종목 무관 설계라 복제하지 않는다.
final dongpaTqqqConfigRepositoryProvider = Provider((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return DongpaTqqqConfigRepository(brokerScope: brokerScope);
});

final dongpaTqqqPriceStoreProvider = Provider((_) => DongpaTqqqPriceStore());

final dongpaTqqqMarketDataFetcherProvider = Provider(
  (_) => DongpaTqqqMarketDataFetcher(),
);

final dongpaTqqqConfigProvider = FutureProvider<DongpaConfig>((ref) async {
  final repo = ref.watch(dongpaTqqqConfigRepositoryProvider);
  return await repo.load() ?? DongpaConfig.defaultConfig;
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

bool _shouldRefreshPriceData(
  DongpaPriceData? cached,
  DongpaConfig config,
  DateTime operatingToday,
) {
  if (cached == null || cached.isEmpty) return true;
  if (cached.sourceVersion != dongpaTqqqMarketDataSourceVersion) return true;
  if (cached.isStale) return true;

  final lastPriceDate = cached.prices.isEmpty
      ? null
      : _parseDate(cached.prices.last.$1);
  final expected = prevTradingDay(operatingToday, NyseCalendarStore.holidays);
  if (lastPriceDate == null ||
      lastPriceDate.isBefore(expected) ||
      cached.rsiPrices.isEmpty ||
      (_parseDate(cached.rsiPrices.last.$1)?.isBefore(expected) ?? true)) {
    return true;
  }
  if (!lastPriceDate.isBefore(operatingToday)) return false;

  if (cached.fetchedAt == null) return true;
  final fetched = DateTime.tryParse(cached.fetchedAt!)?.toLocal();
  if (fetched == null) return true;
  final fetchedOperatingDate = dongpaOperatingDate(config, now: fetched);
  return fetchedOperatingDate.isBefore(operatingToday);
}

final dongpaTqqqPriceDataProvider = FutureProvider<DongpaPriceData>((
  ref,
) async {
  final store = ref.watch(dongpaTqqqPriceStoreProvider);
  final config = await ref.watch(dongpaTqqqConfigProvider.future);
  final fetcher = ref.watch(dongpaTqqqMarketDataFetcherProvider);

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
      if (cached == null ||
          cached.isEmpty ||
          cached.sourceVersion != dongpaTqqqMarketDataSourceVersion) {
        rethrow;
      }
    }
  }

  if (cached == null) {
    throw StateError('동파법 TQQQ 가격 데이터가 없습니다');
  }
  return cached;
});

final dongpaTqqqStateProvider = FutureProvider.autoDispose<DongpaState>((
  ref,
) async {
  // 레짐 오버라이드 미적용 — base config를 그대로 쓴다.
  final config = await ref.watch(dongpaTqqqConfigProvider.future);
  final priceData = await ref.watch(dongpaTqqqPriceDataProvider.future);
  final holidays = NyseCalendarStore.holidays;
  final realToday = dongpaOperatingDate(
    config,
    now: ref.watch(dongpaNowProvider),
  );

  // 큰루프 자본 배선(§8.3, REQ-058) — V1과 동일 관례. 같은 파일에 dongpa_soxl
  // 조정도 섞여 있으므로 이 전략(dongpa_tqqq) 몫만 걸러낸다.
  final bigLoopEnabled = await ref.watch(bigloopEnabledProvider.future);
  final capitalAdjustments = bigLoopEnabled
      ? (await ref.watch(bigLoopStoreProvider).loadCapitalAdjustments())
            .where((a) => a.strategyId == 'dongpa_tqqq')
            .toList()
      : const <DongpaCapitalAdjustment>[];

  return Isolate.run(
    () => _buildDongpaTqqqStateIsolate(
      _BuildDongpaTqqqStateArgs(
        config: config,
        priceData: priceData,
        holidays: holidays,
        simCutoff: _parseDate(priceData.simCutoff ?? ''),
        realToday: realToday,
        capitalAdjustments: capitalAdjustments,
      ),
    ),
  );
});

class _BuildDongpaTqqqStateArgs {
  const _BuildDongpaTqqqStateArgs({
    required this.config,
    required this.priceData,
    required this.holidays,
    required this.simCutoff,
    required this.realToday,
    required this.capitalAdjustments,
  });

  final DongpaConfig config;
  final DongpaPriceData priceData;
  final Set<DateTime> holidays;
  final DateTime? simCutoff;
  final DateTime realToday;
  final List<DongpaCapitalAdjustment> capitalAdjustments;
}

DongpaState _buildDongpaTqqqStateIsolate(_BuildDongpaTqqqStateArgs args) {
  return buildDongpaState(
    config: args.config,
    priceData: args.priceData,
    holidays: args.holidays,
    simCutoff: args.simCutoff,
    realToday: args.realToday,
    capitalAdjustments: args.capitalAdjustments,
  );
}
