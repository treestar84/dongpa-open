import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa/dongpa_price_store.dart';
import 'package:trade_bot/data/dongpa_v2/dongpa_v2_calendar.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_v2_provider.dart';

class _Fetcher extends DongpaMarketDataFetcher {
  _Fetcher(this.result);

  final DongpaPriceData result;
  int calls = 0;
  DateTime? requestedStartDate;
  String? requestedCutoff;

  @override
  Future<DongpaPriceData> fetchPriceData({
    required DateTime startDate,
    String? existingSimCutoff,
  }) async {
    calls++;
    requestedStartDate = startDate;
    requestedCutoff = existingSimCutoff;
    return result;
  }
}

class _Store extends DongpaPriceStore {
  DongpaPriceData? saved;

  @override
  Future<void> save(DongpaPriceData data) async {
    saved = data;
  }
}

void main() {
  test('V2 refetches when the shared V1 cache lacks V2 history', () async {
    const base = DongpaPriceData(
      prices: [('2024-12-31junk', 99), ('2025-01-02', 100)],
      rsiPrices: [('2024-12-31', 100)],
      symbolPrices: {},
      simCutoff: '2025-01-02',
      weeklyRsiValues: [
        ('2024-12-14', '2024-12-20', 55),
        ('2024-12-21', '2024-12-27', 56),
        ('2024-12-28', '2025-01-02', 57),
      ],
    );
    const expanded = DongpaPriceData(
      prices: [('2024-12-31', 99), ('2025-01-02', 100)],
      rsiPrices: [],
      symbolPrices: {},
      simCutoff: '2025-01-02',
      weeklyRsiValues: [
        ('2024-12-14', '2024-12-20', 55),
        ('2024-12-21', '2024-12-27', 56),
        ('2024-12-28', '2025-01-02', 57),
      ],
    );
    final fetcher = _Fetcher(expanded);
    final store = _Store();
    final container = ProviderContainer(
      overrides: [
        dongpaV2SettingsProvider.overrideWith(
          (ref) async => DongpaV2Settings.standardDefault,
        ),
        dongpaPriceDataProvider.overrideWith((ref) async => base),
        dongpaMarketDataFetcherProvider.overrideWithValue(fetcher),
        dongpaPriceStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);

    final result = await container.read(dongpaV2PriceDataProvider.future);

    expect(result, same(expanded));
    expect(fetcher.calls, 1);
    expect(fetcher.requestedStartDate, DateTime(2025, 1, 1));
    expect(fetcher.requestedCutoff, '2025-01-02');
    expect(store.saved, same(expanded));
  });

  test('V2 refetches when an internal SOXL trading day is missing', () async {
    const base = DongpaPriceData(
      prices: [('2024-12-31', 99), ('2025-01-02', 100), ('2025-01-06', 102)],
      rsiPrices: [],
      symbolPrices: {},
      simCutoff: '2025-01-06',
      weeklyRsiValues: [
        ('2024-12-14', '2024-12-20', 55),
        ('2024-12-21', '2024-12-27', 56),
        ('2024-12-28', '2025-01-03', 57),
        ('2025-01-04', '2025-01-06', 58),
      ],
    );
    const expanded = DongpaPriceData(
      prices: [
        ('2024-12-31', 99),
        ('2025-01-02', 100),
        ('2025-01-03', 101),
        ('2025-01-06', 102),
      ],
      rsiPrices: [],
      symbolPrices: {},
      simCutoff: '2025-01-06',
      weeklyRsiValues: [
        ('2024-12-14', '2024-12-20', 55),
        ('2024-12-21', '2024-12-27', 56),
        ('2024-12-28', '2025-01-03', 57),
        ('2025-01-04', '2025-01-06', 58),
      ],
    );
    final fetcher = _Fetcher(expanded);
    final store = _Store();
    final container = ProviderContainer(
      overrides: [
        dongpaV2SettingsProvider.overrideWith(
          (ref) async => DongpaV2Settings.standardDefault,
        ),
        dongpaPriceDataProvider.overrideWith((ref) async => base),
        dongpaMarketDataFetcherProvider.overrideWithValue(fetcher),
        dongpaPriceStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);

    expect(await container.read(dongpaV2PriceDataProvider.future), expanded);
    expect(fetcher.calls, 1);
    expect(store.saved, expanded);
  });

  test(
    'stale supplied weekly RSI cannot pass via an unused complete raw source',
    () async {
      final rawRsi = _tradingPrices(DateTime(2024, 8, 1), DateTime(2025, 1, 2));
      final base = DongpaPriceData(
        prices: const [('2024-12-31', 99), ('2025-01-02', 100)],
        rsiPrices: rawRsi,
        symbolPrices: const {},
        simCutoff: '2025-01-02',
        weeklyRsiValues: const [
          ('2024-12-07', '2024-12-13', 55),
          ('2024-12-14', '2024-12-20', 56),
        ],
      );
      final expanded = DongpaPriceData(
        prices: const [('2024-12-31', 99), ('2025-01-02', 100)],
        rsiPrices: rawRsi,
        symbolPrices: const {},
        simCutoff: '2025-01-02',
        weeklyRsiValues: const [
          ('2024-12-14', '2024-12-20', 55),
          ('2024-12-21', '2024-12-27', 56),
          ('2024-12-28', '2025-01-02', 57),
        ],
      );
      final fetcher = _Fetcher(expanded);
      final store = _Store();
      final container = ProviderContainer(
        overrides: [
          dongpaV2SettingsProvider.overrideWith(
            (ref) async => DongpaV2Settings.standardDefault,
          ),
          dongpaPriceDataProvider.overrideWith((ref) async => base),
          dongpaMarketDataFetcherProvider.overrideWithValue(fetcher),
          dongpaPriceStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);

      expect(await container.read(dongpaV2PriceDataProvider.future), expanded);
      expect(fetcher.calls, 1);
      expect(store.saved, expanded);
    },
  );

  test(
    'historical cutoff ignores later valid cache rows without refetch',
    () async {
      const cached = DongpaPriceData(
        prices: [
          ('2024-12-31', 99),
          ('2025-01-02', 100),
          ('2025-01-03', 101),
          ('2025-01-06', 102),
        ],
        rsiPrices: [],
        symbolPrices: {},
        simCutoff: '2025-01-02',
        weeklyRsiValues: [
          ('2024-12-14', '2024-12-20', 55),
          ('2024-12-21', '2024-12-27', 56),
          ('2024-12-28', '2025-01-02', 57),
          ('2025-01-04', '2025-01-06', 58),
        ],
      );
      final fetcher = _Fetcher(cached);
      final store = _Store();
      final container = ProviderContainer(
        overrides: [
          dongpaV2SettingsProvider.overrideWith(
            (ref) async => DongpaV2Settings.standardDefault,
          ),
          dongpaPriceDataProvider.overrideWith((ref) async => cached),
          dongpaMarketDataFetcherProvider.overrideWithValue(fetcher),
          dongpaPriceStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);

      expect(
        await container.read(dongpaV2PriceDataProvider.future),
        same(cached),
      );
      expect(fetcher.calls, 0);
      expect(store.saved, isNull);
    },
  );

  test(
    'V2 state rejects malformed market dates instead of dropping rows',
    () async {
      const malformed = DongpaPriceData(
        prices: [('2024-12-31', 99), ('2025-01-02junk', 100)],
        rsiPrices: [],
        symbolPrices: {},
        simCutoff: '2025-01-02',
        weeklyRsiValues: [
          ('2024-12-16', '2024-12-20', 55),
          ('2024-12-23', '2024-12-27', 56),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          dongpaV2SettingsProvider.overrideWith(
            (ref) async => DongpaV2Settings.standardDefault,
          ),
          dongpaV2PriceDataProvider.overrideWith((ref) async => malformed),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(dongpaV2StateProvider.future),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('SOXL[1]'),
          ),
        ),
      );
    },
  );
}

List<(String, double)> _tradingPrices(DateTime start, DateTime end) {
  final result = <(String, double)>[];
  var date = start;
  var close = 100.0;
  while (!date.isAfter(end)) {
    if (DongpaV2Calendar.isTradingDay(date)) {
      result.add((
        '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}',
        close,
      ));
      close += 0.1;
    }
    date = date.add(const Duration(days: 1));
  }
  return result;
}
