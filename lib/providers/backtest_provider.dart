import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/dongpa/dongpa_mode.dart';
import '../data/dongpa/dongpa_simulator.dart';
import '../domain/backtest/backtest_series.dart';
import '../domain/dongpa/dongpa_sell_logic.dart';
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

/// 현행 V1 설정과 마감 시세로 과거 성과를 재계산한다. 실전 주문표에
/// 남아 있는 미체결 주문을 추정하지 않고, 검증한 마지막 종가의 만기 매도는
/// 백테스트 랩과 동일하게 가상 청산한다. 투영 구간은 제외한다.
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

  final lastPriceDate = prices.last.$1;
  final simCutoff = priceData.simCutoff == null
      ? null
      : _parseDate(priceData.simCutoff!);
  final simToday = simCutoff ?? lastPriceDate;
  final weekModes = computeWeekModes(
    priceData.prices,
    priceData.rsiPrices,
    config.startDate,
    weeklyRsiValues: priceData.weeklyRsiValues,
    through: simToday,
  );

  return simulateFundedHistory(
    config,
    prices,
    weekModes,
    NyseCalendarStore.holidays,
    simToday,
  );
});

/// 청산 거래가 없어도 자금 부족으로 제외한 매수는 요약에 남긴다.
final dongpaBacktestStatsProvider = FutureProvider.autoDispose<BacktestStats>((
  ref,
) async {
  final rows = await ref.watch(dongpaSimRowsProvider.future);
  if (rows.isEmpty) return computeBacktestStats(rows);
  // Include first-day fees and P&L, just like the lab. This replay runs
  // without capital adjustments, so the first row carries the starting seed.
  final series = prependInitialEquityPoint(
    seriesFromSimRows(rows),
    date: prevTradingDay(rows.first.date, NyseCalendarStore.holidays),
    initialCapital: rows.first.capital,
  );
  return computeStatsFromSeries(series, totalBars: rows.length);
});

/// 일별 성과 스냅샷 전체(날짜 오름차순). 성과 통계 모달의 최근 추이에 쓴다.
/// 저장소 provider([dailyPerformanceStoreProvider])는 session_provider가 단일
/// 정의를 소유한다 — 여기서 재정의하지 않고 공유한다.
final dailyPerformanceHistoryProvider =
    FutureProvider.autoDispose<List<DailyPerformance>>((ref) async {
      return ref.watch(dailyPerformanceStoreProvider).loadAll();
    });
