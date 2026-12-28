import '../../core/trading_date.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// Only the last ET date per account is retained. Legacy top-level data must
/// survive adding scoped accounts, even when both use the same broker file.
class SessionChecklistStore {
  const SessionChecklistStore({
    this.brokerScope,
    this.account,
    this.pathResolver,
    this.isCurrent,
  });

  final Future<String> Function()? pathResolver;
  final Future<String?> Function()? account;
  final String? brokerScope;
  final bool Function(String tradingDate)? isCurrent;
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

  static Future<Map<String, dynamic>> _read(String path) async =>
      await JsonStore.readParsedStrict(path, (json) => json) ?? {};

  void _check(String date) {
    parseDashedTradingDate(date);
    if (isCurrent?.call(date) == false) {
      throw StateError('계좌나 미국 거래일이 바뀌었습니다.');
    }
  }

  /// A bad entry must not erase healthy sibling accounts or become an empty
  /// document on retry. Keep a valid JSON object intact for manual recovery.
  Map<String, dynamic>? _entry(Map<String, dynamic> document, String key) {
    Map<String, dynamic> row;
    if (account == null) {
      if (!document.containsKey('date') && !document.containsKey('done')) {
        return null;
      }
      row = document;
    } else {
      if (!document.containsKey('accounts')) return null;
      final accounts = document['accounts'];
      if (accounts is! Map<String, dynamic>) {
        throw const FormatException('계좌별 점검 목록이 손상되었습니다.');
      }
      if (!accounts.containsKey(key)) return null;
      final entry = accounts[key];
      if (entry is! Map<String, dynamic>) {
        throw const FormatException('점검 기록이 손상되었습니다.');
      }
      row = entry;
    }
    final date = row['date'];
    final ids = row['done'];
    if (date is! String ||
        ids is! List ||
        ids.any((id) => id is! String || id.isEmpty)) {
      throw const FormatException('점검 내역이 손상되었습니다.');
    }
    parseDashedTradingDate(date);
    return row;
  }

  Future<Set<String>> loadDone(String tradingDate) async {
    _check(tradingDate);
    final key = await account?.call() ?? 'unconfigured';
    final row = _entry(await _read(await _filePath()), key);
    _check(tradingDate);
    if (row == null || row['date'] != tradingDate) return const {};
    return Set<String>.from(row['done'] as List);
  }

  Future<void> setDone(String tradingDate, String itemId, bool done) =>
      _update(tradingDate, itemId, done);

  Future<void> markPerformance(
    String tradingDate, {
    required bool Function() stillCurrent,
  }) => _update(
    tradingDate,
    'performance_snapshot',
    true,
    stillCurrent: stillCurrent,
  );

  Future<void> _update(
    String tradingDate,
    String itemId,
    bool done, {
    bool Function()? stillCurrent,
  }) async {
    _check(tradingDate);
    if (itemId.isEmpty) throw ArgumentError.value(itemId, 'itemId');
    final key = await account?.call() ?? 'unconfigured';
    final path = await _filePath();
    return _serialized(path, () async {
      _check(tradingDate);
      final document = await _read(path);
      final current = _entry(document, key);
      if (current != null &&
          (current['date'] as String).compareTo(tradingDate) > 0) {
        throw StateError('더 최근 날짜의 점검 기록이 있습니다.');
      }
      final updated = current?['date'] == tradingDate
          ? Set<String>.from(current!['done'] as List)
          : <String>{};
      if (done) {
        updated.add(itemId);
      } else {
        updated.remove(itemId);
      }
      final entry = {
        ...?current,
        'date': tradingDate,
        'done': updated.toList(),
      };
      if (account == null) {
        document.addAll(entry);
      } else {
        final accounts = document['accounts'] as Map<String, dynamic>? ?? {};
        document['accounts'] = {...accounts, key: entry};
      }
      _check(tradingDate);
      if (stillCurrent?.call() == false) {
        throw StateError('계산 근거가 바뀌었습니다.');
      }
      await JsonStore.write(path, document);
    });
  }
}
