import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/data/dongpa/dongpa_rehearsal_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';
import 'package:trade_bot/domain/dongpa/rehearsal_report.dart';
import 'package:trade_bot/presentation/today/rehearsal_page.dart';
import 'package:trade_bot/providers/dongpa_rehearsal_provider.dart';

class _Store extends DongpaRehearsalStore {
  _Store(Database db) : super(() async => db);
  bool failLoad = false, failPause = false, failRecovery = false;

  @override
  Future<void> recover() async {
    if (failRecovery) throw StateError('recovery blocked');
    await super.recover();
  }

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

class _ObservedController extends DongpaRehearsalController {
  _ObservedController(super.store);
  Future<void>? creation;

  @override
  Future<void> create(RehearsalScenario scenario, {bool sellPriority = false}) {
    return creation = super.create(scenario, sellPriority: sellPriority);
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

  test(
    'a revoked run cannot settle the planned day on the next tick',
    () async {
      await controller.create(RehearsalScenario.normal);
      await controller.start();
      final session = controller.state.requireValue.session!;
      expect(session.status, 'running');
      final planned = await store.days(session.id);
      expect(planned, hasLength(1));
      await store.pause(session.id);
      await controller.advance();
      expect(controller.state.requireValue.session!.status, 'paused');
      expect(await store.days(session.id), planned);
      await controller.advance();
      expect(await store.days(session.id), planned);
      await controller.start(continuous: false);
      final resumed = controller.state.requireValue.session!;
      expect(resumed.status, 'paused');
      expect(resumed.cursor, session.cursor + 1);
      expect(await store.days(session.id), hasLength(1));
    },
  );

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
  testWidgets('손상된 세션을 그대로 보존하고 새 연습 화면에서 정지 상태로 복구한다', (tester) async {
    late _ObservedController reopen;
    late String oldId;
    late String damaged;
    late Map<String, List<Map<String, Object?>>> outside;
    await tester.runAsync(() async {
      await controller.create(RehearsalScenario.normal);
      final old = controller.state.requireValue.session!;
      oldId = old.id;
      damaged = jsonEncode(old.definition.toJson()..remove('scenario'));
      await db.update('dongpa_rehearsal_sessions', {'definition': damaged});
      outside = await _nonRehearsal(db);
      reopen = _ObservedController(store);
      await reopen.initialize().timeout(const Duration(seconds: 5));
    });
    expect(reopen.state.hasError, isTrue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaRehearsalControllerProvider.overrideWith((_) => reopen),
        ],
        child: const MaterialApp(home: RehearsalPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('검증 원장을 읽거나 저장하지 못했습니다.'), findsOneWidget);
    expect(find.text('다시 읽기'), findsOneWidget);
    final create = find.byKey(const ValueKey('create-offline-rehearsal'));
    expect(create, findsOneWidget);
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(create);
      await reopen.creation!.timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();
    expect(find.text('검증 원장을 읽거나 저장하지 못했습니다.'), findsNothing);
    expect(find.textContaining('상태 · 정지 · 0/15거래일'), findsOneWidget);
    final next = reopen.state.requireValue.session!;
    expect(next.id, isNot(oldId));
    expect(next.status, 'paused');
    expect(reopen.state.requireValue.days, isEmpty);
    await tester.runAsync(() async {
      final rows = await db.query('dongpa_rehearsal_sessions');
      expect(rows, hasLength(2));
      expect(rows.singleWhere((r) => r['id'] == oldId)['definition'], damaged);
      expect((await store.latest())?.id, next.id);
      expect(await _nonRehearsal(db), outside);
    });
    expect(tester.takeException(), isNull);
  });

  test('정지 실패 후 새 연습 생성은 기존 세션의 실행 권한 회수에 먼저 성공해야 한다', () async {
    await controller.create(RehearsalScenario.normal);
    final original = controller.state.requireValue.session!.id;
    await controller.start();
    store.failPause = true;
    await controller.pause();
    expect(controller.state.hasError, isTrue);
    expect((await store.read(original)).status, 'running');
    store.failPause = false;
    store.failRecovery = true;
    await controller.create(RehearsalScenario.partialFill);
    expect(controller.state.hasError, isTrue);
    expect(await db.query('dongpa_rehearsal_sessions'), hasLength(1));
    store.failRecovery = false;
    await controller.create(RehearsalScenario.partialFill);
    final next = controller.state.requireValue.session!;
    expect(next.id, isNot(original));
    expect(next.status, 'paused');
    expect((await store.read(original)).status, 'paused');
    expect((await store.read(original)).row['run_token'], isNull);
    expect(await db.query('dongpa_rehearsal_sessions'), hasLength(2));
  });

  test('정산된 행의 비용 근거·접수·체결과 합계가 서로 다르면 누계를 숨긴다', () async {
    await controller.create(RehearsalScenario.normal);
    for (var i = 0; i < 4; i++) {
      await controller.start(continuous: false);
    }
    final view = controller.state.requireValue;
    final first = view.days.first;
    final original =
        jsonDecode(first['payload'] as String) as Map<String, dynamic>;
    final closing = original['closing'] as Map<String, dynamic>;
    final statement =
        (closing['statements'] as List).single as Map<String, dynamic>;
    final costs = statement['costs'] as Map<String, dynamic>;
    final settlement = original['settlement'] as Map<String, dynamic>;
    expect(view.totalFees, isNotNull);
    for (final payload in [
      {
        ...original,
        'settlement': {...settlement, 'feesUsd': '919.99'},
      },
      for (final patch in [
        {'orderId': ' '},
        {'filledQty': 0},
        {'status': 'pending'},
        {'grossUsd': 'NaN'},
        {
          'costs': {...costs, 'orderId': 'other'},
        },
        {
          'costs': {...costs, 'date': '20000101'},
        },
        {
          'costs': {...costs, 'grossUsd': '9.99'},
        },
        {
          'costs': {...costs, 'evidence': ' '},
        },
        {
          'costs': {...costs, 'source': 'brokerStatement'},
        },
        {
          'costs': {...costs, 'commissionUsd': '-7'},
        },
        {
          'costs': {...costs, 'filledQty': -1},
        },
      ])
        {
          ...original,
          'closing': {
            ...closing,
            'statements': [
              {...statement, ...patch},
            ],
          },
        },
    ]) {
      final invalid = DongpaRehearsalView(view.session, [
        {...first, 'payload': jsonEncode(payload)},
        view.days.last,
      ]);
      expect(invalid.totalFees, isNull);
      expect(invalid.report!.next, isNull);
      expect(invalid.report!.days.first.phase, RehearsalPhase.damaged);
      expect(invalid.report!.days.last.phase, RehearsalPhase.completed);
    }
  });
}
