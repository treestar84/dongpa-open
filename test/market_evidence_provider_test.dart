import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';
import 'package:trade_bot/data/market/official_market_data.dart';
import 'package:trade_bot/domain/bigloop/market_evidence.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_sell_logic.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'package:trade_bot/providers/market_allocation_provider.dart';

class _Daily extends BacktestPriceService {
  final symbols = <String>{};
  @override
  Future<List<(String, double)>> fetchDailyCloses({
    required String symbol,
    required DateTime start,
    required DateTime end,
    bool requireVerifiedUsSeries = false,
  }) async {
    expect(requireVerifiedUsSeries, isTrue);
    symbols.add(symbol);
    final result = <(String, double)>[];
    for (var d = start; d.isBefore(end); d = d.add(const Duration(days: 1))) {
      if (isTradingDay(d, NyseCalendarStore.holidays)) {
        result.add((dateDash(d), 100.0 + d.day));
      }
    }
    return result;
  }
}

class _Official extends OfficialMarketRepository {
  _Official(this.now);
  final DateTime now;
  @override
  Future<OfficialFeedResult> refresh(OfficialMarketFeed feed) async => (
    cached: false,
    notice: null,
    observation: OfficialObservation(
      DateTime.utc(2026, 12, 1),
      22,
      now,
      marketDigest([feed.name]),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tz.initializeTimeZones);
  test(
    'shipped strategy catalog builds fresh evidence and fee changes replace the fingerprint',
    () async {
      final now = DateTime.utc(2026, 12, 2, 14);
      final fee = StateProvider((_) => .001);
      final prices = _Daily();
      final c = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(() => now),
          backtestPriceServiceProvider.overrideWithValue(prices),
          officialMarketRepositoryProvider.overrideWithValue(_Official(now)),
          dongpaConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig.copyWith(
              commissionRate: ref.watch(fee),
            ),
          ),
          dongpaTqqqConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          breakoutConfigProvider.overrideWith(
            (ref) async => BreakoutConfig.defaultConfig,
          ),
        ],
      );
      addTearDown(c.dispose);
      final listen = c.listen(marketEvidenceProvider, (_, _) {});
      addTearDown(listen.close);
      final pack = await c.read(marketEvidenceProvider.future);
      expect(prices.symbols, pack.policy.symbols.toSet());
      expect(
        pack.facts
            .where((f) => f.kind == MarketFactKind.correlation)
            .single
            .values['correlation'],
        closeTo(1, 1e-12),
      );
      expect(
        pack.facts.where((f) => f.kind == MarketFactKind.macro),
        hasLength(2),
      );
      expect(
        pack.facts
            .firstWhere((f) => f.id == 'cost.dongpa')
            .values['commissionPerSide'],
        .001,
      );
      c.read(fee.notifier).state = .002;
      final revised = await c.read(marketEvidenceProvider.future);
      expect(revised.hash, isNot(pack.hash));
      expect(
        revised.facts
            .firstWhere((f) => f.id == 'cost.dongpa')
            .values['roundTripBreakEven'],
        closeTo(1.002 / .998 - 1, 1e-12),
      );
    },
  );
}
