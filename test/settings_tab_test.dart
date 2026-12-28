import 'package:trade_bot/data/repositories/config_repository.dart';
import 'package:trade_bot/data/repositories/kiwoom_config_repository.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_connection_probe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/data/auth/app_lock_service.dart';
import 'package:trade_bot/data/repositories/broker_selection_store.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/kiwoom_config.dart';
import 'package:trade_bot/data/notifications/notification_scheduler.dart';
import 'package:trade_bot/data/repositories/notification_settings_repository.dart';
import 'package:trade_bot/data/repositories/security_settings_repository.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/config/notification_settings.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/settings/settings_tab.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/notification_provider.dart';
import 'package:trade_bot/providers/security_provider.dart';

class _FredSettings extends Fake implements ConfigRepository {
  String value = 'old-local-value';
  int saves = 0;
  int deletes = 0;
  bool fail = false;

  @override
  Future<String> loadFredApiKey() async => value;

  @override
  Future<void> saveFredApiKey(String apiKey) async {
    if (fail) throw StateError('fixture storage error with $apiKey');
    saves++;
    value = apiKey;
  }

  @override
  Future<void> deleteFredApiKey() async {
    deletes++;
    value = '';
  }
}

class _DraftKiwoom extends Fake implements KiwoomConfigRepository {
  var current = const KiwoomConfig(
    environment: 'mock',
    appkey: 'fixture',
    secretkey: 'fixture',
    accountNo: '00004821',
  );
  final writes = <KiwoomConfig>[];
  @override
  Future<KiwoomConfig?> loadKiwoomConfig() async => current;
  @override
  Future<KiwoomConfig> resolveDraft(KiwoomConfig config) async => current;
  @override
  Future<void> saveKiwoomConfig(KiwoomConfig config) async {
    current = config;
    writes.add(config);
  }
}

class _SelectedKiwoom extends BrokerSelectionStore {
  @override
  Future<BrokerId?> load() async => BrokerId.kiwoom;
}

class _FakeAppLockService extends AppLockService {
  bool succeeds = false;
  @override
  Future<bool> authenticate({required String reason}) async => succeeds;
}

class _FakeNotificationSettingsRepository
    extends NotificationSettingsRepository {
  _FakeNotificationSettingsRepository(this.settings);

  NotificationSettings settings;
  NotificationSettings? saved;

  @override
  Future<NotificationSettings?> load() async => settings;

  @override
  Future<void> save(NotificationSettings settings) async {
    saved = settings;
    this.settings = settings;
  }
}

class _FakeNotificationScheduler extends DongpaNotificationScheduler {
  _FakeNotificationScheduler() : super(location: tz.getLocation('UTC'));

  NotificationSettings? rescheduled;
  DongpaNotificationProfile? rescheduledProfile;
  DongpaNotificationKind? testNotificationKind;
  var permissionRequested = false;

  @override
  Future<void> reschedule(
    NotificationSettings settings, {
    DongpaNotificationProfile? profile,
  }) async {
    rescheduled = settings;
    rescheduledProfile = profile;
  }

  @override
  Future<DongpaNotificationPermissionState> requestPermissions() async {
    permissionRequested = true;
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
  Future<void> showTestNotification(DongpaNotificationKind kind) async {
    testNotificationKind = kind;
  }
}

class _FakeSecuritySettingsRepository extends SecuritySettingsRepository {
  _FakeSecuritySettingsRepository(this.settings);

  SecuritySettings settings;
  SecuritySettings? saved;

  @override
  Future<SecuritySettings> load() async => settings;

  @override
  Future<void> save(SecuritySettings settings) async {
    saved = settings;
    this.settings = settings;
  }
}

class _FakeStrategyStore extends StrategySettingsStore {
  _FakeStrategyStore(this._states);

  List<StrategyRunState> _states;
  List<StrategyRunState>? savedRunStates;

  @override
  Future<List<StrategyRunState>> loadRunStates() async => _states;

  @override
  Future<void> saveRunStates(List<StrategyRunState> states) async {
    savedRunStates = states;
    _states = states;
  }
}

DongpaState _dongpaStateWithNotificationTargets() {
  const mobileSummary = DongpaMobileSummary(
    season: 1,
    buyCount: 1,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 10,
    unrealizedBuyPnlRate: 2,
    unrealizedCapitalPnlRate: 0.1,
  );
  return DongpaState(
    records: const [],
    prices: const [],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 10,
    cashBalance: 9500,
    totalAssets: 10010,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0.1,
      openPositionCount: 1,
      pendingPositionCount: 1,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 500,
    ),
    mobileSummary: mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '2026-05-18',
      previousTradingDate: '2026-05-15',
      season: 1,
      tradingDay: 2,
      holdingQty: 10,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 10,
        totalAssets: 10010,
        assetPnlRate: 0.1,
      ),
    ),
    orderLines: const [
      DongpaOrderLine(
        orderType: 'SELL_LOC',
        price: 45,
        qty: 10,
        sourceDate: '2026-05-15',
        reservationDate: '2026-06-14',
        stopLossDate: '2026-06-15',
      ),
    ],
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

