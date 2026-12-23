import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/dto/reservation_dto.dart';
import 'package:trade_bot/data/kis/dto/reservation_submit_dto.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/data/orders/lifecycle_tracked_broker_repository.dart';
import 'package:trade_bot/data/orders/order_journal_backup.dart';
import 'package:trade_bot/data/orders/resolve_submitted_reservations.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_reconciliation_service.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/data/broker/halt_gate_broker_repository.dart';
import 'package:trade_bot/data/broker/guarded_broker_repository.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/domain/orders/broker_reservation.dart';
import 'package:trade_bot/domain/orders/broker_order_outcome.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/domain/orders/reservation_submission.dart';
import 'kis_reservation_test.dart' show row, fill;

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) => handler(o);
  @override
  void close({bool force = false}) {}
}

ResponseBody response(Map<String, dynamic> j) => ResponseBody.fromString(
  jsonEncode(j),
  200,
  headers: {
    'content-type': ['application/json'],
  },
);
KisRepository repository(
  Future<ResponseBody> Function(RequestOptions) handler, {
  bool mock = false,
}) => KisRepository(
  client: KisClient(
    appkey: 'fixture',
    appsecret: 'fixture',
    accountNo: 'fixture',
    accountProductCode: '01',
    isMock: mock,
    secureStorage: const FlutterSecureStorage(),
    testHttpClientAdapter: _Adapter(handler),
    authDio: Dio()
      ..httpClientAdapter = _Adapter(
        (_) async => response({'access_token': 'fixture', 'expires_in': 86400}),
      ),
  ),
);
ReservationOrderRequest request({
  String method = 'LIMIT',
  String side = 'buy',
}) => ReservationOrderRequest(
  symbol: 'SOXL',
  exchange: 'AMEX',
  side: side,
  qty: '3',
  price: method == 'MOC' ? '0' : '35.50',
  method: method,
  tradingDate: '20261012',
  receiptDate: '20261012',
);

class _Broker extends Fake
    implements
        BrokerAccountRepository,
        BrokerReservationSubmitter,
        BrokerReservationReader {
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  int calls = 0;
  Object? failure;
  double available = 1000;
  Future<void> Function()? onPost;
  List<BrokerReservation> readings = [];
  List<FilledOrder> fills = [];
  @override
  Future<List<BrokerReservation>> getReservations({
    required String fromDate,
    required String toDate,
  }) async => readings;
  @override
  Future<List<BrokerOrderOutcome>> getReservationOutcomes(String date) async =>
      [];
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => fills
      .where(
        (f) =>
            f.tradingDate!.compareTo(fromDate) >= 0 &&
            f.tradingDate!.compareTo(toDate) <= 0,
      )
      .toList();
  @override
  Future<List<PendingOrder>> getPendingOrders() async => [];
  @override
  Future<AccountBalance> getBalance() async => const AccountBalance(
    cashUsd: 893.50,
    totalEvalUsd: 106.50,
    unrealizedPnlUsd: 0,
    positions: [],
  );
  @override
  void validateReservation(ReservationOrderRequest r) {
    if (r.method != 'LIMIT') {
      throw const BusinessError('fixture contract only LIMIT');
    }
  }

  @override
  Future<ReservationReceipt> submitReservation(
    ReservationOrderRequest r,
  ) async {
    calls++;
    await onPost?.call();
    if (failure != null) throw failure!;
    return ReservationReceipt(date: r.receiptDate, number: '91');
  }

  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async => OrderableAmount(
    currency: 'USD',
    orderableAmountUsd: available,
    maxOrderableQty: 100,
    exchangeRate: 1300,
  );
}

