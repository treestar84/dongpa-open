import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/backup/backup_service.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/data/persistence/json_store.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';

import 'support/fake_path_provider.dart';

final now = DateTime.utc(2026, 11, 12, 15);
AllocationPlan plan(String id) => AllocationPlan(
  planId: id,
  asOf: now,
  dialValue: 30,
  sigmaTarget: .06,
  drawdownFactor: 1,
  totalCapital: 10000,
  allocations: const [
    PlannedAllocation(
      strategyId: 'dongpa_soxl',
      targetWeight: .6,
      targetNotional: 6000,
      currentNotional: 10000,
      withinBand: false,
      action: AllocationAction.decrease,
    ),
  ],
  rationale: const ['test'],
  verdict: AllocationVerdict.proposed,
  inputsHash: 'inputs',
);

Future<AllocationPlan> approve(
  BigLoopStore store, {
  String id = 'p1',
  Future<void> Function()? validate,
}) => store.commitDecision(
  plan: plan(id),
  verdict: AllocationVerdict.approved,
  now: now,
  expectedAllocations: defaultAllocations(10000),
  validateContext: validate ?? () async {},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tz.initializeTimeZones);
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('atomic_policy');
    PathProviderPlatform.instance = FakePathProviderPlatform(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'approval commits current, history, allocations and deferred capital together',
    () async {
      await approve(const BigLoopStore());
      const restarted = BigLoopStore();
      expect(
        (await restarted.loadCurrentPlan())!.verdict,
        AllocationVerdict.approved,
      );
      expect(await restarted.loadPlanHistory(), hasLength(1));
      final allocations = await const StrategySettingsStore().loadAllocations(
        totalCapital: 10000,
      );
      expect(allocations.first.maxNotional, 6000);
      final adjustments = await restarted.loadCapitalAdjustments();
      expect(adjustments.single.targetCapital, 6000);
      expect(adjustments.single.effectiveFrom, now);
      expect(
        await const BigLoopStore(brokerScope: 'kiwoom').loadCurrentPlan(),
        isNull,
      );
    },
  );

  test(
    'failed generation write leaves every old value unchanged and retry succeeds',
    () async {
      await const StrategySettingsStore().saveAllocations(
        defaultAllocations(10000),
      );
      final path = await AppPaths.bigloopPolicyFile();
      final before = await File(path).readAsString();
      final failing = BigLoopStore(
        policyWriter: (_, _) async => throw const StorageError('disk full'),
      );
      await expectLater(approve(failing), throwsA(isA<StorageError>()));
      expect(await File(path).readAsString(), before);
      expect(await const BigLoopStore().loadCurrentPlan(), isNull);
      expect(await const BigLoopStore().loadCapitalAdjustments(), isEmpty);
      await approve(const BigLoopStore());
      expect(await const BigLoopStore().loadPlanHistory(), hasLength(1));
    },
  );

  test(
    'readers see the old complete generation while commit is pending',
    () async {
      await const StrategySettingsStore().saveAllocations(
        defaultAllocations(10000),
      );
      final entered = Completer<void>(), release = Completer<void>();
      final writer = BigLoopStore(
        policyWriter: (path, value) async {
          entered.complete();
          await release.future;
          await JsonStore.write(path, value);
        },
      );
      final commit = approve(writer);
      await entered.future;
      expect(await const BigLoopStore().loadCurrentPlan(), isNull);
      expect(
        (await const StrategySettingsStore().loadAllocations(
          totalCapital: 10000,
        )).first.maxNotional,
        10000,
      );
      expect(await const BigLoopStore().loadCapitalAdjustments(), isEmpty);
      release.complete();
      await commit;
      expect(
        (await const StrategySettingsStore().loadAllocations(
          totalCapital: 10000,
        )).first.maxNotional,
        6000,
      );
    },
  );

  test(
    'concurrent approval and old proposed copies commit at most once',
    () async {
      final outcomes = await Future.wait(
        List.generate(
          3,
          (_) => approve(
            const BigLoopStore(),
          ).then<Object>((p) => p, onError: (Object e) => e),
        ),
      );
      expect(outcomes.whereType<AllocationPlan>(), hasLength(1));
      expect(outcomes.whereType<BusinessError>(), hasLength(2));
      expect(await const BigLoopStore().loadPlanHistory(), hasLength(1));
      expect(await const BigLoopStore().loadCapitalAdjustments(), hasLength(1));
      await expectLater(
        approve(const BigLoopStore()),
        throwsA(isA<BusinessError>()),
      );
    },
  );

  test(
    'a manual allocation change invalidates a previously computed approval',
    () async {
      await const StrategySettingsStore().saveAllocations(
        defaultAllocations(8000),
      );
      await expectLater(
        approve(const BigLoopStore()),
        throwsA(isA<BusinessError>()),
      );
      expect(await const BigLoopStore().loadCurrentPlan(), isNull);
      expect(
        (await const StrategySettingsStore().loadAllocations(
          totalCapital: 10000,
        )).first.maxNotional,
        8000,
      );
    },
  );

  test('late HALT or account change causes no writes', () async {
    await expectLater(
      approve(
        const BigLoopStore(),
        validate: () async {
          throw const BusinessError('HALT/account changed');
        },
      ),
      throwsA(isA<BusinessError>()),
    );
    expect(await File(await AppPaths.bigloopPolicyFile()).exists(), isFalse);
    expect(await const BigLoopStore().loadPlanHistory(), isEmpty);
  });

  test(
    'rejection preserves applied capital and cannot later become approval',
    () async {
      await approve(const BigLoopStore());
      await const BigLoopStore().commitDecision(
        plan: plan('p2'),
        verdict: AllocationVerdict.rejected,
        now: now,
        expectedAllocations: const [],
        validateContext: () async {},
      );
      expect((await const BigLoopStore().loadCurrentPlan())!.planId, 'p1');
      expect(await const BigLoopStore().loadCapitalAdjustments(), hasLength(1));
      await expectLater(
        approve(const BigLoopStore(), id: 'p2'),
        throwsA(isA<BusinessError>()),
      );
    },
  );

  test(
    'legacy migration preserves original files and historical capital',
    () async {
      final legacy = File(await AppPaths.bigloopCapitalAdjustmentsFile());
      const old =
          '[{"id":"old","effective_from":"2026-10-01T00:00:00.000Z","target_capital":9000}]';
      await legacy.writeAsString(old);
      await approve(const BigLoopStore());
      expect(await legacy.readAsString(), old);
      expect(
        (await const BigLoopStore().loadCapitalAdjustments()).map((a) => a.id),
        ['old', 'p1-dongpa_soxl'],
      );
    },
  );

  test(
    'corrupt authority blocks all reads and does not fall back after quarantine',
    () async {
      await approve(const BigLoopStore());
      await File(await AppPaths.bigloopPolicyFile()).writeAsString('{bad');
      for (var i = 0; i < 2; i++) {
        await expectLater(
          const BigLoopStore().loadCurrentPlan(),
          throwsA(isA<StorageError>()),
        );
        await expectLater(
          const StrategySettingsStore().loadAllocations(totalCapital: 10000),
          throwsA(isA<StorageError>()),
        );
        await expectLater(
          approve(const BigLoopStore(), id: 'next'),
          throwsA(isA<StorageError>()),
        );
      }
    },
  );

  test(
    'semantically inconsistent policy cannot be restored or loaded',
    () async {
      await approve(const BigLoopStore());
      final path = await AppPaths.bigloopPolicyFile();
      final valid =
          jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
      final missingDecision = {...valid, 'decided_ids': <String>[]};
      expect(
        () => BigLoopStore.validatePolicy(missingDecision),
        throwsFormatException,
      );
      final duplicateAllocations = {
        ...valid,
        'allocations': [
          ...valid['allocations'] as List,
          (valid['allocations'] as List).first,
        ],
      };
      expect(
        () => BigLoopStore.validatePolicy(duplicateAllocations),
        throwsFormatException,
      );
      final service = BackupService(directory: dir);
      await expectLater(
        service.restoreBundle(
          jsonEncode({
            'format': 'dongpa-backup',
            'version': 2,
            'files': {'bigloop_policy.json': jsonEncode(missingDecision)},
          }),
        ),
        throwsFormatException,
      );
      expect(jsonDecode(await File(path).readAsString()), valid);
    },
  );

  test(
    'backup restores a complete generation and refuses legacy partial overwrite',
    () async {
      await approve(const BigLoopStore());
      final service = BackupService(directory: dir);
      final backupFile = File(await service.exportBundle());
      final backup = await backupFile.readAsString();
      addTearDown(() async {
        if (await backupFile.exists()) await backupFile.delete();
      });
      final before = await File(
        await AppPaths.bigloopPolicyFile(),
      ).readAsString();
      await expectLater(
        service.restoreBundle(
          jsonEncode({
            'format': 'dongpa-backup',
            'version': 1,
            'files': {'strategy_allocations.json': '[]'},
          }),
        ),
        throwsA(isA<StorageError>()),
      );
      expect(
        await File(await AppPaths.bigloopPolicyFile()).readAsString(),
        before,
      );
      await const StrategySettingsStore().saveAllocations(
        defaultAllocations(1234),
      );
      await service.restoreBundle(backup);
      expect(
        (await const StrategySettingsStore().loadAllocations(
          totalCapital: 10000,
        )).first.maxNotional,
        6000,
      );
      expect(await File('${dir.path}/HALT').exists(), isTrue);
    },
  );
}
