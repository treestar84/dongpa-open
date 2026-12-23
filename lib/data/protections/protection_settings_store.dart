import '../../domain/protections/protection_config.dart';
import '../persistence/json_store.dart';
import '../policy/account_policy_documents.dart';
import '../persistence/paths.dart';

/// [ProtectionSettings]를 broker-scoped JSON 파일 하나에 영속한다. 저장된 값이
/// 없으면 [ProtectionSettings.defaults](전 가드 비활성)를 반환해 신규 기능이
/// 기본 off 상태에서 기존 동작을 바꾸지 않도록 보장한다.
class ProtectionSettingsStore {
  const ProtectionSettingsStore({this.brokerScope, this.documents});

  final AccountPolicyDocuments? documents;

  final String? brokerScope;

  Future<String> _filePath() =>
      AppPaths.protectionSettingsFile(brokerScope: brokerScope);

  Future<ProtectionSettings> load() async {
    if (await documents?.isScoped ?? false) {
      final value = await documents!.read('protections');
      return value == null
          ? ProtectionSettings.defaults
          : ProtectionSettings.fromStoredJson(value);
    }
    return await JsonStore.readParsedStrict(
          await _filePath(),
          ProtectionSettings.fromStoredJson,
        ) ??
        ProtectionSettings.defaults;
  }

  Future<void> save(ProtectionSettings settings) async {
    ProtectionSettings.fromStoredJson(settings.toJson());
    if (await documents?.isScoped ?? false) {
      await documents!.write('protections', settings.toJson());
      return;
    }
    await JsonStore.write(await _filePath(), settings.toJson());
  }
}
