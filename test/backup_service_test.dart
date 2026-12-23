import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/backup/backup_service.dart';

void main() {
  late Directory sourceDir;
  late Directory targetDir;

  setUp(() {
    sourceDir = Directory.systemTemp.createTempSync('backup_service_source');
    targetDir = Directory.systemTemp.createTempSync('backup_service_target');
  });

  tearDown(() {
    sourceDir.deleteSync(recursive: true);
    targetDir.deleteSync(recursive: true);
  });

  void writeSource(String fileName, Object content) {
    File(
      p.join(sourceDir.path, fileName),
    ).writeAsStringSync(jsonEncode(content));
  }

  test('복원 미리보기는 계좌 파일과 HALT를 쓰지 않고 실패 목록은 재열람된다', () async {
    writeSource('regime_policy.json', {'stage': 2});
    final exported = await BackupService(directory: sourceDir).exportBundle();
    final parsed =
        jsonDecode(await File(exported).readAsString()) as Map<String, dynamic>;
    (parsed['files'] as Map)['kis_config.json'] = '{';
    final bundle = jsonEncode(parsed);
    final service = BackupService(directory: targetDir);
    final preview = await service.preview(bundle);
    expect(preview.changed, ['regime_policy.json']);
    expect(preview.invalid, ['kis_config.json']);
    expect(preview.createdAt, isNotNull);
    expect(targetDir.listSync(), isEmpty);
    await service.restoreBundle(bundle);
    expect(
      (await BackupService(
        directory: targetDir,
      ).lastRestoreSummary())?['failed'],
      ['kis_config.json'],
    );
  });

  test('exportBundle은 화이트리스트 중 존재하는 파일만 담는다', () async {
    writeSource('kis_config.json', {
      'environment': 'mock',
      'appkey': 'fixture-key',
      'account_no': '12345678',
      'appsecret': 'fixture-secret',
      'profile_id': 'private-reference',
    });
    writeSource('regime_policy.json', {'stage': 2});
    // 화이트리스트에 없는 재생성 가능 캐시는 포함되지 않아야 한다.
    File(
      p.join(sourceDir.path, 'dongpa_db.json'),
    ).writeAsStringSync(jsonEncode({'prices': []}));

    final service = BackupService(directory: sourceDir);
    final path = await service.exportBundle();

    final bundle =
        jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    expect(bundle['format'], 'dongpa-backup');
    expect(bundle['version'], 2);
    expect(bundle['created_at'], isNotNull);

    final files = bundle['files'] as Map<String, dynamic>;
    expect(files.containsKey('kis_config.json'), isTrue);
    expect(files.containsKey('regime_policy.json'), isTrue);
    expect(files.containsKey('dongpa_db.json'), isFalse);
    expect(jsonDecode(files['kis_config.json'] as String), {
      'environment': 'mock',
    });
  });

  test('같은 시각에 연속 내보내도 서로 다른 백업 파일을 만든다', () async {
    writeSource('kis_config.json', {'environment': 'mock'});
    final service = BackupService(directory: sourceDir);

    final first = await service.exportBundle();
    final second = await service.exportBundle();

    expect(first, isNot(second));
    expect(File(first).existsSync(), isTrue);
    expect(File(second).existsSync(), isTrue);
  });

  test('내보내기 대상 내부 JSON이 손상됐으면 백업 생성을 거부한다', () async {
    File(
      p.join(sourceDir.path, 'kis_config.json'),
    ).writeAsStringSync('{broken');
    final service = BackupService(directory: sourceDir);

    await expectLater(service.exportBundle(), throwsA(isA<StorageError>()));
  });

  test('restoreBundle 라운드트립: 내보내기 -> 빈 디렉토리에 복원 -> 내용 동일', () async {
    writeSource('kis_config.json', {'environment': 'real'});
    writeSource('dongpa_config.json', {'initialCapital': 25000});
    writeSource('dongpa_v2_config.json', {'schema_version': 2});
    writeSource('dongpa_v2_config_kiwoom.json', {'schema_version': 2});
    writeSource('tracked_orders.json', [
      {'orderNo': '1'},
    ]);

    final exportService = BackupService(directory: sourceDir);
    final path = await exportService.exportBundle();
    final content = await File(path).readAsString();

    final importService = BackupService(directory: targetDir);
    final result = await importService.restoreBundle(content);

    expect(result.restoredCount, 5);
    expect(result.ignoredCount, 0);
    expect(result.failedCount, 0);
    expect(
      result.restoredFiles,
      containsAll([
        'kis_config.json',
        'dongpa_config.json',
        'dongpa_v2_config.json',
        'dongpa_v2_config_kiwoom.json',
        'tracked_orders.json',
      ]),
    );

    for (final fileName in [
      'kis_config.json',
      'dongpa_config.json',
      'dongpa_v2_config.json',
      'dongpa_v2_config_kiwoom.json',
      'tracked_orders.json',
    ]) {
      final sourceContent = await File(
        p.join(sourceDir.path, fileName),
      ).readAsString();
      final targetContent = await File(
        p.join(targetDir.path, fileName),
      ).readAsString();
      if (fileName == 'kis_config.json') {
        expect(jsonDecode(targetContent), {
          'environment': 'real',
          'profile_id': null,
        });
      } else {
        expect(jsonDecode(targetContent), jsonDecode(sourceContent));
      }
    }
  });

  test('restoreBundle은 화이트리스트 외 키를 무시하고 보고한다', () async {
    final bundle = jsonEncode({
      'format': 'dongpa-backup',
      'version': 1,
      'created_at': DateTime.now().toIso8601String(),
      'files': {
        'kis_config.json': jsonEncode({'environment': 'mock'}),
        'dongpa_db.json': jsonEncode({'prices': []}),
        'some_unknown_file.json': jsonEncode({'x': 1}),
      },
    });

    final service = BackupService(directory: targetDir);
    final result = await service.restoreBundle(bundle);

    expect(result.restoredFiles, ['kis_config.json']);
    expect(
      result.ignoredKeys,
      containsAll(['dongpa_db.json', 'some_unknown_file.json']),
    );
    expect(result.failedCount, 0);
    expect(
      File(p.join(targetDir.path, 'dongpa_db.json')).existsSync(),
      isFalse,
    );
  });

  test('restoreBundle은 format이 다르면 거부한다', () async {
    final bundle = jsonEncode({
      'format': 'some-other-format',
      'version': 1,
      'files': <String, String>{},
    });
    final service = BackupService(directory: targetDir);
    expect(() => service.restoreBundle(bundle), throwsA(isA<StorageError>()));
  });

  test('restoreBundle은 version이 다르면 거부한다', () async {
    final bundle = jsonEncode({
      'format': 'dongpa-backup',
      'version': 99,
      'files': <String, String>{},
    });
    final service = BackupService(directory: targetDir);
    expect(() => service.restoreBundle(bundle), throwsA(isA<StorageError>()));
  });

  test('restoreBundle은 손상된 JSON을 거부한다', () async {
    final service = BackupService(directory: targetDir);
    expect(
      () => service.restoreBundle('{not valid json'),
      throwsA(isA<StorageError>()),
    );
  });

  test('내부 파일 JSON이 손상됐으면 기존 파일을 보존하고 실패로 보고한다', () async {
    writeSource('kis_config.json', {'environment': 'existing'});
    final existing = File(p.join(targetDir.path, 'kis_config.json'));
    existing.writeAsStringSync(jsonEncode({'environment': 'existing'}));
    final bundle = jsonEncode({
      'format': 'dongpa-backup',
      'version': 1,
      'files': {
        'kis_config.json': '{broken',
        'regime_policy.json': jsonEncode({'stage': 1}),
      },
    });

    final result = await BackupService(
      directory: targetDir,
    ).restoreBundle(bundle);

    expect(result.failedFiles, ['kis_config.json']);
    expect(result.restoredFiles, ['regime_policy.json']);
    expect(jsonDecode(await existing.readAsString()), {
      'environment': 'existing',
    });
    expect(
      Directory(
        targetDir.path,
      ).listSync().where((entry) => entry.path.contains('.tmp.')),
      isEmpty,
    );
  });

  test('restoreBundle은 개별 파일 쓰기 실패를 보고하고 나머지는 계속 복원한다', () async {
    // 대상 경로 자리에 쓰기 불가능한 디렉토리를 만들어 파일 쓰기(rename)를 실패시킨다.
    Directory(
      p.join(targetDir.path, 'kis_config.json'),
    ).createSync(recursive: true);

    final bundle = jsonEncode({
      'format': 'dongpa-backup',
      'version': 1,
      'files': {
        'kis_config.json': jsonEncode({'environment': 'mock'}),
        'regime_policy.json': jsonEncode({'stage': 1}),
      },
    });

    final service = BackupService(directory: targetDir);
    final result = await service.restoreBundle(bundle);

    expect(result.failedFiles, ['kis_config.json']);
    expect(result.restoredFiles, ['regime_policy.json']);
  });
}
