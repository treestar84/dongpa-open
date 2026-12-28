import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/presentation/today/rehearsal_page.dart';
import 'package:trade_bot/presentation/today/today_tab.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

class _Offline extends HttpOverrides {
  int calls = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    calls++;
    throw StateError('Offline rehearsal forbids HTTP');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  zones.initializeTimeZones();
  final guard = _Offline();
  HttpOverrides.global = guard;

  testWidgets(
    'offline Today to SQLite rehearsal, two steps, route exit and manual resume',
    (t) async {
      final path =
          '${await getDatabasesPath()}/rehearsal-qa-${DateTime.now().microsecondsSinceEpoch}.db';
      final db = await AppDatabase.open(path: path);
      final now = DateTime.utc(2026, 6, 13, 14);
      Future<void> until(bool Function() condition) async {
        for (var i = 0; i < 120; i++) {
          await t.pump(const Duration(milliseconds: 100));
          if (condition()) return;
        }
        fail('Expected rehearsal state did not arrive');
      }

      Future<void> tap(Finder target) async {
        await until(() => target.evaluate().isNotEmpty);
        await t.ensureVisible(target);
        await t.pump(const Duration(milliseconds: 250));
        await t.tap(target);
        await t.pump();
      }

      Future<void> enter() async {
        final entry = find.byKey(const ValueKey('today-rehearsal'));
        if (entry.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            entry,
            200,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tap(entry);
        await t.pump(const Duration(milliseconds: 500));
        await until(
          () => find
              .byKey(const ValueKey('create-offline-rehearsal'))
              .evaluate()
              .isNotEmpty,
        );
      }

      Future<void> leave() async {
        await t.pageBack();
        await t.pump(const Duration(milliseconds: 600));
        await until(() => find.byType(RehearsalPage).evaluate().isEmpty);
      }

      Future<Map<String, Object?>> session() async =>
          (await db.query('dongpa_rehearsal_sessions')).single;
      try {
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              orderDatabaseOpenerProvider.overrideWithValue(() async => db),
              confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
              orderAccountScopeProvider.overrideWith((_) async => null),
              kisConfigProvider.overrideWith((_) async => null),
              activeBrokerRepositoryProvider.overrideWith((_) async => null),
              haltTrippedProvider.overrideWith((_) async => false),
              orderClockProvider.overrideWithValue(() => now),
              dongpaNowProvider.overrideWithValue(now),
              trackedOrdersProvider.overrideWith((_) async => []),
              accountSnapshotProvider.overrideWith((_) async => null),
              unknownOrderResolutionProvider.overrideWith((_) async {}),
              dongpaStateProvider.overrideWith(
                (_) async => throw StateError('offline prices'),
              ),
              dongpaPriceDataProvider.overrideWith(
                (_) async => throw StateError('offline'),
              ),
            ],
            child: const MaterialApp(home: Scaffold(body: TodayTab())),
          ),
        );
        await t.pump(const Duration(milliseconds: 500));
        await enter();
        expect(await db.query('dongpa_rehearsal_sessions'), isEmpty);
        await tap(find.byKey(const ValueKey('create-offline-rehearsal')));
        await until(() => find.textContaining('상태 · 정지').evaluate().isNotEmpty);
        expect(await db.query('dongpa_rehearsal_days'), isEmpty);
        await tap(find.text('한 단계 실행'));
        await until(
          () =>
              find.text('가상 접수 대조와 마감 후 정산').evaluate().isNotEmpty &&
              find.textContaining('상태 · 정지').evaluate().isNotEmpty,
        );
        expect(
          (await db.query('dongpa_rehearsal_days')).single['phase'],
          'accepted',
        );
        await tap(find.text('한 단계 실행'));
        await until(
          () => find.textContaining('정지 · 1/15').evaluate().isNotEmpty,
        );
        expect(
          (await db.query('dongpa_rehearsal_days')).single['phase'],
          'completed',
        );
        await tap(find.byKey(const ValueKey('rehearsal-day-20260601')));
        await until(() => find.textContaining('가상 체결 ').evaluate().isNotEmpty);
        await tap(find.byKey(const ValueKey('start-offline-rehearsal')));
        await until(
          () => find.textContaining('가상 시계 자동 진행 중').evaluate().isNotEmpty,
        );
        await leave();
        for (
          var i = 0;
          i < 40 && (await session())['status'] == 'running';
          i++
        ) {
          await t.pump(const Duration(milliseconds: 100));
        }
        final stopped = await session();
        expect(stopped['status'], 'paused');
        expect(stopped['run_token'], isNull);
        await enter();
        await t.pump(const Duration(seconds: 2));
        expect(await session(), stopped);
        expect(await db.query('order_journal'), isEmpty);
        expect(await db.query('order_execution_policy_active'), isEmpty);
        expect(guard.calls, 0);
        expect(t.takeException(), isNull);
        await leave();
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await db.close();
        await deleteDatabase(path);
      }
    },
  );
}
