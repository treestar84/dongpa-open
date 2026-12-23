import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/backtest/execution_cost_observation_store.dart';
import 'package:trade_bot/domain/backtest/execution_cost_calibration.dart';
import 'support/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'restored legacy, mock and other-account fills cannot complete live samples; a correction replaces the same fill',
    () async {
      final original = PathProviderPlatform.instance;
      final dir = await Directory.systemTemp.createTemp('cost-scope-');
      PathProviderPlatform.instance = FakePathProviderPlatform(dir);
      addTearDown(() async {
        PathProviderPlatform.instance = original;
        await dir.delete(recursive: true);
      });
      const scope = 'kis:live:a',
          store = ExecutionCostObservationStore(brokerScope: 'kis');
      final now = DateTime.utc(2026, 11, 30, 23);
      ExecutionCostObservation sample(
        String key,
        String side,
        int i, [
        double bps = 10,
      ]) => ExecutionCostObservation(
        id: '$key:$side:$i',
        brokerScope: key,
        orderNo: '$i',
        symbol: 'SOXL',
        side: side,
        method: 'MOC',
        tradeDate: now,
        filledQty: 1,
        paperModelFillPrice: 100,
        actualFillPrice: side == 'sell' ? 100 - bps / 100 : 100 + bps / 100,
        adverseCostBps: bps,
        observedAtUtc: now,
      );
      for (var i = 0; i < 10; i++) {
        await store.record(sample(scope, 'buy', i));
        if (i < 9) await store.record(sample(scope, 'sell', i));
      }
      for (final other in ['kis', 'kis:mock:a', 'kis:live:b']) {
        await store.record(sample(other, 'sell', 9, 200));
      }
      Future<ExecutionCostRecommendation?> recommend() async =>
          recommendExecutionCost(
            observations: await store.load(),
            brokerScope: scope,
            symbol: 'SOXL',
            nowUtc: now,
          );
      expect(await recommend(), isNull);
      await store.record(sample(scope, 'sell', 9));
      for (var i = 0; i < 4; i++) {
        await store.record(sample(scope, 'sell', i, 31));
      }
      final result = await recommend();
      expect(result?.sellSamples, 10);
      expect(result?.recommendedPerSideBps, 31);
      expect(await store.load(), hasLength(23));
    },
  );
}
