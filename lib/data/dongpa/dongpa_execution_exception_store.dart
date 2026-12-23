/// 동파 집행예외 원장 저장소(ADR-0008). JsonStore + AppPaths 브로커 스코프
/// 패턴을 따르며 append-only다 — 같은 id의 재기록은 no-op(멱등)이고, 삭제는
/// 사용자 착오 기록 정정용 [remove]만 허용한다(UI 확인 다이얼로그 후에만 호출).
library;

import '../../domain/dongpa/dongpa_execution_exception.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// [brokerScope]는 BrokerId.storageKey('kis' | 'kiwoom')다. 기본값(null)/`kis`는
/// 기존(접미사 없는) 파일명을 그대로 사용한다 — strategy_settings_store.dart와
/// 동일 규칙.
class DongpaExecutionExceptionStore {
  const DongpaExecutionExceptionStore({this.brokerScope});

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

  Future<String> _path() =>
      AppPaths.dongpaExecutionExceptionsFile(brokerScope: brokerScope);

  /// 같은 id가 이미 있으면 아무것도 하지 않는다(append 멱등 — 자전가드
  /// 자동 기록·승인 재시도가 중복 레코드를 만들지 않는다).
  Future<void> append(DongpaExecutionException exception) async {
    final path = await _path();
    return _serialized(path, () async {
      final items = await _loadAt(path);
      if (items.any((e) => e.id == exception.id)) return;
      await JsonStore.write(path, [
        for (final e in [...items, exception]) e.toJson(),
      ]);
    });
  }

  Future<List<DongpaExecutionException>> loadAll() async {
    final path = await _path();
    return _loadAt(path);
  }

  /// 사용자 착오 기록 정정 전용. 존재하지 않는 id는 no-op.
  Future<void> remove(String id) async {
    final path = await _path();
    return _serialized(path, () async {
      final items = await _loadAt(path);
      final remaining = items.where((e) => e.id != id).toList();
      if (remaining.length == items.length) return;
      await JsonStore.write(path, [for (final e in remaining) e.toJson()]);
    });
  }

  Future<List<DongpaExecutionException>> _loadAt(String path) async {
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map(
          (m) => DongpaExecutionException.fromJson(m.cast<String, dynamic>()),
        )
        .whereType<DongpaExecutionException>()
        .toList(growable: false);
  }
}
