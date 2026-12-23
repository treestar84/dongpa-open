import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/data/notifications/notification_scheduler.dart';
import 'package:trade_bot/domain/config/notification_settings.dart';

void main() {
  setUpAll(tzdata.initializeTimeZones);

  test('조기 폐장 및 서울 점심에 다시 예약해도 다가오는 미국 거래일을 보존', () {
    final ny = tz.getLocation('America/New_York'),
        korea = tz.getLocation('Asia/Seoul');
    final onlyDeadline = NotificationSettings.defaults.copyWith(
      enabled: true,
      dailyOrderReminder: false,
      brokerChecklistReminder: false,
      accountReconciliationReminder: false,
      locDeadlineReminder: true,
    );
    for (final sample in [
      (tz.TZDateTime(ny, 2026, 11, 27, 7), 27, 12),
      (tz.TZDateTime(korea, 2026, 11, 16, 12), 16, 15),
    ]) {
      final actual = buildDongpaNotificationPlan(
        settings: onlyDeadline,
        now: sample.$1,
        horizonDays: 3,
      );
      final first = tz.TZDateTime.from(actual.first.scheduledAt, ny);
      expect([first.day, first.hour, first.minute], [sample.$2, sample.$3, 25]);
      expect(actual.first.scheduledAt.isAfter(sample.$1), isTrue);
      expect(
        actual.first.body,
        contains("${sample.$3}:55 ET · MOC ${sample.$3}:50 ET"),
      );
    }
  });

  test('notification scheduler uses a drawable notification icon', () {
    final schedulerSource = File(
      'lib/data/notifications/notification_scheduler.dart',
    ).readAsStringSync();
    final iconResource = File(
      'android/app/src/main/res/drawable/ic_dongpa_notification.xml',
    );

    expect(iconResource.existsSync(), isTrue);
    expect(
      schedulerSource,
      contains("const _androidNotificationIcon = 'ic_dongpa_notification';"),
    );
    expect(
      schedulerSource,
      isNot(contains("AndroidInitializationSettings('ic_launcher')")),
    );
    expect(iconResource.readAsStringSync(), contains('@android:color/white'));
  });

  test('notification plan skips disabled settings', () {
    final location = tz.getLocation('Asia/Seoul');
    final plans = buildDongpaNotificationPlan(
      settings: NotificationSettings.defaults.copyWith(enabled: false),
      now: tz.TZDateTime(location, 2026, 5, 18, 8),
    );

    expect(plans, isEmpty);
  });

  test(
    'notification plan builds enabled reminder kinds and skips weekends',
    () {
      final location = tz.getLocation('Asia/Seoul');
      final plans = buildDongpaNotificationPlan(
        settings: NotificationSettings.defaults.copyWith(
          enabled: true,
          accountReconciliationReminder: true,
          reminderHour: 8,
          reminderMinute: 30,
          skipWeekends: true,
        ),
        now: tz.TZDateTime(location, 2026, 5, 15, 9),
        horizonDays: 4,
      );

      expect(plans.map((plan) => plan.kind).toSet(), {
        DongpaNotificationKind.dailyOrder,
        DongpaNotificationKind.brokerChecklist,
        DongpaNotificationKind.accountReconciliation,
      });
      expect(plans.length, 6);
      expect(
        plans.every(
          (plan) =>
              plan.scheduledAt.weekday != DateTime.saturday &&
              plan.scheduledAt.weekday != DateTime.sunday,
        ),
        isTrue,
      );
      expect(plans.first.scheduledAt.weekday, DateTime.monday);
      expect(plans.first.scheduledAt.hour, 8);
      expect(plans.first.scheduledAt.minute, 30);
    },
  );

  test('notification plan skips NYSE holidays with market-closed filter', () {
    final location = tz.getLocation('Asia/Seoul');
    final plans = buildDongpaNotificationPlan(
      settings: NotificationSettings.defaults.copyWith(
        enabled: true,
        brokerChecklistReminder: true,
        reminderHour: 8,
        reminderMinute: 30,
        skipWeekends: true,
      ),
      now: tz.TZDateTime(location, 2026, 5, 22, 9),
      horizonDays: 4,
    );

    expect(plans, hasLength(2));
    expect(
      plans.any(
        (plan) =>
            plan.scheduledAt.year == 2026 &&
            plan.scheduledAt.month == 5 &&
            plan.scheduledAt.day == 25,
      ),
      isFalse,
    );
    expect(plans.every((plan) => plan.scheduledAt.day == 26), isTrue);
  });

  test('notification plan uses today when reminder time is still upcoming', () {
    final location = tz.getLocation('Asia/Seoul');
    final plans = buildDongpaNotificationPlan(
      settings: NotificationSettings.defaults.copyWith(
        enabled: true,
        brokerChecklistReminder: false,
        reminderHour: 8,
        reminderMinute: 30,
        skipWeekends: false,
      ),
      now: tz.TZDateTime(location, 2026, 5, 18, 8),
      horizonDays: 1,
    );

    expect(plans, hasLength(1));
    expect(plans.single.kind, DongpaNotificationKind.dailyOrder);
    expect(plans.single.scheduledAt.day, 18);
    expect(plans.single.scheduledAt.hour, 8);
    expect(plans.single.scheduledAt.minute, 30);
  });

  test('notification plan filters reminder kinds by operation profile', () {
    final location = tz.getLocation('Asia/Seoul');
    final plans = buildDongpaNotificationPlan(
      settings: NotificationSettings.defaults.copyWith(
        enabled: true,
        accountReconciliationReminder: true,
        skipWeekends: false,
      ),
      now: tz.TZDateTime(location, 2026, 5, 18, 8),
      horizonDays: 1,
      profile: const DongpaNotificationProfile(
        dailyOrderActive: false,
        brokerChecklistActive: true,
        accountReconciliationActive: false,
      ),
    );

    expect(plans, hasLength(1));
    expect(plans.single.kind, DongpaNotificationKind.brokerChecklist);
  });

  test('LOC deadline reminder is off by default (기존 알림 항목 불변)', () {
    final location = tz.getLocation('Asia/Seoul');
    final plans = buildDongpaNotificationPlan(
      settings: NotificationSettings.defaults.copyWith(
        enabled: true,
        accountReconciliationReminder: true,
        reminderHour: 8,
        reminderMinute: 30,
        skipWeekends: true,
      ),
      now: tz.TZDateTime(location, 2026, 5, 15, 9),
      horizonDays: 4,
    );

    expect(
      plans.any((plan) => plan.kind == DongpaNotificationKind.locDeadline),
      isFalse,
    );
  });

  test(
    'LOC deadline reminder schedules 15:25 ET on trading days regardless of skipWeekends',
    () {
      final location = tz.getLocation('America/New_York');
      final plans = buildDongpaNotificationPlan(
        settings: NotificationSettings.defaults.copyWith(
          enabled: true,
          dailyOrderReminder: false,
          brokerChecklistReminder: false,
          accountReconciliationReminder: false,
          locDeadlineReminder: true,
          skipWeekends: false,
        ),
        now: tz.TZDateTime(location, 2026, 5, 18, 8), // Mon 08:00 ET
        horizonDays: 7,
        marketHolidays: const {},
      );

      // Mon 5/18 ~ Sun 5/24 중 평일 5일만 — 주말은 skipWeekends=false여도
      // LOC 마감 알림은 항상 거래일에만 예약된다.
      expect(plans, hasLength(5));
      expect(
        plans.every((p) => p.kind == DongpaNotificationKind.locDeadline),
        isTrue,
      );
      expect(
        plans.every(
          (p) => p.scheduledAt.hour == 15 && p.scheduledAt.minute == 25,
        ),
        isTrue,
      );
      expect(
        plans.every(
          (p) =>
              p.scheduledAt.weekday != DateTime.saturday &&
              p.scheduledAt.weekday != DateTime.sunday,
        ),
        isTrue,
      );
    },
  );
}