final _matchedAccountSnapshot = AccountSnapshot(
  environment: 'mock',
  fetchedAt: DateTime(2026, 5, 18),
  balance: const AccountBalance(
    cashUsd: 9580,
    totalEvalUsd: 430,
    unrealizedPnlUsd: 10,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'NASD',
        qty: '10',
        avgPrice: 42,
        evalUsd: 430,
        pnlUsd: 10,
      ),
    ],
  ),
  pendingOrders: const [
    PendingOrder(
      orderNo: 'P1',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '10',
      remainingQty: '10',
      price: 45,
      orderTime: '090000',
    ),
  ],
  filledOrders: const [],
);

void main() {
  setUpAll(tzdata.initializeTimeZones);

  testWidgets('오늘 → 차단 설정은 항목만 펼치고, 다시 연결 설정으로 이동할 수 있다', (t) async {
    var writes = 0;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          settingsFocusProvider.overrideWith((_) => SettingsFocus.halt),
          kisConfigProvider.overrideWith((_) async => null),
          kiwoomConfigProvider.overrideWith((_) async => null),
          strategyRunStatesProvider.overrideWith((_) async => []),
          haltTrippedProvider.overrideWith((_) async => true),
          haltReasonProvider.overrideWith((_) async => '점검 중'),
          haltSwitchProvider.overrideWith((_) {
            writes++;
            throw StateError('no actions');
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsTab())),
      ),
    );
    await t.pumpAndSettle();
    final state = ProviderScope.containerOf(
      t.element(find.byType(SettingsTab)),
      listen: false,
    );
    final toggle = find.byKey(const ValueKey('kill-switch-halt-sentinel'));
    final safety = find.widgetWithText(ChoiceChip, '운용·안전');
    expect(t.widget<ChoiceChip>(safety).selected, isTrue);
    expect(t.widget<SwitchListTile>(toggle).value, isTrue);
    expect(find.text('점검 중'), findsOneWidget);
    expect(state.read(settingsFocusProvider), isNull);
    state.read(settingsFocusProvider.notifier).state = SettingsFocus.connection;
    await t.pumpAndSettle();
    expect(
      t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '계좌 연결')).selected,
      isTrue,
    );
    expect(toggle, findsNothing);
    state.read(settingsFocusProvider.notifier).state = SettingsFocus.halt;
    await t.pumpAndSettle();
    expect(t.widget<SwitchListTile>(toggle).value, isTrue);
    expect(writes, 0);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'checking a draft and canceling its masked confirmation keep the saved profile',
    (t) async {
      final repo = _DraftKiwoom();
      var succeeds = false;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            brokerSelectionStoreProvider.overrideWithValue(_SelectedKiwoom()),
            kiwoomConfigRepositoryProvider.overrideWithValue(repo),
            kisConfigProvider.overrideWith((_) async => null),
            kiwoomDraftProbeProvider.overrideWithValue((config) async {
              if (!succeeds) throw StateError('offline fixture');
              return const KiwoomConnectionProbeResult(
                steps: [],
                skippedOptionalCheck: false,
              );
            }),
            activeBrokerRepositoryProvider.overrideWith((_) async => null),
            accountSnapshotProvider.overrideWith((_) async => null),
            strategyRunStatesProvider.overrideWith((_) async => []),
            haltTrippedProvider.overrideWith((_) async => false),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsTab())),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      }

      await tap(find.widgetWithText(ChoiceChip, '계좌 연결'));
      await tap(find.text('연결 (키움)'));
      final probe = find.byKey(const ValueKey('kiwoom-test-connection'));
      final save = find.byKey(const ValueKey('kiwoom-save'));
      await tap(probe);
      expect(find.textContaining('입력값 연결 검사 실패'), findsAtLeastNWidgets(1));
      expect(t.widget<ElevatedButton>(save).onPressed, isNull);
      succeeds = true;
      await tap(probe);
      await tap(save);
      expect(find.text('키움증권 연결 적용'), findsOneWidget);
      final confirmation = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: confirmation,
          matching: find.textContaining('****4821'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: confirmation,
          matching: find.textContaining('00004821'),
        ),
        findsNothing,
      );
      await tap(find.text('취소'));
      expect(repo.writes, isEmpty);
      await tap(save);
      await tap(find.text('이 계좌 적용'));
      expect(repo.writes, hasLength(1));
      expect(t.widget<ElevatedButton>(save).onPressed, isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'FRED save never clears an existing key; deletion needs confirmation',
    (t) async {
      await t.binding.setSurfaceSize(const Size(440, 1800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final storage = _FredSettings();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            configRepositoryProvider.overrideWithValue(storage),
            kisConfigProvider.overrideWith((_) async => null),
            kiwoomConfigProvider.overrideWith((_) async => null),
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            activeBrokerRepositoryProvider.overrideWith((_) async => null),
            strategyRunStatesProvider.overrideWith((_) async => []),
            haltTrippedProvider.overrideWith((_) async => true),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsTab())),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap(find.text('FRED API'));
      final field = find.descendant(
        of: find.byKey(const ValueKey('fred-api-key-field')),
        matching: find.byType(TextField),
      );
      final save = find.byKey(const ValueKey('fred-api-key-save'));
      final delete = find.byKey(const ValueKey('fred-api-key-delete'));
      final editor = t.widget<TextField>(field);
      expect(editor.obscureText, isTrue);
      expect(editor.enableIMEPersonalizedLearning, isFalse);
      expect(editor.controller!.text, isEmpty);
      await t.enterText(field, '  ');
      await t.pumpAndSettle();
      expect(t.widget<ElevatedButton>(save).onPressed, isNull);
      expect(storage.value, 'old-local-value');
      await tap(delete);
      await tap(find.text('취소'));
      expect(storage.deletes, 0);
      expect(storage.saves, 0);

      storage.fail = true;
      await t.enterText(field, 'new-local-value');
      await t.pumpAndSettle();
      await tap(save);
      expect(find.textContaining('보안 저장소를 확인하세요.'), findsOneWidget);
      expect(find.textContaining('fixture storage error'), findsNothing);
      expect(storage.value, 'old-local-value');
      storage.fail = false;
      await tap(save);
      expect(storage.saves, 1);
      expect(storage.value, 'new-local-value');
      expect(t.widget<TextField>(field).controller!.text, isEmpty);
      await tap(delete);
      await tap(find.byKey(const ValueKey('fred-confirm-delete')));
      expect(storage.deletes, 1);
      expect(storage.value, isEmpty);
      expect(delete, findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'failed credential read keeps safety controls and retries only the affected broker',
    (t) async {
      var kisReads = 0, kiwoomReads = 0;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            kisConfigProvider.overrideWith((_) async {
              if (++kisReads == 1) throw StateError('offline fixture');
              return null;
            }),
            kiwoomConfigProvider.overrideWith((_) async {
              kiwoomReads++;
              return null;
            }),
            strategyRunStatesProvider.overrideWith((_) async => []),
            haltTrippedProvider.overrideWith((_) async => true),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsTab())),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('한국투자증권 연결 설정을 읽지 못했습니다.'), findsOneWidget);
      final safety = find.widgetWithText(ChoiceChip, '운용·안전');
      await t.tap(safety);
      await t.pumpAndSettle();
      expect(find.text('전 전략 미리보기 전용'), findsOneWidget);
      expect(find.text('신규 실주문 차단'), findsOneWidget);
      expect(find.text('운용 중 0건'), findsNothing);
      await t.tap(find.widgetWithText(ChoiceChip, '계좌 연결'));
      await t.pumpAndSettle();
      final retry = find.text('설정 다시 읽기');
      await t.ensureVisible(retry);
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(find.text('설정 다시 읽기'), findsNothing);
      expect(kisReads, 2);
      expect(kiwoomReads, 1);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'settings overview follows the saved Kiwoom environment and masked account',
    (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            brokerSelectionStoreProvider.overrideWithValue(_SelectedKiwoom()),
            kisConfigProvider.overrideWith(
              (_) async => const KisConfig(
                environment: 'mock',
                appkey: 'fixture',
                appsecret: 'fixture',
                accountNo: '00001111',
                accountProductCode: '01',
              ),
            ),
            kiwoomConfigProvider.overrideWith(
              (_) async => const KiwoomConfig(
                environment: 'real',
                appkey: 'fixture',
                secretkey: 'fixture',
                accountNo: '00004821',
              ),
            ),
            activeBrokerRepositoryProvider.overrideWith((_) async => null),
            accountSnapshotProvider.overrideWith((_) async => null),
            strategyRunStatesProvider.overrideWith((_) async => []),
            haltTrippedProvider.overrideWith((_) async => false),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsTab())),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ChoiceChip, '운용·안전'));
      await t.pumpAndSettle();
      expect(find.text('키움증권'), findsOneWidget);
      expect(find.text('실전투자 · ****4821'), findsOneWidget);
      expect(find.textContaining('1111'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Settings shows Dongpa operation settings handoff', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final notificationRepository = _FakeNotificationSettingsRepository(
      NotificationSettings.defaults.copyWith(
        enabled: false,
        accountReconciliationReminder: true,
      ),
    );
    final notificationScheduler = _FakeNotificationScheduler();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kiwoomConfigProvider.overrideWith((ref) async => null),
          dongpaConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig.copyWith(
              initialCapital: 25000,
              seedSplit: 10,
              changeDateAt6am: true,
            ),
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithNotificationTargets(),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          notificationSettingsRepositoryProvider.overrideWithValue(
            notificationRepository,
          ),
          notificationSchedulerProvider.overrideWithValue(
            notificationScheduler,
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('KIS API 키'), findsOneWidget);
    expect(find.text('계좌 정보'), findsOneWidget);
    expect(find.text('동파 운용 바로가기'), findsOneWidget);
    expect(find.text('알림 설정'), findsOneWidget);
    expect(find.text('설정 요약'), findsOneWidget);
    expect(find.text('백업'), findsOneWidget);

    final backupHeaderFinder = find.text('백업');
    await tester.ensureVisible(backupHeaderFinder);
    await tester.tap(backupHeaderFinder);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('API 키와 계좌 식별 키는 백업에 포함되지 않습니다.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('backup-export-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-import-button')), findsOneWidget);

    await tester.tap(find.text('동파 운용 바로가기'));
    await tester.pumpAndSettle();

    expect(find.text('시작 금액'), findsNothing);
    expect(find.text('분할 수'), findsNothing);
    expect(find.text('전략에서 동파법 설정 열기'), findsOneWidget);

    await tester.tap(find.text('알림 설정'));
    await tester.pumpAndSettle();

    expect(find.text('알림 사용'), findsOneWidget);
    expect(find.text('오늘 주문 알림'), findsOneWidget);
    expect(find.text('브로커 체크리스트 알림'), findsOneWidget);
    expect(find.text('계좌 대사 알림'), findsOneWidget);
    expect(find.text('알림 시간'), findsOneWidget);
    expect(find.text('예약 미리보기'), findsOneWidget);
    expect(find.text('알림 꺼짐'), findsOneWidget);
    expect(find.text('테스트 알림 보내기'), findsOneWidget);

    await tester.tap(find.widgetWithText(SwitchListTile, '알림 사용'));
    await tester.pumpAndSettle();
    expect(find.text('권한 정상 · 정확한 예약 가능'), findsOneWidget);
    expect(find.text('운용 상태 기준: 오늘 주문, 브로커 확인'), findsOneWidget);
    expect(find.textContaining('오늘 주문 확인'), findsWidgets);
    expect(find.textContaining('브로커 체크리스트 확인'), findsWidgets);

    expect(find.text('보호 장치 발동 알림'), findsOneWidget);
    expect(find.text('주문 해소 결과 알림'), findsOneWidget);
    expect(find.text('시세 데이터 지연 알림'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('notification-protection-alert')),
    );
    await tester.tap(
      find.byKey(const ValueKey('notification-order-resolution-alert')),
    );
    await tester.tap(
      find.byKey(const ValueKey('notification-price-stale-alert')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('notification-test-send')));
    await tester.pumpAndSettle();
    expect(
      notificationScheduler.testNotificationKind,
      DongpaNotificationKind.dailyOrder,
    );
    expect(find.text('테스트 알림을 보냈습니다'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('notification-settings-save')));
    await tester.pumpAndSettle();

    expect(notificationRepository.saved, isNotNull);
    expect(notificationRepository.saved!.enabled, isTrue);
    expect(notificationRepository.saved!.dailyOrderReminder, isTrue);
    expect(notificationRepository.saved!.brokerChecklistReminder, isTrue);
    expect(notificationRepository.saved!.protectionAlert, isTrue);
    expect(notificationRepository.saved!.orderResolutionAlert, isTrue);
    expect(notificationRepository.saved!.priceStaleAlert, isTrue);
    expect(notificationScheduler.permissionRequested, isTrue);
    expect(notificationScheduler.rescheduled?.enabled, isTrue);
    expect(notificationScheduler.rescheduledProfile?.dailyOrderActive, isTrue);
    expect(
      notificationScheduler.rescheduledProfile?.brokerChecklistActive,
      isTrue,
    );
    expect(
      notificationScheduler.rescheduledProfile?.accountReconciliationActive,
      isFalse,
    );
  });

  testWidgets('kill switch demotes all strategies to preview_only', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final strategyStore = _FakeStrategyStore([
      const StrategyRunState(
        strategyId: 'dongpa_soxl',
        mode: 'operating',
        notes: [],
      ),
      const StrategyRunState(
        strategyId: 'legacy_accumulation',
        mode: 'paper_enabled',
        notes: [],
      ),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kiwoomConfigProvider.overrideWith((ref) async => null),
          dongpaConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithNotificationTargets(),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          strategySettingsStoreProvider.overrideWithValue(strategyStore),
          notificationSettingsRepositoryProvider.overrideWithValue(
            _FakeNotificationSettingsRepository(
              NotificationSettings.defaults.copyWith(enabled: false),
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(
            _FakeNotificationScheduler(),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsTab())),
      ),
    );
    await tester.pumpAndSettle();

    // 운용 중 상태 — 스위치 OFF, 활성 2건 표기.
    final headerFinder = find.text('미리보기 외 전략 2개');
    expect(headerFinder, findsOneWidget);

    // 패널을 펼쳐 스위치를 빌드시킨다(ExpansionTile 기본 접힘).
    await tester.ensureVisible(headerFinder);
    await tester.tap(headerFinder);
    await tester.pumpAndSettle();

    final switchFinder = find.byKey(const ValueKey('kill-switch-halt-all'));
    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    // 전 전략이 preview_only로 강등되어 저장됨.
    expect(strategyStore.savedRunStates, isNotNull);
    expect(
      strategyStore.savedRunStates!.every((s) => s.mode == 'preview_only'),
      isTrue,
    );
    expect(find.text('전 전략 미리보기 전용'), findsOneWidget);
  });

  testWidgets('security section toggles app lock and screen protection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final securityRepository = _FakeSecuritySettingsRepository(
      SecuritySettings.defaults,
    );
    final authentication = _FakeAppLockService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          kisConfigProvider.overrideWith(
            (ref) async => const KisConfig(
              environment: 'mock',
              appkey: 'appkey',
              appsecret: 'secret',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kiwoomConfigProvider.overrideWith((ref) async => null),
          dongpaConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithNotificationTargets(),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async => _matchedAccountSnapshot,
          ),
          securitySettingsRepositoryProvider.overrideWithValue(
            securityRepository,
          ),
          appLockServiceProvider.overrideWithValue(authentication),
          notificationSettingsRepositoryProvider.overrideWithValue(
            _FakeNotificationSettingsRepository(
              NotificationSettings.defaults.copyWith(enabled: false),
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(
            _FakeNotificationScheduler(),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsTab())),
      ),
    );
    await tester.pumpAndSettle();

    // 기본값: 앱 잠금 꺼짐 안내.
    expect(find.text('앱 잠금 꺼짐'), findsOneWidget);

    final headerFinder = find.text('앱 잠금 꺼짐');
    await tester.ensureVisible(headerFinder);
    await tester.tap(headerFinder);
    await tester.pumpAndSettle();

    final appLockSwitch = find.byKey(const ValueKey('security-app-lock'));
    await tester.ensureVisible(appLockSwitch);
    await tester.tap(appLockSwitch);
    await tester.pumpAndSettle();

    expect(securityRepository.saved, isNull);
    expect(find.text('앱 잠금 꺼짐'), findsOneWidget);
    authentication.succeeds = true;
    await tester.tap(appLockSwitch);
    await tester.pumpAndSettle();

    expect(securityRepository.saved?.appLockEnabled, isTrue);
    expect(securityRepository.saved?.screenProtectionEnabled, isTrue);
    expect(find.text('앱 잠금 사용 중'), findsOneWidget);

    final screenProtectionSwitch = find.byKey(
      const ValueKey('security-screen-protection'),
    );
    await tester.ensureVisible(screenProtectionSwitch);
    await tester.tap(screenProtectionSwitch);
    await tester.pumpAndSettle();

    expect(securityRepository.saved?.appLockEnabled, isTrue);
    expect(securityRepository.saved?.screenProtectionEnabled, isFalse);
  });
}
