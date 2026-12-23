import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/persistence/json_store.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('json_store_test');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('JsonStore.read', () {
    test('손상된 JSON 파일은 .corrupt로 백업 이동 후 null을 반환한다', () async {
      final path = '${tempDir.path}/config.json';
      await File(path).writeAsString('{ not valid json');

      final result = await JsonStore.read(path);

      expect(result, isNull);
      expect(File(path).existsSync(), isFalse);
      expect(File('$path.corrupt').existsSync(), isTrue);
      expect(await File('$path.corrupt').readAsString(), '{ not valid json');
    });

    test('파일이 없으면 백업 없이 null을 반환한다', () async {
      final path = '${tempDir.path}/missing.json';
      final result = await JsonStore.read(path);
      expect(result, isNull);
      expect(File('$path.corrupt').existsSync(), isFalse);
    });

    test('정상 JSON은 그대로 파싱해 반환한다', () async {
      final path = '${tempDir.path}/ok.json';
      await File(path).writeAsString('{"a": 1}');
      final result = await JsonStore.read(path);
      expect(result, {'a': 1});
    });

    test('기존 .corrupt가 있어도 새 손상본을 덮어쓰지 않는다', () async {
      final path = '${tempDir.path}/repeated.json';
      await File(path).writeAsString('{ first corrupt');
      expect(await JsonStore.read(path), isNull);

      await File(path).writeAsString('{ second corrupt');
      expect(await JsonStore.read(path), isNull);

      final quarantined = (await tempDir.list().toList())
          .whereType<File>()
          .where((entry) => entry.path.startsWith('$path.corrupt'))
          .toList();
      expect(quarantined, hasLength(2));
      final contents = <String>{};
      for (final file in quarantined) {
        contents.add(await file.readAsString());
      }
      expect(contents, {'{ first corrupt', '{ second corrupt'});
    });

    test('권한 오류(FileSystemException) 등 IO 오류는 손상으로 취급하지 않고 '
        'StorageError를 던진다(격리·조용한 초기화 없음)', () async {
      // 유닉스 계열에서만 chmod로 재현 가능 — 다른 플랫폼(Windows)에서는 스킵.
      if (Platform.isWindows) return;
      final path = '${tempDir.path}/no_read_perm.json';
      final file = File(path);
      await file.writeAsString('{"a": 1}');
      await Process.run('chmod', ['000', path]);
      addTearDown(() => Process.run('chmod', ['644', path]));

      // root로 실행 중이면 chmod가 읽기 차단을 하지 못하므로 그 경우는 스킵.
      if (Process.runSync('id', ['-u']).stdout.toString().trim() == '0') {
        return;
      }

      await expectLater(JsonStore.read(path), throwsA(isA<StorageError>()));
      // IO 오류는 손상 격리 대상이 아니므로 원본 파일이 그대로 남아있어야 한다.
      expect(File('$path.corrupt').existsSync(), isFalse);
    });
  });

  group('JsonStore.readList', () {
    test('손상된 JSON 리스트 파일은 .corrupt로 백업 이동 후 null을 반환한다', () async {
      final path = '${tempDir.path}/list.json';
      await File(path).writeAsString('[1, 2,');

      final result = await JsonStore.readList(path);

      expect(result, isNull);
      expect(File(path).existsSync(), isFalse);
      expect(File('$path.corrupt').existsSync(), isTrue);
    });

    test('정상 JSON 리스트는 그대로 파싱해 반환한다', () async {
      final path = '${tempDir.path}/list_ok.json';
      await File(path).writeAsString('[1, 2, 3]');
      final result = await JsonStore.readList(path);
      expect(result, [1, 2, 3]);
    });
  });

  group('JsonStore 동시성·원자성', () {
    test('같은 경로의 동시 쓰기는 호출 순서대로 모두 완료되고 JSON이 유효하다', () async {
      final path = '${tempDir.path}/concurrent.json';
      final writes = <Future<void>>[];
      for (var i = 0; i < 40; i++) {
        writes.add(
          JsonStore.write(path, {
            'index': i,
            'payload': List.filled(256 + i, 'x').join(),
          }),
        );
      }

      await Future.wait(writes);

      final result = await JsonStore.read(path);
      expect(result?['index'], 39);
      expect(result?['payload'], List.filled(295, 'x').join());
      final leftovers = await tempDir
          .list()
          .where((entry) => entry.path.contains('concurrent.json.tmp.'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('손상 읽기 직후 쓰기는 손상본만 격리하고 새 정상 파일을 보존한다', () async {
      final path = '${tempDir.path}/read_write_race.json';
      await File(path).writeAsString('{ corrupt');

      final read = JsonStore.read(path);
      final write = JsonStore.write(path, {'status': 'healthy'});

      expect(await read, isNull);
      await write;
      expect(await JsonStore.read(path), {'status': 'healthy'});
      expect(await File('$path.corrupt').readAsString(), '{ corrupt');
    });

    test('실패한 쓰기가 같은 경로의 다음 작업을 막지 않는다', () async {
      final path = '${tempDir.path}/recover_after_failure.json';
      await Directory(path).create();

      await expectLater(
        JsonStore.write(path, {'attempt': 1}),
        throwsA(isA<StorageError>()),
      );

      await Directory(path).delete();
      await JsonStore.write(path, {'attempt': 2});
      expect(await JsonStore.read(path), {'attempt': 2});
    });
  });
}
