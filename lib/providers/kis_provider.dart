import '../data/account/account_section_history.dart';
import '../data/kis/kis_connection_probe.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/time.dart';
import '../core/error.dart';
import '../data/backup/backup_service.dart';
import '../data/persistence/db/app_database.dart';
import '../data/kis/kis_client.dart';
import '../data/kis/kis_endpoints.dart';
import '../data/kis/mock_submit_history_store.dart';
import '../data/kis/kis_repository.dart';
import '../data/repositories/config_repository.dart';
import '../domain/account/account_evidence.dart';
import '../domain/account/account_fill_window.dart';
import '../domain/account/account_models.dart';
import '../data/kiwoom/kiwoom_endpoints.dart';
import '../domain/broker/broker_types.dart';
import '../domain/config/kis_config.dart';
import 'broker_provider.dart';
import 'currency_provider.dart';
import 'kiwoom_provider.dart';

// ── 인프라 ────────────────────────────────────────────────────────────────────

final secureStorageProvider = Provider<FlutterSecureStorage>(
  (_) => const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  ),
);

final configRepositoryProvider = Provider<ConfigRepository>(
  (ref) => ConfigRepository(secureStorage: ref.watch(secureStorageProvider)),
);

final backupServiceProvider = Provider<BackupService>(
  (_) => BackupService(orderDatabase: () => AppDatabase.instance),
);

// ── KIS 설정 ──────────────────────────────────────────────────────────────────

final kisConfigProvider = FutureProvider<KisConfig?>((ref) async {
  return ref.watch(configRepositoryProvider).loadKisConfig();
});

/// Complete an approved change even when the settings screen is closed.
final applyKisConfigProvider = Provider(
  (ref) => (KisConfig config) async {
    await ref.read(configRepositoryProvider).saveKisConfig(config);
    ref.invalidate(kisConfigProvider);
  },
);

// ── KIS 클라이언트 ─────────────────────────────────────────────────────────────

final kisClientProvider = FutureProvider<KisClient?>((ref) async {
  final config = await ref.watch(kisConfigProvider.future);
  if (config == null || !config.isConfigured) return null;
  final normalized = config.normalized;

  return _createKisClient(normalized, ref.watch(secureStorageProvider));
});

// ── KIS Repository ────────────────────────────────────────────────────────────

final kisRepositoryProvider = FutureProvider<KisRepository?>((ref) async {
  final client = await ref.watch(kisClientProvider.future);
  if (client == null) return null;
  return KisRepository(client: client);
});

final kisMockSubmitHistoryStoreProvider = Provider<KisMockSubmitHistoryStore>(
  (_) => const KisMockSubmitHistoryStore(),
);

typedef KisHostLookup = Future<void> Function(KisConfig config);

final kisHostLookupProvider = Provider<KisHostLookup>((_) => _lookupKisHost);

// ── 계좌 스냅샷 (브로커 중립) ────────────────────────────────────────────────────
//
// KIS 선택 시(기본값) 동작은 리팩터 이전과 100% 동일해야 한다: kisConfigProvider /
// kisHostLookupProvider / kisRepositoryProvider를 그대로 거치고, 에러 메시지·환율
// source 문자열도 변경하지 않는다(test/kis_provider_test.dart가 이 문자열을 고정
// 검증한다). 키움 분기만 신규로 병렬 추가한다.

final accountSectionHistoryProvider = Provider((ref) {
  // The future identity changes immediately on account/environment/credential edits.
  switch (ref.watch(selectedBrokerProvider)) {
    case BrokerId.kis:
      ref.watch(kisConfigProvider.future);
    case BrokerId.kiwoom:
      ref.watch(kiwoomConfigProvider.future);
  }
  ref.watch(orderAccountScopeProvider.future);
  return AccountSectionHistory(clock: ref.watch(orderClockProvider));
});

/// A single deadline per observation. Expiry revokes the displayed figures,
/// without polling or making a broker request. Submission rechecks the clock.
final accountEvidenceFreshProvider = Provider.autoDispose
    .family<bool, DateTime>((ref, observedAt) {
      final remaining = accountEvidenceRemaining(
        observedAt,
        ref.watch(orderClockProvider)(),
      );
      if (remaining == Duration.zero) return false;
      final timer = Timer(remaining, ref.invalidateSelf);
      ref.onDispose(timer.cancel);
      return true;
    });

final _accountSources = Expando<Object>();
Object accountSourceToken(BrokerAccountRepository repo) =>
    _accountSources[repo] ??= Object();

