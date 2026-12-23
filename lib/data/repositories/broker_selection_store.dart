import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/broker/broker_types.dart';
import '../persistence/json_store.dart';

/// 선택된 브로커(증권사) 영속화. AppPaths에 헬퍼를 추가하지 않고
/// 자체적으로 앱 문서 디렉토리 경로를 구성한다.
class BrokerSelectionStore {
  Future<BrokerId?> load() async {
    final path = await _filePath();
    return JsonStore.readParsedStrict(
      path,
      (json) =>
          BrokerIdX.tryParse(json['brokerId'] as String?) ??
          (throw const FormatException('저장된 증권사 식별 오류')),
    );
  }

  Future<void> save(BrokerId brokerId) async {
    final path = await _filePath();
    await JsonStore.write(path, {'brokerId': brokerId.storageKey});
  }

  Future<String> _filePath() async {
    final dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, 'broker_selection.json');
  }
}
