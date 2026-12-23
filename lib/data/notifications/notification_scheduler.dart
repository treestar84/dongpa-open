import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/nyse/nyse_calendar_store.dart';
import '../../core/time.dart';
import '../../domain/orders/session_timeline.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../core/date_format.dart';
import '../../domain/config/notification_settings.dart';

const _androidNotificationIcon = 'ic_dongpa_notification';

enum DongpaNotificationKind {
  dailyOrder(1, '오늘 주문 확인', 'Today 탭에서 주문 후보와 브로커 준비 행을 확인하세요.'),
  brokerChecklist(2, '브로커 체크리스트 확인', '예약 주문과 손절/MOC 경고를 확인하세요.'),
  accountReconciliation(3, '계좌 대사 확인', 'KIS 계좌와 동파 로컬 상태의 수량/주문 차이를 확인하세요.'),
  locDeadline(4, 'LOC/MOC 제출 마감 임박', '미국 거래일의 거래소·주문 유형별 마감 시각을 확인하세요.'),
  // 5-7: 이벤트 구동 즉시 알림(showEventNotification 전용). 기존 1-4는
  // 시간 예약 알림이라 id를 바꾸지 않는다.
  protectionTriggered(5, '보호 장치 발동', '매수 주문이 일시 차단되었습니다.'),
  orderResolution(6, '주문 해소 결과 확인', '결과불명 주문의 대사 판정이 갱신되었습니다.'),
  priceStale(7, '시세 데이터 지연', '최신 거래일 가격이 아직 반영되지 않았습니다.');

  const DongpaNotificationKind(this.typeId, this.title, this.body);

  final int typeId;
  final String title;
  final String body;
}

class DongpaNotificationPlan {
  const DongpaNotificationPlan({
    required this.id,
    required this.kind,
    required this.scheduledAt,
  });

  final int id;
  final DongpaNotificationKind kind;
  final tz.TZDateTime scheduledAt;

  String get title => kind.title;
  String get body {
    if (kind != DongpaNotificationKind.locDeadline) return kind.body;
    final day = toEt(scheduledAt);
    String cutoff(String method) {
      final minute = closeOrderCutoffMinute(day, method: method)!;
      return hourMinute(
        DateTime.utc(day.year, day.month, day.day, minute ~/ 60, minute % 60),
      );
    }

    return "일반 LOC ${cutoff('LOC')} ET · MOC ${cutoff('MOC')} ET. 증권사·거래소별 접수 마감을 확인하세요.";
  }

  String get payload => kind.name;
}

class DongpaNotificationPermissionState {
  const DongpaNotificationPermissionState({
    required this.notificationsEnabled,
    required this.exactAlarmsEnabled,
  });

  final bool notificationsEnabled;
  final bool exactAlarmsEnabled;

  bool get canScheduleExact => notificationsEnabled && exactAlarmsEnabled;
}

class DongpaNotificationProfile {
  const DongpaNotificationProfile({
    required this.dailyOrderActive,
    required this.brokerChecklistActive,
    required this.accountReconciliationActive,
  });

  final bool dailyOrderActive;
  final bool brokerChecklistActive;
  final bool accountReconciliationActive;

  bool allows(DongpaNotificationKind kind) => switch (kind) {
    DongpaNotificationKind.dailyOrder => dailyOrderActive,
    DongpaNotificationKind.brokerChecklist => brokerChecklistActive,
    DongpaNotificationKind.accountReconciliation => accountReconciliationActive,
    // LOC 마감 알림은 dongpaState 프로필과 무관하게 시간(거래일)만으로
    // 게이팅한다 — 설정 자체가 켜져 있으면 항상 허용.
    DongpaNotificationKind.locDeadline => true,
    // 이벤트 구동 즉시 알림(5-7)은 이 시간 예약 프로필과 무관 — 해당
    // 설정 토글로만 게이팅한다(event_notification_provider.dart).
    DongpaNotificationKind.protectionTriggered ||
    DongpaNotificationKind.orderResolution ||
    DongpaNotificationKind.priceStale => true,
  };
}

