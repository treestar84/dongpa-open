import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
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
