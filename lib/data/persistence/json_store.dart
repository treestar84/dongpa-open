import 'dart:convert';
import 'dart:io';

import '../../core/error.dart';
import '../../core/logger.dart';

class JsonStore {
  JsonStore._();

  /// 같은 파일에 대한 읽기·쓰기·삭제·손상 격리를 호출 순서대로 처리한다.
  ///
  /// 쓰기 자체는 rename으로 원자적이지만, 이전 구현의 고정 `.tmp` 파일은
  /// 동시 쓰기에서 서로 덮어쓰거나 먼저 rename되어 후속 쓰기가 실패할 수
  /// 있었다. 읽기에서 손상을 감지한 직후 새 쓰기가 끼어들면 새 정상 파일을
  /// `.corrupt`로 옮기는 경합도 가능했다. 경로별 큐는 서로 다른 파일의 IO는
  /// 병렬로 유지하면서 같은 파일에서만 이 두 경합을 막는다.
  static final Map<String, Future<void>> _pathQueues = {};
  static int _fileSequence = 0;

  static Future<T> _serialized<T>(String path, Future<T> Function() operation) {
    final key = File(path).absolute.path;
    final previous = _pathQueues[key] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>((_) {}, onError: (_, _) {});
    _pathQueues[key] = tail;
    tail.whenComplete(() {
      if (identical(_pathQueues[key], tail)) {
        _pathQueues.remove(key);
      }
    });
    return result;
  }

  static String _uniqueSuffix() =>
      '$pid.${DateTime.now().microsecondsSinceEpoch}.${_fileSequence++}';

  /// JSON 파일 읽기. 파일 없으면 null 반환. 파일이 손상(파싱/형식 오류)됐으면
  /// 원본을 `<파일명>.corrupt`로 백업 이동하고 null을 반환한다(자가치유) —
  /// 손상 데이터는 백업에 보존되지만, 소비자는 하드 에러 없이 "데이터 없음"
  /// 상태로 계속 진행할 수 있다. 권한/디스크 등 IO 오류는 손상이 아니므로
  /// 격리하지 않고 [StorageError]로 던진다(조용한 데이터 초기화 방지).
  static Future<Map<String, dynamic>?> read(String path) =>
      _serialized(path, () => _read(path));

  /// JSON 객체의 파싱과 도메인 변환을 같은 파일 잠금 안에서 수행한다. JSON은
  /// 문법상 정상이지만 [parser]가 거부하는 구조/값인 경우도 손상본으로 격리해,
  /// 판독과 격리 사이에 새 정상 쓰기가 끼어드는 경합을 막는다.
  static Future<T?> readParsed<T>(
    String path,
    T Function(Map<String, dynamic> json) parser,
  ) => _serialized(path, () => _readParsed(path, parser));

  /// Security/authority data must distinguish first install from corruption.
  /// Quarantine remains durable evidence on subsequent reads and restarts.
  static Future<T?> readParsedStrict<T>(
    String path,
    T Function(Map<String, dynamic> json) parser,
  ) => _serialized(path, () => _readParsed(path, parser, strict: true));

  static Future<Map<String, dynamic>?> _read(String path) async {
    late final File file;
    late final String content;
    try {
      file = File(path);
      if (!await file.exists()) return null;
      content = await file.readAsString();
    } on FileSystemException catch (e) {
      throw StorageError('파일 읽기 실패: $path ($e)');
    }
    try {
      return jsonDecode(content) as Map<String, dynamic>;
    } catch (e) {
      appLogger.e('JsonStore.read 손상 파일 감지, 격리 후 null 반환: $path', error: e);
      await _quarantine(path);
      return null;
    }
  }

  static Future<T?> _readParsed<T>(
    String path,
    T Function(Map<String, dynamic> json) parser, {
    bool strict = false,
  }) async {
    late final String content;
    try {
      final file = File(path);
      if (!await file.exists()) {
        if (strict && await file.parent.exists()) {
          await for (final entry in file.parent.list()) {
            if (entry.path == '$path.corrupt' ||
                entry.path.startsWith('$path.corrupt.')) {
              throw const StorageError('손상된 설정의 복구 확인이 필요합니다.');
            }
          }
        }
        return null;
      }
      content = await file.readAsString();
    } on FileSystemException catch (e) {
      throw StorageError('파일 읽기 실패: $path ($e)');
    }
    try {
      final json = jsonDecode(content) as Map<String, dynamic>;
      return parser(json);
    } catch (e) {
      appLogger.e(
        'JsonStore.readParsed 손상 파일 감지, 격리 후 null 반환: $path',
        error: e,
      );
      await _quarantine(path);
      if (strict) throw const StorageError('손상된 설정의 복구 확인이 필요합니다.');
      return null;
    }
  }

  /// JSON 파일 읽기 (List). 파일 없으면 null 반환. 손상/IO 오류 처리는 [read]와 동일.
  static Future<List<dynamic>?> readList(String path) =>
      _serialized(path, () => _readList(path));