final accountSnapshotProvider = FutureProvider.autoDispose<AccountSnapshot?>((
  ref,
) async {
  // Callers may await a single read without owning a widget subscription.
  // Explicit invalidation still disposes this generation immediately.
  final lease = ref.keepAlive();
  try {
    var active = true;
    ref.onDispose(() => active = false);
    final history = ref.watch(accountSectionHistoryProvider);
    final selected = ref.watch(selectedBrokerProvider);
    final clock = ref.watch(orderClockProvider);
    final (confirmed, scope) = await (
      ref.watch(confirmedBrokerProvider.future),
      ref.watch(orderAccountScopeProvider.future),
    ).wait;
    if (!active ||
        confirmed != selected ||
        scope == null ||
        scope.broker != selected ||
        scope.accountId.trim().isEmpty) {
      return null;
    }

    bool matches(bool mock) => scope.environment == (mock ? 'mock' : 'live');
    UsdKrwRateInfo? quote;
    Object? source;
    final AccountSnapshot? result;
    switch (confirmed) {
      case BrokerId.kis:
        final config = await ref.watch(kisConfigProvider.future);
        if (!active || config == null || !config.isConfigured) return null;
        final normalizedConfig = config.normalized;
        if (!matches(normalizedConfig.isMock)) return null;
        result = await _buildAccountSnapshot(
          isCurrent: () => active,
          now: clock().toUtc(),
          environment: normalizedConfig.environment,
          hostLookupFailureLabel: 'KIS',
          hostLookup: () => ref.watch(kisHostLookupProvider)(normalizedConfig),
          repoLoader: () async =>
              active ? ref.watch(kisRepositoryProvider.future) : null,
          useBalanceRateOnly: normalizedConfig.isMock,
          rateSourcePrimary: 'KIS price-detail t_rate',
          rateSourceImplied: 'KIS present-balance totals',
          onRate: (info) => quote = info,
          onSource: (repo) => source = accountSourceToken(repo),
        );
      case BrokerId.kiwoom:
        final config = await ref.watch(kiwoomConfigProvider.future);
        if (!active || config == null || !config.isConfigured) return null;
        final normalizedConfig = config.normalized;
        if (!matches(normalizedConfig.isMock)) return null;
        final baseUrl = normalizedConfig.isMock
            ? KiwoomBaseUrl.mock
            : KiwoomBaseUrl.real;
        result = await _buildAccountSnapshot(
          isCurrent: () => active,
          now: clock().toUtc(),
          environment: normalizedConfig.environment,
          hostLookupFailureLabel: BrokerId.kiwoom.shortName,
          hostLookup: () =>
              lookupBrokerHost(baseUrl, brokerLabel: BrokerId.kiwoom.shortName),
          repoLoader: () async =>
              active ? ref.watch(kiwoomRepositoryProvider.future) : null,
          rateSourcePrimary: '키움 적용환율',
          rateSourceImplied: '키움 잔고 총액 환산',
          onRate: (info) => quote = info,
          onSource: (repo) => source = accountSourceToken(repo),
        );
    }
    if (!active || result == null) return null;
    final rate = quote;
    if (rate != null) ref.read(usdKrwRateProvider.notifier).state = rate;
    return history.remember(
      result.forScope(
        scope.key,
        sourceToken: source,
        displayUsdKrwRate: rate != null && !rate.isFallback ? rate.rate : null,
      ),
    );
  } finally {
    lease.close();
  }
});

