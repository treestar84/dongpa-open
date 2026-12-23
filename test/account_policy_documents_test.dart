import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/data/policy/account_policy_documents.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/data/protections/protection_settings_store.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String> getApplicationDocumentsPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late Directory dir;
  late PathProviderPlatform original;
  AccountPolicyDocuments docs(String id, [String environment = 'live']) =>
      AccountPolicyDocuments(
        database: () async => db,
        scope: () async => OrderAccountScope(
          broker: BrokerId.kis,
          accountId: id * 64,
          environment: environment,
        ),
      );
  setUp(() async {
    sqfliteFfiInit();
    dir = await Directory.systemTemp.createTemp('account-policy');
    original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir.path);
    db = await AppDatabase.open(
      path: '${dir.path}/test.db',
      factory: databaseFactoryFfi,
    );
  });
  tearDown(() async {
    await db.close();
    PathProviderPlatform.instance = original;
    await dir.delete(recursive: true);
  });

  test(
    'new accounts do not inherit legacy budget, mode or protection authority',
    () async {
      const legacy = StrategySettingsStore();
      await legacy.saveAllocations(defaultAllocations(10000));
      await legacy.saveRunStates([
        const StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ]);
      for (final d in [docs('a'), docs('b'), docs('a', 'mock')]) {
        final store = StrategySettingsStore(documents: d);
        expect(
          (await store.loadAllocations(
            totalCapital: 10000,
          )).every((a) => !a.enabled && a.maxNotional == 0),
          isTrue,
        );
        expect(
          (await store.loadRunStates()).every((s) => s.mode == 'preview_only'),
          isTrue,
        );
      }
    },
  );
  test(
    'explicit account policy edits never cross account or environment',
    () async {
      final a = StrategySettingsStore(documents: docs('a'));
      await a.saveAllocations(defaultAllocations(200));
      await a.saveRunStates([
        const StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ]);
      await ProtectionSettingsStore(documents: docs('a')).save(
        ProtectionSettings.defaults.copyWith(maxDrawdownGuardEnabled: true),
      );
      expect(
        (await a.loadAllocations(totalCapital: 1000)).first.maxNotional,
        200,
      );
      expect((await a.loadRunStates()).first.mode, 'operating');
      for (final d in [docs('b'), docs('a', 'mock')]) {
        expect(
          (await StrategySettingsStore(
            documents: d,
          ).loadAllocations(totalCapital: 1000)).first.enabled,
          isFalse,
        );
        expect(
          (await ProtectionSettingsStore(
            documents: d,
          ).load()).maxDrawdownGuardEnabled,
          isFalse,
        );
      }
    },
  );
  test('simulated performance cannot calibrate a live account', () async {
    const legacy = BigLoopStore();
    await legacy.savePerfStats({
      'dongpa_soxl': const StrategyPerformanceStats(
        strategyId: 'dongpa_soxl',
        dailyReturns: [0.9],
        tiltMultiplier: 2,
      ),
    });
    expect(await BigLoopStore(documents: docs('a')).loadPerfStats(), isEmpty);
    expect((await legacy.loadPerfStats()).keys, contains('dongpa_soxl'));
  });

  test(
    'concurrent updates serialize and rollback preserves last policy',
    () async {
      final d = docs('a');
      await Future.wait(
        List.generate(
          20,
          (_) => d.update('bigloop', (p) async {
            p['revision'] = (p['revision'] as int) + 1;
          }, initial: BigLoopStore.emptyPolicy),
        ),
      );
      expect((await d.read('bigloop'))!['revision'], 21);
      await expectLater(
        d.update('bigloop', (p) async {
          p['revision'] = 999;
          throw StateError('injected write failure');
        }, initial: BigLoopStore.emptyPolicy),
        throwsStateError,
      );
      expect((await d.read('bigloop'))!['revision'], 21);
    },
  );
  test(
    'corrupt scoped protections and mode fail repeatedly without legacy fallback',
    () async {
      final d = docs('a');
      await d.write('protections', {});
      await d.write('run_states', {
        'states': [
          {'strategy_id': 'dongpa_soxl', 'mode': 'unknown'},
        ],
      });
      for (var i = 0; i < 2; i++) {
        await expectLater(
          ProtectionSettingsStore(documents: d).load(),
          throwsFormatException,
        );
        await expectLater(
          StrategySettingsStore(documents: d).loadRunStates(),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'concurrent intraday observations retain worst gate and corrupt SQL never resets',
    () async {
      final d = docs('a');
      final store = BigLoopStore(documents: d);
      final now = DateTime(2026, 11, 13);
      await store.observeDrawdown(100, now);
      await Future.wait([
        store.observeDrawdown(75, now),
        store.observeDrawdown(90, now),
      ]);
      expect((await store.loadDrawdownRecord())!.state.level.name, 'critical');
      expect((await store.loadDrawdownRecord())!.state.peakAssets, 100);
      await d.write('drawdown', {});
      await expectLater(store.observeDrawdown(90, now), throwsFormatException);
      expect(await d.read('drawdown'), isEmpty);
    },
  );

  test(
    'backup recovers policy atomically, revokes operating mode and preserves newer limits',
    () async {
      final store = StrategySettingsStore(documents: docs('a'));
      await store.saveAllocations(defaultAllocations(1000));
      await store.saveRunStates([
        const StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ]);
      final backup = await OrderJournalBackup.export(db);
      expect(backup['version'], 13);
      OrderJournalBackup.validate(backup);
      await store.saveAllocations(defaultAllocations(100));
      await OrderJournalBackup.restore(db, backup);
      expect(
        (await store.loadAllocations(totalCapital: 1000)).first.maxNotional,
        100,
      );
      expect(
        (await store.loadRunStates()).every((s) => s.mode == 'preview_only'),
        isTrue,
      );
      await db.delete('account_policy_documents');
      await OrderJournalBackup.restore(db, backup);
      expect(
        (await store.loadAllocations(totalCapital: 1000)).first.maxNotional,
        1000,
      );
      expect((await store.loadRunStates()).first.mode, 'preview_only');
      final damaged = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
      (damaged['accountPolicies'] as List).first['scope'] = 'kis:live:wrong';
      expect(() => OrderJournalBackup.validate(damaged), throwsA(anything));
    },
  );
}
