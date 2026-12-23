import 'dart:io';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/persistence/json_store.dart';
import 'package:trade_bot/data/repositories/config_repository.dart';
import 'package:trade_bot/domain/config/kis_config.dart';

import 'support/fake_path_provider.dart';

class _FakeSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _FakeSecureStorage storage;
  late Map<String, String> store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('config_repo_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);

    store = {};
    storage = _FakeSecureStorage();
    when(
      () => storage.read(
        key: any(named: 'key'),
        aOptions: any(named: 'aOptions'),
        iOptions: any(named: 'iOptions'),
        lOptions: any(named: 'lOptions'),
        webOptions: any(named: 'webOptions'),
        mOptions: any(named: 'mOptions'),
        wOptions: any(named: 'wOptions'),
      ),
    ).thenAnswer((invocation) async {
      final key = invocation.namedArguments[#key] as String;
      return store[key];
    });
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
        aOptions: any(named: 'aOptions'),
        iOptions: any(named: 'iOptions'),
        lOptions: any(named: 'lOptions'),
        webOptions: any(named: 'webOptions'),
        mOptions: any(named: 'mOptions'),
        wOptions: any(named: 'wOptions'),
      ),
    ).thenAnswer((invocation) async {
      final key = invocation.namedArguments[#key] as String;
      final value = invocation.namedArguments[#value] as String?;
      if (value == null) {
        store.remove(key);
      } else {
        store[key] = value;
      }
    });
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  test(
    'saveKisConfig writes appkey/account/hts to secure storage, not JSON file',
    () async {
      final repo = ConfigRepository(secureStorage: storage);
      const config = KisConfig(
        environment: 'real',
        appkey: 'SECRET_APPKEY',
        appsecret: 'SECRET_APPSECRET',
        accountNo: '12345678',
        accountProductCode: '01',
        htsId: 'my-hts-id',
      );

      await repo.saveKisConfig(config);

      final path = p.join(tempDir.path, 'kis_config.json');
      final json = await JsonStore.read(path);
      expect(json, isNotNull);
      expect(json!.containsKey('appkey'), isFalse);
      expect(json.containsKey('account_no'), isFalse);
      expect(json.containsKey('hts_id'), isFalse);
      expect(json['environment'], 'real');
      expect(json['account_product_code'], '01');

      final secure = jsonDecode(store['kis_profile_v1_${json['profile_id']}']!);
      expect(secure['appsecret'], 'SECRET_APPSECRET');
      expect(secure['account_no'], '12345678');
      expect(store.containsKey('kis_appkey'), isFalse);

      final loaded = await repo.loadKisConfig();
      expect(loaded, isNotNull);
      expect(loaded!.appkey, 'SECRET_APPKEY');
      expect(loaded.accountNo, '12345678');
      expect(loaded.htsId, 'my-hts-id');
      expect(loaded.appsecret, 'SECRET_APPSECRET');
      expect(loaded.environment, 'real');
      expect(loaded.accountProductCode, '01');
    },
  );

  test(
    'loadKisConfig migrates legacy plaintext appkey/account/hts out of the JSON file',
    () async {
      final path = p.join(tempDir.path, 'kis_config.json');
      await JsonStore.write(path, {
        'environment': 'mock',
        'appkey': 'LEGACY_APPKEY',
        'account_no': '87654321',
        'account_product_code': '01',
        'hts_id': 'legacy-hts',
      });
      store['kis_appsecret'] = 'LEGACY_SECRET';

      final repo = ConfigRepository(secureStorage: storage);
      final loaded = await repo.loadKisConfig();

      expect(loaded, isNotNull);
      expect(loaded!.appkey, 'LEGACY_APPKEY');
      expect(loaded.accountNo, '87654321');
      expect(loaded.htsId, 'legacy-hts');
      expect(loaded.appsecret, 'LEGACY_SECRET');

      expect(store.containsKey('kis_appsecret'), isFalse);
      expect(store.values.single, contains('LEGACY_APPKEY'));

      // JSON file no longer holds plaintext sensitive fields.
      final json = await JsonStore.read(path);
      expect(json!.containsKey('appkey'), isFalse);
      expect(json.containsKey('account_no'), isFalse);
      expect(json.containsKey('hts_id'), isFalse);
      expect(json['environment'], 'mock');
    },
  );

  test(
    'restored or modified metadata cannot bind credentials to a different environment',
    () async {
      final repo = ConfigRepository(secureStorage: storage);
      const original = KisConfig(
        environment: 'mock',
        appkey: 'fixture',
        appsecret: 'private',
        accountNo: '12345678',
        accountProductCode: '01',
      );
      await repo.saveKisConfig(original);
      final path = p.join(tempDir.path, 'kis_config.json');
      final public = (await JsonStore.read(path))!;
      await JsonStore.write(path, {...public, 'environment': 'real'});
      expect(await repo.loadKisConfig(), isNull);
      await JsonStore.write(path, public);
      await repo.saveKisConfig(
        const KisConfig(
          environment: 'real',
          appkey: 'fixture',
          appsecret: '',
          accountNo: '12345678',
          accountProductCode: '01',
        ),
      );
      expect((await repo.loadKisConfig())!.isConfigured, isFalse);
    },
  );
  test(
    'a draft can reuse a saved secret only for the exact profile; it does not replace it',
    () async {
      final repo = ConfigRepository(secureStorage: storage);
      const original = KisConfig(
        environment: 'mock',
        appkey: 'fixture',
        appsecret: 'fixture-secret',
        accountNo: '00000001',
        accountProductCode: '01',
      );
      await repo.saveKisConfig(original);
      KisConfig draft(String environment) => KisConfig(
        environment: environment,
        appkey: original.appkey,
        appsecret: '',
        accountNo: original.accountNo,
        accountProductCode: '01',
      );
      expect((await repo.resolveDraft(draft('mock'))).isConfigured, isTrue);
      expect((await repo.resolveDraft(draft('real'))).isConfigured, isFalse);
      expect((await repo.loadKisConfig())?.environment, 'mock');
    },
  );

  test('loadKisConfig returns null when no config file exists', () async {
    final repo = ConfigRepository(secureStorage: storage);
    final loaded = await repo.loadKisConfig();
    expect(loaded, isNull);
  });
}