List<DongpaNotificationPlan> buildDongpaNotificationPlan({
  required NotificationSettings settings,
  required tz.TZDateTime now,
  int horizonDays = 28,
  DongpaNotificationProfile? profile,
  Set<DateTime>? marketHolidays,
}) {
  if (!settings.enabled) return const [];

  final kinds = <DongpaNotificationKind>[
    if (settings.dailyOrderReminder &&
        (profile?.allows(DongpaNotificationKind.dailyOrder) ?? true))
      DongpaNotificationKind.dailyOrder,
    if (settings.brokerChecklistReminder)
      if (profile?.allows(DongpaNotificationKind.brokerChecklist) ?? true)
        DongpaNotificationKind.brokerChecklist,
    if (settings.accountReconciliationReminder &&
        (profile?.allows(DongpaNotificationKind.accountReconciliation) ?? true))
      DongpaNotificationKind.accountReconciliation,
    if (settings.locDeadlineReminder &&
        (profile?.allows(DongpaNotificationKind.locDeadline) ?? true))
      DongpaNotificationKind.locDeadline,
  ];
  if (kinds.isEmpty) return const [];

  final holidays = marketHolidays ?? NyseCalendarStore.holidays;
  final wantsLocDeadline = kinds.contains(DongpaNotificationKind.locDeadline);
  final dailyKinds = kinds
      .where((kind) => kind != DongpaNotificationKind.locDeadline)
      .toList();

  final plans = <DongpaNotificationPlan>[];
  final localStart = tz.TZDateTime(
    now.location,
    now.year,
    now.month,
    now.day,
    settings.reminderHour,
    settings.reminderMinute,
  );
  final dailyOffset = localStart.isAfter(now) ? 0 : 1;
  final et = tz.TZDateTime.from(now, etZone);
  for (var i = 0; i < horizonDays; i++) {
    final day = tz.TZDateTime(
      now.location,
      now.year,
      now.month,
      now.day + i + dailyOffset,
      settings.reminderHour,
      settings.reminderMinute,
    );
    if (!settings.skipWeekends || !_isMarketClosed(day, holidays)) {
      for (final kind in dailyKinds) {
        plans.add(
          DongpaNotificationPlan(
            id: _notificationId(day, kind),
            kind: kind,
            scheduledAt: day,
          ),
        );
      }
    }
    final tradingDay = tz.TZDateTime(etZone, et.year, et.month, et.day + i);
    if (!wantsLocDeadline ||
        tradingDay.year < 2024 ||
        tradingDay.year > NyseCalendarStore.lastCoveredYear ||
        _isMarketClosed(tradingDay, holidays)) {
      continue;
    }
    final reminder = tz.TZDateTime(
      etZone,
      tradingDay.year,
      tradingDay.month,
      tradingDay.day,
      0,
      locReminderMinute(tradingDay),
    );
    if (reminder.isAfter(now)) {
      const kind = DongpaNotificationKind.locDeadline;
      plans.add(
        DongpaNotificationPlan(
          id: _notificationId(tradingDay, kind),
          kind: kind,
          scheduledAt: tz.TZDateTime.from(reminder, now.location),
        ),
      );
    }
  }
  plans.sort((a, b) {
    final time = a.scheduledAt.compareTo(b.scheduledAt);
    return time == 0 ? a.kind.typeId.compareTo(b.kind.typeId) : time;
  });
  return plans;
}

bool _isMarketClosed(tz.TZDateTime day, Set<DateTime> marketHolidays) {
  if (day.weekday == DateTime.saturday || day.weekday == DateTime.sunday) {
    return true;
  }
  return marketHolidays.contains(DateTime(day.year, day.month, day.day));
}

