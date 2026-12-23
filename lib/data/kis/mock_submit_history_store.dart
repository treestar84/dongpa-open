import '../persistence/json_store.dart';
import '../persistence/paths.dart';

class KisMockSubmitHistoryEntry {
  const KisMockSubmitHistoryEntry({
    required this.orderNo,
    required this.sourceDate,
    required this.summary,
    required this.trId,
    required this.environment,
    required this.createdAt,
  });

  final String orderNo;
  final String sourceDate;
  final String summary;
  final String trId;
  final String environment;
  final DateTime createdAt;

  factory KisMockSubmitHistoryEntry.fromJson(Map<String, dynamic> json) {
    return KisMockSubmitHistoryEntry(
      orderNo: json['orderNo'] as String? ?? '',
      sourceDate: json['sourceDate'] as String? ?? '',
      summary: json['summary'] as String? ?? '',
      trId: json['trId'] as String? ?? '',
      environment: json['environment'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() => {
    'orderNo': orderNo,
    'sourceDate': sourceDate,
    'summary': summary,
    'trId': trId,
    'environment': environment,
    'createdAt': createdAt.toIso8601String(),
  };
}

/// KIS의 모의(paper) 주문 request-shaping 기록 전용 저장소 — Paper/KIS
/// Dry-run 패널은 KIS API 형태에 결합된 순수 KIS 전용 기능이라 키움에서는
/// UI 자체가 숨겨진다. [brokerScope]는 향후 다계좌 확장을 위해 남겨두되
/// 기본값(null)은 기존 KIS 파일을 그대로 사용한다.
class KisMockSubmitHistoryStore {
  const KisMockSubmitHistoryStore({this.brokerScope});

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

  Future<List<KisMockSubmitHistoryEntry>> load() async {
    final path = await AppPaths.mockSubmitHistoryFile(brokerScope: brokerScope);
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(KisMockSubmitHistoryEntry.fromJson)
        .where((entry) => entry.orderNo.isNotEmpty)
        .toList();
  }

  Future<List<KisMockSubmitHistoryEntry>> append(
    KisMockSubmitHistoryEntry entry, {
    int limit = 50,
  }) async {
    final path = await AppPaths.mockSubmitHistoryFile(brokerScope: brokerScope);
    return _serialized(path, () async {
      final existing = await load();
      final updated = [entry, ...existing].take(limit).toList();
      await _saveAt(path, updated);
      return updated;
    });
  }

  Future<void> save(List<KisMockSubmitHistoryEntry> entries) async {
    final path = await AppPaths.mockSubmitHistoryFile(brokerScope: brokerScope);
    await _serialized(path, () => _saveAt(path, entries));
  }

  Future<void> _saveAt(
    String path,
    List<KisMockSubmitHistoryEntry> entries,
  ) async {
    await JsonStore.write(
      path,
      entries.map((entry) => entry.toJson()).toList(),
    );
  }
}
