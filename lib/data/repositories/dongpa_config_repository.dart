import '../../domain/dongpa/dongpa_config.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// 동파 설정(시드/분할 등)은 계좌(브로커)마다 달라야 한다. [brokerScope]는
/// BrokerId.storageKey이며 기본값(null)은 기존 KIS 파일을 그대로 사용해
/// 리팩터 이전 데이터를 100% 보존한다.
class DongpaConfigRepository {
  const DongpaConfigRepository({this.brokerScope});

  final String? brokerScope;

  Future<DongpaConfig?> load() async {
    final path = await AppPaths.dongpaConfigFile(brokerScope: brokerScope);
    final json = await JsonStore.read(path);
    if (json == null) return null;
    return DongpaConfig.fromJson(json);
  }

  Future<void> save(DongpaConfig config) async {
    final path = await AppPaths.dongpaConfigFile(brokerScope: brokerScope);
    await JsonStore.write(path, config.toJson());
  }
}
