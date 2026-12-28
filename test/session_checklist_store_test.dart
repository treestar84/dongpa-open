import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/orders/session_checklist_store.dart';

import 'support/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SessionChecklistStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync(
        'session_checklist_store_test',
      );
      PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('같은 증권사의 두 계좌와 모의·실전 및 이전 무소속 점검을 격리한다', () async {
      const date = '2026-11-16';
      final live = SessionChecklistStore(
        brokerScope: 'kis',
        account: () async => 'live-a',
      );
      final other = SessionChecklistStore(
        brokerScope: 'kis',
        account: () async => 'live-b',
      );
      final mock = SessionChecklistStore(
        brokerScope: 'kis',
        account: () async => 'mock-a',
      );
      await const SessionChecklistStore().setDone(date, 'legacy', true);
      await Future.wait([
        mock.setDone(date, 'balance', true),
        live.setDone(date, 'fills', true),
      ]);
      await const SessionChecklistStore().setDone(date, 'legacy-2', true);
      expect(await mock.loadDone(date), {'balance'});
      expect(await live.loadDone(date), {'fills'});
      expect(await other.loadDone(date), isEmpty);
      expect(await live.loadDone('2026-11-17'), isEmpty);
    });

    test(
      'first legacy write after a scoped record preserves the scoped accounts',
      () async {
        const date = '2026-07-14';
        final scoped = SessionChecklistStore(account: () async => 'scope');
        await scoped.setDone(date, 'scoped-item', true);
        await const SessionChecklistStore().setDone(date, 'legacy-item', true);
        expect(await scoped.loadDone(date), {'scoped-item'});
        expect(await const SessionChecklistStore().loadDone(date), {
          'legacy-item',
        });
      },
    );

    test('저장된 완료 상태가 없으면 loadDone은 빈 집합이다', () async {
      const store = SessionChecklistStore();

      expect(await store.loadDone('2026-07-14'), isEmpty);
    });

    test('setDone(true)로 표시한 항목이 같은 날짜 loadDone에 그대로 남는다', () async {
      const store = SessionChecklistStore();

      await store.setDone('2026-07-14', 'refresh_balance_position', true);
      await store.setDone('2026-07-14', 'data_freshness_check', true);

      final done = await store.loadDone('2026-07-14');
      expect(done, {'refresh_balance_position', 'data_freshness_check'});
    });

    test('setDone(false)는 이미 완료 표시된 항목을 되돌린다', () async {
      const store = SessionChecklistStore();
      await store.setDone('2026-07-14', 'refresh_balance_position', true);

      await store.setDone('2026-07-14', 'refresh_balance_position', false);

      expect(await store.loadDone('2026-07-14'), isEmpty);
    });

    test('날짜가 바뀌면 이전 날짜의 완료 상태는 보이지 않는다(자동 리셋)', () async {
      const store = SessionChecklistStore();
      await store.setDone('2026-07-14', 'refresh_balance_position', true);

      expect(await store.loadDone('2026-07-15'), isEmpty);
    });

    test('새 날짜에 setDone하면 이전 날짜 상태를 대체한다', () async {
      const store = SessionChecklistStore();
      await store.setDone('2026-07-14', 'refresh_balance_position', true);

      await store.setDone('2026-07-15', 'data_freshness_check', true);

      expect(await store.loadDone('2026-07-14'), isEmpty);
      expect(await store.loadDone('2026-07-15'), {'data_freshness_check'});
    });

    test('brokerScope가 다르면 완전히 분리된 파일에 저장된다', () async {
      const kisStore = SessionChecklistStore();
      const kiwoomStore = SessionChecklistStore(brokerScope: 'kiwoom');

      await kisStore.setDone('2026-07-14', 'refresh_balance_position', true);
      await kiwoomStore.setDone('2026-07-14', 'data_freshness_check', true);

      expect(await kisStore.loadDone('2026-07-14'), {
        'refresh_balance_position',
      });
      expect(await kiwoomStore.loadDone('2026-07-14'), {
        'data_freshness_check',
      });
    });

    test('older or invalid days cannot replace a later account row', () async {
      final file = File('${tempDir.path}/check.json');
      final store = SessionChecklistStore(
        pathResolver: () async => file.path,
        account: () async => 'A',
      );
      await store.setDone('2026-07-15', 'new', true);
      final original = await file.readAsBytes();
      await expectLater(
        store.setDone('2026-07-14', 'old', true),
        throwsStateError,
      );
      for (final malformed in ['2026-07-32', '2026-7-20', '20260721']) {
        await expectLater(
          store.setDone(malformed, 'old', true),
          throwsFormatException,
        );
      }
      expect(await file.readAsBytes(), original);
    });

    test(
      'a delayed scope is captured and checked again before writing',
      () async {
        final file = File('${tempDir.path}/check.json');
        final key = Completer<String?>();
        var active = true;
        final store = SessionChecklistStore(
          pathResolver: () async => file.path,
          account: () => key.future,
          isCurrent: (day) => active,
        );
        final pending = store.setDone('2026-07-14', 'delayed', true);
        active = false;
        key.complete('old');
        await expectLater(pending, throwsStateError);
        expect(await file.exists(), isFalse);
      },
    );

    test(
      'malformed documents are quarantined and a retry cannot clear the file',
      () async {
        final file = File('${tempDir.path}/check.json');
        const damaged = '{"accounts":{"B":1';
        await file.writeAsString(damaged);
        final store = SessionChecklistStore(
          pathResolver: () async => file.path,
          account: () async => 'A',
        );
        await expectLater(
          store.loadDone('2026-07-14'),
          throwsA(isA<StorageError>()),
        );
        await expectLater(
          store.setDone('2026-07-14', 'new', true),
          throwsA(isA<StorageError>()),
        );
        expect(await file.exists(), isFalse);
        expect(await File('${file.path}.corrupt').readAsString(), damaged);
        await file.writeAsString('{"accounts":{}}');
        await store.setDone('2026-07-14', 'restored', true);
        expect(await store.loadDone('2026-07-14'), {'restored'});
      },
    );

    test(
      'bad account rows stay intact while unrelated valid accounts remain usable',
      () async {
        final file = File('${tempDir.path}/check.json');
        SessionChecklistStore store(String key) => SessionChecklistStore(
          pathResolver: () async => file.path,
          account: () async => key,
        );
        for (final malformed in [
          null,
          3,
          ['valid', 4],
          [''],
        ]) {
          final row = {'date': '2026-07-14', 'done': malformed};
          final doc = {
            'accounts': {
              'A': row,
              'B': {
                'date': '2026-07-14',
                'done': ['ok'],
                'later': 3,
              },
            },
            'date': '2026-07-13',
            'done': ['legacy'],
            'other': {'version': 2},
          };
          final original = jsonEncode(doc);
          await file.writeAsString(original);
          await expectLater(
            store('A').loadDone('2026-07-14'),
            throwsFormatException,
          );
          await expectLater(
            store('A').setDone('2026-07-14', 'oops', true),
            throwsFormatException,
          );
          expect(await file.readAsString(), original);
          await store('B').setDone('2026-07-14', 'second', true);
          final saved = jsonDecode(await file.readAsString());
          expect(saved['accounts']['A'], row);
          expect(saved['accounts']['B']['later'], 3);
          expect(saved['accounts']['B']['done'], ['ok', 'second']);
          expect(saved['other'], doc['other']);
          expect(saved['done'], doc['done']);
        }
      },
    );

    test(
      'a broken accounts envelope is never replaced by an empty map',
      () async {
        final file = File('${tempDir.path}/check.json');
        final store = SessionChecklistStore(
          pathResolver: () async => file.path,
          account: () async => 'A',
        );
        for (final raw in [
          '{"accounts":null}',
          '{"accounts":[]}',
          '{"accounts":{"A":"x"}}',
        ]) {
          await file.writeAsString(raw);
          await expectLater(
            store.setDone('2026-07-14', 'new', true),
            throwsFormatException,
          );
          expect(await file.readAsString(), raw);
        }
      },
    );

    test('동시에 완료한 서로 다른 항목이 모두 보존된다', () async {
      const store = SessionChecklistStore();

      await Future.wait([
        store.setDone('2026-07-14', 'refresh_balance_position', true),
        store.setDone('2026-07-14', 'data_freshness_check', true),
        store.setDone('2026-07-14', 'order_review', true),
      ]);

      expect(await store.loadDone('2026-07-14'), {
        'refresh_balance_position',
        'data_freshness_check',
        'order_review',
      });
    });
  });
}