class DongpaNotificationScheduler {
  DongpaNotificationScheduler({
    FlutterLocalNotificationsPlugin? plugin,
    tz.Location? location,
    void Function(String? payload)? onNotificationResponse,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _location = location ?? tz.local,
       _onNotificationResponse = onNotificationResponse;

  final FlutterLocalNotificationsPlugin _plugin;
  final tz.Location _location;
  final void Function(String? payload)? _onNotificationResponse;
  bool _initialized = false;

  Future<void> reschedule(
    NotificationSettings settings, {
    DongpaNotificationProfile? profile,
  }) async {
    if (!settings.enabled) {
      await _plugin.cancelAll();
      return;
    }

    await _ensureInitialized();

    final permissions = await permissionState();
    if (!permissions.notificationsEnabled) return;

    final androidScheduleMode = permissions.exactAlarmsEnabled
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
    final plans = buildDongpaNotificationPlan(
      settings: settings,
      now: tz.TZDateTime.now(_location),
      profile: profile,
    );
    final keep = plans.map((p) => p.id).toSet();
    final periodic = {
      for (final kind in DongpaNotificationKind.values.where(
        (k) => k.typeId <= 4,
      ))
        kind.name,
    };
    for (final pending in await _plugin.pendingNotificationRequests()) {
      if (periodic.contains(pending.payload) && !keep.contains(pending.id)) {
        await _plugin.cancel(pending.id);
      }
    }
    final details = _notificationDetails();
    for (final plan in plans) {
      await _plugin.zonedSchedule(
        plan.id,
        plan.title,
        plan.body,
        plan.scheduledAt,
        details,
        androidScheduleMode: androidScheduleMode,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: plan.payload,
      );
    }
  }

  Future<void> showTestNotification(DongpaNotificationKind kind) async {
    await _ensureInitialized();
    final permissions = await permissionState();
    if (!permissions.notificationsEnabled) {
      throw StateError('기기 알림 권한이 꺼져 있습니다.');
    }

    await _plugin.show(
      900000 + kind.typeId,
      '[테스트] ${kind.title}',
      kind.body,
      _notificationDetails(),
      payload: kind.name,
    );
  }

  /// 이벤트 구동 즉시 알림(서킷브레이커 발동, 주문 해소, 시세 stale 등).
  /// [showTestNotification]의 일반화 버전 — kind별 고정 id에 [eventKey]
  /// 해시를 더해 같은 kind라도 이벤트가 다르면 별개 알림으로, 같은
  /// 이벤트면 같은 id로 재발송(중복 스택 방지)한다. 권한이 꺼져 있으면
  /// report-only 특성상 조용히 스킵한다(예외를 던지지 않음 — 호출부는
  /// 백그라운드 훅이라 사용자가 즉시 볼 수 있는 에러 UI가 없다).
  Future<bool> showEventNotification({
    required DongpaNotificationKind kind,
    required String title,
    required String body,
    String? eventKey,
    String? orderId,
    String? resolutionRoute,
  }) async {
    await _ensureInitialized();
    final permissions = await permissionState();
    if (!permissions.notificationsEnabled) return false;

    await _plugin.show(
      _eventNotificationId(kind, eventKey),
      title,
      body,
      _notificationDetails(),
      payload:
          resolutionRoute ??
          (orderId == null ? kind.name : '${kind.name}|$orderId'),
    );
    return true;
  }

  int _eventNotificationId(DongpaNotificationKind kind, String? eventKey) {
    final base = 800000 + kind.typeId * 1000;
    if (eventKey == null || eventKey.isEmpty) return base;
    return base + (eventKey.hashCode.abs() % 1000);
  }

  Future<DongpaNotificationPermissionState> permissionState() async {
    await _ensureInitialized();

    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      final notificationsEnabled =
          await android.areNotificationsEnabled() ?? true;
      final exactAlarmsEnabled =
          await android.canScheduleExactNotifications() ?? false;
      return DongpaNotificationPermissionState(
        notificationsEnabled: notificationsEnabled,
        exactAlarmsEnabled: exactAlarmsEnabled,
      );
    }

    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      final permissions = await ios.checkPermissions();
      return DongpaNotificationPermissionState(
        notificationsEnabled: permissions?.isAlertEnabled ?? false,
        exactAlarmsEnabled: true,
      );
    }

    final macos = _plugin
        .resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin
        >();
    if (macos != null) {
      final permissions = await macos.checkPermissions();
      return DongpaNotificationPermissionState(
        notificationsEnabled: permissions?.isAlertEnabled ?? false,
        exactAlarmsEnabled: true,
      );
    }

    return const DongpaNotificationPermissionState(
      notificationsEnabled: true,
      exactAlarmsEnabled: true,
    );
  }

  Future<DongpaNotificationPermissionState> requestPermissions() async {
    await _ensureInitialized();

    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      final notificationsEnabled =
          await android.requestNotificationsPermission() ??
          await android.areNotificationsEnabled() ??
          true;
      final exactAlarmsEnabled =
          await android.requestExactAlarmsPermission() ??
          await android.canScheduleExactNotifications() ??
          false;
      return DongpaNotificationPermissionState(
        notificationsEnabled: notificationsEnabled,
        exactAlarmsEnabled: exactAlarmsEnabled,
      );
    }

    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      final granted =
          await ios.requestPermissions(alert: true, badge: true, sound: true) ??
          false;
      return DongpaNotificationPermissionState(
        notificationsEnabled: granted,
        exactAlarmsEnabled: true,
      );
    }

    final macos = _plugin
        .resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin
        >();
    if (macos != null) {
      final granted =
          await macos.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
      return DongpaNotificationPermissionState(
        notificationsEnabled: granted,
        exactAlarmsEnabled: true,
      );
    }

    return const DongpaNotificationPermissionState(
      notificationsEnabled: true,
      exactAlarmsEnabled: true,
    );
  }

  Future<String?> launchPayload() async {
    await _ensureInitialized();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return details?.notificationResponse?.payload;
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings(_androidNotificationIcon),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
        macOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        _onNotificationResponse?.call(response.payload);
      },
    );
    _initialized = true;
  }

  NotificationDetails _notificationDetails() => const NotificationDetails(
    android: AndroidNotificationDetails(
      'dongpa_operations',
      '동파 운용 알림',
      channelDescription: '오늘 주문, 브로커 체크리스트, 계좌 대사 확인 알림',
      icon: _androidNotificationIcon,
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );
}

int _notificationId(tz.TZDateTime day, DongpaNotificationKind kind) {
  final dateKey = day.year * 10000 + day.month * 100 + day.day;
  return dateKey * 10 + kind.typeId;
}
