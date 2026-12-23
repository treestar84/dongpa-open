import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timezone/timezone.dart' as timezone;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'app.dart';
import 'data/notifications/notification_navigation.dart';
import 'data/notifications/notification_bootstrap.dart';
import 'data/notifications/notification_scheduler.dart';
import 'data/shortcuts/app_shortcuts.dart';
import 'presentation/shell/nav_state.dart';
import 'providers/notification_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  try {
    final zone = await const MethodChannel(
      'com.dongpa.trade_bot/time',
    ).invokeMethod<String>('deviceTimeZone');
    if (zone != null) timezone.setLocalLocation(timezone.getLocation(zone));
  } on Exception {
    // The preview displays the actual scheduling zone even when the device ID is unavailable.
  }
  final notificationNavigation = DongpaNotificationNavigationController();
  final notificationScheduler = DongpaNotificationScheduler(
    onNotificationResponse: notificationNavigation.handleRuntimePayload,
  );
  await bootstrapNotifications(
    scheduler: notificationScheduler,
    onLaunchPayload: notificationNavigation.setLaunchPayload,
  );
  await bootstrapAppShortcuts(
    onShortcutRoute: notificationNavigation.handleRoute,
  );
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [
        notificationSchedulerProvider.overrideWithValue(notificationScheduler),
        ...navSectionOverrides(prefs),
      ],
      observers: [NavSectionPersistenceObserver(prefs)],
      child: TradeApp(notificationNavigation: notificationNavigation),
    ),
  );
}
