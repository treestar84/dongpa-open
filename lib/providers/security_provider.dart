import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/auth/app_lock_service.dart';
import '../data/auth/screen_protection_channel.dart';
import '../data/repositories/security_settings_repository.dart';
import '../domain/config/security_settings.dart';
import 'kis_provider.dart' show secureStorageProvider;

final securitySettingsRepositoryProvider = Provider<SecuritySettingsRepository>(
  (ref) => SecuritySettingsRepository(
    secureStorage: ref.watch(secureStorageProvider),
  ),
);

final securitySettingsProvider = FutureProvider<SecuritySettings>((ref) {
  return ref.watch(securitySettingsRepositoryProvider).load();
});

final appLockServiceProvider = Provider<AppLockService>(
  (_) => AppLockService(),
);

final screenProtectionChannelProvider = Provider<ScreenProtectionChannel>(
  (_) => const ScreenProtectionChannel(),
);