class _Ack extends ReconcileAckStore {
  @override
  Future<Set<String>> load() async => {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  sqfliteFfiInit();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test(
    'reservation body uses separate FT fields; candidate LOC/MOC never become MOO',
    () {
      for (final entry in [
        ('LIMIT', 'buy', '00'),
        ('LOC', 'buy', '34'),
        ('LOC', 'sell', '34'),
        ('MOC', 'sell', '33'),
      ]) {
        final b = kisReservationRequestBody(
          request(method: entry.$1, side: entry.$2),
          accountNo: 'fixture',
          accountProductCode: '01',
        );
        expect(b['ORD_DVSN'], entry.$3);
        expect(b['FT_ORD_QTY'], '3');
        expect(b.containsKey('ORD_QTY'), false);
        expect(b.containsKey('OVRS_ORD_UNPR'), false);
        expect(b.containsKey('SLL_BUY_DVSN_CD'), false);
      }
      expect(() => request(method: 'MOC'), throwsA(isA<BusinessError>()));
    },
  );
  test(
    'verified limit POST uses exact real/mock buy/sell TR and returns a reservation receipt',
    () async {
      for (final mock in [false, true]) {
        for (final side in ['buy', 'sell']) {
          final calls = <RequestOptions>[];
          final receipt = await repository((o) async {
            calls.add(o);
            return response({
              'rt_cd': '0',
              'output': {'ODNO': '0000000091'},
            });
          }, mock: mock).submitReservation(request(side: side));
          expect(receipt.date, '20261012');
          expect(receipt.number, '0000000091');
          expect(calls, hasLength(1));
          expect(calls.single.method, 'POST');
          expect(calls.single.path, KisEndpoints.reservationSubmit);
          expect(
            calls.single.headers['tr_id'],
            '${mock ? 'V' : 'T'}TTT${side == 'buy' ? '3014' : '3016'}U',
          );
          expect((calls.single.data as Map)['FT_ORD_UNPR3'], '35.50');
        }
      }
    },
  );
  test(
    'unverified close reservation stops before auth/HTTP, with no type substitution',
    () async {
      var calls = 0;
      final repo = repository((o) async {
        calls++;
        return response({});
      });
      for (final entry in [('LOC', 'buy'), ('LOC', 'sell'), ('MOC', 'sell')]) {
        await expectLater(
          repo.submitReservation(request(method: entry.$1, side: entry.$2)),
          throwsA(isA<BusinessError>()),
        );
      }
      expect(calls, 0);
    },
  );
  test('success without a valid receipt remains a parsing failure', () {
    for (final b in <Map<String, dynamic>>[
      {
        'output': {'ODNO': '91'},
      },
      {'rt_cd': '0', 'output': []},
      {
        'rt_cd': '0',
        'output': {'ODNO': ''},
      },
      {
        'rt_cd': '0',
        'output': {'ODNO': '0000'},
      },
      {
        'rt_cd': '0',
        'output': {'ODNO': 91},
      },
    ]) {
      expect(
        () => kisReservationReceipt(b, '20261012'),
        throwsA(isA<ParseError>()),
      );
    }
  });
  test('reservation POST receive timeout and 401 never resend', () async {
    for (final timeout in [true, false]) {
      var calls = 0;
      final repo = repository((o) async {
        calls++;
        if (timeout) {
          throw DioException(
            requestOptions: o,
            type: DioExceptionType.receiveTimeout,
          );
        }
        return ResponseBody.fromString(
          '{}',
          401,
          headers: {
            'content-type': ['application/json'],
          },
        );
      });
      await expectLater(
        repo.submitReservation(request()),
        throwsA(timeout ? isA<KisOrderResultUnknownError>() : isA<AppError>()),
      );
      expect(calls, 1);
    }
  });
  test(
    'KST reception, ET target, DST, maintenance and holidays are distinct',
    () {
      for (final entry in [
        (DateTime.utc(2026, 10, 12, 0, 59, 59), false),
        (DateTime.utc(2026, 10, 12, 1), true),
        (DateTime.utc(2026, 10, 12, 7, 29, 59), true),
        (DateTime.utc(2026, 10, 12, 7, 30), false),
        (DateTime.utc(2026, 10, 12, 7, 45), true),
        (DateTime.utc(2026, 10, 12, 13, 19, 59), true),
        (DateTime.utc(2026, 10, 12, 13, 20), false),
      ]) {
        expect(canSubmitKisReservation(entry.$1, '20261012'), entry.$2);
      }
      expect(
        canSubmitKisReservation(
          DateTime.utc(2026, 12, 14, 14, 19, 59),
          '20261214',
        ),
        true,
      );
      expect(
        canSubmitKisReservation(DateTime.utc(2026, 12, 14, 14, 20), '20261214'),
        false,
      );
      expect(
        canSubmitKisReservation(DateTime.utc(2026, 10, 10, 1), '20261012'),
        false,
      );
      expect(
        canSubmitKisReservation(DateTime.utc(2026, 12, 25, 1), '20261228'),
        false,
      );
      expect(
        canSubmitKisReservation(DateTime.utc(2026, 10, 12, 1), '20261013'),
        false,
      );
    },
  );

  group('durable approved gateway', () {
    late Directory dir;
    late Database db;
    late SqliteTrackedOrderStore store;
    late _Broker broker;
    late DateTime instant;
    late LifecycleTrackedBrokerRepository gateway;
    ManualOrderApproval approval({String method = 'LIMIT'}) =>
        ManualOrderApproval(
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          qty: '3',
          price: '35.50',
          method: method,
          approvedAt: instant,
          reservationTradingDate: '20261012',
        );
    setUp(() async {
      instant = DateTime.utc(2026, 10, 12, 1);
      dir = await Directory.systemTemp.createTemp('reservation_gateway');
      db = await AppDatabase.open(
        path: '${dir.path}/db',
        factory: databaseFactoryFfi,
      );
      store = SqliteTrackedOrderStore(
        enforceLiveCapitalSafety:
            false, // Isolate journal/settlement mechanics; guarded E2E is separate.
        scope: () async => OrderAccountScope(
          broker: BrokerId.kis,
          accountId: 'a' * 64,
          environment: 'live',
        ),
        database: () async => db,
        legacyPath: () async => '${dir.path}/legacy',
      );
      broker = _Broker();
      gateway = LifecycleTrackedBrokerRepository(
        inner: broker,
        store: store,
        strategyId: 'breakout_soxl',
        clock: () => instant,
        requireManualApproval: true,
      );
    });
    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    test(
      'approval, intent and funding commit before POST; receipt is never orderNo',
      () async {
        broker.onPost = () async {
          expect((await store.load()).single.isReservation, true);
          expect((await db.query('order_approvals')), hasLength(1));
          expect((await store.heldCashReservations()).values.single, 10650);
        };
        final result = await gateway.submitApprovedReservation(
          approval(),
          tradingDate: '20261012',
        );
        final saved = (await store.load()).single;
        expect(result.number, '91');
        expect(saved.orderNo, isNull);
        expect(saved.reservationReceiptNo, '91');
        expect(saved.tradingDate, '20261012');
        expect(
          trackedOrderFromJson(trackedOrderToJson(saved)).reservationReceiptNo,
          '91',
        );
        await expectLater(
          gateway.submitApprovedReservation(
            approval(),
            tradingDate: '20261012',
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(broker.calls, 1);
        final backup = Map<String, dynamic>.from(
          await OrderJournalBackup.export(db),
        );
        expect(backup['version'], 13);
        OrderJournalBackup.validate(backup);
        expect(
          () => OrderJournalBackup.validate({...backup, 'version': 10}),
          throwsA(isA<StorageError>()),
        );
      },
    );
    test(
      'timeout retains intent and funds and prevents a second POST',
      () async {
        broker.failure = const KisOrderResultUnknownError();
        await expectLater(
          gateway.submitApprovedReservation(
            approval(),
            tradingDate: '20261012',
          ),
          throwsA(isA<KisOrderResultUnknownError>()),
        );
        final saved = (await store.load()).single;
        expect(saved.phase, OrderPhase.submitted);
        expect(saved.reservationReceiptNo, isNull);
        expect((await store.heldCashReservations()).values.single, 10650);
        await expectLater(
          gateway.submitApprovedReservation(
            approval(),
            tradingDate: '20261012',
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(broker.calls, 1);
      },
    );
    test(
      'unverified type, expired approval, insufficient USD and wrong session send nothing',
      () async {
        final regularApproval = ManualOrderApproval(
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          qty: '3',
          price: '35.50',
          method: 'LIMIT',
          approvedAt: instant,
        );
        await expectLater(
          gateway.submitApprovedReservation(
            regularApproval,
            tradingDate: '20261012',
          ),
          throwsA(isA<BusinessError>()),
        );
        await expectLater(
          gateway.submitApprovedOrder(approval()),
          throwsA(isA<BusinessError>()),
        );
        await expectLater(
          gateway.submitApprovedReservation(
            approval(method: 'LOC'),
            tradingDate: '20261012',
          ),
          throwsA(isA<BusinessError>()),
        );
        final old = approval();
        instant = instant.add(const Duration(minutes: 2));
        await expectLater(
          gateway.submitApprovedReservation(old, tradingDate: '20261012'),
          throwsA(isA<BusinessError>()),
        );
        await expectLater(
          gateway.submitApprovedReservation(
            approval(),
            tradingDate: '20261013',
          ),
          throwsA(isA<BusinessError>()),
        );
        broker.available = 100;
        await expectLater(
          gateway.submitApprovedReservation(
            approval(),
            tradingDate: '20261012',
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(broker.calls, 0);
        expect(await store.load(), isEmpty);
        expect(await db.query('order_approvals'), isEmpty);
      },
    );
    test(
      'only a saved receipt plus matching actual broker evidence attaches orderNo',
      () async {
        await gateway.submitApprovedReservation(
          approval(),
          tradingDate: '20261012',
        );
        final saved = (await store.load()).single;
        final r = KisReservationDto.fromJson(row());
        final updates = resolveSubmittedReservations(
          tracked: [saved],
          reservations: [r],
          fills: [fill()],
          pending: [],
          at: instant,
        );
        expect(updates.single.orderNo, '101');
        expect(updates.single.reservationReceiptNo, '91');
        await store.updateOrder(updates.single);
        final mapped = (await store.load()).single;
        expect(mapped.orderNo, '101');
        expect(
          resolveSubmittedReservations(
            tracked: [mapped],
            reservations: [r],
            fills: [fill()],
            pending: [],
            at: instant,
          ),
          isEmpty,
        );
        final unknown = TrackedOrder(
          id: 'unknown',
          phase: OrderPhase.submitted,
          method: 'LIMIT',
          side: OrderSide.buy,
          qty: 3,
          price: 35.5,
          createdAt: instant,
          tradingDate: '20261012',
          symbol: 'SOXL',
          exchange: 'AMEX',
          isReservation: true,
        );
        expect(
          resolveSubmittedReservations(
            tracked: [unknown],
            reservations: [r],
            fills: [fill()],
            pending: [],
            at: instant,
          ),
          isEmpty,
        );
        expect(
          resolveSubmittedReservations(
            tracked: [saved],
            reservations: [r],
            fills: [fill(no: '91')],
            pending: [],
            at: instant,
          ),
          isEmpty,
        );
        for (final patch in [
          {'ft_ord_qty': '4'},
          {'ft_ord_unpr3': '36'},
          {'ord_dt': '20261013'},
        ]) {
          expect(
            () => resolveSubmittedReservations(
              tracked: [saved],
              reservations: [
                KisReservationDto.fromJson({...row(), ...patch}),
              ],
              fills: [fill()],
              pending: [],
              at: instant,
            ),
            throwsA(isA<BusinessError>()),
          );
        }
      },
    );
    test(
      'restart reconciliation retains linkage evidence and backup verifies actual ownership',
      () async {
        await gateway.submitApprovedReservation(
          approval(),
          tradingDate: '20261012',
        );
        instant = DateTime.utc(2026, 10, 12, 20, 10);
        broker.readings = [
          KisReservationDto.fromJson({...row(), 'ft_ccld_qty': '3'}),
        ];
        broker.fills = [
          FilledOrder(
            orderNo: '101',
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'buy',
            ordQty: '3',
            filledQty: '3',
            filledPrice: 35.5,
            orderTime: '160000',
            tradingDate: '20261012',
          ),
        ];
        final scope = OrderAccountScope(
          broker: BrokerId.kis,
          accountId: 'a' * 64,
          environment: 'live',
        );
        final observations = BrokerObservationStore(
          scope: () async => scope,
          database: () async => db,
        );
        final service = OrderReconciliationService(
          trackedStore: store,
          observations: observations,
          ackStore: _Ack(),
          halt: HaltSwitch(pathResolver: () async => '${dir.path}/HALT'),
          clock: () => toEt(instant),
        );
        final report = await service.run(broker, force: true);
        expect(report!.queryFailed, false);
        expect(report.requiresHalt, false);
        final saved = (await store.load()).single;
        expect(saved.orderNo, '101');
        expect(saved.phase, OrderPhase.filled);
        expect(saved.reservationReceiptNo, '91');
        expect(
          (await db.query('actual_execution_events')).single['order_id'],
          saved.id,
        );
        final backup = Map<String, dynamic>.from(
          await OrderJournalBackup.export(db),
        );
        OrderJournalBackup.validate(backup);
        expect(
          () => OrderJournalBackup.validate({...backup, 'observations': []}),
          throwsA(isA<StorageError>()),
        );
        final restored = await AppDatabase.open(
          path: '${dir.path}/restored',
          factory: databaseFactoryFfi,
        );
        try {
          await OrderJournalBackup.restore(restored, backup);
          final restoredOrder = trackedOrderFromJson(
            jsonDecode(
                  (await restored.query('order_journal')).single['payload']
                      as String,
                )
                as Map<String, dynamic>,
          );
          expect(restoredOrder.orderNo, '101');
          expect(restoredOrder.reservationReceiptNo, '91');
          expect(
            await restored.query('order_execution_policy_active'),
            isEmpty,
          );
          expect(await restored.query('reconciliation_checkpoints'), isEmpty);
        } finally {
          await restored.close();
        }
      },
    );
    test(
      'confirmed receipt waiting for forwarding is a hold; receiptless timeout still requires HALT',
      () async {
        await gateway.submitApprovedReservation(
          approval(),
          tradingDate: '20261012',
        );
        final saved = (await store.load()).single;
        final report = reconcileOrders(
          tracked: [saved],
          fills: [],
          pending: [],
          asOf: instant,
        );
        expect(report.requiresHalt, false);
        expect(
          report.byType(ReconcileDeltaType.reservationReview),
          hasLength(1),
        );
        final raw = trackedOrderToJson(saved)
          ..remove('reservationReceiptNo')
          ..remove('reservationReceiptDate');
        expect(
          reconcileOrders(
            tracked: [trackedOrderFromJson(raw)],
            fills: [],
            pending: [],
            asOf: instant,
          ).requiresHalt,
          true,
        );
      },
    );
    test(
      'HALT and protection failures also cover approved reservations; protections allow sell',
      () async {
        final halted = HaltGateBrokerRepository(
          inner: gateway,
          halt: HaltSwitch(pathResolver: () async => '${dir.path}/HALT'),
        );
        await File('${dir.path}/HALT').writeAsString('fixture');
        await expectLater(
          halted.submitApprovedReservation(approval(), tradingDate: '20261012'),
          throwsA(isA<BusinessError>()),
        );
        expect(await store.load(), isEmpty);
        await File('${dir.path}/HALT').delete();
        final protected = LifecycleTrackedBrokerRepository(
          inner: GuardedBrokerRepository(
            inner: broker,
            chainBuilder: () =>
                throw const BusinessError('fixture protection unavailable'),
            contextBuilder: () =>
                throw StateError('must not evaluate sell protection'),
          ),
          store: store,
          strategyId: 'breakout_soxl',
          clock: () => instant,
          requireManualApproval: true,
        );
        await expectLater(
          protected.submitApprovedReservation(
            approval(),
            tradingDate: '20261012',
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(broker.calls, 0);
        expect((await store.load()).single.phase, OrderPhase.rejected);
        expect(await store.heldCashReservations(), isEmpty);
        final sell = ManualOrderApproval(
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'sell',
          qty: '3',
          price: '35.50',
          method: 'LIMIT',
          approvedAt: instant,
          reservationTradingDate: '20261012',
        );
        expect(
          (await protected.submitApprovedReservation(
            sell,
            tradingDate: '20261012',
          )).number,
          '91',
        );
        expect(broker.calls, 1);
      },
    );
  });
}
