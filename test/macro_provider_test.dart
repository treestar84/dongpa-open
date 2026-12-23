import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/cboe/cboe_market_statistics_repository.dart';
import 'package:trade_bot/data/fred/fred_api_repository.dart';
import 'package:trade_bot/domain/macro/macro_calculators.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

void main() {
  test('fred config uses build-time key only when secure storage is empty', () {
    expect(
      resolveFredConfig(
        storedApiKey: '',
        buildTimeApiKey: ' build-time-fred-key ',
      ).normalized.apiKey,
      'build-time-fred-key',
    );
    expect(
      resolveFredConfig(
        storedApiKey: ' stored-fred-key ',
        buildTimeApiKey: 'build-time-fred-key',
      ).normalized.apiKey,
      'stored-fred-key',
    );
  });

  test('macro dashboard survives a single ETF chart failure', () async {
    final container = ProviderContainer(
      overrides: [
        fredApiRepositoryProvider.overrideWith(
          (_) async => _FakeFredApiRepository(_fredSeries()),
        ),
        cboeMarketStatisticsRepositoryProvider.overrideWith(
          (_) => _FakeCboeMarketStatisticsRepository(),
        ),
        marketQuoteRepositoryProvider.overrideWithValue(
          _PartiallyFailingMarketQuoteRepository(),
        ),
      ],
    );
    addTearDown(container.dispose);

    final snapshot = await container.read(macroDashboardProvider.future);
    final breadth = snapshot.statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.marketBreadth,
    );

    expect(snapshot.statuses, hasLength(MacroIndicatorId.values.length));
    expect(breadth.isAvailable, isTrue);
    expect(breadth.valueLabel, '3/3');
  });

  test(
    'macro dashboard keeps source-dependent indicators unavailable safely',
    () async {
      final container = ProviderContainer(
        overrides: [
          fredApiRepositoryProvider.overrideWith((_) async => null),
          cboeMarketStatisticsRepositoryProvider.overrideWith((_) => null),
        ],
      );
      addTearDown(container.dispose);

      final snapshot = await container.read(macroDashboardProvider.future);

      expect(snapshot.statuses, hasLength(MacroIndicatorId.values.length));
      for (final id in _sourceDependentIds) {
        final status = snapshot.statuses.singleWhere(
          (status) => status.id == id,
        );
        expect(status.isAvailable, isFalse, reason: id.name);
        expect(status.updatedAt, isNull);
        expect(status.valueLabel, '데이터 없음');
        expect(status.compactDecision.stateOrScore, '데이터 없음');
      }
    },
  );
}

const _sourceDependentIds = {
  MacroIndicatorId.economicCalendarRisk,
  MacroIndicatorId.putCallRatio,
  MacroIndicatorId.sectorRelativeStrength,
};

final class _FakeFredApiRepository extends FredApiRepository {
  _FakeFredApiRepository(this._series) : super(apiKey: 'test-key');

  final Map<String, MacroSeries> _series;

  @override
  Future<Map<String, MacroSeries>> getSeriesBatch(List<String> ids) async {
    final result = <String, MacroSeries>{};
    for (final id in ids) {
      final series = _series[id];
      if (series != null) result[id] = series;
    }
    return result;
  }

  @override
  Future<List<MacroCalendarEvent>> getReleaseCalendar({
    required DateTime start,
    required DateTime end,
  }) async {
    return [
      MacroCalendarEvent(
        title: 'Employment Situation',
        date: start.add(const Duration(days: 2)),
        source: 'fixture',
        importance: 3,
      ),
    ];
  }
}

final class _FakeCboeMarketStatisticsRepository
    extends CboeMarketStatisticsRepository {
  _FakeCboeMarketStatisticsRepository();

  @override
  Future<MacroPutCallRatioSnapshot> getTotalPutCallRatio() async {
    return MacroPutCallRatioSnapshot(
      ratio: 0.92,
      date: DateTime.utc(2026, 6, 8),
      source: 'fixture',
    );
  }
}

final class _PartiallyFailingMarketQuoteRepository
    implements MarketQuoteRepository {
  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    if (symbol.normalizedSymbol == 'HYG') {
      throw Exception('chart unavailable');
    }
    return _bars(60);
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) {
    return getChartBars(symbol, MarketChartInterval.oneDay);
  }

  @override
  Future<List<MarketWatchItem>> getWatchQuotes(List<MarketSymbol> symbols) {
    return Future.value(const []);
  }
}

Map<String, MacroSeries> _fredSeries() {
  return {
    for (final id in macroFredSeriesIds) id: _series(id, [100, 101]),
    'NFCI': _series('NFCI', [-0.4]),
    'BAMLH0A0HYM2': _series('BAMLH0A0HYM2', [3.2]),
    'T10Y3M': _series('T10Y3M', [0.8]),
    'DFII10': _series('DFII10', [1.2]),
    'T10YIE': _series('T10YIE', [2.2]),
    'T5YIE': _series('T5YIE', [2.1]),
    'VIXCLS': _series('VIXCLS', [14.0]),
    'WALCL': _series('WALCL', [8000, 8100]),
    'RRPONTSYD': _series('RRPONTSYD', [300]),
    'CFNAI': _series('CFNAI', [0.20]),
    'CFNAIMA3': _series('CFNAIMA3', [0.20]),
    'DTWEXBGS': _series('DTWEXBGS', [120, 118]),
  };
}

MacroSeries _series(String id, List<double> values) {
  return MacroSeries(
    id: id,
    title: id,
    points: [
      for (var i = 0; i < values.length; i++)
        MacroDataPoint(
          date: DateTime.utc(2026, 1, 1 + i * 100),
          value: values[i],
        ),
    ],
  );
}

List<MarketChartBar> _bars(int count) {
  return [
    for (var i = 0; i < count; i++)
      MarketChartBar(
        time: DateTime.utc(2026, 1, 1 + i),
        open: 100.0 + i,
        high: 101.0 + i,
        low: 99.0 + i,
        close: 100.0 + i,
        volume: 1000,
      ),
  ];
}
