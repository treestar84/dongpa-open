import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/persistence/json_store.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('json_store_envelope');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('JsonStore envelope', () {
    test('writeEnvelopedList는 schemaVersion envelope로 저장한다', () async {
      final path = '${tempDir.path}/items.json';
      await JsonStore.writeEnvelopedList(path, ['a', 'b']);

      final raw =
          jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
      expect(raw['schemaVersion'], JsonStore.envelopeSchemaVersion);
      expect(raw['items'], ['a', 'b']);
    });

    test('readEnvelopedList 라운드트립', () async {
      final path = '${tempDir.path}/items.json';
      await JsonStore.writeEnvelopedList(path, [
        {'k': 1},
        {'k': 2},
      ]);

      final items = await JsonStore.readEnvelopedList(path);
      expect(items, hasLength(2));
      expect((items![0] as Map<String, dynamic>)['k'], 1);
    });

    test('envelope 이전 raw 리스트 레거시 파일을 그대로 수용한다', () async {
      final path = '${tempDir.path}/legacy.json';
      await File(path).writeAsString('["x", "y"]');

      final items = await JsonStore.readEnvelopedList(path);
      expect(items, ['x', 'y']);
      // 레거시 파일은 격리되지 않는다.
      expect(File('$path.corrupt').existsSync(), isFalse);
    });

    test('파일 없으면 null', () async {
      expect(
        await JsonStore.readEnvelopedList('${tempDir.path}/missing.json'),
        isNull,
      );
    });

    test('손상 JSON은 격리 후 null', () async {
      final path = '${tempDir.path}/bad.json';
      await File(path).writeAsString('{ nope');

      expect(await JsonStore.readEnvelopedList(path), isNull);
      expect(File(path).existsSync(), isFalse);
      expect(File('$path.corrupt').existsSync(), isTrue);
    });

    test('envelope 계약 위반(items 없는 객체)은 격리 후 null', () async {
      final path = '${tempDir.path}/contract.json';
      await File(path).writeAsString('{"schemaVersion": 1, "data": []}');

      expect(await JsonStore.readEnvelopedList(path), isNull);
      expect(File(path).existsSync(), isFalse);
      expect(File('$path.corrupt').existsSync(), isTrue);
    });
  });
}
