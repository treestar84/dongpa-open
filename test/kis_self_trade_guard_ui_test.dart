// 자전가드(ADR-0008) UI — 설정 토글 렌더·저장, guard off 시 변화 0(사양서 §6-5).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/data/dongpa/dongpa_execution_exception_store.dart';
import 'package:trade_bot/data/notifications/notification_scheduler.dart';
import 'package:trade_bot/data/repositories/notification_settings_repository.dart';
import 'package:trade_bot/domain/config/notification_settings.dart';
import 'package:trade_bot/providers/notification_provider.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_execution_exception.dart';
import 'package:trade_bot/presentation/operations/dongpa_execution_exception_card.dart';
import 'package:trade_bot/presentation/settings/settings_tab.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';

import 'support/fake_path_provider.dart';

class _FakeExecutionExceptionStore extends DongpaExecutionExceptionStore {
  _FakeExecutionExceptionStore(this.items);

  final List<DongpaExecutionException> items;
  String? removedId;
  DongpaExecutionException? appended;

  @override
  Future<List<DongpaExecutionException>> loadAll() async => items;

  @override
  Future<void> append(DongpaExecutionException exception) async {
    appended = exception;
  }

  @override
  Future<void> remove(String id) async {
    removedId = id;
    items.removeWhere((e) => e.id == id);
  }
}

class _FakeStrategyStore extends StrategySettingsStore {
  KisSelfTradeGuardSettings guard = KisSelfTradeGuardSettings.defaults;

  @override
  Future<KisSelfTradeGuardSettings> loadKisSelfTradeGuard() async => guard;

  @override
  Future<void> saveKisSelfTradeGuard(KisSelfTradeGuardSettings settings) async {
    guard = settings;
  }

  @override
  Future<List<StrategyRunState>> loadRunStates() async => defaultRunStates();
}

class _FakeNotificationSettingsRepository
    extends NotificationSettingsRepository {
  NotificationSettings settings = NotificationSettings.defaults.copyWith(
    enabled: false,
  );

  @override
  Future<NotificationSettings?> load() async => settings;

  @override
  Future<void> save(NotificationSettings settings) async {
    this.settings = settings;
  }
}

class _FakeNotificationScheduler extends DongpaNotificationScheduler {
  _FakeNotificationScheduler() : super(location: tz.getLocation('UTC'));

  @override
  Future<void> reschedule(
    NotificationSettings settings, {
    DongpaNotificationProfile? profile,
  }) async {}

  @override
  Future<DongpaNotificationPermissionState> requestPermissions() async {
    return const DongpaNotificationPermissionState(
      notificationsEnabled: true,
      exactAlarmsEnabled: true,
    );
  }

  @override
  Future<DongpaNotificationPermissionState> permissionState() async {
    return const DongpaNotificationPermissionState(
      notificationsEnabled: true,
      exactAlarmsEnabled: true,
    );
  }

  @override
  Future<void> showTestNotification(DongpaNotificationKind kind) async {}
}

void main() {
  setUpAll(tzdata.initializeTimeZones);

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('kis_self_trade_guard_ui');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  testWidgets('설정 탭 자전가드 섹션 — 기본 OFF·마스터 게이트·저장', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final store = _FakeStrategyStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          strategySettingsStoreProvider.overrideWithValue(store),
          kisConfigProvider.overrideWith((ref) async => null),
          kiwoomConfigProvider.overrideWith((ref) async => null),
          accountSnapshotProvider.overrideWith((ref) async => null),
          dongpaStateProvider.overrideWith(
            (ref) async => throw StateError('unused in this test'),
          ),
          notificationSettingsRepositoryProvider.overrideWithValue(
            _FakeNotificationSettingsRepository(),
          ),
          notificationSchedulerProvider.overrideWithValue(
            _FakeNotificationScheduler(),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsTab())),
      ),
    );
    await tester.pumpAndSettle();

    // 접이식 패널 헤더만 보인다 — 펼친다.
    final header = find.text('자전가드');
    expect(header, findsOneWidget);
    await tester.ensureVisible(header);
    await tester.tap(header);
    await tester.pumpAndSettle();

    // 기본값 전부 OFF + 마스터 off면 하위 토글은 비활성이다.
    final master = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('self-trade-guard-enabled')),
    );
    expect(master.value, isFalse);
    for (final key in const [
      'self-trade-guard-conflict-resolution',
      'self-trade-guard-auto-apply',
      'self-trade-guard-missed-action',
    ]) {
      final tile = tester.widget<SwitchListTile>(find.byKey(ValueKey(key)));
      expect(tile.value, isFalse);
      expect(tile.onChanged, isNull);
    }

    // 마스터 on → 저장 + 하위 토글 활성.
    await tester.ensureVisible(
      find.byKey(const ValueKey('self-trade-guard-enabled')),
    );
    await tester.tap(find.byKey(const ValueKey('self-trade-guard-enabled')));
    await tester.pumpAndSettle();

    expect(store.guard.enabled, isTrue);
    final conflictTile = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('self-trade-guard-conflict-resolution')),
    );
    expect(conflictTile.onChanged, isNotNull);

    // 하위 토글 on → 저장.
    await tester.ensureVisible(
      find.byKey(const ValueKey('self-trade-guard-missed-action')),
    );
    await tester.tap(
      find.byKey(const ValueKey('self-trade-guard-missed-action')),
    );
    await tester.pumpAndSettle();
    expect(store.guard.missedActionAdjustEnabled, isTrue);
    expect(store.guard.conflictResolutionEnabled, isFalse);
    expect(store.guard.autoApplyEnabled, isFalse);
  });

  testWidgets('집행예외 카드 — guard off면 렌더링 자체가 없다(변화 0)', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          kisSelfTradeGuardProvider.overrideWith(
            (ref) async => KisSelfTradeGuardSettings.defaults,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: DongpaExecutionExceptionCard()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('집행예외'), findsNothing);
    expect(
      find.byKey(const ValueKey('dongpa-execution-exception-card')),
      findsNothing,
    );
  });

  testWidgets('집행예외 카드 — 누락보정 on이면 목록·기록 진입점·확인 후 삭제', (tester) async {
    final store = _FakeExecutionExceptionStore([
      DongpaExecutionException(
        id: DongpaExecutionException.buySkippedId(
          'dongpa_soxl',
          DateTime(2026, 8, 4),
        ),
        type: DongpaExecutionExceptionType.buySkipped,
        date: DateTime(2026, 8, 4),
        reason: 'self_trade_guard',
      ),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          kisSelfTradeGuardProvider.overrideWith(
            (ref) async => const KisSelfTradeGuardSettings(
              enabled: true,
              missedActionAdjustEnabled: true,
            ),
          ),
          dongpaExecutionExceptionStoreProvider.overrideWithValue(store),
        ],
        child: const MaterialApp(
          home: Scaffold(body: DongpaExecutionExceptionCard()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('집행예외'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('execution-exception-add-buy-skipped')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('execution-exception-add-sell-missed')),
      findsOneWidget,
    );
    expect(find.textContaining('매수 스킵'), findsOneWidget);

    // 삭제는 확인 다이얼로그를 거쳐야만 실행된다.
    const id = 'buyskip-dongpa_soxl-2026-08-04';
    await tester.tap(
      find.byKey(const ValueKey('execution-exception-remove-$id')),
    );
    await tester.pumpAndSettle();
    expect(find.text('기록 삭제'), findsOneWidget);
    expect(store.removedId, isNull);

    await tester.tap(
      find.byKey(const ValueKey('execution-exception-delete-$id')),
    );
    await tester.pumpAndSettle();
    expect(store.removedId, id);
  });
}
