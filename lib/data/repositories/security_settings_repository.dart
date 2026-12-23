import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/error.dart';
import '../../domain/config/security_settings.dart';
import '../auth/app_lock_service.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

class SecuritySettingsRepository {
  SecuritySettingsRepository({FlutterSecureStorage? secureStorage})
    : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _secureStorage;
  static const _policyKey = 'security_policy_v1';
  static final Map<String, Future<void>> _queues = {};

  Future<T> _serialized<T>(Future<T> Function(String) action) async {
    final path = await AppPaths.securitySettingsFile();
    final result = (_queues[path] ?? Future<void>.value()).then(
      (_) => action(path),
    );
    final tail = result.then<void>((_) {}, onError: (_, _) {});
    _queues[path] = tail;
    tail.whenComplete(() {
      if (identical(_queues[path], tail)) _queues.remove(path);
    });
    return result;
  }

  Future<SecuritySettings> load() => _serialized((path) async {
    // Plugin failures propagate; unreadable secure storage never authorizes a
    // fallback to a possibly older JSON policy.
    final value = await _secureStorage.read(key: _policyKey);
    if (value != null) {
      late SecuritySettings settings;
      try {
        final json = jsonDecode(value) as Map<String, dynamic>;
        if (json['schema_version'] != 1) throw const FormatException();
        settings = SecuritySettings.fromJson(json);
      } catch (_) {
        throw const SecuritySettingsRecoveryError();
      }
      await _writeMigrationMarker(path);
      return settings;
    }
    late SecuritySettings settings;
    try {
      settings =
          await JsonStore.readParsedStrict(path, SecuritySettings.fromJson) ??
          SecuritySettings.defaults;
    } on StorageError {
      throw const SecuritySettingsRecoveryError();
    }
    await _persist(path, settings);
    return settings;
  });

  Future<void> save(SecuritySettings settings) =>
      _serialized((path) => _persist(path, settings));

  /// Recovery never disables protection or changes financial/strategy data.
  Future<bool> recover({required AppLockService authentication}) async {
    if (!await authentication.authenticate(
      reason: '보안 설정 복구를 위해 기기 인증이 필요합니다',
    )) {
      return false;
    }
    await save(
      const SecuritySettings(
        appLockEnabled: true,
        screenProtectionEnabled: true,
      ),
    );
    return true;
  }

  Future<void> _writeMigrationMarker(String path) => JsonStore.write(path, {
    'schema_version': 1,
    'authority': 'secure_storage',
  });

  Future<void> _persist(String path, SecuritySettings settings) async {
    // Persist the marker first. A crash/lost key cannot turn an initialized
    // policy into a fresh installation with app lock disabled.
    await _writeMigrationMarker(path);
    await _secureStorage.write(
      key: _policyKey,
      value: jsonEncode({'schema_version': 1, ...settings.toJson()}),
    );
  }
}
