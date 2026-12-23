import 'dart:io';

import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

class DongpaV2ConfigRepository {
  DongpaV2ConfigRepository({this.brokerScope, this.pathResolver});

  static final Map<String, Future<void>> _writeQueues = {};

  final String? brokerScope;
  final Future<String> Function()? pathResolver;

  Future<String> get filePath async {
    if (pathResolver != null) return pathResolver!();
    return AppPaths.dongpaV2ConfigFile(brokerScope: brokerScope);
  }

  Future<DongpaV2Settings?> load() async {
    return _loadAt(await filePath);
  }

  Future<DongpaV2Settings?> _loadAt(String path) async {
    final existed = await File(path).exists();
    final raw = await JsonStore.read(path);
    if (raw == null) {
      if (existed || await File('$path.corrupt').exists()) {
        throw StateError('V2 설정 파일이 손상되어 격리되었습니다: $path.corrupt');
      }
      return null;
    }
    return DongpaV2Settings.fromJson(raw);
  }

  /// Cash adjustments are append-only. A normal settings save may change the
  /// effective-dated configuration, but cannot silently delete an audit item.
  Future<void> save(DongpaV2Settings settings) async {
    final path = await filePath;
    return _serializeWrite(path, () => _saveAt(path, settings));
  }

  Future<void> _saveAt(String path, DongpaV2Settings settings) async {
    final errors = settings.validate();
    if (errors.isNotEmpty) {
      throw StateError('V2 설정 저장 차단: ${errors.join('; ')}');
    }
    final existing = await _loadAt(path);
    if (existing != null) {
      final existingById = {
        for (final item in existing.adjustments) item.id: item,
      };
      final incomingIds = settings.adjustments.map((item) => item.id).toSet();
      final missing = existing.adjustments
          .where((item) => !incomingIds.contains(item.id))
          .map((item) => item.id)
          .toList();
      if (missing.isNotEmpty) {
        throw StateError('V2 현금 조정 이력은 삭제할 수 없습니다: ${missing.join(', ')}');
      }
      final changed = settings.adjustments
          .where((item) {
            final previous = existingById[item.id];
            return previous != null && !_sameAdjustment(previous, item);
          })
          .map((item) => item.id)
          .toList();
      if (changed.isNotEmpty) {
        throw StateError('V2 현금 조정 이력은 수정할 수 없습니다: ${changed.join(', ')}');
      }
    }
    await JsonStore.write(path, settings.toJson());
  }

  Future<DongpaV2Settings> appendAdjustment(
    DongpaV2CashAdjustment adjustment,
  ) async {
    final path = await filePath;
    return _serializeWrite(path, () async {
      final settings = await _loadAt(path) ?? DongpaV2Settings.standardDefault;
      if (settings.adjustments.any((item) => item.id == adjustment.id)) {
        throw StateError('중복 V2 현금 조정 ID: ${adjustment.id}');
      }
      final updated = DongpaV2Settings(
        startDate: settings.startDate,
        initialCapital: settings.initialCapital,
        periods: settings.periods,
        adjustments: [...settings.adjustments, adjustment],
        sellTargetPolicy: settings.sellTargetPolicy,
        executionPolicy: settings.executionPolicy,
        schemaVersion: settings.schemaVersion,
      );
      await _saveAt(path, updated);
      return updated;
    });
  }

  Future<T> _serializeWrite<T>(String path, Future<T> Function() action) {
    final previous = _writeQueues[path] ?? Future<void>.value();
    final result = previous.then((_) => action());
    _writeQueues[path] = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }
}

bool _sameAdjustment(
  DongpaV2CashAdjustment left,
  DongpaV2CashAdjustment right,
) =>
    left.id == right.id &&
    left.date == right.date &&
    left.type == right.type &&
    left.amount == right.amount &&
    left.createdAt.toUtc() == right.createdAt.toUtc() &&
    left.note == right.note;
