import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/backup/backup_service.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/order_reconciliation_service.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/broker_reservation.dart';
import 'package:trade_bot/domain/orders/broker_order_outcome.dart';
import 'package:trade_bot/data/kis/dto/reservation_dto.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';
import 'kis_reservation_test.dart' show row;

class _Ack extends ReconcileAckStore {
  final keys = <String>{};
  @override
  Future<Set<String>> load() async => keys;
  @override
  Future<void> addAll(Iterable<String> values, {int limit = 200}) async =>
      keys.addAll(values);
}

const balance = AccountBalance(
  cashUsd: 1000,
  totalEvalUsd: 180,
  unrealizedPnlUsd: 0,
  positions: [],
);
FilledOrder fill({String qty = '6', String date = '20261002'}) => FilledOrder(
  orderNo: 'B1',
  symbol: 'SOXL',
  exchange: 'AMEX',
  side: 'buy',
  ordQty: '10',
  filledQty: qty,
  filledPrice: 30,
  orderTime: '150000',
  tradingDate: date,
);

class _Repo extends Fake implements BrokerAccountRepository {
  final ranges = <(String, String)>[];
  List<FilledOrder> fills = [];
  bool fail = false;
  Completer<void>? barrier;
  @override
  bool get isMock => false;
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async {
    ranges.add((fromDate, toDate));
    await barrier?.future;
    if (fail) throw const NetworkError('offline');
    return fills
        .where(
          (f) =>
              f.tradingDate!.compareTo(fromDate) >= 0 &&
              f.tradingDate!.compareTo(toDate) <= 0,
        )
        .toList();
  }

  @override
  Future<List<PendingOrder>> getPendingOrders() async => [];
  @override
  Future<AccountBalance> getBalance() async => balance;
}

