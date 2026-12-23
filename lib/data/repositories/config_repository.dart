import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/config/kis_config.dart';
import '../persistence/json_store.dart';
import 'broker_credential_profile.dart';
import '../persistence/paths.dart';

const _appSecretKey = 'kis_appsecret';
const _appkeyKey = 'kis_appkey';
const _accountNoKey = 'kis_account_no';
const _htsIdKey = 'kis_hts_id';
const _fredApiKey = 'fred_api_key';

class ConfigRepository {
  ConfigRepository({required FlutterSecureStorage secureStorage})
    : _secureStorage = secureStorage;

  final FlutterSecureStorage _secureStorage;

  late final _profiles = BrokerCredentialProfile(_secureStorage, 'kis', [
    _appSecretKey,
    _appkeyKey,
    _accountNoKey,
    _htsIdKey,
  ]);

  Future<KisConfig?> loadKisConfig() => _profiles.serialized(_loadKisConfig);
  Future<KisConfig?> _loadKisConfig() async {
    final path = await AppPaths.kisConfigFile();
    final public = await JsonStore.read(path);
    if (public == null) return null;
    if (public.containsKey('profile_id')) {
      final p = await _profiles.read(public);
      if (p == null) return null;
      return KisConfig(
        environment: p['environment'],
        appkey: p['appkey'],
        appsecret: p['appsecret'],
        accountNo: p['account_no'],
        accountProductCode: p['account_product_code'],
        htsId: p['hts_id'],
      );
    }
    final legacy = KisConfig(
      environment: public['environment'] as String? ?? 'mock',
      appkey:
          public['appkey'] as String? ??
          await _secureStorage.read(key: _appkeyKey) ??
          '',
      appsecret: await _secureStorage.read(key: _appSecretKey) ?? '',
      accountNo:
          public['account_no'] as String? ??
          await _secureStorage.read(key: _accountNoKey) ??
          '',
      accountProductCode: public['account_product_code'] as String? ?? '01',
      htsId:
          public['hts_id'] as String? ??
          await _secureStorage.read(key: _htsIdKey) ??
          '',
    ).normalized;
    if (legacy.isConfigured ||
        public.keys.any(const {'appkey', 'account_no', 'hts_id'}.contains)) {
      await _publish(path, legacy, legacy.appsecret);
    }
    return legacy;
  }

  Future<void> _publish(String path, KisConfig config, String secret) =>
      _profiles.publish(path, {
        'environment': config.environment,
        'appkey': config.appkey,
        'appsecret': secret,
        'account_no': config.accountNo,
        'account_product_code': config.accountProductCode,
        'hts_id': config.htsId,
      });

  Future<KisConfig> resolveDraft(KisConfig config) =>
      _profiles.serialized(() => _resolveDraft(config));

  Future<KisConfig> _resolveDraft(KisConfig config) async {
    final next = config.normalized;
    final previous = next.appsecret.isEmpty ? await _loadKisConfig() : null;
    final same =
        previous != null &&
        previous.environment == next.environment &&
        previous.appkey == next.appkey &&
        previous.accountNo == next.accountNo &&
        previous.accountProductCode == next.accountProductCode;
    return KisConfig(
      environment: next.environment,
      appkey: next.appkey,
      accountNo: next.accountNo,
      accountProductCode: next.accountProductCode,
      htsId: next.htsId,
      appsecret: same ? previous.appsecret : next.appsecret,
    );
  }

  Future<void> saveKisConfig(KisConfig config) =>
      _profiles.serialized(() async {
        final next = await _resolveDraft(config);
        await _publish(await AppPaths.kisConfigFile(), next, next.appsecret);
      });

  Future<String> loadFredApiKey() async {
    return await _secureStorage.read(key: _fredApiKey) ?? '';
  }

  Future<void> saveFredApiKey(String apiKey) async {
    final normalized = apiKey.trim();
    if (normalized.isEmpty) {
      throw const FormatException('저장할 FRED API 키를 입력하세요.');
    }
    await _secureStorage.write(key: _fredApiKey, value: normalized);
  }

  Future<void> deleteFredApiKey() => _secureStorage.delete(key: _fredApiKey);
}
