import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/data/policy/account_policy_documents.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';

import 'support/fake_path_provider.dart';
import 'support/review_history.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'retained history follows account, environment, failed resolution and explicit deconfiguration',
    () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('review-scopes-');
      final original = PathProviderPlatform.instance;
      addTearDown(() async {
        PathProviderPlatform.instance = original;
        await dir.delete(recursive: true);
      });
      PathProviderPlatform.instance = FakePathProviderPlatform(dir);
      final db = await AppDatabase.open(
        path: '${dir.path}/test.db',
        factory: databaseFactoryFfi,
      );
      addTearDown(db.close);
      OrderAccountScope scope(String id, String env) => OrderAccountScope(
        broker: BrokerId.kis,
        accountId: id * 64,
        environment: env,
      );
      final mock = scope('a', 'mock'),
          live = scope('a', 'live'),
          other = scope('b', 'live');
      for (final (index, key) in [null, mock, live, other].indexed) {
        final store = BigLoopStore(
          brokerScope: 'kis',
          documents: AccountPolicyDocuments(
            scope: () async => key,
            database: () async => db,
          ),
        );
        await store.appendPlanHistory(reviewPlan(index));
      }
      OrderAccountScope? active = mock;
      var failing = false;
      final c = ProviderContainer(
        overrides: [
          orderDatabaseOpenerProvider.overrideWithValue(() async => db),
          confirmedBrokerProvider.overrideWith((ref) async => BrokerId.kis),
          orderAccountScopeProvider.overrideWith((ref) async {
            if (failing) throw StateError('scope error');
            return active;
          }),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(bigloopPlanHistoryProvider, (_, _) {});
      addTearDown(sub.close);
      Future<String> read() async =>
          (await c.read(bigloopPlanHistoryProvider.future)).single.planId;
      expect(await read(), reviewPlan(1).planId);
      for (final (key, id) in [(live, 2), (other, 3), (mock, 1)]) {
        active = key;
        c.invalidate(orderAccountScopeProvider);
        expect(c.read(bigloopPlanHistoryProvider).isLoading, isTrue);
        expect(await read(), reviewPlan(id).planId);
      }
      failing = true;
      c.invalidate(orderAccountScopeProvider);
      await expectLater(read(), throwsStateError);
      failing = false;
      active = other;
      c.invalidate(orderAccountScopeProvider);
      expect(await read(), reviewPlan(3).planId);
      active = scope('c', 'live');
      c.invalidate(orderAccountScopeProvider);
      expect(
        await c.read(bigloopPlanHistoryProvider.future),
        isEmpty,
        reason: 'An account with no policy must not inherit broker history',
      );
      active = null;
      c.invalidate(orderAccountScopeProvider);
      expect(await read(), reviewPlan(0).planId);
    },
  );
}
