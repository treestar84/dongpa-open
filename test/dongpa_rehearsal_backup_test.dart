import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa/dongpa_daily_runner.dart';
import 'package:trade_bot/data/dongpa/dongpa_rehearsal_store.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';

DateTime instant(RehearsalDay day, int hour) {
  final d = parseTradingDate(day.date);
  return tz.TZDateTime(etZone, d.year, d.month, d.day, hour, 10);
}

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late DongpaRehearsalStore store;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('daily-backup');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    store = DongpaRehearsalStore(() async => db);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<(String, String)> firstDay() async {
    final def = sampleDongpaRehearsal();
    final s = await store.create(def);
    final token = await store.start(s.id);
    final runner = DongpaDailyRunner(store);
    await runner.tick(s.id, token, instant(def.days.first, 10), active: true);
    await runner.tick(s.id, token, instant(def.days.first, 16), active: true);
    expect((await store.read(s.id)).cursor, 1);
    return (s.id, token);
  }

  test(
    'logical backup retains exact costs and daily evidence but restores stopped',
    () async {
      final (id, token) = await firstDay();
      final snapshot = Map<String, dynamic>.from(
        await OrderJournalBackup.export(db),
      );
      OrderJournalBackup.validate(snapshot);
      final other = await AppDatabase.open(
        path: '${dir.path}/other',
        factory: databaseFactoryFfi,
      );
      try {
        await OrderJournalBackup.restore(other, snapshot);
        final restored = DongpaRehearsalStore(() async => other);
        final s = await restored.read(id);
        expect(s.status, 'paused');
        expect(s.cursor, 1);
        expect(s.row['run_token'], isNull);
        expect(s.ledger.state.cash, (await store.read(id)).ledger.state.cash);
        await DongpaDailyRunner(
          restored,
        ).tick(id, token, instant(s.definition.days[1], 10), active: true);
        expect((await restored.read(id)).cursor, 1);
        expect((await other.query('dongpa_rehearsal_receipts')).length, 1);
        await OrderJournalBackup.restore(other, snapshot);
        expect((await other.query('dongpa_rehearsal_receipts')).length, 1);
      } finally {
        await other.close();
      }
    },
  );
  test(
    'tampered costs, omitted days, changed receipt, live mode are rejected before restore',
    () async {
      await firstDay();
      final original = await OrderJournalBackup.export(db);
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (j) {
          (j['rehearsals']['days'] as List).clear();
        },
        (j) {
          final row = j['rehearsals']['sessions'][0];
          final ledger = jsonDecode(row['ledger']);
          ledger['state']['cash'] = 999999.0;
          row['ledger'] = jsonEncode(ledger);
        },
        (j) {
          final row = j['rehearsals']['receipts'][0];
          final data = jsonDecode(row['payload']);
          data['line']['qty'] = 999;
          row['payload'] = jsonEncode(data);
        },
        (j) {
          final row = j['rehearsals']['sessions'][0];
          final data = jsonDecode(row['definition']);
          data['mode'] = 'live';
          row['definition'] = jsonEncode(data);
        },
        (j) {
          final row = j['rehearsals']['days'][0];
          final data = jsonDecode(row['payload']);
          data['closing']['statements'][0]['costs']['commissionUsd'] = '0';
          row['payload'] = jsonEncode(data);
        },
      ]) {
        final changed =
            jsonDecode(jsonEncode(original)) as Map<String, dynamic>;
        mutate(changed);
        expect(() => OrderJournalBackup.validate(changed), throwsA(anything));
      }
    },
  );
  test(
    'older backup never downgrades an existing rehearsal and revokes its permission',
    () async {
      final (id, token) = await firstDay();
      final old = Map<String, dynamic>.from(
        await OrderJournalBackup.export(db),
      );
      final day = (await store.read(id)).definition.days[1];
      final runner = DongpaDailyRunner(store);
      await runner.tick(id, token, instant(day, 10), active: true);
      await runner.tick(id, token, instant(day, 16), active: true);
      expect((await store.read(id)).cursor, 2);
      await OrderJournalBackup.restore(db, old);
      expect((await store.read(id)).cursor, 2);
      expect((await store.read(id)).status, 'paused');
    },
  );
  test(
    'schema 5 upgrade preserves operational records and adds isolated rehearsal tables',
    () async {
      await db.insert('order_funding_state', {
        'scope': 'upgrade-evidence',
        'revision': 7,
      });
      for (final name in [
        'sessions',
        'days',
        'intents',
        'receipts',
        'events',
      ]) {
        await db.execute('DROP TABLE dongpa_rehearsal_$name');
      }
      await db.execute('DROP TABLE order_execution_policy_active');
      await db.execute('DROP TABLE order_execution_policies');
      await db.execute('DROP TABLE broker_cost_batches');
      await db.execute('DROP TABLE execution_cost_active');
      await db.execute('DROP TABLE execution_cost_evidence');
      await db.execute('DROP TABLE operation_audit_events');
      await db.execute('DROP TABLE broker_verification_samples');
      await db.execute('DROP TABLE account_policy_documents');
      await db.setVersion(5);
      final path = db.path;
      await db.close();
      db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      expect(await db.getVersion(), 13);
      expect((await db.query('order_funding_state')).single['revision'], 7);
      expect(await db.query('dongpa_rehearsal_sessions'), isEmpty);
    },
  );
}
