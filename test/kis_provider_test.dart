import 'dart:async';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/account/account_section_history.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/providers/currency_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';

class _NetworkFailingKisRepository extends KisRepository {
  _NetworkFailingKisRepository({
    required this.failAt,
    this.balance = const AccountBalance(
      cashUsd: 1,
      totalEvalUsd: 2,
      unrealizedPnlUsd: 0,
      positions: [],
    ),
  }) : super();

  final String failAt;
  final AccountBalance balance;
  int balanceCalls = 0;
  int pendingCalls = 0;
  int filledCalls = 0;
  (String, String)? window;
  int rateCalls = 0;

  @override
  Future<AccountBalance> getBalance() async {
    balanceCalls++;
    if (failAt == 'balance') throw const NetworkError('DNS 실패');
    return balance;
  }

  @override
  Future<double> getUsdKrwRate({String symbol = 'AAPL'}) async {
    rateCalls++;
    if (failAt == 'rate') throw const NetworkError('환율 조회 실패');
    return 1320;
  }

  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    pendingCalls++;
    if (failAt == 'pending') throw const NetworkError('DNS 실패');
    return const [];
  }

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async {
    filledCalls++;
    window = (fromDate, toDate);
    return const [];
  }
}

class _DelayedBalance extends _NetworkFailingKisRepository {
  _DelayedBalance() : super(failAt: '');
  final started = Completer<void>();
  final result = Completer<AccountBalance>();

  @override
  Future<AccountBalance> getBalance() {
    started.complete();
    return result.future;
  }
}

