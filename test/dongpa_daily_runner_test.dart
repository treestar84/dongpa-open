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
import 'package:trade_bot/data/dongpa/dongpa_simulator.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';
import 'package:trade_bot/domain/dongpa/dongpa_settlement.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';

DateTime at(RehearsalDay day, int minute) {
  final d = parseTradingDate(day.date);
  return tz.TZDateTime(
    etZone,
    d.year,
    d.month,
    d.day,
    minute ~/ 60,
    minute % 60,
  );
}

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late DongpaRehearsalStore store;
  late DongpaDailyRunner runner;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('dongpa-daily-');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    store = DongpaRehearsalStore(() async => db);
    runner = DongpaDailyRunner(store);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'failed settlement write rolls back cash, cursor and day together',
    () async {
      final def = sampleDongpaRehearsal();
      final session = await store.create(def);
      final token = await store.start(session.id);
      await runner.tick(
        session.id,
        token,
        at(def.days.first, 600),
        active: true,
      );
      await db.execute(
        "CREATE TRIGGER reject_settlement BEFORE UPDATE ON dongpa_rehearsal_days WHEN NEW.phase = 'completed' BEGIN SELECT RAISE(ABORT, 'injected write failure'); END",
      );
      await runner.tick(
        session.id,
        token,
        at(def.days.first, 965),
        active: true,
      );
      final result = await store.read(session.id);
      expect(result.status, 'review');
      expect(result.cursor, 0);
      expect(result.ledger.state.cash, 13000);
      expect(result.ledger.state.holdingQty, 0);
      expect((await store.days(session.id)).single['phase'], 'accepted');
      expect(
        await db.query('dongpa_rehearsal_events', where: "kind = 'settled'"),
        isEmpty,
      );
      expect((await db.query('dongpa_rehearsal_receipts')).length, 1);
    },
  );
  test(
    '15 continuous days settle fees/lots/renewal and match unchanged V1 simulator',
    () async {
      final def = sampleDongpaRehearsal();
      final session = await store.create(def);
      final token = await store.start(session.id);
      final prices = [
        (parseTradingDate(def.initialAsOf), def.previousClose),
        ...def.days.map((d) => (parseTradingDate(d.date), d.close)),
      ];
      final expected = simulate(
        def.config,
        prices,
        [
          WeekMode(
            start: prices.first.$1,
            end: prices.last.$1,
            mode: def.days.first.mode,
            rsi: 50,
            previousRsi: 50,
          ),
        ],
        NyseCalendarStore.holidays,
        prices.last.$1,
      );
      for (var i = 0; i < def.days.length; i++) {
        final day = def.days[i];
        await runner.tick(session.id, token, at(day, 600), active: true);
        expect(
          (await store.read(session.id)).status,
          'running',
          reason: (await store.read(session.id)).message,
        );
        await runner.tick(
          session.id,
          token,
          at(day, day.closeMinute + 5),
          active: true,
        );
        final state = (await store.read(session.id)).ledger.state;
        expect(
          state.completedDays,
          i + 1,
          reason: (await store.read(session.id)).message,
        );
        expect(
          state.cash,
          closeTo(expected[i].cashBalance, 0.000001),
          reason: day.date,
        );
        expect(state.capital, expected[i].capital, reason: day.date);
        expect(state.holdingQty, expected[i].holdingQty, reason: day.date);
        expect(state.season, expected[i].season, reason: day.date);
        // Repeat the closing trigger; the next day must not advance early.
        await runner.tick(
          session.id,
          token,
          at(day, day.closeMinute + 5),
          active: true,
        );
        expect((await store.read(session.id)).cursor, i + 1);
      }
      expect((await store.read(session.id)).status, 'completed');
      expect((await store.days(session.id)).length, 15);
      expect(await db.query('order_journal'), isEmpty);
      expect(await db.query('order_approvals'), isEmpty);
      expect(await db.query('actual_execution_events'), isEmpty);
    },
  );
  for (final scenario in [
    RehearsalScenario.partialFill,
    RehearsalScenario.missingCosts,
    RehearsalScenario.balanceMismatch,
    RehearsalScenario.unknownReceipt,
  ]) {
    test(
      '${scenario.name} latches human review without changing confirmed ledger',
      () async {
        final def = sampleDongpaRehearsal(scenario: scenario);
        final session = await store.create(def);
        final token = await store.start(session.id);
        await runner.tick(
          session.id,
          token,
          at(def.days.first, 600),
          active: true,
        );
        await runner.tick(
          session.id,
          token,
          at(def.days.first, 965),
          active: true,
        );
        final result = await store.read(session.id);
        expect(result.status, 'review');
        expect(result.cursor, 0);
        expect(result.ledger.state.cash, 13000);
        await expectLater(
          store.start(session.id),
          throwsA(isA<SettlementReviewRequired>()),
        );
        await runner.tick(
          session.id,
          token,
          at(def.days[1], 600),
          active: true,
        );
        expect((await store.days(session.id)).length, 1);
      },
    );
  }
  test(
    'duplicate concurrent timers create one intent and one local receipt',
    () async {
      final def = sampleDongpaRehearsal();
      final session = await store.create(def);
      final token = await store.start(session.id);
      await Future.wait(
        List.generate(
          12,
          (_) => runner.tick(
            session.id,
            token,
            at(def.days.first, 600),
            active: true,
          ),
        ),
      );
      expect((await db.query('dongpa_rehearsal_intents')).length, 1);
      expect((await db.query('dongpa_rehearsal_receipts')).length, 1);
    },
  );
  for (final stage in ['intent', 'receipt', 'settlement']) {
    test(
      'process interruption after $stage recovers evidence without resubmission',
      () async {
        final def = sampleDongpaRehearsal();
        final session = await store.create(def);
        var token = await store.start(session.id);
        runner = DongpaDailyRunner(
          store,
          checkpoint: (s) async {
            if (s == stage) throw const RehearsalProcessInterrupted();
          },
        );
        if (stage == 'settlement') {
          await runner.tick(
            session.id,
            token,
            at(def.days.first, 600),
            active: true,
          );
        }
        await expectLater(
          runner.tick(
            session.id,
            token,
            at(def.days.first, stage == 'settlement' ? 965 : 600),
            active: true,
          ),
          throwsA(isA<RehearsalProcessInterrupted>()),
        );
        await store.recover();
        expect((await store.read(session.id)).status, 'paused');
        runner = DongpaDailyRunner(store);
        await runner.tick(
          session.id,
          token,
          at(def.days.first, 965),
          active: true,
        );
        expect((await store.read(session.id)).cursor, 0);
        token = await store.start(session.id);
        await runner.tick(
          session.id,
          token,
          at(def.days.first, 965),
          active: true,
        );
        final result = await store.read(session.id);
        expect(result.status, stage == 'intent' ? 'review' : 'running');
        expect(result.cursor, stage == 'intent' ? 0 : 1);
        expect(
          (await db.query('dongpa_rehearsal_receipts')).length,
          stage == 'intent' ? 0 : 1,
        );
      },
    );
  }
  test('revoked active session cannot send a queued intent', () async {
    final def = sampleDongpaRehearsal();
    final s = await store.create(def);
    final token = await store.start(s.id);
    runner = DongpaDailyRunner(
      store,
      checkpoint: (stage) async {
        if (stage == 'intent') await store.pause(s.id, token: token);
      },
    );
    await runner.tick(s.id, token, at(def.days.first, 600), active: true);
    expect((await store.read(s.id)).status, 'paused');
    expect(await db.query('dongpa_rehearsal_receipts'), isEmpty);
  });
  test('missed day or cutoff never sends historical orders', () async {
    for (final instant in [
      at(sampleDongpaRehearsal().days.first, 945),
      at(sampleDongpaRehearsal().days[1], 600),
    ]) {
      final s = await store.create(sampleDongpaRehearsal());
      final token = await store.start(s.id);
      await runner.tick(s.id, token, instant, active: true);
      expect((await store.read(s.id)).status, 'review');
    }
    expect(await db.query('dongpa_rehearsal_intents'), isEmpty);
  });
  test('supplied early close and UTC/DST conversion control cutoff', () async {
    final raw = sampleDongpaRehearsal().toJson();
    (raw['days'] as List).first['closeMinute'] = 780;
    final def = DongpaRehearsalDefinition.fromJson(raw);
    final s = await store.create(def);
    final token = await store.start(s.id);
    await runner.tick(
      s.id,
      token,
      at(def.days.first, 765).toUtc(),
      active: true,
    );
    expect((await store.read(s.id)).status, 'review');
    expect(await db.query('dongpa_rehearsal_intents'), isEmpty);
  });
  test(
    'policy budget bound stops before intent; corrupted mode is rejected',
    () async {
      final raw = sampleDongpaRehearsal().toJson();
      raw['maxOrderUsd'] = '1';
      final def = DongpaRehearsalDefinition.fromJson(raw);
      final s = await store.create(def);
      final token = await store.start(s.id);
      await runner.tick(s.id, token, at(def.days.first, 600), active: true);
      expect((await store.read(s.id)).status, 'review');
      expect(await db.query('dongpa_rehearsal_intents'), isEmpty);
      raw['mode'] = 'live';
      expect(
        () => DongpaRehearsalDefinition.fromJson(raw),
        throwsFormatException,
      );
    },
  );
  test(
    'clock rollback holds session; sell priority records skipped buy without inventing fill',
    () async {
      final def = sampleDongpaRehearsal(sellPriority: true);
      final s = await store.create(def);
      final token = await store.start(s.id);
      await runner.tick(s.id, token, at(def.days.first, 600), active: true);
      await runner.tick(s.id, token, at(def.days.first, 965), active: true);
      await runner.tick(s.id, token, at(def.days[1], 600), active: true);
      final days = await store.days(s.id);
      final payload = jsonDecode(days.last['payload'] as String) as Map;
      expect(payload['buySuppressed'], true);
      expect(
        (payload['lines'] as List).every((l) => l['side'] == 'sell'),
        true,
      );
      await runner.tick(s.id, token, at(def.days[1], 599), active: true);
      expect((await store.read(s.id)).status, 'review');
    },
  );
}
