import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/notifications/notification_profile.dart';
import '../data/notifications/notification_scheduler.dart';
import '../data/repositories/notification_settings_repository.dart';
import '../domain/config/notification_settings.dart';
import 'dongpa_provider.dart';
import 'account_reconciliation_provider.dart';
import 'kis_provider.dart';

final notificationSettingsRepositoryProvider =
    Provider<NotificationSettingsRepository>(
      (_) => NotificationSettingsRepository(),
    );

final notificationSettingsProvider = FutureProvider<NotificationSettings>((
  ref,
) async {
  final saved = await ref.watch(notificationSettingsRepositoryProvider).load();
  return saved ?? NotificationSettings.defaults;
});

final notificationSchedulerProvider = Provider<DongpaNotificationScheduler>(
  (_) => DongpaNotificationScheduler(),
);

final notificationPermissionStateProvider =
    FutureProvider<DongpaNotificationPermissionState>(
      (ref) => ref.watch(notificationSchedulerProvider).permissionState(),
    );

final notificationProfileProvider =
    Provider<AsyncValue<DongpaNotificationProfile>>((ref) {
      return ref.watch(dongpaStateProvider).whenData(profileFromDongpaState);
    });

final accountAwareNotificationProfileProvider =
    Provider<AsyncValue<DongpaNotificationProfile>>((ref) {
      final stateValue = ref.watch(dongpaStateProvider);
      final snapshotValue = ref.watch(accountSnapshotProvider);
      final reconciliation = ref.watch(dongpaAccountReconciliationViewProvider);

      if (stateValue.hasError) {
        return AsyncError(
          stateValue.error!,
          stateValue.stackTrace ?? StackTrace.current,
        );
      }
      if (snapshotValue.hasError) {
        return AsyncError(
          snapshotValue.error!,
          snapshotValue.stackTrace ?? StackTrace.current,
        );
      }

      final state = stateValue.valueOrNull;
      if (state == null || stateValue.isLoading || snapshotValue.isLoading) {
        return const AsyncLoading();
      }

      return AsyncData(
        profileFromDongpaState(
          state,
          accountSnapshot: snapshotValue.valueOrNull,
          reconciliation: reconciliation,
        ),
      );
    });
