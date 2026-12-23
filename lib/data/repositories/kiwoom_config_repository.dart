import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/config/kiwoom_config.dart';
import '../persistence/json_store.dart';
import 'broker_credential_profile.dart';
import '../persistence/paths.dart';

const _appkeyKey = 'kiwoom_appkey';
const _secretkeyKey = 'kiwoom_secretkey';
const _accountNoKey = 'kiwoom_account_no';

/// 키움 설정 영속화. appkey/secretkey/계좌번호는 전부 secure storage에
/// 저장하고, environment(mock/real)만 평문 JSON에 남긴다 — KIS
/// ConfigRepository와 동일한 정책이다.
class KiwoomConfigRepository {
  KiwoomConfigRepository({required FlutterSecureStorage secureStorage})
    : _secureStorage = secureStorage;

  final FlutterSecureStorage _secureStorage;

  late final _profiles = BrokerCredentialProfile(_secureStorage, 'kiwoom', [
    _appkeyKey,
    _secretkeyKey,
    _accountNoKey,
  ]);

  Future<KiwoomConfig?> loadKiwoomConfig() =>
      _profiles.serialized(_loadKiwoomConfig);
  Future<KiwoomConfig?> _loadKiwoomConfig() async {
    final path = await AppPaths.kiwoomConfigFile();
    final public = await JsonStore.read(path);
    if (public == null) return null;
    if (public.containsKey('profile_id')) {
      final p = await _profiles.read(public);
      if (p == null) return null;
      return KiwoomConfig(
        environment: p['environment'],
        appkey: p['appkey'],
        secretkey: p['secretkey'],
        accountNo: p['account_no'],
      );
    }
    final legacy = KiwoomConfig(
      environment: public['environment'] as String? ?? 'mock',
      appkey: await _secureStorage.read(key: _appkeyKey) ?? '',
      secretkey: await _secureStorage.read(key: _secretkeyKey) ?? '',
      accountNo: await _secureStorage.read(key: _accountNoKey) ?? '',
    ).normalized;
    if (legacy.isConfigured) await _publish(path, legacy, legacy.secretkey);
    return legacy;
  }

  Future<void> _publish(String path, KiwoomConfig config, String secret) =>
      _profiles.publish(path, {
        'environment': config.environment,
        'appkey': config.appkey,
        'secretkey': secret,
        'account_no': config.accountNo,
      });

  Future<KiwoomConfig> resolveDraft(KiwoomConfig config) =>
      _profiles.serialized(() => _resolveDraft(config));

  Future<KiwoomConfig> _resolveDraft(KiwoomConfig config) async {
    final next = config.normalized;
    final previous = next.secretkey.isEmpty ? await _loadKiwoomConfig() : null;
    final same =
        previous != null &&
        previous.environment == next.environment &&
        previous.appkey == next.appkey &&
        previous.accountNo == next.accountNo;
    return KiwoomConfig(
      environment: next.environment,
      appkey: next.appkey,
      accountNo: next.accountNo,
      secretkey: same ? previous.secretkey : next.secretkey,
    );
  }

  Future<void> saveKiwoomConfig(KiwoomConfig config) =>
      _profiles.serialized(() async {
        final next = await _resolveDraft(config);
        await _publish(await AppPaths.kiwoomConfigFile(), next, next.secretkey);
      });
}
