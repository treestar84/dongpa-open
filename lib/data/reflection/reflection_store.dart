import '../../domain/reflection/reflection_models.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// 모듈 G — ReflectionStore 영속화. 시즌 회고 리스트를 broker-scoped JSON
/// 파일에 append-only 성격으로 보관한다(단, 같은 시즌 재계산 시
/// [upsertSeason]으로 멱등 갱신).
///
/// 파일 경로는 다른 store들과 동일하게 `AppPaths.reflectionFile`을 기본으로
/// 쓴다. [pathResolver]는 테스트 주입용으로 유지 — 임시 디렉터리 경로를 직접
/// 주입하거나 `test/support/fake_path_provider.dart`의
/// `FakePathProviderPlatform`으로 `path_provider`를 모킹하면 된다.
class ReflectionStore {
  const ReflectionStore({this.brokerScope, this.pathResolver});

  /// `kis`/null 스코프는 접미사 없는 파일명을 쓴다(다른 store들과 동일 규칙).
  final String? brokerScope;

  /// 저장 파일의 절대경로를 반환하는 resolver. 주입하지 않으면
  /// `AppPaths.reflectionFile`이 앱 문서 디렉터리 아래
  /// `season_reflections(_$brokerScope).json`을 사용한다.
  final Future<String> Function()? pathResolver;

  // 같은 파일에 대한 append/upsert(load→save) 경합 방지용 경로별 정적 락.
  // 동시 저장 시 나중 쓰기가 앞 쓰기를 덮지 않도록 직렬화한다(const 생성자
  // 유지를 위해 인스턴스 필드 대신 정적 맵 사용).
  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String key, Future<T> Function() op) {
    final prev = _writeLocks[key] ?? Future<void>.value();
    final result = prev.then((_) => op());
    _writeLocks[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String> _filePath() => pathResolver != null
      ? pathResolver!()
      : AppPaths.reflectionFile(brokerScope: brokerScope);

  /// 저장된 전체 시즌 회고 리스트를 seasonNo 오름차순으로 반환한다. 파일이
  /// 없으면 빈 리스트.
  Future<List<SeasonReflection>> loadAll() async {
    final raw = await JsonStore.readList(await _filePath());
    if (raw == null) return [];
    final list = raw
        .whereType<Map<String, dynamic>>()
        .map(SeasonReflection.fromJson)
        .toList();
    list.sort((a, b) => a.seasonNo.compareTo(b.seasonNo));
    return list;
  }

  Future<void> _saveAll(List<SeasonReflection> list) async {
    await JsonStore.write(
      await _filePath(),
      list.map((r) => r.toJson()).toList(),
    );
  }

  /// [reflection]을 추가한다. 같은 `seasonNo`가 이미 있으면 무조건 새 항목을
  /// 뒤에 붙인다(append-only) — 멱등 갱신이 필요하면 [upsertSeason]을 쓴다.
  Future<void> append(SeasonReflection reflection) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final list = await loadAll();
      list.add(reflection);
      await _saveAll(list);
    });
  }

  /// `seasonNo`를 키로 멱등 upsert한다 — 같은 시즌 회고를 재계산해 다시
  /// 저장해도 리스트에 중복이 쌓이지 않는다.
  Future<void> upsertSeason(SeasonReflection reflection) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final list = await loadAll();
      final idx = list.indexWhere((r) => r.seasonNo == reflection.seasonNo);
      if (idx >= 0) {
        list[idx] = reflection;
      } else {
        list.add(reflection);
      }
      await _saveAll(list);
    });
  }
}
