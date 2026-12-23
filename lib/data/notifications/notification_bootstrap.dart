import '../../core/logger.dart';
import '../../domain/config/notification_settings.dart';
import '../repositories/notification_settings_repository.dart';
import 'notification_scheduler.dart';

Future<void> bootstrapNotifications({
  NotificationSettingsRepository? repository,
  DongpaNotificationScheduler? scheduler,
  void Function(String? payload)? onLaunchPayload,
}) async {
  try {
    final repo = repository ?? NotificationSettingsRepository();
    final settings = await repo.load() ?? NotificationSettings.defaults;
    final notificationScheduler = scheduler ?? DongpaNotificationScheduler();
    final launchPayload = await notificationScheduler.launchPayload();
    if (launchPayload != null) {
      onLaunchPayload?.call(launchPayload);
    }
    await notificationScheduler.reschedule(settings);
  } catch (e, stackTrace) {
    appLogger.w('알림 스케줄 초기화 실패', error: e, stackTrace: stackTrace);
  }
}
