import 'dart:async';
import 'package:trade_bot/data/repositories/broker_selection_store.dart';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';

import 'support/fake_path_provider.dart';

class _StubKisRepository extends KisRepository {
  _StubKisRepository() : super();

  @override
  Future<AccountBalance> getBalance() async => const AccountBalance(
    cashUsd: 1,
    totalEvalUsd: 2,
    unrealizedPnlUsd: 0,
    positions: [],
  );
}

class _DelayedSelection extends BrokerSelectionStore {
  final read = Completer<BrokerId?>();
  final saved = <BrokerId>[];
  bool fail = false;
  @override
  Future<BrokerId?> load() => read.future;
  @override
  Future<void> save(BrokerId broker) async {
    if (fail) throw StateError('fixture');
    saved.add(broker);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('broker_provider_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  test(
    'selectedBrokerProvider defaults to KIS when nothing persisted',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(selectedBrokerProvider), BrokerId.kis);
    },
  );

  test(
    'late startup read cannot override the explicit broker, including a same-default tap',
    () async {
      for (final id in BrokerId.values) {
        final store = _DelayedSelection();
        final c = ProviderContainer(
          overrides: [brokerSelectionStoreProvider.overrideWithValue(store)],
        );
        addTearDown(c.dispose);
        final ready = c.read(confirmedBrokerProvider.future);
        expect(c.read(confirmedBrokerProvider).isLoading, isTrue);
        await c.read(selectedBrokerProvider.notifier).select(id);
        store.read.complete(
          id == BrokerId.kis ? BrokerId.kiwoom : BrokerId.kis,
        );
        await Future<void>.delayed(Duration.zero);
        expect(await ready, id);
        expect(c.read(selectedBrokerProvider), id);
        expect(store.saved, [id]);
        store.fail = true;
        await expectLater(
          c.read(selectedBrokerProvider.notifier).select(BrokerId.kiwoom),
          throwsStateError,
        );
        expect(c.read(selectedBrokerProvider), id);
      }
    },
  );

  test(
    'corrupt selection fails closed until a successful explicit choice',
    () async {
      await File(
        p.join(tempDir.path, 'broker_selection.json'),
      ).writeAsString('{"brokerId":"unknown"}');
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await expectLater(
        c.read(confirmedBrokerProvider.future),
        throwsA(anything),
      );
      await c.read(selectedBrokerProvider.notifier).select(BrokerId.kis);
      expect(await c.read(confirmedBrokerProvider.future), BrokerId.kis);
    },
  );

  test(
    'select() persists the choice and a fresh container restores it',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container
          .read(selectedBrokerProvider.notifier)
          .select(BrokerId.kiwoom);
      expect(container.read(selectedBrokerProvider), BrokerId.kiwoom);

      final path = p.join(tempDir.path, 'broker_selection.json');
      expect(File(path).existsSync(), isTrue);

      final restored = ProviderContainer();
      addTearDown(restored.dispose);
      // 복원은 비동기이므로 저장소를 직접 읽어 완료를 기다린다.
      final saved = await restored.read(brokerSelectionStoreProvider).load();
      expect(saved, BrokerId.kiwoom);
    },
  );

  test(
    'activeBrokerRepositoryProvider resolves through kisRepositoryProvider for KIS',
    () async {
      final repo = _StubKisRepository();
      final container = ProviderContainer(
        overrides: [kisRepositoryProvider.overrideWith((ref) async => repo)],
      );
      addTearDown(container.dispose);

      final resolved = await container.read(
        activeBrokerRepositoryProvider.future,
      );
      expect(resolved, same(repo));
    },
  );

  test(
    'activeBrokerConfigStatusProvider reflects KIS config when selected',
    () async {
      const config = KisConfig(
        environment: 'mock',
        appkey: 'appkey',
        appsecret: 'secret',
        accountNo: '12345678',
        accountProductCode: '01',
      );
      final container = ProviderContainer(
        overrides: [kisConfigProvider.overrideWith((ref) async => config)],
      );
      addTearDown(container.dispose);

      final status = await container.read(
        activeBrokerConfigStatusProvider.future,
      );
      expect(status.brokerId, BrokerId.kis);
      expect(status.isConfigured, isTrue);
      expect(status.environment, 'mock');
      expect(status.accountMask, '****5678');
    },
  );

  test(
    'activeBrokerConfigStatusProvider reports not configured when config missing',
    () async {
      final container = ProviderContainer(
        overrides: [kisConfigProvider.overrideWith((ref) async => null)],
      );
      addTearDown(container.dispose);

      final status = await container.read(
        activeBrokerConfigStatusProvider.future,
      );
      expect(status.isConfigured, isFalse);
      expect(status.environment, isNull);
    },
  );
}
