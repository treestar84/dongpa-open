import 'dart:io';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/data/persistence/json_store.dart';
import 'package:trade_bot/data/auth/app_lock_service.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/data/repositories/security_settings_repository.dart';

import 'support/fake_path_provider.dart';

class _Auth extends AppLockService {
  bool succeeds = false;
  @override
  Future<bool> authenticate({required String reason}) async => succeeds;
}

class _Storage extends Mock implements FlutterSecureStorage {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('security_policy_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(dir);
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  for (final content in ['{broken', '{}', '{"app_lock_enabled":null}']) {
    test(
      'damaged security settings never become unlocked defaults: $content',
      () async {
        await File(
          await AppPaths.securitySettingsFile(),
        ).writeAsString(content);
        await expectLater(
          SecuritySettingsRepository().load(),
          throwsA(anything),
        );
        // A new instance/process must not interpret quarantine as first install.
        await expectLater(
          SecuritySettingsRepository().load(),
          throwsA(anything),
        );
      },
    );
  }

  const locked = SecuritySettings(
    appLockEnabled: true,
    screenProtectionEnabled: true,
  );
  const storage = FlutterSecureStorage();

  test(
    'first install persists defaults and legacy locked policy migrates once',
    () async {
      await JsonStore.write(
        await AppPaths.securitySettingsFile(),
        locked.toJson(),
      );
      expect(
        (await SecuritySettingsRepository().load()).appLockEnabled,
        isTrue,
      );
      expect(await storage.read(key: 'security_policy_v1'), isNotNull);
      await JsonStore.write(
        await AppPaths.securitySettingsFile(),
        SecuritySettings.defaults.toJson(),
      );
      expect(
        (await SecuritySettingsRepository().load()).appLockEnabled,
        isTrue,
      );
      expect(
        (await JsonStore.read(
          await AppPaths.securitySettingsFile(),
        ))!['authority'],
        'secure_storage',
      );
    },
  );

  test(
    'missing migrated secure key remains blocked across repository restarts',
    () async {
      await SecuritySettingsRepository().save(locked);
      await storage.delete(key: 'security_policy_v1');
      for (var i = 0; i < 2; i++) {
        await expectLater(
          SecuritySettingsRepository().load(),
          throwsA(isA<SecuritySettingsRecoveryError>()),
        );
      }
    },
  );

  test(
    'missing JSON cannot disable a policy still in secure storage',
    () async {
      await SecuritySettingsRepository().save(locked);
      await File(await AppPaths.securitySettingsFile()).delete();
      expect(
        (await SecuritySettingsRepository().load()).appLockEnabled,
        isTrue,
      );
      await storage.delete(key: 'security_policy_v1');
      await expectLater(
        SecuritySettingsRepository().load(),
        throwsA(isA<SecuritySettingsRecoveryError>()),
      );
    },
  );

  for (final value in [
    '{bad',
    '{}',
    '{"schema_version":2,"app_lock_enabled":false,"screen_protection_enabled":true}',
  ]) {
    test(
      'invalid secure policy cannot fall back to legacy JSON: $value',
      () async {
        await JsonStore.write(
          await AppPaths.securitySettingsFile(),
          SecuritySettings.defaults.toJson(),
        );
        await storage.write(key: 'security_policy_v1', value: value);
        await expectLater(
          SecuritySettingsRepository().load(),
          throwsA(isA<SecuritySettingsRecoveryError>()),
        );
        expect(await storage.read(key: 'security_policy_v1'), value);
      },
    );
  }

  test('recovery requires explicit auth and protects financial data', () async {
    final file = File('${dir.path}/financial-ledger.json');
    await file.writeAsString('original financial evidence');
    await storage.write(key: 'security_policy_v1', value: '{broken');
    final auth = _Auth();
    final repo = SecuritySettingsRepository();
    expect(await repo.recover(authentication: auth), isFalse);
    expect(await storage.read(key: 'security_policy_v1'), '{broken');
    auth.succeeds = true;
    expect(await repo.recover(authentication: auth), isTrue);
    expect(
      (await SecuritySettingsRepository().load()).toJson(),
      locked.toJson(),
    );
    expect(await file.readAsString(), 'original financial evidence');
  });

  test(
    'secure storage read failure never falls back; failed recovery stays blocked',
    () async {
      final failing = _Storage();
      when(
        () => failing.read(key: any(named: 'key')),
      ).thenThrow(StateError('keystore unavailable'));
      when(
        () => failing.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenThrow(StateError('write failed'));
      final repo = SecuritySettingsRepository(secureStorage: failing);
      await expectLater(repo.load(), throwsStateError);
      await expectLater(
        repo.recover(authentication: _Auth()..succeeds = true),
        throwsStateError,
      );
      // Even if a future read returns null, the failed initialization marker
      // requires authenticated recovery instead of producing unlocked defaults.
      when(
        () => failing.read(key: any(named: 'key')),
      ).thenAnswer((_) async => null);
      await expectLater(
        repo.load(),
        throwsA(isA<SecuritySettingsRecoveryError>()),
      );
    },
  );

  test(
    'concurrent initialization and save cannot lose the locked policy',
    () async {
      await Future.wait([
        SecuritySettingsRepository().load(),
        SecuritySettingsRepository().save(locked),
      ]);
      expect(
        (await SecuritySettingsRepository().load()).appLockEnabled,
        isTrue,
      );
      final json = jsonDecode((await storage.read(key: 'security_policy_v1'))!);
      expect(json['schema_version'], 1);
    },
  );

  test(
    'first installation has defaults but is thereafter recognized as initialized',
    () async {
      expect(
        (await SecuritySettingsRepository().load()).toJson(),
        SecuritySettings.defaults.toJson(),
      );
      await storage.delete(key: 'security_policy_v1');
      await expectLater(
        SecuritySettingsRepository().load(),
        throwsA(isA<SecuritySettingsRecoveryError>()),
      );
    },
  );
}
