import '../../core/trading_date.dart';
import '../../core/date_format.dart';
import '../../domain/orders/session_timeline.dart';
import '../../domain/performance/daily_performance.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// Broker-scoped simulation results. A failed read must never become an empty
/// series. Decode rows for calculations, but retain the original JSON maps to
/// preserve unrelated dates and metadata added by other versions.
class DailyPerformanceStore {
  const DailyPerformanceStore({this.brokerScope, this.pathResolver});

  final String? brokerScope;
  final Future<String> Function()? pathResolver;

  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String path, Future<T> Function() op) {
    final previous = _writeLocks[path] ?? Future<void>.value();
    final result = previous.then((_) => op());
    final tail = result.then<void>((_) {}, onError: (_, _) {});
    _writeLocks[path] = tail;
    tail.whenComplete(() {
      if (identical(_writeLocks[path], tail)) _writeLocks.remove(path);
    });
    return result;
  }

  Future<String> _filePath() =>
      pathResolver?.call() ??
      AppPaths.dailyPerformanceFile(brokerScope: brokerScope);

  static void _validateBasis(DailyPerformance entry) {
    final date = parseDashedTradingDate(entry.date);
    if (entry.priceDate == null && entry.phase == null) return;
    final expected = switch (entry.phase) {
      PerformancePhase.beforeClose => adjacentSessionDay(date, previous: true),
      PerformancePhase.afterClose => date,
      null => null,
    };
    if (sessionDay(date) != SessionDay.trading ||
        expected == null ||
        entry.priceDate != dateDash(expected)) {
      throw const FormatException('성과 기록의 가격 근거를 확인하세요.');
    }
  }

  static Future<List<Map<String, dynamic>>> _readRows(String path) async {
    final raw = await JsonStore.readListStrict(path) ?? [];
    final rows = <Map<String, dynamic>>[];
    for (final row in raw) {
      if (row is! Map<String, dynamic> ||
          row['holdingQty'] is! int ||
          const [
            'totalAssets',
            'cashBalance',
            'realizedPnlToDate',
            'unrealizedPnl',
            'drawdownRate',
          ].any((key) => row[key] is! num || !(row[key] as num).isFinite)) {
        throw const FormatException('저장한 성과 기록을 복구해야 합니다.');
      }
      _validateBasis(DailyPerformance.fromJson(row));
      rows.add(row);
    }
    return rows;
  }

  Future<List<DailyPerformance>> loadAll() async {
    final rows = await _readRows(await _filePath());
    return rows.map(DailyPerformance.fromJson).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  Future<DailyPerformance?> latest() async {
    final all = await loadAll();
    return all.isEmpty ? null : all.last;
  }

  /// Keep the original API for precomputed history imports. It cannot
  /// downgrade a same-day row carrying a more recent closing basis.
  Future<void> upsert(DailyPerformance entry) async {
    await _put(entry);
  }

  /// null means that a stronger record already exists or the caller lost its
  /// scope before commit. Neither result can complete an account checklist.
  Future<DailyPerformance?> recordSession(
    DailyPerformance entry, {
    required bool Function() stillCurrent,
  }) async {
    if (entry.priceDate == null ||
        entry.phase == null ||
        sessionDay(parseDashedTradingDate(entry.date)) != SessionDay.trading) {
      throw const FormatException('거래일과 가격 근거가 필요합니다.');
    }
    return _put(entry, stillCurrent: stillCurrent);
  }

  Future<DailyPerformance?> _put(
    DailyPerformance entry, {
    bool Function()? stillCurrent,
  }) async {
    _validateBasis(entry);
    if (!entry.hasValidFigures) {
      throw const FormatException('성과 기록의 수치를 확인하세요.');
    }
    final path = await _filePath();
    return _serialized(path, () async {
      if (stillCurrent?.call() == false) return null;
      final rows = await _readRows(path);
      final sameDay = <String, dynamic>{};
      var peak = entry.totalAssets;
      for (final row in rows) {
        final existing = DailyPerformance.fromJson(row);
        if (existing.date == entry.date) {
          if ((existing.phase?.index ?? -1) > (entry.phase?.index ?? -1)) {
            return null;
          }
          sameDay.addAll(row);
        } else if (stillCurrent != null &&
            existing.date.compareTo(entry.date) < 0 &&
            existing.hasValidFigures &&
            existing.totalAssets > peak &&
            sessionDay(parseDashedTradingDate(existing.date)) ==
                SessionDay.trading) {
          peak = existing.totalAssets;
        }
      }
      final saved = stillCurrent == null
          ? entry
          : entry.copyWith(drawdownRate: (entry.totalAssets - peak) / peak);
      final updated = <Map<String, dynamic>>[
        for (final row in rows)
          if (row['date'] != entry.date) row,
        {...sameDay, ...saved.toJson()},
      ]..sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
      if (stillCurrent?.call() == false) return null;
      await JsonStore.write(path, updated);
      return saved;
    });
  }
}
