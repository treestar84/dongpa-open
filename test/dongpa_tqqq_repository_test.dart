import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/repositories/dongpa_tqqq_repository.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';

import 'support/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync(
      'dongpa_tqqq_repository_test',
    );
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('파일이 없으면 null을 반환한다', () async {
    const repo = DongpaTqqqConfigRepository();
    expect(await repo.load(), isNull);
  });

  test('저장 후 로드는 값을 그대로 보존한다', () async {
    const repo = DongpaTqqqConfigRepository();
    final config = DongpaConfig.defaultConfig.copyWith(
      initialCapital: 5000,
      seedSplit: 3,
    );
    await repo.save(config);

    final loaded = await repo.load();
    expect(loaded?.initialCapital, 5000);
    expect(loaded?.seedSplit, 3);
  });

  test('브로커 스코프가 다르면 별도 파일에 저장된다(V1 설정과도 분리)', () async {
    const kisRepo = DongpaTqqqConfigRepository(brokerScope: 'kis');
    const kiwoomRepo = DongpaTqqqConfigRepository(brokerScope: 'kiwoom');

    await kisRepo.save(
      DongpaConfig.defaultConfig.copyWith(initialCapital: 1000),
    );
    await kiwoomRepo.save(
      DongpaConfig.defaultConfig.copyWith(initialCapital: 2000),
    );

    expect((await kisRepo.load())?.initialCapital, 1000);
    expect((await kiwoomRepo.load())?.initialCapital, 2000);
  });
}
