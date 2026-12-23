import 'package:shared_preferences/shared_preferences.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/data/notifications/notification_scheduler.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/notification_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_data_health.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/protections/protection_models.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/event_notification_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/notification_provider.dart';
import 'package:trade_bot/providers/protection_provider.dart';

class _RecordingScheduler extends DongpaNotificationScheduler {
  _RecordingScheduler() : super(location: tz.getLocation('UTC'));

  final routes = <String?>[];
  final calls = <({DongpaNotificationKind kind, String title, String body})>[];

  @override
  Future<bool> showEventNotification({
    required DongpaNotificationKind kind,
    required String title,
    required String body,
    String? eventKey,
    String? orderId,
    String? resolutionRoute,
  }) async {
    routes.add(resolutionRoute);
    calls.add((kind: kind, title: title, body: body));
    return true;
  }
}

class _FakeTrackedOrderStore extends TrackedOrderStore {
  _FakeTrackedOrderStore(this.orders);

  List<TrackedOrder> orders;

  @override
  Future<List<TrackedOrder>> load() async => orders;
}

AccountSnapshot _snapshot({
  List<FilledOrder> filled = const [],
  List<PendingOrder> pending = const [],
}) => AccountSnapshot(
  environment: 'mock',
  fetchedAt: DateTime(2026, 7, 15),
  balance: const AccountBalance(
    cashUsd: 1000,
    totalEvalUsd: 1000,
    unrealizedPnlUsd: 0,
    positions: [],
  ),
  pendingOrders: pending,
  filledOrders: filled,
);

TrackedOrder _unresolvedOrder({String id = 'o1'}) => TrackedOrder(
  id: id,
  phase: OrderPhase.submitted,
  method: 'LOC',
  side: OrderSide.buy,
  qty: 10,
  price: 20,
  createdAt: DateTime(2026, 7, 15),
  history: [
    PhaseTransition(
      from: OrderPhase.validated,
      to: OrderPhase.submitted,
      at: DateTime(2026, 7, 15),
      note: '[결과불명] 응답 타임아웃',
    ),
  ],
  orderNo: null,
);