Future<AccountSnapshot?> _buildAccountSnapshot({
  required bool Function() isCurrent,
  required DateTime now,
  required String environment,
  required String hostLookupFailureLabel,
  required Future<void> Function() hostLookup,
  required Future<BrokerAccountRepository?> Function() repoLoader,
  bool useBalanceRateOnly = false,
  required String rateSourcePrimary,
  required String rateSourceImplied,
  required void Function(UsdKrwRateInfo info) onRate,
  required void Function(BrokerAccountRepository repo) onSource,
}) async {
  final verified = <AccountQueryPart>{};
  try {
    await hostLookup();
  } catch (e) {
    final balance = const AccountBalance(
      cashUsd: 0,
      cashUsdVerified: false,
      totalEvalUsd: 0,
      unrealizedPnlUsd: 0,
      positions: [],
    );
    return AccountSnapshot(
      environment: environment,
      fetchedAt: now,
      balance: balance,
      pendingOrders: const [],
      filledOrders: const [],
      verifiedParts: Set.unmodifiable(verified),
      errors: ['$hostLookupFailureLabel 연결 사전 확인 실패: ${_errorMessage(e)}'],
    );
  }

  final repo = await repoLoader();
  if (repo == null || !isCurrent()) return null;
  onSource(repo);

  final window = AccountFillWindow.at(now);
  final toDate = window.toDate;
  final fromDate = window.fromDate;

  final errors = <String>[];

  AccountBalance balance;
  try {
    balance = await repo.getBalance();
    if (!isCurrent()) return null;
    verified.add(AccountQueryPart.balance);
    UsdKrwRateInfo? quote;
    if (!useBalanceRateOnly) {
      try {
        final rate = await repo.getUsdKrwRate();
        if (rate.isFinite && rate > 0) {
          quote = UsdKrwRateInfo(
            rate: rate,
            source: rateSourcePrimary,
            fetchedAt: now,
          );
        }
      } catch (_) {
        // A failed optional FX request must not erase a confirmed balance.
      }
    }
    if (quote == null) {
      final reference = balance.usdKrwReferenceRate;
      final rate = reference ?? balance.impliedUsdKrwRate;
      if (rate != null && rate.isFinite && rate > 0) {
        quote = UsdKrwRateInfo(
          rate: rate,
          source: reference != null ? 'USD 잔고 고시환율' : rateSourceImplied,
          fetchedAt: now,
        );
      }
    }
    onRate(quote ?? UsdKrwRateInfo.fallback());
  } catch (e) {
    errors.add('잔고 조회 실패: ${_errorMessage(e)}');
    balance = const AccountBalance(
      cashUsd: 0,
      cashUsdVerified: false,
      totalEvalUsd: 0,
      unrealizedPnlUsd: 0,
      positions: [],
    );
    if (_isFatalNetworkError(e)) {
      return AccountSnapshot(
        environment: environment,
        fetchedAt: now,
        balance: balance,
        pendingOrders: const [],
        filledOrders: const [],
        verifiedParts: Set.unmodifiable(verified),
        errors: errors,
      );
    }
  }

  List<PendingOrder> pending;
  try {
    if (!isCurrent()) return null;
    pending = await repo.getPendingOrders();
    verified.add(AccountQueryPart.pending);
  } catch (e) {
    errors.add('미체결 조회 실패: ${_errorMessage(e)}');
    pending = [];
    if (_isFatalNetworkError(e)) {
      return AccountSnapshot(
        environment: environment,
        fetchedAt: now,
        balance: balance,
        pendingOrders: pending,
        filledOrders: const [],
        verifiedParts: Set.unmodifiable(verified),
        errors: errors,
      );
    }
  }

  List<FilledOrder> filled;
  try {
    if (!isCurrent()) return null;
    filled = await repo.getFilledOrders(fromDate: fromDate, toDate: toDate);
    verified.add(AccountQueryPart.fills);
  } catch (e) {
    errors.add('체결내역 조회 실패: ${_errorMessage(e)}');
    filled = [];
  }

  return AccountSnapshot(
    environment: environment,
    fetchedAt: now,
    balance: balance,
    pendingOrders: pending,
    filledOrders: filled,
    verifiedParts: Set.unmodifiable(verified),
    errors: errors,
  );
}

Future<void> _lookupKisHost(KisConfig config) async {
  final baseUrl = config.normalized.isMock ? KisBaseUrl.mock : KisBaseUrl.real;
  await lookupBrokerHost(baseUrl, brokerLabel: 'KIS');
}

/// DNS 사전 확인. 브로커 무관 공용 헬퍼 — 각 브로커의 baseUrl과 에러 메시지에
/// 쓸 표시 라벨만 받는다.
Future<void> lookupBrokerHost(
  String baseUrl, {
  required String brokerLabel,
}) async {
  final host = Uri.parse(baseUrl).host;
  try {
    final addresses = await InternetAddress.lookup(host);
    if (addresses.isEmpty) {
      throw const SocketException('empty DNS result');
    }
  } on SocketException {
    throw NetworkError(
      '$brokerLabel 서버 주소($host)를 찾지 못했습니다. '
      '단말 인터넷 연결과 DNS/Private DNS/VPN 설정을 확인하세요.',
    );
  }
}

String _errorMessage(Object error) {
  if (error is AppError) return error.message;
  return error.toString();
}

bool _isFatalNetworkError(Object error) => error is NetworkError;

KisClient _createKisClient(
  KisConfig normalized,
  FlutterSecureStorage? storage,
) => KisClient(
  appkey: normalized.appkey,
  appsecret: normalized.appsecret,
  accountNo: normalized.accountNo,
  accountProductCode: normalized.accountProductCode,
  isMock: normalized.isMock,
  secureStorage: storage,
);

/// A draft must authenticate with its own secret. Its token stays in memory.
final kisDraftProbeProvider = Provider(
  (ref) => (KisConfig config) async {
    final client = _createKisClient(config, null);
    final repo = KisRepository(client: client);
    return runKisConnectionProbe(
      testAuth: client.testAuth,
      getBalance: repo.getBalance,
      getUsdKrwRate: config.isMock ? null : repo.getUsdKrwRate,
      now: nowEt(),
      getPendingOrders: repo.getPendingOrders,
      getFilledOrders: repo.getFilledOrders,
      getCurrentPrice: repo.getCurrentPrice,
      getOrderableAmount: repo.getOrderableAmount,
    );
  },
);
