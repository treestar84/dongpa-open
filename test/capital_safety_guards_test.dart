import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/data/protections/protection_settings_store.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';

import 'support/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('capital-guards-');
    PathProviderPlatform.instance = FakePathProviderPlatform(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'corrupt protection settings stay blocked after quarantine and restart',
    () async {
      const store = ProtectionSettingsStore();
      await store.save(
        ProtectionSettings.defaults.copyWith(exposureGateEnabled: true),
      );
      await File(
        await AppPaths.protectionSettingsFile(),
      ).writeAsString('{broken');
      await expectLater(store.load(), throwsA(isA<StorageError>()));
      await expectLater(
        const ProtectionSettingsStore().load(),
        throwsA(isA<StorageError>()),
      );
    },
  );

  test('missing protection fields cannot silently disable guards', () async {
    await File(await AppPaths.protectionSettingsFile()).writeAsString('{}');
    await expectLater(
      const ProtectionSettingsStore().load(),
      throwsA(isA<StorageError>()),
    );
  });

  test(
    'invalid thresholds cannot be persisted as effective protection',
    () async {
      const store = ProtectionSettingsStore();
      await expectLater(
        store.save(
          ProtectionSettings.defaults.copyWith(
            exposureGateMaxExposureRate: double.nan,
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'corrupt drawdown history never becomes first-install history',
    () async {
      await File(
        await AppPaths.bigloopDrawdownStateFile(),
      ).writeAsString('{"level":"critical","peak_assets":0}');
      await expectLater(
        const BigLoopStore().loadDrawdownRecord(),
        throwsA(isA<StorageError>()),
      );
      await expectLater(
        const BigLoopStore().loadDrawdownRecord(),
        throwsA(isA<StorageError>()),
      );
    },
  );

  test(
    'ET operating date survives winter/summer offsets crossing UTC midnight',
    () {
      for (final raw in [
        '2026-11-13T20:00:00-05:00',
        '2026-07-13T21:00:00-04:00',
      ]) {
        final record = DrawdownGateRecord.fromJson({
          'state': DrawdownGateState.initial(100).toJson(),
          'last_advanced_date': raw,
        });
        expect(
          record.lastAdvancedDate!.toIso8601String().substring(0, 10),
          raw.substring(0, 10),
        );
      }
    },
  );

  test('unknown drawdown level is not normal', () {
    expect(
      () =>
          DrawdownGateState.fromJson({'level': 'damaged', 'peak_assets': 100}),
      throwsFormatException,
    );
  });

  test('negative recovery count is not a valid saved state', () {
    expect(
      () => DrawdownGateState.fromJson({
        'level': 'soft',
        'peak_assets': 100,
        'recovery_streak': -1,
        'consecutive_failures': 0,
      }),
      throwsFormatException,
    );
  });

  test('invalid observation date cannot reset daily recovery', () {
    expect(
      () => DrawdownGateRecord.fromJson({
        'state': DrawdownGateState.initial(100).toJson(),
        'last_advanced_date': 'not-a-date',
      }),
      throwsFormatException,
    );
  });

  test('intraday worsening is immediate while recovery is counted once', () {
    final day = DateTime(2026, 11, 13);
    final initial = DrawdownGateState.initial(100);
    final next = advanceOncePerDay(
      prev: initial,
      totalAssets: 75,
      operatingDate: day,
      lastAdvancedDate: day,
    );
    expect(next.level, DrawdownGateLevel.critical);
    final repeated = advanceOncePerDay(
      prev: next,
      totalAssets: 90,
      operatingDate: day,
      lastAdvancedDate: day,
    );
    expect(repeated.level, DrawdownGateLevel.critical);
    expect(repeated.recoveryStreak, 0);
  });

  test('intraday peak is retained for a later fall', () {
    final day = DateTime(2026, 11, 13);
    final peak = advanceOncePerDay(
      prev: DrawdownGateState.initial(100),
      totalAssets: 110,
      operatingDate: day,
      lastAdvancedDate: day,
    );
    expect(peak.peakAssets, 110);
    final drop = advanceOncePerDay(
      prev: peak,
      totalAssets: 85,
      operatingDate: day,
      lastAdvancedDate: day,
    );
    expect(drop.level, DrawdownGateLevel.critical);
  });

  test('clock reversal cannot count a recovery day', () {
    expect(
      () => advanceOncePerDay(
        prev: DrawdownGateState.initial(100),
        totalAssets: 100,
        operatingDate: DateTime(2026, 11, 12),
        lastAdvancedDate: DateTime(2026, 11, 13),
      ),
      throwsFormatException,
    );
  });
}