class _ReservationRepo extends _Repo implements BrokerReservationReader {
  List<BrokerReservation> reservations = [];
  List<BrokerOrderOutcome> outcomes = [];
  @override
  Future<List<BrokerReservation>> getReservations({
    required String fromDate,
    required String toDate,
  }) async => List.of(reservations);
  @override
  Future<List<BrokerOrderOutcome>> getReservationOutcomes(String date) async =>
      outcomes.where((o) => o.date == date).toList();
}

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Database db;
  late BrokerObservationStore observations;
  late SqliteTrackedOrderStore tracked;
  late OrderReconciliationService service;
  late _Repo repo;
  late _Ack ack;
  late HaltSwitch halt;
  late DateTime now;
  final account = OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'a' * 64,
    environment: 'live',
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('broker-recovery');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    observations = BrokerObservationStore(
      scope: () async => account,
      database: () async => db,
    );
    tracked = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => account,
      database: () async => db,
      legacyPath: () async => '${dir.path}/missing',
    );
    repo = _Repo();
    ack = _Ack();
    halt = HaltSwitch(pathResolver: () async => '${dir.path}/HALT');
    now = DateTime(2026, 10, 4, 12);
    service = OrderReconciliationService(
      trackedStore: tracked,
      ackStore: ack,
      halt: halt,
      observations: observations,
      clock: () => now,
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  BrokerObservation observation({
    String from = '20261001',
    String to = '20261002',
    List<FilledOrder> fills = const [],
  }) => BrokerObservation(
    fromDate: from,
    toDate: to,
    observedAt: now,
    balance: balance,
    fills: fills,
    pending: [],
  );
  TrackedOrder order({String date = '20261002'}) => TrackedOrder(
    id: 'one',
    phase: OrderPhase.submitted,
    method: 'LOC',
    side: OrderSide.buy,
    qty: 10,
    price: 31,
    createdAt: DateTime(2026, 10, 2, 10),
    tradingDate: date,
    orderNo: 'B1',
    symbol: 'SOXL',
    exchange: 'AMEX',
    strategyId: 'dongpa_soxl',
  );
  test(
    'unforwarded reservation blocks buy despite lot review and fact acknowledgement; disappearance keeps evidence',
    () async {
      final r = _ReservationRepo()
        ..reservations = [
          KisReservationDto.fromJson({
            ...row(actual: ''),
            'rsvn_ord_rcit_dt': '20261002',
            'ft_ccld_qty': '0',
          }),
        ];
      service = OrderReconciliationService(
        trackedStore: tracked,
        ackStore: ack,
        halt: halt,
        observations: observations,
        reviewedDongpaReady: () async => true,
        clock: () => now,
      );
      final report = (await service.run(r, force: true))!;
      expect(report.byType(ReconcileDeltaType.reservationReview), hasLength(1));
      await service.acknowledgeFindings(report);
      await expectLater(
        service.ensureReadyForBuy(r, strategyId: 'dongpa_soxl'),
        throwsA(isA<BusinessError>()),
      );
      final before = (await observations.latest())!.toJson();
      r.reservations = [];
      expect((await service.run(r, force: true))!.queryFailed, true);
      expect((await observations.latest())!.toJson(), before);
      final backup = await OrderJournalBackup.export(db);
      OrderJournalBackup.validate(backup);
      expect(
        () => OrderJournalBackup.validate({...backup, 'version': 9}),
        throwsA(isA<StorageError>()),
      );
    },
  );
  test(
    'reservation mapping never adopts an external fill or uses a receipt as actual order number',
    () async {
      final r = _ReservationRepo()
        ..reservations = [
          KisReservationDto.fromJson({
            ...row(),
            'rsvn_ord_rcit_dt': '20261002',
            'ord_dt': '20261002',
          }),
        ]
        ..fills = [
          const FilledOrder(
            orderNo: '101',
            tradingDate: '20261002',
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'buy',
            ordQty: '3',
            filledQty: '2',
            filledPrice: 35,
            orderTime: '160000',
          ),
        ];
      final report = (await service.run(r, force: true))!;
      expect(report.byType(ReconcileDeltaType.reservationReview), isEmpty);
      expect(report.requiresHalt, true);
      expect(await tracked.load(), isEmpty);
      final saved = (await observations.latest())!;
      expect(saved.reservations.single.receiptNo, '91');
      expect(saved.reservations.single.actualOrderNo, '101');
    },
  );
  test(
    'actual zero-fill termination requires explicit dated outcome, not reservation status text',
    () async {
      final r = _ReservationRepo()
        ..reservations = [
          KisReservationDto.fromJson({
            ...row(),
            'rsvn_ord_rcit_dt': '20261002',
            'ord_dt': '20261002',
            'ft_ccld_qty': '0',
            'ovrs_rsvn_ord_stat_cd_name': '완료',
          }),
        ];
      expect(
        (await service.run(
          r,
          force: true,
        ))!.byType(ReconcileDeltaType.reservationReview),
        hasLength(1),
      );
      r.outcomes = [
        BrokerOrderOutcome(
          api: 'TTTS3035R',
          date: '20261002',
          orderNo: '101',
          side: 'buy',
          qty: 3,
          price: '35.5',
          status: 'expired',
          evidence: 'fixture-terminal',
        ),
      ];
      final report = (await service.run(r, force: true))!;
      expect(report.byType(ReconcileDeltaType.reservationReview), isEmpty);
      expect(
        (await observations.latest())!.reservationOutcomes.single.status,
        'expired',
      );
    },
  );
  test(
    'empty local journal still queries whole account, records external fills, trips HALT',
    () async {
      repo.fills = [fill()];
      final report = (await service.run(repo))!;
      expect(repo.ranges.first.$1, '20260905');
      expect(repo.ranges.last.$2, '20261004');
      expect(repo.ranges, hasLength(5));
      expect(report.requiresHalt, true);
      expect(await halt.isTripped(), true);
      expect((await observations.latest())!.fills.single.filledQty, '6');
      expect(await observations.checkpoint(), '20261004');
      expect(ack.keys, isEmpty, reason: 'display is not human acknowledgement');
    },
  );
  test(
    'partial then full fill survives restart and is not added twice',
    () async {
      await tracked.append(order());
      repo.fills = [fill()];
      await service.run(repo);
      expect((await tracked.load()).single.phase, OrderPhase.partiallyFilled);
      final unchangedPartial = await service.run(repo, force: true);
      expect(unchangedPartial?.changeSummary?.newOrIncreasedFills, 0);
      repo.fills = [fill(qty: '10')];
      now = now.add(const Duration(days: 1));
      final updated = await service.run(repo, force: true);
      expect(updated?.changeSummary?.newOrIncreasedFills, 1);
      expect((await tracked.load()).single.phase, OrderPhase.filled);
      expect((await observations.latest())!.fills.single.filledQty, '10');
      expect(
        repo.ranges.last.$1,
        '20261002',
        reason: 'older open order is included',
      );
      final repeated = await service.run(repo, force: true);
      expect(repeated?.changeSummary?.newOrIncreasedFills, 0);
    },
  );
  test('previous executions cannot silently disappear or decrease', () async {
    await observations.save(observation(fills: [fill()]));
    for (final rows in [
      <FilledOrder>[],
      [fill(qty: '5')],
    ]) {
      repo.fills = rows;
      expect((await service.run(repo, force: true))!.queryFailed, true);
      expect(await observations.checkpoint(), '20261002');
    }
  });

  test(
    'human acknowledgement alone cannot release partial-fill buy hold',
    () async {
      await tracked.append(order());
      repo.fills = [fill()];
      final report = (await service.run(repo))!;
      await service.acknowledgeFindings(report);
      await expectLater(
        service.ensureReadyForBuy(repo),
        throwsA(isA<BusinessError>()),
      );
      repo.fills = [fill(qty: '10')];
      await service.run(repo, force: true);
      await expectLater(
        service.ensureReadyForBuy(repo),
        throwsA(isA<BusinessError>()),
      );
      // A restart, later full fill or clearing HALT is not human confirmation
      // of the strategy cycle and real cash basis.
      await halt.clear();
      final restarted = OrderReconciliationService(
        trackedStore: tracked,
        ackStore: ack,
        halt: halt,
        observations: observations,
        clock: () => now,
      );
      await expectLater(
        restarted.ensureReadyForBuy(repo),
        throwsA(isA<BusinessError>()),
      );
    },
  );

  test(
    'unreviewed external full fills survive subsequent checkpoints',
    () async {
      repo.fills = [fill(qty: '10')];
      expect((await service.run(repo))!.requiresHalt, true);
      final repeated = (await service.run(repo, force: true))!;
      expect(repeated.requiresHalt, true);
      expect(repo.ranges.last.$1, '20261002');
      await service.acknowledgeFindings(repeated);
      expect((await service.run(repo, force: true))!.requiresHalt, false);
      await halt.clear();
      await expectLater(
        service.ensureReadyForBuy(repo),
        throwsA(
          isA<BusinessError>().having(
            (e) => e.message,
            'human review action',
            contains('실제 회차·잔액 확인'),
          ),
        ),
      );
    },
  );

  test('checkpoint overlaps prior day and preserves history', () async {
    await observations.save(observation());
    await service.run(repo);
    expect(repo.ranges.single, ('20261001', '20261004'));
    expect(await db.query('broker_observations'), hasLength(2));
  });

  test(
    'v3 upgrade reconstructs review hold from an older partial snapshot',
    () async {
      await tracked.append(order());
      repo.fills = [fill()];
      await service.run(repo);
      repo.fills = [fill(qty: '10')];
      now = now.add(const Duration(days: 1));
      await service.run(repo, force: true);
      // Reconstruct the old schema: the latest observation is now fully filled,
      // but the earlier partial evidence must survive migration.
      for (final table in [
        'execution_review_holds',
        'order_approvals',
        'order_cash_reservations',
        'order_funding_state',
      ]) {
        await db.execute('DROP TABLE $table');
      }
      for (final table in [
        'order_execution_policy_active',
        'order_execution_policies',
        'broker_cost_batches',
        'execution_cost_active',
        'execution_cost_evidence',
        'dongpa_rehearsal_sessions',
        'dongpa_rehearsal_days',
        'dongpa_rehearsal_intents',
        'dongpa_rehearsal_receipts',
        'dongpa_rehearsal_events',
        'actual_execution_events',
        'dongpa_operating_checkpoints',
        'dongpa_operating_active',
        'dongpa_operating_plans',
        'dongpa_operating_order_links',
      ]) {
        await db.execute('DROP TABLE $table');
      }
      await db.execute('DROP TABLE operation_audit_events');
      await db.execute('DROP TABLE broker_verification_samples');
      await db.execute('DROP TABLE account_policy_documents');
      await db.setVersion(3);
      final path = db.path;
      await db.close();
      db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      expect(await observations.reviewHolds(), isNotEmpty);
      await expectLater(
        service.ensureReadyForBuy(repo),
        throwsA(isA<BusinessError>()),
      );
    },
  );

  test(
    'older logical backup reconstructs holds rather than granting resume',
    () async {
      await tracked.append(order());
      repo.fills = [fill()];
      await service.run(repo);
      final snapshot = Map<String, dynamic>.from(
        await OrderJournalBackup.export(db),
      );
      snapshot.remove('accountPolicies');
      snapshot['version'] = 2;
      snapshot.remove('executionReviews');
      snapshot.remove('approvals');
      snapshot.remove('reservations');
      await db.delete('execution_review_holds');
      await OrderJournalBackup.restore(db, snapshot);
      expect(await observations.reviewHolds(), isNotEmpty);
      await expectLater(
        service.ensureReadyForBuy(repo),
        throwsA(isA<BusinessError>()),
      );
    },
  );
  test(
    'query failure does not advance checkpoint and buy remains blocked, immediate retry works',
    () async {
      await observations.save(observation());
      repo.fail = true;
      await expectLater(
        service.ensureReadyForBuy(repo),
        throwsA(
          isA<BusinessError>().having(
            (e) => e.message,
            'query retry action',
            contains('계좌 조회에 실패'),
          ),
        ),
      );
      expect(await observations.checkpoint(), '20261002');
      expect(service.lastReport!.queryFailed, true);
      repo.fail = false;
      await service.ensureReadyForBuy(repo);
      expect(await observations.checkpoint(), '20261004');
    },
  );
  test(
    'checkpoint and snapshot commit together; disk failure cannot create success',
    () async {
      await db.execute(
        "CREATE TRIGGER fail_checkpoint BEFORE INSERT ON reconciliation_checkpoints BEGIN SELECT RAISE(ABORT, 'disk'); END",
      );
      final report = (await service.run(repo))!;
      expect(report.queryFailed, true);
      expect(await observations.latest(), isNull);
      expect(await observations.checkpoint(), isNull);
    },
  );
  test('concurrent resume/manual calls share one complete query run', () async {
    repo.barrier = Completer<void>();
    final a = service.run(repo);
    final b = service.run(repo, force: true);
    await Future<void>.delayed(Duration.zero);
    repo.barrier!.complete();
    final reports = await Future.wait([a, b]);
    expect(identical(reports[0], reports[1]), true);
    expect(repo.ranges, hasLength(5));
  });
  test(
    'gap beyond 90 days is not silently truncated or checkpointed',
    () async {
      await observations.save(observation(from: '20260101', to: '20260102'));
      final report = (await service.run(repo))!;
      expect(report.queryFailed, true);
      expect(report.failureReason, contains('90일'));
      expect(repo.ranges, isEmpty);
      expect(await observations.checkpoint(), '20260102');
    },
  );
  test('invalid broker date or qty never reaches checkpoint', () async {
    await expectLater(
      observations.save(observation(fills: [fill(date: '20260230')])),
      throwsA(isA<FormatException>()),
    );
    await expectLater(
      observations.save(observation(fills: [fill(qty: '11')])),
      throwsA(isA<FormatException>()),
    );
    expect(await observations.checkpoint(), isNull);
  });
  test(
    'repeated identical snapshot deduplicates, account/env isolated',
    () async {
      final data = observation(fills: [fill()]);
      await observations.save(data);
      await observations.save(data);
      expect(await db.query('broker_observations'), hasLength(1));
      final other = BrokerObservationStore(
        scope: () async => OrderAccountScope(
          broker: BrokerId.kis,
          accountId: 'a' * 64,
          environment: 'mock',
        ),
        database: () async => db,
      );
      expect(await other.latest(), isNull);
      expect(await other.checkpoint(), isNull);
    },
  );
  test(
    'backup retains observations, invalidates checkpoints; tampering rejected',
    () async {
      await observations.save(observation(fills: [fill()]));
      final backup = await OrderJournalBackup.export(db);
      await OrderJournalBackup.restore(db, backup);
      expect(await observations.checkpoint(), isNull);
      expect((await observations.latest())!.fills, hasLength(1));
      final broken = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
      broken['observations'][0]['payload'] = '{}';
      expect(() => OrderJournalBackup.validate(broken), throwsA(anything));
    },
  );
  test(
    'human review acknowledges exact facts; changed cumulative fill alerts again',
    () async {
      repo.fills = [fill()];
      final report = (await service.run(repo))!;
      await service.acknowledgeFindings(report);
      expect(ack.keys, hasLength(1));
      expect((await service.run(repo, force: true))!.requiresHalt, false);
      repo.fills = [fill(qty: '8')];
      expect((await service.run(repo, force: true))!.requiresHalt, true);
      await expectLater(
        service.acknowledgeFindings(report),
        throwsA(isA<BusinessError>()),
      );
      expect(await halt.isTripped(), true, reason: 'review never clears HALT');
    },
  );
  test(
    'JSON-only restore forces a new query even with a warm success cache',
    () async {
      await service.ensureReadyForBuy(repo);
      final calls = repo.ranges.length;
      await BackupService(
        directory: dir,
        orderDatabase: () async => db,
      ).restoreBundle(
        jsonEncode({'format': 'dongpa-backup', 'version': 1, 'files': {}}),
      );
      expect(await observations.checkpoint(), isNull);
      repo.fail = true;
      await expectLater(
        service.ensureReadyForBuy(repo),
        throwsA(isA<BusinessError>()),
      );
      expect(repo.ranges.length, greaterThan(calls));
      expect(await halt.isTripped(), true);
    },
  );

  test('old open order expands range even after newer checkpoint', () async {
    await observations.save(observation());
    await tracked.append(order(date: '20260910'));
    await service.run(repo);
    expect(repo.ranges.first.$1, '20260910');
  });
  test(
    'reviewed Dongpa can pass buy reconciliation, other strategies stay held; HALT is unchanged',
    () async {
      final operating = DongpaOperatingStore(
        scope: () async => account,
        database: () async => db,
        clock: () => now,
      );
      service = OrderReconciliationService(
        trackedStore: tracked,
        ackStore: ack,
        halt: halt,
        observations: observations,
        clock: () => now,
        reviewedDongpaReady: operating.readyForReviewedBuy,
      );
      repo.fills = [fill()];
      await service.run(repo, force: true);
      expect(await halt.isTripped(), isTrue);
      await operating.confirm(
        basis: await operating.reviewBasis(),
        state: DongpaOperatingState(
          asOf: '20261002',
          capital: 13000,
          cash: 1000,
          completedDays: 10,
          season: 1,
          outsideQty: 0,
          lots: [],
          note: '계좌 현금·보유 0주와 외부 거래 확인',
        ),
        config: DongpaConfig.defaultConfig,
        costsAndAllocationConfirmed: true,
        terminalOrdersConfirmed: true,
      );
      await service.ensureReadyForBuy(repo, strategyId: 'dongpa_soxl');
      expect(await halt.isTripped(), isTrue);
      await expectLater(
        service.ensureReadyForBuy(repo, strategyId: 'dongpa_tqqq'),
        throwsA(isA<BusinessError>()),
      );
      // A new full fill changes both the exact acknowledgement and the ledger.
      now = now.add(const Duration(seconds: 1));
      repo.fills = [fill(qty: '10')];
      await expectLater(
        service.ensureReadyForBuy(repo, strategyId: 'dongpa_soxl'),
        throwsA(isA<BusinessError>()),
      );
    },
  );
}
