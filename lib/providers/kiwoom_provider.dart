import '../data/kiwoom/kiwoom_connection_probe.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/kiwoom/kiwoom_client.dart';
import '../data/kiwoom/kiwoom_repository.dart';
import '../data/repositories/kiwoom_config_repository.dart';
import '../domain/config/kiwoom_config.dart';
import 'kis_provider.dart' show secureStorageProvider;

// ── 키움 설정 ─────────────────────────────────────────────────────────────

final kiwoomConfigRepositoryProvider = Provider<KiwoomConfigRepository>(
  (ref) =>
      KiwoomConfigRepository(secureStorage: ref.watch(secureStorageProvider)),
);

final kiwoomConfigProvider = FutureProvider<KiwoomConfig?>((ref) async {
  return ref.watch(kiwoomConfigRepositoryProvider).loadKiwoomConfig();
});

/// Complete an approved change even when the settings screen is closed.
final applyKiwoomConfigProvider = Provider(
  (ref) => (KiwoomConfig config) async {
    await ref.read(kiwoomConfigRepositoryProvider).saveKiwoomConfig(config);
    ref.invalidate(kiwoomConfigProvider);
  },
);

// ── 키움 클라이언트 ────────────────────────────────────────────────────────

final kiwoomClientProvider = FutureProvider<KiwoomClient?>((ref) async {
  final config = await ref.watch(kiwoomConfigProvider.future);
  if (config == null || !config.isConfigured) return null;
  final normalized = config.normalized;

  return _createKiwoomClient(normalized, ref.watch(secureStorageProvider));
});

// ── 키움 Repository ───────────────────────────────────────────────────────

final kiwoomRepositoryProvider = FutureProvider<KiwoomRepository?>((ref) async {
  final client = await ref.watch(kiwoomClientProvider.future);
  if (client == null) return null;
  return KiwoomRepository(client: client);
});

KiwoomClient _createKiwoomClient(
  KiwoomConfig normalized,
  FlutterSecureStorage? storage,
) => KiwoomClient(
  appkey: normalized.appkey,
  secretkey: normalized.secretkey,
  accountNo: normalized.accountNo,
  isMock: normalized.isMock,
  secureStorage: storage,
);

/// A draft must authenticate with its own secret. Its token stays in memory.
final kiwoomDraftProbeProvider = Provider(
  (ref) => (KiwoomConfig config) async {
    final client = _createKiwoomClient(config, null);
    final repo = KiwoomRepository(client: client);
    return runKiwoomConnectionProbe(
      testAuth: client.testAuth,
      getBalance: repo.getBalance,
      getUsdKrwRate: repo.getUsdKrwRate,
      getPendingOrders: repo.getPendingOrders,
      getFilledOrders: repo.getFilledOrders,
      getCurrentPrice: repo.getCurrentPrice,
      getOrderableAmount: repo.getOrderableAmount,
    );
  },
);
