// P3b: 브로커(계좌) 전환 시 운용 데이터가 섞이지 않는지 검증한다.
//
// 요구사항: KIS 스코프(기본값)는 기존(레거시) 파일을 그대로 읽어써야 하고
// (데이터 무손실), 키움 스코프는 별도 파일로 완전히 분리되어야 한다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/kis/mock_submit_history_store.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/data/repositories/dongpa_config_repository.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';

import 'support/fake_path_provider.dart';

DongpaConfig _config({required double initialCapital}) => DongpaConfig(
  startDate: DateTime(2026, 2, 17),
  initialCapital: initialCapital,
  seedSplit: 7,
  safeBuyRate: 0.03,
  safeSellRate: 0.002,
  safeHoldDays: 30,
  aggressiveBuyRate: 0.05,
  aggressiveSellRate: 0.025,
  aggressiveHoldDays: 7,
  renewalPeriod: 10,
  profitCompoundRate: 0.8,
  lossCompoundRate: 0.3,
  commissionRate: 0.0007,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('broker_scoped_storage_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  group('AppPaths broker scoping', () {
    test('kis(기본값)와 null 스코프는 기존 레거시 파일명을 그대로 가리킨다', () async {
      final legacy = p.join(tempDir.path, 'dongpa_config.json');
      expect(await AppPaths.dongpaConfigFile(), legacy);
      expect(await AppPaths.dongpaConfigFile(brokerScope: 'kis'), legacy);
    });

    test('kiwoom 스코프는 접미사가 붙은 별도 파일명을 가리킨다', () async {
      final path = await AppPaths.dongpaConfigFile(brokerScope: 'kiwoom');
      expect(path, p.join(tempDir.path, 'dongpa_config_kiwoom.json'));
    });
  });

  group('DongpaConfigRepository broker scoping', () {
    test('KIS 스코프 폴백 — 리팩터 이전 레거시 파일을 스코프 없이 그대로 읽는다', () async {
      // 마이그레이션 이전 데이터를 흉내: 레거시(비-스코프) 리포지토리로 저장.
      final legacyRepo = DongpaConfigRepository();
      await legacyRepo.save(_config(initialCapital: 13000));

      // 새 KIS 스코프 리포지토리가 동일 파일을 그대로 읽어야 한다(데이터 무손실).
      final kisScopedRepo = DongpaConfigRepository(brokerScope: 'kis');
      final loaded = await kisScopedRepo.load();
      expect(loaded, isNotNull);
      expect(loaded!.initialCapital, 13000);

      // 실제로 동일 파일 경로를 공유하는지 파일 시스템으로도 확인.
      final legacyPath = p.join(tempDir.path, 'dongpa_config.json');
      expect(File(legacyPath).existsSync(), isTrue);
      expect(
        File(p.join(tempDir.path, 'dongpa_config_kis.json')).existsSync(),
        isFalse,
      );
    });

    test('키움 스코프는 KIS 데이터와 완전히 분리된다', () async {
      final kisRepo = DongpaConfigRepository(brokerScope: 'kis');
      await kisRepo.save(_config(initialCapital: 13000));

      final kiwoomRepo = DongpaConfigRepository(brokerScope: 'kiwoom');
      expect(await kiwoomRepo.load(), isNull);

      await kiwoomRepo.save(_config(initialCapital: 5000));

      // 서로 다른 파일로 분리되어 상대 스코프에 영향을 주지 않는다.
      expect((await kisRepo.load())!.initialCapital, 13000);
      expect((await kiwoomRepo.load())!.initialCapital, 5000);
      expect(
        File(p.join(tempDir.path, 'dongpa_config_kiwoom.json')).existsSync(),
        isTrue,
      );
    });
  });

  group('StrategySettingsStore broker scoping', () {
    test('KIS 스코프 폴백 — 기존 실행 상태 파일을 스코프 없이 그대로 읽는다', () async {
      const legacyStore = StrategySettingsStore();
      await legacyStore.saveRunStates(const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ]);

      const kisScoped = StrategySettingsStore(brokerScope: 'kis');
      final loaded = await kisScoped.loadRunStates();
      final dongpa = loaded.firstWhere((s) => s.strategyId == 'dongpa_soxl');
      expect(dongpa.mode, 'operating');
    });

    test('키움 스코프의 실행 상태는 KIS와 분리되어 기본값에서 시작한다', () async {
      const kisScoped = StrategySettingsStore(brokerScope: 'kis');
      await kisScoped.saveRunStates(const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ]);

      const kiwoomScoped = StrategySettingsStore(brokerScope: 'kiwoom');
      final loaded = await kiwoomScoped.loadRunStates();
      final dongpa = loaded.firstWhere((s) => s.strategyId == 'dongpa_soxl');
      // 키움 스코프는 아직 저장한 적이 없으므로 기본값(preview_only)이어야
      // 하고, KIS 쪽의 'operating' 상태가 새어 들어오면 안 된다.
      expect(dongpa.mode, 'preview_only');

      // KIS 쪽은 영향받지 않아야 한다.
      final kisLoaded = await kisScoped.loadRunStates();
      expect(
        kisLoaded.firstWhere((s) => s.strategyId == 'dongpa_soxl').mode,
        'operating',
      );
    });
  });

  group('KisMockSubmitHistoryStore', () {
    test('기본(스코프 없음)은 기존 레거시 파일을 그대로 사용한다', () async {
      const store = KisMockSubmitHistoryStore();
      await store.append(
        KisMockSubmitHistoryEntry(
          orderNo: 'PAPER-001',
          sourceDate: '2026-05-15',
          summary: 'BUY SOXL',
          trId: 'VTTT1002U',
          environment: 'mock',
          createdAt: DateTime(2026, 5, 15),
        ),
      );
      final legacyPath = p.join(tempDir.path, 'mock_submit_history.json');
      expect(File(legacyPath).existsSync(), isTrue);

      final loaded = await store.load();
      expect(loaded, hasLength(1));
      expect(loaded.first.orderNo, 'PAPER-001');
    });

    test('동시 append는 모든 모의주문 기록을 보존한다', () async {
      const store = KisMockSubmitHistoryStore();

      await Future.wait([
        for (var i = 0; i < 10; i++)
          store.append(
            KisMockSubmitHistoryEntry(
              orderNo: 'PAPER-$i',
              sourceDate: '2026-05-15',
              summary: 'BUY SOXL',
              trId: 'VTTT1002U',
              environment: 'mock',
              createdAt: DateTime(2026, 5, 15, 10, i),
            ),
          ),
      ]);

      expect((await store.load()).map((entry) => entry.orderNo).toSet(), {
        for (var i = 0; i < 10; i++) 'PAPER-$i',
      });
    });
  });
}
