import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as zones;
import 'package:trade_bot/data/orders/session_checklist_store.dart';
import 'package:trade_bot/data/performance/daily_performance_store.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';

void main() {
  setUpAll(zones.initializeTimeZones);
  // The prior session is Wednesday. Thursday is closed in the bundled calendar.
  const date = '2026-11-27';
  late Directory scratch;
  setUp(() {
    scratch = Directory.systemTemp.createTempSync('evidence-contention-');
  });
  tearDown(() {
    scratch.deleteSync(recursive: true);
  });
  for (final seed in [42, 113, 3217]) {
    test(
      'overlapping writes preserve broker, account and legacy ownership · $seed',
      () async {
        final tasks = <Future<void> Function()>[];
        final checks = <Future<void> Function()>[];
        for (final broker in ['one', 'two']) {
          final file = File('${scratch.path}/$broker.json');
          await file.writeAsString(jsonEncode({'extra': 'retained'}));
          Future<String> path() async => file.path;
          final legacy = SessionChecklistStore(pathResolver: path);
          tasks.add(() => legacy.setDone(date, 'legacy-$broker', true));
          checks.add(() async {
            expect(await legacy.loadDone(date), {'legacy-$broker'});
            final raw = jsonDecode(await file.readAsString());
            expect(raw['extra'], 'retained');
            expect(raw['accounts'].length, 12);
          });
          for (var n = 0; n < 12; n++) {
            final id = 'scope-$n';
            final done = {for (var i = 0; i < 7; i++) '$broker-$id-$i'};
            for (final key in done) {
              tasks.add(
                () => SessionChecklistStore(
                  pathResolver: path,
                  account: () async => id,
                ).setDone(date, key, true),
              );
            }
            checks.add(() async {
              final store = SessionChecklistStore(
                pathResolver: path,
                account: () async => id,
              );
              expect(await store.loadDone(date), done);
            });
          }
        }
        tasks.shuffle(Random(seed));
        await Future.wait(tasks.map((f) => f()));
        await Future.wait(checks.map((f) => f()));
      },
    );
    test(
      'close evidence wins under randomized order and repeated contention · $seed',
      () async {
        final path = '${scratch.path}/daily.json';
        final input = List.generate(
          96,
          (i) => DailyPerformance(
            date: date,
            priceDate: i % 4 == 0 ? date : '2026-11-25',
            phase: i % 4 == 0
                ? PerformancePhase.afterClose
                : PerformancePhase.beforeClose,
            totalAssets: 1000 + i.toDouble(),
            cashBalance: 1,
            holdingQty: 10,
            realizedPnlToDate: 0,
            unrealizedPnl: 1,
            drawdownRate: 0,
          ),
        )..shuffle(Random(seed));
        final stores = List.generate(
          8,
          (_) => DailyPerformanceStore(pathResolver: () async => path),
        );
        final writes = await Future.wait([
          for (final (i, item) in input.indexed)
            stores[i % 8].recordSession(item, stillCurrent: () => true),
        ]);
        for (final (i, entry) in input.indexed) {
          if (entry.phase == PerformancePhase.afterClose) {
            expect(writes[i]?.totalAssets, entry.totalAssets);
          }
        }
        final saved = (await stores.last.loadAll()).single;
        expect(saved.phase, PerformancePhase.afterClose);
        expect(saved.priceDate, date);
        expect(
          input
              .where((row) => row.phase == PerformancePhase.afterClose)
              .map((row) => row.totalAssets),
          contains(saved.totalAssets),
        );
      },
    );
  }
}
