import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/dongpa/dongpa_mode.dart';
import '../data/dongpa/dongpa_simulator.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../domain/backtest/backtest_stats.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/performance/daily_performance.dart';
import 'dongpa_provider.dart';
import 'regime_provider.dart';
import 'session_provider.dart';

DateTime? _parseDate(String value) {
  final datePart = value.length >= 10 ? value.substring(0, 10) : value;
  final parts = datePart.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

/// 현행 동파 리플레이의 `List<SimRow>`. `buildDongpaState`가 내부적으로 계산한
/// 뒤 일별 내역으로 변환하며 버리는 시뮬 시계열을, 동일 입력(effective config +
/// 라이브 가격 + 주간 모드)으로 순수 함수 `simulate()`를 다시 호출해 그대로
/// 얻는다. 계산 로직(lib/data/dongpa/, lib/domain/)은 호출만 하고 수정하지
/// 않으며, 투영(pending) 구간은 제외된 실제 리플레이 구간만 담는다.
final dongpaSimRowsProvider = FutureProvider.autoDispose<List<SimRow>>((
  ref,
) async {
  final config = await ref.watch(dongpaEffectiveConfigProvider.future);
  final priceData = await ref.watch(dongpaPriceDataProvider.future);
  if (priceData.isEmpty) return const [];

  final prices =
      priceData.prices
          .map((e) => (_parseDate(e.$1), e.$2))
          .where((e) => e.$1 != null)
          .map((e) => (e.$1!, e.$2))
          .toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
  if (prices.isEmpty) return const [];

  final weekModes = computeWeekModes(
    priceData.prices,
    priceData.rsiPrices,
    config.startDate,
    weeklyRsiValues: priceData.weeklyRsiValues,
  );

  final lastPriceDate = prices.last.$1;
  final simCutoff = priceData.simCutoff == null
      ? null
      : _parseDate(priceData.simCutoff!);
  final simToday = simCutoff ?? lastPriceDate;

  return simulate(
    config,
    prices,
    weekModes,
    NyseCalendarStore.holidays,
    simToday,
  );
});

/// 리플레이 SimRow 시계열에 `computeBacktestStats`를 적용한 요약 통계. 거래가
/// 0건이면 [BacktestStats.tradeCount]가 0이므로 카드가 스스로 접힌다.
final dongpaBacktestStatsProvider = FutureProvider.autoDispose<BacktestStats>((
  ref,
) async {
  final rows = await ref.watch(dongpaSimRowsProvider.future);
  return computeBacktestStats(rows);
});

/// 일별 성과 스냅샷 전체(날짜 오름차순). 성과 통계 모달의 최근 추이에 쓴다.
/// 저장소 provider([dailyPerformanceStoreProvider])는 session_provider가 단일
/// 정의를 소유한다 — 여기서 재정의하지 않고 공유한다.
final dailyPerformanceHistoryProvider =
    FutureProvider.autoDispose<List<DailyPerformance>>((ref) async {
      return ref.watch(dailyPerformanceStoreProvider).loadAll();
    });
