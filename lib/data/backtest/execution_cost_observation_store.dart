import '../../domain/backtest/execution_cost_calibration.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

class ExecutionCostObservationStore {
  const ExecutionCostObservationStore({this.brokerScope});

  static const maxEntries = 200;
  static final Map<String, Future<void>> _writeLocks = {};
  final String? brokerScope;

  Future<String> _filePath() =>
      AppPaths.executionCostObservationsFile(brokerScope: brokerScope);

  Future<T> _serialized<T>(String key, Future<T> Function() operation) {
    final previous = _writeLocks[key] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    _writeLocks[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<List<ExecutionCostObservation>> load() async {
    final raw = await JsonStore.readList(await _filePath());
    if (raw == null) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(_fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);
  }

  /// 같은 체결을 다시 세지 않고, 체결가·기준가 정정은 기존 표본을 대체한다.
  Future<List<ExecutionCostObservation>> record(
    ExecutionCostObservation observation,
  ) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final current = await load();
      final previous = current.where((e) => e.id == observation.id).firstOrNull;
      if (previous != null &&
          (previous.observedAtUtc.isAfter(observation.observedAtUtc) ||
              previous.paperModelFillPrice == observation.paperModelFillPrice &&
                  previous.actualFillPrice == observation.actualFillPrice &&
                  previous.filledQty == observation.filledQty &&
                  previous.side == observation.side &&
                  previous.method == observation.method)) {
        return current;
      }
      final scoped = [
        observation,
        ...current.where(
          (e) =>
              e.brokerScope == observation.brokerScope &&
              e.id != observation.id,
        ),
      ]..sort((a, b) => b.observedAtUtc.compareTo(a.observedAtUtc));
      final capped = [
        ...scoped.take(maxEntries),
        ...current.where((e) => e.brokerScope != observation.brokerScope),
      ];
      await JsonStore.write(path, capped.map(_toJson).toList());
      return capped;
    });
  }
}

Map<String, dynamic> _toJson(ExecutionCostObservation value) => {
  'version': 1,
  'id': value.id,
  'brokerScope': value.brokerScope,
  'orderNo': value.orderNo,
  'symbol': value.symbol,
  'side': value.side,
  'method': value.method,
  'tradeDate': value.tradeDate.toIso8601String(),
  'filledQty': value.filledQty,
  'paperModelFillPrice': value.paperModelFillPrice,
  'actualFillPrice': value.actualFillPrice,
  'adverseCostBps': value.adverseCostBps,
  'observedAtUtc': value.observedAtUtc.toIso8601String(),
};

ExecutionCostObservation _fromJson(Map<String, dynamic> json) =>
    ExecutionCostObservation(
      id: json['id'] as String? ?? '',
      brokerScope: json['brokerScope'] as String? ?? '',
      orderNo: json['orderNo'] as String? ?? '',
      symbol: json['symbol'] as String? ?? '',
      side: json['side'] as String? ?? '',
      method: json['method'] as String? ?? '',
      tradeDate:
          DateTime.tryParse(json['tradeDate'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      filledQty: (json['filledQty'] as num?)?.toInt() ?? 0,
      paperModelFillPrice:
          (json['paperModelFillPrice'] as num?)?.toDouble() ?? 0,
      actualFillPrice: (json['actualFillPrice'] as num?)?.toDouble() ?? 0,
      adverseCostBps: (json['adverseCostBps'] as num?)?.toDouble() ?? 0,
      observedAtUtc:
          DateTime.tryParse(json['observedAtUtc'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
