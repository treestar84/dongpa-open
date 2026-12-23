import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:trade_bot/data/dongpa/dongpa_rehearsal_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';
import 'package:trade_bot/providers/dongpa_rehearsal_provider.dart';

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late DongpaRehearsalController controller;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('daily-controller');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    controller = DongpaRehearsalController(
      DongpaRehearsalStore(() async => db),
      interval: const Duration(milliseconds: 5),
    );
    await controller.initialize();
  });
  tearDown(() async {
    await controller.pause();
    controller.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'one-step mode separates submission from close; repeated start cannot duplicate timer',
    () async {
      await controller.create(RehearsalScenario.normal);
      await controller.start(continuous: false);
      expect(controller.state.value!.session!.status, 'paused');
      expect(controller.state.value!.session!.cursor, 0);
      expect(controller.state.value!.days.single['phase'], 'accepted');
      await controller.start(continuous: false);
      expect(controller.state.value!.session!.cursor, 1);
      expect(controller.state.value!.session!.status, 'paused');
    },
  );
  test(
    'autonomous virtual clock completes without per-order human dialogs or broker access',
    () async {
      await controller.create(RehearsalScenario.normal);
      await controller.start();
      await controller.start();
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (controller.state.valueOrNull?.session?.status == 'running' &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(
        controller.state.value!.session!.status,
        'completed',
        reason: controller.state.value!.session!.message,
      );
      expect(controller.state.value!.session!.cursor, 15);
      expect(await db.query('order_journal'), isEmpty);
    },
  );
}
