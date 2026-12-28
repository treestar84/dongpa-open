import 'package:flutter/foundation.dart';

import '../../data/backtest/backtest_run_history_store.dart';

/// One lab panel's list and explicit comparison selection. Reads can finish
/// out of order. A mutation supersedes earlier reads and revalidates on disk.
class BacktestHistorySession extends ChangeNotifier {
  BacktestHistorySession(this._store);
  final BacktestRunHistoryStore _store;

  int _revision = 0;
  bool _closed = false;
  bool _loading = false;
  Future<bool>? _pending;
  BacktestHistoryRead _history = BacktestHistoryRead(const []);
  final Set<String> _selection = {};
  String? _notice;

  BacktestHistoryRead get history => _history;
  bool get writing => _pending != null;
  bool get busy => _loading || writing;
  bool get canDelete => !busy && !_history.blocked;
  String? get notice => _notice;
  bool selected(String id) => _selection.contains(id);

  List<BacktestRunHistoryEntry> get selection {
    final rows = _history.where((e) => selected(e.id)).toList();
    rows.sort((a, b) {
      final time = a.executedAt.compareTo(b.executedAt);
      return time == 0 ? a.id.compareTo(b.id) : time;
    });
    return rows;
  }

  void toggle(String id) {
    if (_closed || !_history.any((e) => e.id == id)) return;
    if (!_selection.remove(id)) {
      if (_selection.length >= 3) return;
      _selection.add(id);
    }
    _notice = null;
    notifyListeners();
  }

  void _replace(
    List<BacktestRunHistoryEntry> rows, {
    String? notice,
    String? removed,
  }) {
    final next = rows is BacktestHistoryRead ? rows : BacktestHistoryRead(rows);
    if (removed != null) _selection.remove(removed);
    final before = _selection.length;
    final selectedRows = selection;
    _selection.retainAll({
      for (final chosen in selectedRows)
        if (next.any(chosen.sameRecord)) chosen.id,
    });
    _history = next;
    _notice =
        notice ??
        (before != _selection.length
            ? '목록에서 사라졌거나 내용이 바뀐 기록을 비교 선택에서 뺐습니다.'
            : null);
  }

  Future<BacktestHistoryRead> _read() async {
    try {
      return await _store.load();
    } catch (_) {
      return BacktestHistoryRead(const [], unreadable: true);
    }
  }

  Future<void> reload() async {
    if (_closed || writing) return;
    final ticket = ++_revision;
    _loading = true;
    notifyListeners();
    final rows = await _read();
    if (_closed || ticket != _revision) return;
    _replace(rows);
    _loading = false;
    notifyListeners();
  }

  Future<bool> append(BacktestRunHistoryEntry entry) async {
    // A user may start a new calculation while a delete is still committing.
    final previous = _pending;
    if (previous != null) await previous;
    if (_closed || writing || history.blocked) return false;
    return _mutate(() => _store.append(entry), added: entry.id);
  }

  Future<bool> delete(BacktestRunHistoryEntry entry) async {
    if (_closed || !canDelete || !history.any(entry.sameRecord)) return false;
    return _mutate(
      () => _store.delete(entry.id, expected: entry),
      removed: entry.id,
    );
  }

  Future<bool> _mutate(
    Future<List<BacktestRunHistoryEntry>> Function() operation, {
    String? added,
    String? removed,
  }) async {
    ++_revision;
    _loading = false;
    final pending = Future.sync(operation).then(
      (rows) {
        if (!_closed) _replace(rows, removed: removed);
        return removed == null
            ? rows.any((e) => e.id == added)
            : !rows.any((e) => e.id == removed);
      },
      onError: (Object error) async {
        if (_closed) return false;
        final fresh = await _read();
        if (!_closed) {
          _replace(
            fresh,
            notice: removed == null ? null : '삭제하지 못했습니다. 최신 기록을 확인하세요.',
          );
        }
        return false;
      },
    );
    _pending = pending;
    notifyListeners();
    try {
      return await pending;
    } finally {
      if (identical(_pending, pending)) {
        _pending = null;
        if (!_closed) notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    ++_revision;
    super.dispose();
  }
}
