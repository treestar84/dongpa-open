// ADR-0008: 집행예외 저장소 — append 멱등, remove 정정, brokerScope 분리,
// 손상 레코드 fail-closed 제외를 고정한다(broker_scoped_storage_test.dart 패턴).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/dongpa/dongpa_execution_exception_store.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/domain/dongpa/dongpa_execution_exception.dart';

import 'support/fake_path_provider.dart';

DongpaExecutionException _buySkipped(DateTime date) => DongpaExecutionException(
  id: DongpaExecutionException.buySkippedId('dongpa_soxl', date),
  type: DongpaExecutionExceptionType.buySkipped,
  date: date,
  reason: 'self_trade_guard',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync(
      'dongpa_execution_exception_store_test',
    );
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  group('AppPaths', () {
    test('kis(기본값)/null 스코프는 레거시 파일명, kiwoom은 접미사 분리', () async {
      final legacy = p.join(tempDir.path, 'dongpa_execution_exceptions.json');
      expect(await AppPaths.dongpaExecutionExceptionsFile(), legacy);
      expect(
        await AppPaths.dongpaExecutionExceptionsFile(brokerScope: 'kis'),
        legacy,
      );
      expect(
        await AppPaths.dongpaExecutionExceptionsFile(brokerScope: 'kiwoom'),
        p.join(tempDir.path, 'dongpa_execution_exceptions_kiwoom.json'),
      );
    });
  });

  group('append', () {
    test('기록 후 loadAll로 복원된다', () async {
      const store = DongpaExecutionExceptionStore();
      await store.append(_buySkipped(DateTime(2026, 8, 4)));

      final loaded = await store.loadAll();
      expect(loaded, hasLength(1));
      expect(loaded.single.id, 'buyskip-dongpa_soxl-2026-08-04');
      expect(loaded.single.type, DongpaExecutionExceptionType.buySkipped);
      expect(loaded.single.date, DateTime(2026, 8, 4));
    });

    test('같은 id 재기록은 no-op(멱등) — 첫 기록이 보존된다', () async {
      const store = DongpaExecutionExceptionStore();
      final original = _buySkipped(DateTime(2026, 8, 4));
      await store.append(original);
      await store.append(
        DongpaExecutionException(
          id: original.id,
          type: DongpaExecutionExceptionType.buySkipped,
          date: DateTime(2026, 8, 4),
          reason: 'manual', // 다른 reason으로 덮어쓰기 시도
        ),
      );

      final loaded = await store.loadAll();
      expect(loaded, hasLength(1));
      expect(loaded.single.reason, 'self_trade_guard');
    });

    test('동시 append도 전 기록을 보존한다', () async {
      const store = DongpaExecutionExceptionStore();
      await Future.wait([
        for (var i = 1; i <= 8; i++)
          store.append(_buySkipped(DateTime(2026, 8, i))),
      ]);
      final loaded = await store.loadAll();
      expect(loaded.map((e) => e.date.day).toSet(), {
        for (var i = 1; i <= 8; i++) i,
      });
    });
  });

  group('remove', () {
    test('해당 id만 제거하고 나머지는 보존한다', () async {
      const store = DongpaExecutionExceptionStore();
      final a = _buySkipped(DateTime(2026, 8, 3));
      final b = _buySkipped(DateTime(2026, 8, 4));
      await store.append(a);
      await store.append(b);

      await store.remove(a.id);

      final loaded = await store.loadAll();
      expect(loaded, hasLength(1));
      expect(loaded.single.id, b.id);
    });

    test('존재하지 않는 id는 no-op', () async {
      const store = DongpaExecutionExceptionStore();
      await store.append(_buySkipped(DateTime(2026, 8, 4)));
      await store.remove('no-such-id');
      expect(await store.loadAll(), hasLength(1));
    });
  });

  group('brokerScope 분리', () {
    test('kis 스코프는 레거시 파일을 그대로 읽고 kiwoom과 섞이지 않는다', () async {
      const legacyStore = DongpaExecutionExceptionStore();
      await legacyStore.append(_buySkipped(DateTime(2026, 8, 4)));

      // kis 스코프 = 동일(레거시) 파일.
      const kisStore = DongpaExecutionExceptionStore(brokerScope: 'kis');
      expect(await kisStore.loadAll(), hasLength(1));

      // kiwoom 스코프는 빈 상태에서 시작하고 별도 파일에 저장된다.
      const kiwoomStore = DongpaExecutionExceptionStore(brokerScope: 'kiwoom');
      expect(await kiwoomStore.loadAll(), isEmpty);

      await kiwoomStore.append(_buySkipped(DateTime(2026, 8, 5)));
      expect(await kiwoomStore.loadAll(), hasLength(1));
      expect(await kisStore.loadAll(), hasLength(1));
      expect(
        File(
          p.join(tempDir.path, 'dongpa_execution_exceptions_kiwoom.json'),
        ).existsSync(),
        isTrue,
      );
    });
  });

  group('손상 데이터 fail-closed', () {
    test('손상 레코드는 제외되고 정상 레코드만 로드된다', () async {
      final path = p.join(tempDir.path, 'dongpa_execution_exceptions.json');
      File(path).writeAsStringSync(
        jsonEncode([
          {'id': 'ok', 'type': 'buySkipped', 'date': '2026-08-04', 'reason': 'manual'},
          {'id': 'bad-type', 'type': 'unknown', 'date': '2026-08-04'},
          {'id': 'bad-date', 'type': 'buySkipped', 'date': 'garbage'},
          'not-a-map',
        ]),
      );
      const store = DongpaExecutionExceptionStore();
      final loaded = await store.loadAll();
      expect(loaded.map((e) => e.id).toList(), ['ok']);
    });
  });
}
