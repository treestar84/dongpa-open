import '../../domain/dongpa/dongpa_config.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// 동파법 TQQQ(위험 슬리브 다변화, M4) 설정 저장소. `DongpaConfigRepository`와
/// 동일 구조 — V1과 완전히 분리된 파일에 저장한다. [brokerScope]는
/// BrokerId.storageKey이며 계좌별로 분리 저장한다.
class DongpaTqqqConfigRepository {
  const DongpaTqqqConfigRepository({this.brokerScope});

  final String? brokerScope;

  Future<DongpaConfig?> load() async {
    final path = await AppPaths.dongpaTqqqConfigFile(brokerScope: brokerScope);
    final json = await JsonStore.read(path);
    if (json == null) return null;
    return DongpaConfig.fromJson(json);
  }

  Future<void> save(DongpaConfig config) async {
    final path = await AppPaths.dongpaTqqqConfigFile(brokerScope: brokerScope);
    await JsonStore.write(path, config.toJson());
  }
}
