import 'package:trade_bot/data/policy/account_policy_documents.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/protection_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';

import 'support/fake_path_provider.dart';

class _Broker extends Fake implements BrokerAccountRepository {
  int calls = 0;
  Future<void> Function()? onFunding;
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    await onFunding?.call();
    return const OrderableAmount(
      currency: 'USD',
      orderableAmountUsd: 1000,
      maxOrderableQty: 25,
      exchangeRate: 1300,
    );
  }

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => [];
  @override
  Future<List<PendingOrder>> getPendingOrders() async => [];
  @override
  Future<AccountBalance> getBalance() async => const AccountBalance(
    cashUsd: 1000,
    totalEvalUsd: 0,
    unrealizedPnlUsd: 0,
    positions: [],
  );
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  @override
  String get accountNo => 'test-only';
  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async => OrderSubmitResult(orderNo: 'B${++calls}', orderTime: '120000');
}

class _UnknownEnvironmentBroker extends _Broker {
  @override
  bool get isMock => throw StateError('environment unavailable');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  for (final scenario in [
    'over-limit',
    'disabled',
    'changed-during-funding',
    'unknown-environment',
  ]) {
    test('production buy gateway denies $scenario without sending', () async {
      final dir = await Directory.systemTemp.createTemp('policy_wiring');
      PathProviderPlatform.instance = FakePathProviderPlatform(dir);
      final db = await AppDatabase.open(
        path: '${dir.path}/db',
        factory: databaseFactoryFfi,
      );
      final broker = scenario == 'unknown-environment'
          ? _UnknownEnvironmentBroker()
          : _Broker();
      final settings = StrategySettingsStore(
        documents: AccountPolicyDocuments(
          scope: () async => OrderAccountScope(
            broker: BrokerId.kis,
            accountId: 'a' * 64,
            environment: 'live',
          ),
          database: () async => db,
        ),
      );
      Future<void> setLimit(double limit, {bool enabled = true}) =>
          settings.saveAllocations([
            for (final a in defaultAllocations(10000))
              if (a.strategyId == 'dongpa_soxl')
                a.copyWith(enabled: enabled, maxSingleOrderNotional: limit)
              else
                a,
          ]);
      await setLimit(100);
      final container = ProviderContainer(
        overrides: [
          orderAccountScopeProvider.overrideWith(
            (ref) async => OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'a' * 64,
              environment: 'live',
            ),
          ),
          orderDatabaseOpenerProvider.overrideWithValue(() async => db),
          activeBrokerRepositoryProvider.overrideWith((ref) async => broker),
          strategyRunStatesProvider.overrideWith(
            (ref) async => const [
              StrategyRunState(
                strategyId: 'dongpa_soxl',
                mode: 'operating',
                notes: [],
              ),
            ],
          ),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
        ],
      );
      try {
        if (scenario == 'unknown-environment') {
          await expectLater(
            container.read(
              orderSubmissionRepositoryProvider('dongpa_soxl').future,
            ),
            throwsA(isA<BusinessError>()),
          );
          expect(broker.calls, 0);
          return;
        }
        final repo = (await container.read(
          orderSubmissionRepositoryProvider('dongpa_soxl').future,
        ))!;
        if (scenario == 'changed-during-funding') {
          broker.onFunding = () => setLimit(20);
        } else {
          // No provider invalidation: the final gateway must re-read authority.
          await setLimit(20, enabled: scenario != 'disabled');
        }
        await expectLater(
          submitManuallyApprovedOrder(
            repo,
            approvedAt: DateTime.now(),
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'buy',
            qty: '1',
            price: '40',
            method: 'LIMIT',
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(broker.calls, 0);
        expect(
          await container
              .read(trackedOrderStoreProvider)
              .heldCashReservations(),
          isEmpty,
        );
        final orders = await container.read(trackedOrderStoreProvider).load();
        // Failed aggregate/ownership validation occurs before the intent commit.
        expect(orders, isEmpty);
      } finally {
        container.dispose();
        await db.close();
        await dir.delete(recursive: true);
      }
    });
  }
  test(
    'unconfirmed live account and switched account cannot inherit trading authority',
    () async {
      final dir = await Directory.systemTemp.createTemp('journal_wiring');
      PathProviderPlatform.instance = FakePathProviderPlatform(dir);
      final db = await AppDatabase.open(
        path: '${dir.path}/db',
        factory: databaseFactoryFfi,
      );
      final broker = _Broker();
      final selected = StateProvider(
        (_) => OrderAccountScope(
          broker: BrokerId.kis,
          accountId: 'a' * 64,
          environment: 'live',
        ),
      );
      final container = ProviderContainer(
        overrides: [
          orderAccountScopeProvider.overrideWith(
            (ref) async => ref.watch(selected),
          ),
          orderDatabaseOpenerProvider.overrideWithValue(() async => db),
          activeBrokerRepositoryProvider.overrideWith((ref) async => broker),
          strategyRunStatesProvider.overrideWith(
            (ref) async => const [
              StrategyRunState(
                strategyId: 'dongpa_soxl',
                mode: 'operating',
                notes: [],
              ),
            ],
          ),
          protectionSettingsProvider.overrideWith(
            (ref) async => ProtectionSettings.defaults,
          ),
        ],
      );
      final subscription = container.listen(
        orderSubmissionRepositoryProvider('dongpa_soxl'),
        (_, _) {},
      );
      Future<OrderSubmitResult> submit(BrokerAccountRepository repo) =>
          submitManuallyApprovedOrder(
            repo,
            approvedAt: DateTime.now(),
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'buy',
            qty: '1',
            price: '40',
            method: 'LIMIT',
          );
      try {
        final original = (await container.read(
          orderSubmissionRepositoryProvider('dongpa_soxl').future,
        ))!;
        subscription.close();
        await container.pump();
        await expectLater(
          original.submitOrder(
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'buy',
            qty: '1',
            price: '40',
            method: 'LIMIT',
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(broker.calls, 0);
        await expectLater(submit(original), throwsA(isA<BusinessError>()));
        expect(await container.read(trackedOrderStoreProvider).load(), isEmpty);
        expect(await db.query('order_journal_events'), isEmpty);
        container.read(selected.notifier).state = OrderAccountScope(
          broker: BrokerId.kis,
          accountId: 'b' * 64,
          environment: 'live',
        );
        await container.pump();
        await expectLater(submit(original), throwsA(isA<BusinessError>()));
        await expectLater(
          original.cancelOrder(
            orderNo: 'B1',
            symbol: 'SOXL',
            exchange: 'AMEX',
            qty: '1',
            price: '40',
          ),
          throwsA(isA<BusinessError>()),
        );
        final next = (await container.read(
          orderSubmissionRepositoryProvider('dongpa_soxl').future,
        ))!;
        expect(await container.read(trackedOrderStoreProvider).load(), isEmpty);
        await expectLater(submit(next), throwsA(isA<BusinessError>()));
        expect(await db.query('order_journal'), isEmpty);
        expect(broker.calls, 0);
      } finally {
        subscription.close();
        container.dispose();
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
