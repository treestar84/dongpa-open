import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/cboe/cboe_market_statistics_repository.dart';
import '../data/fred/fred_api_repository.dart';
import '../data/market/official_market_data.dart';
import '../domain/config/fred_config.dart';
import '../domain/macro/macro_calculators.dart';
import '../domain/macro/macro_models.dart';
import '../domain/market/market_models.dart';
import 'kis_provider.dart';
import 'market_provider.dart';

final officialMarketRepositoryProvider = Provider(
  (ref) => OfficialMarketRepository(),
);

final officialMarketObservationProvider = FutureProvider.autoDispose
    .family<OfficialFeedResult, OfficialMarketFeed>(
      (ref, feed) => ref.watch(officialMarketRepositoryProvider).refresh(feed),
    );

const _buildTimeFredApiKey = String.fromEnvironment('FRED_API_KEY');

FredConfig resolveFredConfig({
  required String storedApiKey,
  String buildTimeApiKey = _buildTimeFredApiKey,
}) {
  final normalizedStoredKey = storedApiKey.trim();
  if (normalizedStoredKey.isNotEmpty) {
    return FredConfig(apiKey: normalizedStoredKey);
  }
  return FredConfig(apiKey: buildTimeApiKey.trim());
}

final fredConfigProvider = FutureProvider<FredConfig>((ref) async {
  final apiKey = await ref.watch(configRepositoryProvider).loadFredApiKey();
  return resolveFredConfig(storedApiKey: apiKey);
});

final fredApiRepositoryProvider = FutureProvider<FredApiRepository?>((
  ref,
) async {
  final config = await ref.watch(fredConfigProvider.future);
  if (!config.isConfigured) return null;
  return FredApiRepository(apiKey: config.normalized.apiKey);
});

final cboeMarketStatisticsRepositoryProvider =
    Provider<CboeMarketStatisticsRepository?>((ref) {
      return CboeMarketStatisticsRepository();
    });

final macroDashboardProvider = FutureProvider<MacroDashboardSnapshot>((
  ref,
) async {
  final now = DateTime.now().toUtc();
  final fredRepository = await ref.watch(fredApiRepositoryProvider.future);
  final putCallRatio = await _safePutCallRatio(ref);
  final etfBars = await _macroEtfBars(ref);
  if (fredRepository == null) {
    return MacroDashboardSnapshot(
      statuses: calculateMacroStatuses(
        fredSeries: const {},
        etfBars: etfBars,
        now: now,
        putCallRatio: putCallRatio,
      ),
      fetchedAt: now,
      sourceLabel: 'FRED API 키 필요',
      fredConfigured: false,
    );
  }

  final fredSeries = await fredRepository.getSeriesBatch(macroFredSeriesIds);
  final calendarEvents = await _safeReleaseCalendar(fredRepository, now);
  final growthCycleSeries = growthCycleEffectiveSeries(
    fredSeries['CFNAIMA3'],
    fredSeries['CFNAI'],
  );
  return MacroDashboardSnapshot(
    statuses: calculateMacroStatuses(
      fredSeries: fredSeries,
      etfBars: etfBars,
      now: now,
      calendarEvents: calendarEvents,
      putCallRatio: putCallRatio,
    ),
    fetchedAt: now,
    sourceLabel: 'FRED API + KIS ETF',
    growthCyclePoints: growthCycleSeries?.points,
  );
});

Future<List<MacroCalendarEvent>> _safeReleaseCalendar(
  FredApiRepository repository,
  DateTime now,
) async {
  try {
    return await repository.getReleaseCalendar(
      start: now.subtract(const Duration(days: 1)),
      end: now.add(const Duration(days: 14)),
    );
  } catch (_) {
    return const [];
  }
}

Future<MacroPutCallRatioSnapshot?> _safePutCallRatio(Ref ref) async {
  final repository = ref.watch(cboeMarketStatisticsRepositoryProvider);
  if (repository == null) return null;
  try {
    return await repository.getTotalPutCallRatio();
  } catch (_) {
    return null;
  }
}

Future<Map<String, List<MarketChartBar>>> _macroEtfBars(Ref ref) async {
  final MarketQuoteRepository repository;
  try {
    final source = await ref.watch(resolvedMarketSourceProvider.future);
    if (source == null) return const {};
    repository = source;
  } catch (_) {
    // Unavailable broker prices do not invalidate separate macro inputs.
    return const {};
  }
  const symbols = [
    MarketSymbol(symbol: 'SPY', name: 'SPDR S&P 500 ETF', exchange: 'AMEX'),
    MarketSymbol(symbol: 'QQQ', name: 'Invesco QQQ Trust', exchange: 'NASD'),
    MarketSymbol(
      symbol: 'IWM',
      name: 'iShares Russell 2000 ETF',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'HYG',
      name: 'iShares iBoxx High Yield ETF',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLK',
      name: 'Technology Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLY',
      name: 'Consumer Discretionary Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLF',
      name: 'Financial Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLV',
      name: 'Health Care Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLI',
      name: 'Industrial Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLC',
      name: 'Communication Services Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLE',
      name: 'Energy Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLP',
      name: 'Consumer Staples Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLU',
      name: 'Utilities Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLB',
      name: 'Materials Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
    MarketSymbol(
      symbol: 'XLRE',
      name: 'Real Estate Select Sector SPDR Fund',
      exchange: 'AMEX',
    ),
  ];
  final entries = await Future.wait(
    symbols.map((symbol) async {
      final List<MarketChartBar> bars;
      try {
        bars = repository.verifyBars(
          await repository.getChartBars(symbol, MarketChartInterval.oneDay),
          symbol,
          MarketChartInterval.oneDay,
        );
      } catch (_) {
        return MapEntry(symbol.normalizedSymbol, const <MarketChartBar>[]);
      }
      return MapEntry(symbol.normalizedSymbol, bars);
    }),
  );
  return Map.fromEntries(entries);
}
