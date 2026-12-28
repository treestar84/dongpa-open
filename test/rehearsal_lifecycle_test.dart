import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/data/dongpa/dongpa_rehearsal_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';
import 'package:trade_bot/domain/dongpa/rehearsal_report.dart';
import 'package:trade_bot/providers/dongpa_rehearsal_provider.dart';

class _Store extends DongpaRehearsalStore {
  _Store(Database db) : super(() async => db);
  bool failLoad = false, failPause = false;
  Completer<void>? delayStart, delayRead;
  final started = Completer<void>(), reading = Completer<void>();

  @override
  Future<String> start(String id) async {
    final token = await super.start(id);
    if (!started.isCompleted) started.complete();
    await delayStart?.future;
    return token;
  }

  @override
  Future<DongpaRehearsalSnapshot> read(String id) async {
    if (failLoad) throw StateError('read blocked');
    if (delayRead != null) {
      if (!reading.isCompleted) reading.complete();
      await delayRead?.future;
    }
    return super.read(id);
  }

  @override
  Future<void> pause(String id, {String? token}) async {
    if (failPause) throw StateError('pause blocked');
    await super.pause(id, token: token);
  }
}

Future<Map<String, List<Map<String, Object?>>>> _nonRehearsal(
  Database db,
) async {
  final tables = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type='table'",
  );
  final data = <String, List<Map<String, Object?>>>{};
  for (final row in tables) {
    final name = row['name'] as String;
    if (!name.startsWith('dongpa_rehearsal_') && !name.startsWith('sqlite_')) {
      data[name] = await db.query(name);
    }
  }
  return data;
}