void main() {
  setUpAll(tz.initializeTimeZones);
  test(
    'partial fill recovery uses 30 inclusive ET dates across both DST changes',
    () async {
      final repo = _NetworkFailingKisRepository(failAt: 'none');
      for (final (now, from, to) in [
        (DateTime.utc(2026, 3, 9, 3, 59), '20260207', '20260308'),
        (DateTime.utc(2026, 3, 9, 4), '20260208', '20260309'),
        (DateTime.utc(2026, 11, 2, 4, 59), '20261003', '20261101'),
        (DateTime.utc(2026, 11, 2, 5), '20261004', '20261102'),
      ]) {
        final cache = AccountSectionHistory(clock: () => now);
        final basis = AccountSnapshot(
          environment: 'mock',
          fetchedAt: now.add(const Duration(minutes: 1)),
          balance: repo.balance,
          pendingOrders: [],
          filledOrders: [],
        );
        cache.remember(basis);
        await cache.refresh(AccountQueryPart.fills, repo, basis);
        expect(repo.window, (from, to));
        expect(cache.last(AccountQueryPart.fills)!.fetchedAt, now);
      }
      expect(repo.filledCalls, 4);
      expect(repo.balanceCalls + repo.pendingCalls, 0);
    },
  );

  test('부분 조회 실패는 마지막 정상 잔고를 지우지 않고 개별 재조회는 다른 항목을 호출하지 않는다', () async {
    final cache = AccountSectionHistory();
    final repo = _NetworkFailingKisRepository(failAt: 'none');
    AccountSnapshot sample(int day, Set<AccountQueryPart> parts) =>
        AccountSnapshot(
          environment: 'mock',
          fetchedAt: DateTime.utc(2026, 11, day),
          balance: repo.balance,
          pendingOrders: [],
          filledOrders: [],
          verifiedParts: parts,
        );
    final first = sample(12, {
      AccountQueryPart.balance,
      AccountQueryPart.pending,
    });
    cache.remember(first);
    final second = sample(13, {AccountQueryPart.pending});
    cache.remember(second);
    expect(cache.last(AccountQueryPart.balance), same(first));
    expect(cache.last(AccountQueryPart.pending), same(second));
    await cache.refresh(AccountQueryPart.pending, repo, second);
    expect(repo.pendingCalls, 1);
    expect(repo.balanceCalls, 0);
    expect(repo.filledCalls, 0);
    expect(cache.last(AccountQueryPart.balance), same(first));
    expect(second.hasPart(AccountQueryPart.balance), isFalse);
  });

  const realConfig = KisConfig(
    environment: 'real',
    appkey: 'appkey',
    appsecret: 'secret',
    accountNo: '12345678',
    accountProductCode: '01',
  );

  test(
    'late balance cannot refresh rates, history or remaining queries after a scope switch',
    () async {
      final old = _DelayedBalance();
      final next = _NetworkFailingKisRepository(failAt: '');
      final generation = StateProvider<int>((_) => 1);
      final c = ProviderContainer(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          kisConfigProvider.overrideWith((_) async => realConfig),
          orderAccountScopeProvider.overrideWith(
            (ref) async => OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'fixture-${ref.watch(generation)}',
              environment: 'live',
            ),
          ),
          orderClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 3, 9, 3, 59),
          ),
          kisHostLookupProvider.overrideWithValue((_) async {}),
          kisRepositoryProvider.overrideWith(
            (ref) async => ref.watch(generation) == 1 ? old : next,
          ),
        ],
      );
      addTearDown(c.dispose);
      c.listen(accountSnapshotProvider, (_, _) {});
      await old.started.future;
      final obsolete = c.read(accountSectionHistoryProvider);
      c.read(generation.notifier).state++;
      final fresh = await c.read(accountSnapshotProvider.future);
      expect(fresh!.scopeKey, 'kis:live:fixture-2');
      expect(fresh.displayUsdKrwRate, 1320);
      expect(next.window, ('20260207', '20260308'));
      old.result.complete(old.balance);
      await c.pump();
      expect(old.rateCalls + old.pendingCalls + old.filledCalls, 0);
      expect(obsolete.last(AccountQueryPart.balance), isNull);
      expect(
        c.read(accountSectionHistoryProvider).last(AccountQueryPart.balance),
        same(fresh),
      );
      expect(c.read(accountSnapshotProvider).requireValue, same(fresh));
    },
  );

  test(
    'an unavailable FX quote stays absent on the account observation',
    () async {
      final repo = _NetworkFailingKisRepository(failAt: 'rate');
      final c = ProviderContainer(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          kisConfigProvider.overrideWith((_) async => realConfig),
          orderAccountScopeProvider.overrideWith(
            (_) async => const OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'fixture',
              environment: 'live',
            ),
          ),
          kisHostLookupProvider.overrideWithValue((_) async {}),
          kisRepositoryProvider.overrideWith((_) async => repo),
        ],
      );
      addTearDown(c.dispose);
      final result = await c.read(accountSnapshotProvider.future);
      expect(result!.displayUsdKrwRate, isNull);
      expect(result.errors, isEmpty);
      expect(c.read(usdKrwRateProvider).isFallback, isTrue);
    },
  );

  test(
    'mock snapshot reuses the USD reference rate without live price-detail',
    () async {
      final repo = _NetworkFailingKisRepository(
        failAt: 'rate',
        balance: const AccountBalance(
          cashUsd: 100,
          totalEvalUsd: 200,
          usdKrwReferenceRate: 1301.5,
          unrealizedPnlUsd: 0,
          positions: [],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          orderAccountScopeProvider.overrideWith(
            (_) async => const OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'fixture',
              environment: 'mock',
            ),
          ),
          kisConfigProvider.overrideWith(
            (_) async => const KisConfig(
              environment: 'mock',
              appkey: 'fixture',
              appsecret: 'fixture',
              accountNo: '12345678',
              accountProductCode: '01',
            ),
          ),
          kisHostLookupProvider.overrideWithValue((_) async {}),
          kisRepositoryProvider.overrideWith((_) async => repo),
        ],
      );
      addTearDown(container.dispose);
      final snapshot = await container.read(accountSnapshotProvider.future);
      expect(snapshot!.errors, isEmpty);
      expect(repo.balanceCalls, 1);
      expect(snapshot.scopeKey, 'kis:mock:fixture');
      expect(snapshot.sourceToken, same(accountSourceToken(repo)));
      expect(snapshot.displayUsdKrwRate, 1301.5);
      expect(repo.rateCalls, 0);
      expect(container.read(usdKrwRateProvider).rate, 1301.5);
      expect(container.read(usdKrwRateProvider).source, 'USD 잔고 고시환율');
    },
  );

  test('account snapshot stops after balance DNS failure', () async {
    final repo = _NetworkFailingKisRepository(failAt: 'balance');
    final container = ProviderContainer(
      overrides: [
        confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
        orderAccountScopeProvider.overrideWith(
          (_) async => const OrderAccountScope(
            broker: BrokerId.kis,
            accountId: 'fixture',
            environment: 'live',
          ),
        ),
        kisConfigProvider.overrideWith((ref) async => realConfig),
        kisHostLookupProvider.overrideWithValue((_) async {}),
        kisRepositoryProvider.overrideWith((ref) async => repo),
      ],
    );
    addTearDown(container.dispose);

    final snapshot = await container.read(accountSnapshotProvider.future);

    expect(snapshot, isNotNull);
    expect(snapshot!.environment, 'real');
    expect(snapshot.errors.single, contains('잔고 조회 실패: DNS 실패'));
    expect(snapshot.balance.cashUsdVerified, isFalse);
    expect(repo.balanceCalls, 1);
    expect(repo.pendingCalls, 0);
    expect(repo.filledCalls, 0);
  });

  test(
    'account snapshot uses official KIS USD/KRW rate before implied balance ratio',
    () async {
      final repo = _NetworkFailingKisRepository(
        failAt: '',
        balance: const AccountBalance(
          cashUsd: 1000,
          totalEvalUsd: 0,
          totalAssetsUsd: 1000,
          totalAssetsKrw: 1000000,
          unrealizedPnlUsd: 0,
          positions: [],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          orderAccountScopeProvider.overrideWith(
            (_) async => const OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'fixture',
              environment: 'live',
            ),
          ),
          kisConfigProvider.overrideWith((ref) async => realConfig),
          kisHostLookupProvider.overrideWithValue((_) async {}),
          kisRepositoryProvider.overrideWith((ref) async => repo),
        ],
      );
      addTearDown(container.dispose);

      await container.read(accountSnapshotProvider.future);
      final rateInfo = container.read(usdKrwRateProvider);

      expect(repo.rateCalls, 1);
      expect(rateInfo.rate, 1320);
      expect(rateInfo.source, 'KIS price-detail t_rate');
    },
  );

  test(
    'account snapshot skips KIS calls when host lookup fails first',
    () async {
      final repo = _NetworkFailingKisRepository(failAt: '');
      final container = ProviderContainer(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          orderAccountScopeProvider.overrideWith(
            (_) async => const OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'fixture',
              environment: 'live',
            ),
          ),
          kisConfigProvider.overrideWith((ref) async => realConfig),
          kisHostLookupProvider.overrideWithValue(
            (_) async => throw const NetworkError('DNS 사전 확인 실패'),
          ),
          kisRepositoryProvider.overrideWith((ref) async => repo),
        ],
      );
      addTearDown(container.dispose);

      final snapshot = await container.read(accountSnapshotProvider.future);

      expect(snapshot, isNotNull);
      expect(snapshot!.environment, 'real');
      expect(snapshot.errors.single, contains('KIS 연결 사전 확인 실패'));
      expect(snapshot.balance.cashUsdVerified, isFalse);
      expect(snapshot.errors.single, contains('DNS 사전 확인 실패'));
      expect(repo.balanceCalls, 0);
      expect(repo.pendingCalls, 0);
      expect(repo.filledCalls, 0);
    },
  );

  test(
    'account snapshot skips filled lookup after pending DNS failure',
    () async {
      final repo = _NetworkFailingKisRepository(failAt: 'pending');
      final container = ProviderContainer(
        overrides: [
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          orderAccountScopeProvider.overrideWith(
            (_) async => const OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'fixture',
              environment: 'live',
            ),
          ),
          kisConfigProvider.overrideWith((ref) async => realConfig),
          kisHostLookupProvider.overrideWithValue((_) async {}),
          kisRepositoryProvider.overrideWith((ref) async => repo),
        ],
      );
      addTearDown(container.dispose);

      final snapshot = await container.read(accountSnapshotProvider.future);

      expect(snapshot, isNotNull);
      expect(snapshot!.environment, 'real');
      expect(snapshot.errors.single, contains('미체결 조회 실패: DNS 실패'));
      expect(snapshot.hasPart(AccountQueryPart.balance), isTrue);
      expect(snapshot.hasPart(AccountQueryPart.pending), isFalse);
      expect(snapshot.hasPart(AccountQueryPart.fills), isFalse);
      expect(repo.balanceCalls, 1);
      expect(repo.pendingCalls, 1);
      expect(repo.filledCalls, 0);
    },
  );
}
