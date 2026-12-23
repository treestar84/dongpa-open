import '../../domain/performance/daily_performance.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// Performance 일별 스냅샷(모듈 F 일부) 저장소. broker-scoped JSON 리스트
/// 하나에 [DailyPerformance]를 날짜 키로 upsert한다 — 계산 엔진(lib/data/dongpa/,
/// lib/domain/)에는 개입하지 않고, 이미 계산된 하루치 결과를 그대로 받아
/// 적재만 한다.
class DailyPerformanceStore {
  const DailyPerformanceStore({this.brokerScope});

  final String? brokerScope;

  // 같은 파일에 대한 upsert(load→save) 경합 방지용 경로별 정적 락. 동시 upsert
  // 시 나중 쓰기가 앞 쓰기를 덮지 않도록 직렬화한다(const 생성자 유지를 위해
  // 인스턴스 필드 대신 정적 맵 사용).
  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String key, Future<T> Function() op) {
    final prev = _writeLocks[key] ?? Future<void>.value();
    final result = prev.then((_) => op());
    _writeLocks[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String> _filePath() =>
      AppPaths.dailyPerformanceFile(brokerScope: brokerScope);

  Future<List<DailyPerformance>> loadAll() async {
    final raw = await JsonStore.readList(await _filePath());
    if (raw == null) return const [];
    final entries = raw
        .whereType<Map<String, dynamic>>()
        .map(DailyPerformance.fromJson)
        .where((entry) => entry.date.isNotEmpty)
        .toList();
    entries.sort((a, b) => a.date.compareTo(b.date));
    return entries;
  }

  /// 가장 최근(날짜 기준) 스냅샷. 저장된 스냅샷이 없으면 null.
  Future<DailyPerformance?> latest() async {
    final all = await loadAll();
    return all.isEmpty ? null : all.last;
  }

  /// [entry.date]와 같은 날짜가 이미 있으면 덮어쓰고, 없으면 추가한다
  /// (같은 날짜 키는 항상 하나만 남는다 — 하루에 여러 번 호출해도 멱등).
  Future<void> upsert(DailyPerformance entry) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final existing = await loadAll();
      final updated = [
        ...existing.where((e) => e.date != entry.date),
        entry,
      ]..sort((a, b) => a.date.compareTo(b.date));
      await _save(updated);
    });
  }

  Future<void> _save(List<DailyPerformance> entries) async {
    await JsonStore.write(
      await _filePath(),
      entries.map((e) => e.toJson()).toList(),
    );
  }
}