void main() {
  sqfliteFfiInit();
  zones.initializeTimeZones();
  late Directory temp;
  late Database db;
  late _Store store;
  late DongpaRehearsalController controller;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('rehearsal-lifecycle');
    db = await AppDatabase.open(
      path: '${temp.path}/offline',
      factory: databaseFactoryFfi,
    );
    store = _Store(db);
    controller = DongpaRehearsalController(
      store,
      interval: const Duration(hours: 1),
    );
    await controller.initialize();
  });
  tearDown(() async {
    store.failPause = false;
    store.failLoad = false;
    await controller.pause();
    controller.dispose();
    await db.close();
    await temp.delete(recursive: true);
  });

  for (final scenario in RehearsalScenario.values) {
    test(
      'reopen $scenario with the original scope and no real-table writes',
      () async {
        final before = await _nonRehearsal(db);
        expect(before, contains('order_journal'));
        await controller.create(scenario, sellPriority: true);
        final created = controller.state.requireValue;
        expect(created.session!.status, 'paused');
        expect(created.days, isEmpty);
        expect(created.report!.next?.minute, 600);
        for (
          var i = 0;
          i < 30 && controller.state.requireValue.session!.status == 'paused';
          i++
        ) {
          await controller.start(continuous: false);
          final view = controller.state.requireValue;
          expect(view.report!.damaged, isFalse);
          if (i == 0 && scenario != RehearsalScenario.unknownReceipt) {
            expect(view.report!.next?.closing, isTrue);
            expect(
              view.report!.next?.minute,
              view.session!.definition.days.first.closeMinute + 5,
            );
          }
        }
        final status = scenario == RehearsalScenario.normal
            ? 'completed'
            : 'review';
        expect(controller.state.requireValue.session!.status, status);
        final reopened = DongpaRehearsalController(store);
        await reopened.initialize();
        final view = reopened.state.requireValue;
        expect(view.session!.status, status);
        expect(view.session!.definition.scenario, scenario);
        expect(view.session!.definition.sellPriority, isTrue);
        expect(view.report!.next, isNull);
        final first = view.report!.days.first;
        switch (scenario) {
          case RehearsalScenario.normal:
            expect(view.report!.days, hasLength(15));
            expect(
              view.report!.days.every(
                (d) => d.phase == RehearsalPhase.completed,
              ),
              isTrue,
            );
            expect(view.session!.cursor, 15);
            expect(view.report!.totalFees!.toDouble(), greaterThan(0));
            expect(first.amounts, isNotNull);
          case RehearsalScenario.partialFill:
            expect(
              first.statements.values.any(
                (s) => s.filledQty > 0 && s.filledQty < s.orderedQty,
              ),
              isTrue,
            );
          case RehearsalScenario.unknownReceipt:
            expect(first.phase, RehearsalPhase.planned);
            expect(await db.query('dongpa_rehearsal_receipts'), isEmpty);
          case RehearsalScenario.missingCosts:
            expect(first.statements.values.any((s) => s.costs == null), isTrue);
          case RehearsalScenario.balanceMismatch:
            expect(first.amounts, isNull);
            expect(first.statements, isNotEmpty);
        }
        await reopened.start();
        expect(reopened.state.requireValue.session!.status, status);
        reopened.dispose();
        expect(await _nonRehearsal(db), before);
      },
    );
  }

  test('start interrupted before first tick never creates a day', () async {
    await controller.create(RehearsalScenario.normal);
    store.delayStart = Completer<void>();
    final owner = Object();
    final starting = controller.startFrom(owner);
    await store.started.future;
    final stopped = controller.pauseFrom(owner);
    store.delayStart!.complete();
    await Future.wait([starting, stopped]);
    expect(controller.state.requireValue.session!.status, 'paused');
    expect(controller.state.requireValue.days, isEmpty);
    expect(await db.query('dongpa_rehearsal_intents'), isEmpty);
  });

  test(
    'only the owner cancels a delayed advance and duplicate starts do not add ticks',
    () async {
      await controller.create(RehearsalScenario.normal);
      final owner = Object(), hidden = Object();
      await Future.wait([
        controller.startFrom(owner),
        controller.startFrom(hidden),
      ]);
      await controller.pauseFrom(hidden);
      expect(controller.state.requireValue.session!.status, 'running');
      store.delayRead = Completer<void>();
      final advance = controller.advance();
      await store.reading.future;
      final pause = controller.pauseFrom(owner);
      store.delayRead!.complete();
      await Future.wait([advance, pause]);
      expect(controller.state.requireValue.session!.status, 'paused');
      expect(controller.state.requireValue.session!.cursor, 0);
      expect(controller.state.requireValue.days.single['phase'], 'accepted');
      expect(await db.query('dongpa_rehearsal_intents'), hasLength(1));
    },
  );

  for (final failedStop in [false, true]) {
    test(
      'a load failure after start never advances, including stop failure $failedStop',
      () async {
        await controller.create(RehearsalScenario.normal);
        store.failLoad = true;
        store.failPause = failedStop;
        await controller.start();
        expect(controller.state.hasError, isTrue);
        expect(await db.query('dongpa_rehearsal_days'), isEmpty);
        store.failLoad = false;
        store.failPause = false;
        await controller.initialize();
        expect(controller.state.requireValue.session!.status, 'paused');
        expect(controller.state.requireValue.days, isEmpty);
      },
    );
  }

  test(
    'simultaneous initialization, creation and repeated taps produce one stopped session',
    () async {
      await Future.wait([
        controller.initialize(),
        controller.create(RehearsalScenario.normal),
        controller.create(RehearsalScenario.unknownReceipt),
        controller.start(),
      ]);
      expect(await db.query('dongpa_rehearsal_sessions'), hasLength(1));
      expect(controller.state.requireValue.session!.status, 'paused');
      expect(
        controller.state.requireValue.session!.definition.scenario,
        RehearsalScenario.normal,
      );
      expect(controller.state.requireValue.days, isEmpty);
    },
  );

  test(
    'invalid rows preserve other days and cannot silently reduce the cumulative fee',
    () async {
      await controller.create(RehearsalScenario.normal);
      for (var i = 0; i < 4; i++) {
        await controller.start(continuous: false);
      }
      final before = controller.state.requireValue;
      final first = before.days.first;
      final original =
          jsonDecode(first['payload'] as String) as Map<String, dynamic>;
      final settlement = original['settlement'] as Map<String, dynamic>;
      for (final payload in [
        null,
        '[',
        'null',
        '[]',
        '{}',
        jsonEncode({...original, 'lines': false}),
        jsonEncode({...original, 'closing': null}),
        jsonEncode({...original, 'settlement': null}),
        for (final invalid in [1, null, '-1', 'NaN', 'Infinity', '1e999'])
          jsonEncode({
            ...original,
            'settlement': {...settlement, 'feesUsd': invalid},
          }),
      ]) {
        final broken = DongpaRehearsalView(before.session, [
          {...first, 'payload': payload},
          before.days.last,
        ]);
        expect(broken.totalFees, isNull);
        expect(broken.report!.next, isNull);
        expect(broken.report!.days.first.phase, RehearsalPhase.damaged);
        expect(broken.report!.days.last.phase, RehearsalPhase.completed);
      }
      await db.update(
        'dongpa_rehearsal_days',
        {'payload': '['},
        where: 'trading_date = ?',
        whereArgs: [first['trading_date']],
      );
      await controller.initialize();
      await controller.start();
      expect(controller.state.requireValue.report!.damaged, isTrue);
      expect(controller.state.requireValue.session!.status, 'paused');
    },
  );

  test(
    'a missing scenario fails at load rather than during widget build',
    () async {
      await controller.create(RehearsalScenario.normal);
      final malformed =
          controller.state.requireValue.session!.definition.toJson()
            ..remove('scenario');
      await db.update('dongpa_rehearsal_sessions', {
        'definition': jsonEncode(malformed),
      });
      final reopened = DongpaRehearsalController(store);
      await reopened.initialize();
      expect(reopened.state.hasError, isTrue);
      reopened.dispose();
    },
  );
}
