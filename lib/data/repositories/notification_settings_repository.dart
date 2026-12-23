import '../../domain/config/notification_settings.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

class NotificationSettingsRepository {
  Future<NotificationSettings?> load() async {
    final path = await AppPaths.notificationSettingsFile();
    final json = await JsonStore.read(path);
    if (json == null) return null;
    return NotificationSettings.fromJson(json);
  }

  Future<void> save(NotificationSettings settings) async {
    final path = await AppPaths.notificationSettingsFile();
    await JsonStore.write(path, settings.toJson());
  }
}
