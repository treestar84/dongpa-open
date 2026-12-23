import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/config/kis_config.dart';

import 'fixtures/market_fixtures.dart';

void main() {
  group('market realtime client', () {
    test(
      'fake realtime client emits ordered trade ticks for selected symbol',
      () async {
        final client = FixtureMarketRealtimeClient(
          ticksBySymbol: {'SOXL': marketFixtureTicks},
          depthBySymbol: {'SOXL': marketFixtureDepth},
        );

        final events = await client
            .watchSymbol(marketFixtureSymbols.first)
            .take(3)
            .toList();

        expect(events[0], isA<MarketDepthSnapshotEvent>());
        expect(
          events.whereType<MarketTradeTickEvent>().map(
            (event) => event.tick.price,
          ),
          [44.2, 44.1],
        );
        expect(client.subscribedSymbols, ['SOXL']);
      },
    );

    test(
      'switching selected symbol unsubscribes previous realtime stream',
      () async {
        final client = FixtureMarketRealtimeClient(
          ticksBySymbol: {
            'SOXL': marketFixtureTicks,
            'QQQ': [
              marketFixtureTicks.first.copyForSymbol(marketFixtureSymbols[1]),
            ],
          },
          depthBySymbol: {'SOXL': marketFixtureDepth},
        );

        final first = client
            .watchSymbol(marketFixtureSymbols.first)
            .listen((_) {});
        await first.cancel();
        final second = client
            .watchSymbol(marketFixtureSymbols[1])
            .listen((_) {});
        await second.cancel();
        await client.dispose();

        expect(client.subscribedSymbols, ['SOXL', 'QQQ']);
        expect(client.unsubscribedSymbols, ['SOXL', 'QQQ']);
        expect(client.isDisposed, isTrue);
      },
    );

    test('missing hts id reports realtime unavailable', () {
      final readiness = KisRealtimeReadiness.fromConfig(
        const KisConfig(
          environment: 'real',
          appkey: 'app-key',
          appsecret: 'app-secret',
          accountNo: '12345678',
          accountProductCode: '01',
        ),
      );

      expect(readiness.canConnect, isFalse);
      expect(readiness.reason, contains('HTS ID'));
    });
  });
}
