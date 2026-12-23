// 세션 체크리스트(모듈 F) 완료 상태 저장소.
//
// 거래일(yyyy-MM-dd)별로 완료된 항목 id 집합만 보관한다 — 저장된 날짜가
// 조회 날짜와 다르면 그 날짜의 완료 상태는 없는 것으로 취급해 자동으로
// 다음 거래일로 리셋된다(별도 정리 작업 불필요).

import '../persistence/json_store.dart';
import '../persistence/paths.dart';

class SessionChecklistStore {
  const SessionChecklistStore({
    this.brokerScope,
    this.account,
    this.pathResolver,
  });

  final Future<String> Function()? pathResolver;

  final Future<String?> Function()? account;

  final String? brokerScope;
  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String path, Future<T> Function() operation) {
    final previous = _writeLocks[path] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>((_) {}, onError: (_, _) {});
    _writeLocks[path] = tail;
    tail.whenComplete(() {
      if (identical(_writeLocks[path], tail)) _writeLocks.remove(path);
    });
    return result;
  }

  Future<String> _filePath() =>
      pathResolver?.call() ??
      AppPaths.sessionChecklistFile(brokerScope: brokerScope);

  /// [tradingDate](yyyy-MM-dd)에 완료 표시된 항목 id 집합. 저장된 날짜가
  /// 다르면(또는 파일이 없으면) 빈 집합 — 새 거래일은 항상 미완료로 시작한다.
  Future<Set<String>> loadDone(String tradingDate) async {
    final document = await JsonStore.read(await _filePath());
    final key = await account?.call() ?? 'unconfigured';
    final raw = account == null
        ? document
        : (document?['accounts'] as Map?)?[key] as Map?;
    if (raw == null) return const {};
    if (raw['date'] != tradingDate) return const {};
    final ids =
        (raw['done'] as List<dynamic>?)?.whereType<String>() ??
        const <String>[];
    return ids.toSet();
  }

  /// [tradingDate]의 [itemId] 완료 여부를 [done]으로 갱신한다. 저장된 날짜가
  /// [tradingDate]와 다르면 이전 상태를 버리고 새로 시작한다.
  Future<void> setDone(String tradingDate, String itemId, bool done) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final document = await JsonStore.read(path) ?? {};
      final accounts = Map<String, dynamic>.from(
        document['accounts'] as Map? ?? {},
      );
      final key = await account?.call() ?? 'unconfigured';
      final current = account == null ? document : accounts[key] as Map?;
      final updated = current?['date'] == tradingDate
          ? Set<String>.from(current!['done'] as List)
          : <String>{};
      if (done) {
        updated.add(itemId);
      } else {
        updated.remove(itemId);
      }
      final entry = {'date': tradingDate, 'done': updated.toList()};
      accounts[key] = entry;
      await JsonStore.write(
        path,
        account == null
            ? {...document, ...entry}
            : {...document, 'accounts': accounts},
      );
    });
  }
}
