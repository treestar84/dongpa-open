import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/operations/operation_audit_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/providers/dongpa_close_provider.dart';

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Database db;
  late OperationAuditStore store;
  late OrderAccountScope scope;
  Future<void> open() async {
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('operation-audit-');
    await open();
    scope = const OrderAccountScope(
      broker: BrokerId.kis,
      accountId: 'opaque-a',
      environment: 'live',
    );
    store = OperationAuditStore(
      database: () async => db,
      scope: () async => scope,
      limit: 5,
    );
  });
  tearDown(() async {
    if (db.isOpen) await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'durable restart, account isolation, bounded retention and summary privacy',
    () async {
      for (var i = 0; i < 8; i++) {
        await store.record(
          runId: newAuditRunId(),
          stage: OperationStage.costs,
          event: OperationEvent.succeeded,
          count: i,
        );
      }
      await db.close();
      await open();
      expect((await store.recent()).map((e) => e['row_count']), [
        7,
        6,
        5,
        4,
        3,
      ]);
      expect(await store.exportSummary(), isNot(contains('opaque-a')));
      scope = const OrderAccountScope(
        broker: BrokerId.kiwoom,
        accountId: 'opaque-b',
        environment: 'live',
      );
      expect(await store.recent(), isEmpty);
    },
  );
  test(
    'network exceptions are classified without storing raw message or secret',
    () async {
      await expectLater(
        auditedOperation(store, OperationStage.costs, () async {
          throw const NetworkError('Bearer secret-token account=12345678');
        }),
        throwsA(isA<NetworkError>()),
      );
      final rows = await store.recent();
      expect(rows.map((r) => r['event']), ['failed', 'started']);
      expect(rows.first['failure'], 'network');
      expect(rows.first['run_id'], rows.last['run_id']);
      final summary = await store.exportSummary();
      expect(summary, isNot(contains('secret-token')));
      expect(summary, isNot(contains('12345678')));
    },
  );
  test('start fails closed when logging is unavailable', () async {
    await db.close();
    var runs = 0;
    final controller = DongpaCloseController((active) async {
      runs++;
      return 'done';
    }, audit: store);
    await controller.start();
    expect(runs, 0);
    expect(controller.state.running, false);
    expect(controller.state.message, contains('로그를 저장하지 못해'));
    controller.dispose();
  });
  test('background stop survives restart and never auto resumes', () async {
    store = OperationAuditStore(
      database: () async => db,
      scope: () async => scope,
    );
    final controller = DongpaCloseController(
      (active) async => 'checked',
      audit: store,
    );
    await controller.start();
    controller.stop(reason: OperationEvent.background);
    await controller.auditPending;
    controller.dispose();
    await db.close();
    await open();
    final events = await store.recent();
    expect(events.first['event'], 'background');
    expect(events.last['event'], 'started');
    final restarted = DongpaCloseController(
      (active) async => throw StateError('must not run'),
      audit: store,
    );
    expect(restarted.state.running, false);
    restarted.dispose();
  });
  test(
    'schema 9 upgrade preserves financial rows and adds diagnostics',
    () async {
      await db.insert('order_journal', {
        'scope': scope.key,
        'id': 'untouched',
        'created_at': '2026-10-05',
        'phase': 'submitted',
        'payload': '{}',
      });
      await db.execute('DROP TABLE operation_audit_events');
      await db.execute('DROP TABLE broker_verification_samples');
      await db.execute('DROP TABLE account_policy_documents');
      await db.setVersion(9);
      await db.close();
      await open();
      expect(await db.getVersion(), 13);
      expect((await db.query('order_journal')).single['id'], 'untouched');
      expect(await store.recent(), isEmpty);
    },
  );
}
