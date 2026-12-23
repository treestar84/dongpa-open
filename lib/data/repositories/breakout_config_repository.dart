import '../../domain/breakout/breakout_config.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// 돌파매매 설정(채널일수/ATR/리스크율 등)은 계좌(브로커)마다 달라야 한다.
/// [DongpaConfigRepository]와 동일한 관례를 따른다 — [brokerScope]는
/// BrokerId.storageKey이며 `kis`/null은 접미사 없는 파일명을 그대로 사용한다.
/// 동파 설정과는 별도 파일(`breakout_config*.json`)이라 서로 간섭하지 않는다.
class BreakoutConfigRepository {
  const BreakoutConfigRepository({this.brokerScope});

  final String? brokerScope;

  Future<BreakoutConfig?> load() async {
    final path = await AppPaths.breakoutConfigFile(brokerScope: brokerScope);
    final json = await JsonStore.read(path);
    if (json == null) return null;
    return BreakoutConfig.fromJson(json);
  }

  Future<void> save(BreakoutConfig config) async {
    final path = await AppPaths.breakoutConfigFile(brokerScope: brokerScope);
    await JsonStore.write(path, config.toJson());
  }
}