  static Future<List<dynamic>?> readListStrict(String path) =>
      _serialized(path, () => _readList(path, strict: true));

  static Future<List<dynamic>?> _readList(
    String path, {
    bool strict = false,
  }) async {
    late final File file;
    late final String content;
    try {
      file = File(path);
      if (!await file.exists()) {
        if (strict && await file.parent.exists()) {
          await for (final entry in file.parent.list()) {
            if (entry.path == '$path.corrupt' ||
                entry.path.startsWith('$path.corrupt.')) {
              throw const StorageError('손상된 원장의 복구 확인이 필요합니다.');
            }
          }
        }
        return null;
      }
      content = await file.readAsString();
    } on FileSystemException catch (e) {
      throw StorageError('파일 읽기 실패: $path ($e)');
    }
    try {
      return jsonDecode(content) as List<dynamic>;
    } catch (e) {
      if (strict) {
        // Parser exceptions can contain both the file path and row content.
        appLogger.e('JsonStore.readListStrict 목록 손상 감지, 격리 후 읽기 중지');
      } else {
        appLogger.e(
          'JsonStore.readList 손상 파일 감지, 격리 후 null 반환: $path',
          error: e,
        );
      }
      await _quarantine(path);
      if (strict) throw const StorageError('손상된 원장의 복구 확인이 필요합니다.');
      return null;
    }
  }

  /// 손상된 파일을 `<path>.corrupt`로 이동한다. 기존 손상본이 있으면 고유
  /// 접미사를 붙여 덮어쓰지 않는다. 이동 자체가 실패해도(권한 등) 호출자에게는
  /// 이미 null이 반환되므로 조용히 무시한다.
  static Future<void> _quarantine(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        var quarantinePath = '$path.corrupt';
        if (await File(quarantinePath).exists()) {
          quarantinePath = '$quarantinePath.${_uniqueSuffix()}';
        }
        await file.rename(quarantinePath);
      }
    } catch (_) {}
  }

  /// 원자적 쓰기: tmp 파일에 쓴 뒤 rename
  static Future<void> write(
    String path,
    Object data, {
    bool sensitive = false,
  }) => _serialized(path, () => _write(path, data, sensitive: sensitive));

  static Future<void> _write(
    String path,
    Object data, {
    required bool sensitive,
  }) async {
    final tmp = '$path.tmp.${_uniqueSuffix()}';
    try {
      final content = const JsonEncoder.withIndent('  ').convert(data);
      await File(tmp).writeAsString(content, flush: true);
      await File(tmp).rename(path);
    } catch (e) {
      if (sensitive) {
        appLogger.e('JsonStore.write 기록 저장 실패');
      } else {
        appLogger.e('JsonStore.write 실패: $path', error: e);
      }
      // tmp 파일 정리 시도
      try {
        await File(tmp).delete();
      } catch (_) {}
      if (sensitive) throw const StorageError('기록 저장 실패');
      throw StorageError('파일 쓰기 실패: $path ($e)');
    }
  }

  /// 리스트 페이로드를 `{schemaVersion, items}` envelope로 감싸 원자적으로
  /// 쓴다. envelope는 미래 스키마 마이그레이션 훅이다 — 버전 분기 로직은
  /// 실제 마이그레이션이 생길 때 소비자가 추가한다.
  static const int envelopeSchemaVersion = 1;

  static Future<void> writeEnvelopedList(String path, List<Object?> items) =>
      write(path, {'schemaVersion': envelopeSchemaVersion, 'items': items});

  /// [writeEnvelopedList]로 쓴 파일을 읽는다. envelope 이전(raw 리스트)
  /// 레거시 파일도 그대로 수용한다 — 형식 전환 시 데이터 손실이 없다.
  /// 파일 없음은 null, 손상은 [read]와 동일하게 격리 후 null.
  static Future<List<dynamic>?> readEnvelopedList(String path) =>
      _serialized(path, () async {
        final decoded = await _readAny(path);
        if (decoded == null) return null;
        if (decoded is List) return decoded;
        if (decoded is Map<String, dynamic>) {
          final items = decoded['items'];
          if (items is List) return items;
        }
        // JSON 문법은 정상이지만 envelope 계약 위반 — 손상으로 격리한다.
        appLogger.e('JsonStore.readEnvelopedList envelope 계약 위반, 격리: $path');
        await _quarantine(path);
        return null;
      });

  static Future<Object?> _readAny(String path) async {
    late final String content;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      content = await file.readAsString();
    } on FileSystemException catch (e) {
      throw StorageError('파일 읽기 실패: $path ($e)');
    }
    try {
      return jsonDecode(content);
    } catch (e) {
      appLogger.e(
        'JsonStore.readEnvelopedList 손상 파일 감지, 격리 후 null 반환: $path',
        error: e,
      );
      await _quarantine(path);
      return null;
    }
  }

  /// 파일 삭제
  static Future<void> delete(String path) =>
      _serialized(path, () => _delete(path));

  static Future<void> _delete(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      throw StorageError('파일 삭제 실패: $path ($e)');
    }
  }
}