void main() {
  setUpAll(tzdata.initializeTimeZones);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('NotificationSettings backward compatibility', () {
    test('구버전 JSON(신규 키 없음) 로드 시 3개 토글 모두 false', () {
      final legacyJson = {
        'enabled': true,
        'daily_order_reminder': true,
        'broker_checklist_reminder': true,
        'account_reconciliation_reminder': false,
        'reminder_hour': 8,
        'reminder_minute': 30,
        'skip_weekends': true,
      };

      final settings = NotificationSettings.fromJson(legacyJson);

      expect(settings.protectionAlert, isFalse);
      expect(settings.orderResolutionAlert, isFalse);
      expect(settings.priceStaleAlert, isFalse);
    });

    test('신규 키가 저장된 JSON은 값 그대로 복원된다', () {
      final json = NotificationSettings.defaults
          .copyWith(
            protectionAlert: true,
            orderResolutionAlert: true,
            priceStaleAlert: true,
          )
          .toJson();

      final settings = NotificationSettings.fromJson(json);

      expect(settings.protectionAlert, isTrue);
      expect(settings.orderResolutionAlert, isTrue);
      expect(settings.priceStaleAlert, isTrue);
    });

    test('kind id는 기존 1-4 불변, 신규는 5-7', () {
      expect(DongpaNotificationKind.dailyOrder.typeId, 1);
      expect(DongpaNotificationKind.brokerChecklist.typeId, 2);
      expect(DongpaNotificationKind.accountReconciliation.typeId, 3);
      expect(DongpaNotificationKind.locDeadline.typeId, 4);
      expect(DongpaNotificationKind.protectionTriggered.typeId, 5);
      expect(DongpaNotificationKind.orderResolution.typeId, 6);
      expect(DongpaNotificationKind.priceStale.typeId, 7);
    });
  });

  group('protectionAlertHookProvider', () {
    test('토글 off면 잠금이 있어도 발송하지 않는다', () async {
      final scheduler = _RecordingScheduler();
      final container = ProviderContainer(
        overrides: [
          notificationSettingsProvider.overrideWith(
            (ref) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              protectionAlert: false,
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(scheduler),
          activeProtectionLockProvider.overrideWith(
            (ref) async =>
                ProtectionVerdict.lock('circuit_breaker', reason: '손실 한도 초과'),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(protectionAlertHookProvider.future);

      expect(scheduler.calls, isEmpty);
    });

    test('무잠금→잠금 전이 시 1회 발송하고, 같은 verdict 유지 중엔 재발송하지 않는다', () async {
      final scheduler = _RecordingScheduler();
      final container = ProviderContainer(
        overrides: [
          notificationSettingsProvider.overrideWith(
            (ref) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              protectionAlert: true,
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(scheduler),
          activeProtectionLockProvider.overrideWith(
            (ref) async =>
                ProtectionVerdict.lock('circuit_breaker', reason: '손실 한도 초과'),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(protectionAlertHookProvider.future);
      container.invalidate(protectionAlertHookProvider);
      await container.read(protectionAlertHookProvider.future);

      expect(scheduler.calls, hasLength(1));
      expect(
        scheduler.calls.single.kind,
        DongpaNotificationKind.protectionTriggered,
      );
      expect(scheduler.calls.single.body, '손실 한도 초과');
    });
  });

  group('orderResolutionAlertHookProvider', () {
    test('토글 off면 해소 대상이 있어도 발송하지 않는다', () async {
      final scheduler = _RecordingScheduler();
      final container = ProviderContainer(
        overrides: [
          notificationSettingsProvider.overrideWith(
            (ref) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              orderResolutionAlert: false,
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(scheduler),
          accountSnapshotProvider.overrideWith(
            (ref) async => _snapshot(
              filled: [
                const FilledOrder(
                  orderNo: 'n1',
                  symbol: 'SOXL',
                  exchange: 'NASD',
                  side: 'buy',
                  ordQty: '10',
                  filledQty: '10',
                  filledPrice: 20,
                  orderTime: '093000',
                ),
              ],
            ),
          ),
          orderAccountScopeProvider.overrideWith(
            (_) async => const OrderAccountScope(
              broker: BrokerId.kis,
              environment: 'mock',
              accountId: 'fixture',
            ),
          ),
          trackedOrderStoreProvider.overrideWithValue(
            _FakeTrackedOrderStore([
              _unresolvedOrder().annotate(
                '[대사] 미체결 확인 (주문번호 n1)',
                DateTime(2026, 7, 15, 12),
              ),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(orderResolutionAlertHookProvider.future);

      expect(scheduler.calls, isEmpty);
    });

    test('같은 해소 배치는 2번 watch해도 1회만 발송된다(멱등)', () async {
      final scheduler = _RecordingScheduler();
      final snapshot = _snapshot(
        filled: [
          const FilledOrder(
            orderNo: 'n1',
            symbol: 'SOXL',
            exchange: 'NASD',
            side: 'buy',
            ordQty: '10',
            filledQty: '10',
            filledPrice: 20,
            orderTime: '093000',
          ),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          notificationSettingsProvider.overrideWith(
            (ref) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              orderResolutionAlert: true,
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(scheduler),
          accountSnapshotProvider.overrideWith((ref) async => snapshot),
          orderAccountScopeProvider.overrideWith(
            (_) async => const OrderAccountScope(
              broker: BrokerId.kis,
              environment: 'mock',
              accountId: 'fixture',
            ),
          ),
          trackedOrderStoreProvider.overrideWithValue(
            _FakeTrackedOrderStore([
              _unresolvedOrder().annotate(
                '[대사] 미체결 확인 (주문번호 n1)',
                DateTime(2026, 7, 15, 12),
              ),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(orderResolutionAlertHookProvider.future);
      container.invalidate(orderResolutionAlertHookProvider);
      await container.read(orderResolutionAlertHookProvider.future);

      expect(scheduler.calls, hasLength(1));
      expect(
        scheduler.calls.single.body,
        '체결 0건 · 부분체결 0건 · 미체결 1건 · 확인 필요 0건',
      );
      expect(
        scheduler.calls.single.kind,
        DongpaNotificationKind.orderResolution,
      );
    });
  });

  test('계좌별로 서로 다른 시각의 결과를 묶고 재시작 후 중복 발송하지 않는다', () async {
    final scheduler = _RecordingScheduler();
    final history = _FakeTrackedOrderStore([
      for (final id in [1, 2])
        _unresolvedOrder(
          id: 'fixture-$id',
        ).annotate('[대사] 미체결 확인', DateTime.utc(2026, 11, 16, 12, id)),
    ]);
    Future<void> run(String scope) async {
      final c = ProviderContainer(
        overrides: [
          notificationSettingsProvider.overrideWith(
            (_) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              orderResolutionAlert: true,
            ),
          ),
          orderAccountScopeProvider.overrideWith(
            (_) async => OrderAccountScope(
              broker: BrokerId.kis,
              environment: 'mock',
              accountId: scope,
            ),
          ),
          trackedOrderStoreProvider.overrideWithValue(history),
          notificationSchedulerProvider.overrideWithValue(scheduler),
        ],
      );
      try {
        await c.read(orderResolutionAlertHookProvider.future);
      } finally {
        c.dispose();
      }
    }

    await run('first');
    await run('first');
    expect(scheduler.calls, hasLength(1));
    expect(Uri.parse(scheduler.routes.single!).queryParametersAll['order'], [
      'fixture-1',
      'fixture-2',
    ]);
    await run('second');
    expect(scheduler.calls, hasLength(2));
    expect(scheduler.routes.first, isNot(scheduler.routes.last));
  });

  group('priceStaleAlertHookProvider', () {
    DongpaDataHealth healthOf(bool stale) => DongpaDataHealth(
      lastPriceDate: DateTime(2026, 7, 10),
      expectedLastTradingDay: DateTime(2026, 7, 14),
      isPriceStale: stale,
      staleDays: stale ? 2 : 0,
      missingDates: const [],
      calendarExpiring: false,
      calendarCoverageEnd: DateTime(2026, 12, 31),
    );

    test('토글 off면 stale이어도 발송하지 않는다', () async {
      final scheduler = _RecordingScheduler();
      final container = ProviderContainer(
        overrides: [
          notificationSettingsProvider.overrideWith(
            (ref) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              priceStaleAlert: false,
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(scheduler),
          dongpaDataHealthProvider.overrideWith((ref) async => healthOf(true)),
        ],
      );
      addTearDown(container.dispose);

      await container.read(priceStaleAlertHookProvider.future);

      expect(scheduler.calls, isEmpty);
    });

    test('같은 stale 구간은 재발송하지 않는다', () async {
      final scheduler = _RecordingScheduler();
      final container = ProviderContainer(
        overrides: [
          notificationSettingsProvider.overrideWith(
            (ref) async => NotificationSettings.defaults.copyWith(
              enabled: true,
              priceStaleAlert: true,
            ),
          ),
          notificationSchedulerProvider.overrideWithValue(scheduler),
          dongpaDataHealthProvider.overrideWith((ref) async => healthOf(true)),
        ],
      );
      addTearDown(container.dispose);

      await container.read(priceStaleAlertHookProvider.future);
      container.invalidate(priceStaleAlertHookProvider);
      await container.read(priceStaleAlertHookProvider.future);

      expect(scheduler.calls, hasLength(1));
      expect(scheduler.calls.single.kind, DongpaNotificationKind.priceStale);
    });
  });
}
