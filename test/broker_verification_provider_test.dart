import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/operations/operation_audit_store.dart';
import 'package:trade_bot/data/orders/broker_cost_reader.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_reconciliation_service.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/broker_verification_provider.dart';
import 'package:trade_bot/providers/dongpa_close_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _Broker extends Fake implements BrokerAccountRepository {
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => [];
  // Any submit/cancel call inherits Fake.noSuchMethod and fails the test.
}

class _Reader extends Mock implements BrokerCostReader {}

class _Reconcile extends Mock implements OrderReconciliationService {}

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late ProviderContainer container;
  late _Reader reader;
  late _Reconcile reconcile;
  late _Broker repo;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('read-verification-');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    final scope = OrderAccountScope(
      broker: BrokerId.kis,
      accountId: 'a' * 64,
      environment: 'live',
    );
    final now = tz.TZDateTime(etZone, 2026, 10, 5, 16, 10);
    reader = _Reader();
    reconcile = _Reconcile();
    repo = _Broker();
    when(() => reader.fetch('20261005')).thenAnswer((_) async => []);
    when(() => reader.fetchOutcomes('20261005')).thenAnswer((_) async => []);
    when(
      () => reconcile.run(repo, force: true),
    ).thenAnswer((_) async => ReconcileReport(asOf: now, findings: []));
    container = ProviderContainer(
      overrides: [
        orderAccountScopeProvider.overrideWith((_) async => scope),
        orderDatabaseOpenerProvider.overrideWithValue(() async => db),
        orderClockProvider.overrideWithValue(() => now),
        activeBrokerRepositoryProvider.overrideWith((_) async => repo),
        brokerCostReaderProvider.overrideWith((_) async => reader),
        orderReconciliationServiceProvider.overrideWithValue(reconcile),
        dongpaEffectiveConfigProvider.overrideWith(
          (_) async => DongpaConfig.defaultConfig,
        ),
      ],
    );
    await container
        .read(brokerObservationStoreProvider)
        .save(
          BrokerObservation(
            fromDate: '20261001',
            toDate: '20261005',
            observedAt: now,
            balance: const AccountBalance(
              cashUsd: 1000,
              totalEvalUsd: 0,
              unrealizedPnlUsd: 0,
              positions: [],
            ),
            fills: [],
            pending: [],
          ),
        );
    await container.read(orderAccountScopeProvider.future);
    await container.read(dongpaEffectiveConfigProvider.future);
    container.read(brokerVerificationDateProvider.notifier).state = '20261005';
  });
  tearDown(() async {
    container.dispose();
    await Future<void>.delayed(Duration.zero);
    await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'read path preserves evidence but no checkpoint/approval/order without confirmed baseline',
    () async {
      final controller = container.read(
        brokerVerificationControllerProvider.notifier,
      );
      await controller.start(repeat: false);
      await controller.auditPending;
      expect(controller.state.running, false);
      expect(
        controller.state.message,
        contains('실제 회차'),
        reason: (await container
            .read(operationAuditStoreProvider)
            .exportSummary()),
      );
      expect(await db.query('broker_verification_samples'), hasLength(1));
      expect(await db.query('broker_cost_batches'), hasLength(1));
      for (final table in [
        'order_journal',
        'order_approvals',
        'order_execution_policies',
        'dongpa_operating_checkpoints',
      ]) {
        expect(await db.query(table), isEmpty, reason: table);
      }
      final audit = container.read(operationAuditStoreProvider);
      expect(
        (await audit.recent()).any(
          (r) => r['stage'] == 'verificationTick' && r['event'] == 'failed',
        ),
        true,
      );
    },
  );
  test(
    'auth failure is durable and stops repeat before any reconciliation',
    () async {
      when(
        () => reader.fetch('20261005'),
      ).thenThrow(const KisAuthError('secret-token'));
      final controller = container.read(
        brokerVerificationControllerProvider.notifier,
      );
      await controller.start();
      await controller.auditPending;
      expect(controller.state.running, false);
      verifyNever(() => reconcile.run(repo, force: true));
      expect(await db.query('broker_cost_batches'), isEmpty);
      final summary = await container
          .read(operationAuditStoreProvider)
          .exportSummary();
      expect(summary, contains(OperationFailure.authentication.name));
      expect(summary, isNot(contains('secret-token')));
    },
  );
}
