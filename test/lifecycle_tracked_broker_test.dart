import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/core/time.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/orders/lifecycle_tracked_broker_repository.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

import 'support/fake_path_provider.dart';

class _RecordingRepo implements BrokerAccountRepository {
  _RecordingRepo({this.throwOnSubmit = false, this.throwResultUnknown = false});
  final bool throwOnSubmit;
  final bool throwResultUnknown;
  int submitCount = 0;
  int cancelCount = 0;
  Future<void> Function()? onSubmit;

  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  @override
  String get accountNo => 'REAL';
  @override
  Future<AccountBalance> getBalance() async => throw UnimplementedError();
  @override
  Future<List<PendingOrder>> getPendingOrders() async => const [];
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => const [];
  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async => throw UnimplementedError();
  @override
  Future<double> getUsdKrwRate() async => 1300;
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async => throw UnimplementedError();
  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    submitCount++;
    await onSubmit?.call();
    if (throwOnSubmit) throw const KisApiError('broker rejected');
    if (throwResultUnknown) throw const KisOrderResultUnknownError();
    return const OrderSubmitResult(orderNo: 'OK', orderTime: 't');
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    cancelCount++;
    return CancelResult(cancelOrderNo: 'C1', originalOrderNo: orderNo);
  }
}

Future<OrderSubmitResult> _submitMoc(BrokerAccountRepository repo) =>
    repo.submitOrder(
      symbol: 'SOXL',
      exchange: 'AMEX',
      side: 'buy',
      qty: '5',
      price: '44.00',
      method: 'MOC',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(zones.initializeTimeZones);

  // 2026-07-14는 화요일(휴장일 아님).
  DateTime clockAt(int h, int m) => toEt(DateTime.utc(2026, 7, 14, h + 4, m));

  late Directory tempDir;
  late TrackedOrderStore store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('tracked_orders_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
    store = const TrackedOrderStore();
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('전송 전 기록 중 마감이 지나면 브로커를 호출하지 않는다', () async {
    final inner = _RecordingRepo();
    var reads = 0;
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => reads++ == 0 ? clockAt(15, 40) : clockAt(16, 0),
    );
    await expectLater(_submitMoc(repo), throwsA(isA<BusinessError>()));
    expect(inner.submitCount, 0);
    expect((await store.load()).single.phase, OrderPhase.rejected);
  });

  test('컷오프 이전 제출은 inner로 전달되고 submitted까지 기록된다', () async {
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40), // MOC 컷오프(15:50) 이전
    );

    final result = await _submitMoc(repo);
    expect(result.orderNo, 'OK');
    expect(inner.submitCount, 1);

    final tracked = await store.load();
    expect(tracked, hasLength(1));
    expect(tracked.single.phase, OrderPhase.submitted);
    // draft->validated->submitted 전이가 실경로에서 강제된 증거.
    expect(tracked.single.history.map((t) => t.to).toList(), [
      OrderPhase.validated,
      OrderPhase.submitted,
    ]);
  });

  test('strategyId를 주면 기록된 TrackedOrder에 그대로 남는다', () async {
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      strategyId: 'breakout_soxl',
      clock: () => clockAt(15, 40),
    );

    await _submitMoc(repo);

    final tracked = await store.load();
    expect(tracked.single.strategyId, 'breakout_soxl');
    expect(tracked.single.orderNo, 'OK');
  });

  test('strategyId를 안 주면 null로 남는다(레거시 호출부 하위호환)', () async {
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40),
    );

    await _submitMoc(repo);

    final tracked = await store.load();
    expect(tracked.single.strategyId, isNull);
  });

  test('MOC 컷오프(15:50) 경과 제출은 BusinessError로 거부되고 inner 미호출', () async {
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 52), // 15:50 지남
    );

    await expectLater(_submitMoc(repo), throwsA(isA<BusinessError>()));
    expect(inner.submitCount, 0, reason: 'TIF 게이트가 실제 제출을 막는다');

    final tracked = await store.load();
    expect(tracked, hasLength(1));
    expect(tracked.single.phase, OrderPhase.expired);
  });

  test('브로커 거부 시 submitted->rejected로 기록하고 원인 재전파', () async {
    final inner = _RecordingRepo(throwOnSubmit: true);
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40),
    );

    await expectLater(_submitMoc(repo), throwsA(isA<KisApiError>()));
    expect(inner.submitCount, 1);

    final tracked = await store.load();
    expect(tracked.single.phase, OrderPhase.rejected);
  });

  test(
    '결과불명(전송 타임아웃) 시 rejected로 오기록하지 않고 submitted 유지 + 결과불명 노트 기록',
    () async {
      final inner = _RecordingRepo(throwResultUnknown: true);
      final repo = LifecycleTrackedBrokerRepository(
        inner: inner,
        store: store,
        clock: () => clockAt(15, 40),
      );

      await expectLater(
        _submitMoc(repo),
        throwsA(isA<KisOrderResultUnknownError>()),
      );
      expect(inner.submitCount, 1);

      final tracked = await store.load();
      expect(tracked, hasLength(1));
      // 확정 거부(rejected)로 기록되지 않는다 — 마지막으로 확인된 상태인
      // submitted를 그대로 유지한다.
      expect(tracked.single.phase, OrderPhase.submitted);
      expect(tracked.single.history.last.to, OrderPhase.submitted);
      expect(tracked.single.history.last.note, contains('[결과불명]'));
    },
  );

  test(
    'connection loss after broker acceptance locks UI and duplicate submits',
    () async {
      final inner = _RecordingRepo()
        ..onSubmit = () async {
          throw const NetworkError('connection reset after request');
        };
      final repo = LifecycleTrackedBrokerRepository(
        inner: inner,
        store: store,
        clock: () => clockAt(15, 40),
      );
      await expectLater(
        _submitMoc(repo),
        throwsA(isA<OrderResultUnknownError>()),
      );
      await expectLater(_submitMoc(repo), throwsA(isA<BusinessError>()));
      expect(inner.submitCount, 1);
      expect((await store.load()).single.phase, OrderPhase.submitted);
    },
  );

  test('잘못된 수량은 전송과 주문 기록 전에 차단한다', () async {
    // 감사 원장 수량/가격을 0으로 기본값 처리하면 실제로는 주문이 나갔는데
    // 원장에는 "0주 @ \$0"로 남아 사후 대사 근거를 잃는다(fail-closed 위반).
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40),
    );

    await expectLater(
      repo.submitOrder(
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        qty: '3.0', // int.tryParse 실패
        price: '44.00',
        method: 'MOC',
      ),
      throwsA(isA<BusinessError>()),
    );

    final tracked = await store.load();
    expect(tracked, isEmpty);
    expect(inner.submitCount, 0);
  });

  test('동일 거래일 동일 조건 주문의 재전송을 차단한다', () async {
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40),
    );
    await _submitMoc(repo);
    await expectLater(_submitMoc(repo), throwsA(isA<BusinessError>()));
    final tracked = await store.load();
    expect(tracked, hasLength(1));
    expect(inner.submitCount, 1);
    expect(tracked.every((o) => o.phase == OrderPhase.submitted), isTrue);
  });

  test('전송 전 기록 실패는 브로커 호출을 막는다', () async {
    await Directory('${tempDir.path}/tracked_orders.json').create();
    final failures = <OrderAuditFailure>[];
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40),
      onAuditFailure: failures.add,
    );

    await expectLater(_submitMoc(repo), throwsA(isA<StorageError>()));
    expect(inner.submitCount, 0);
  });

  test('브로커 호출 전에 복구 가능한 submitted 기록이 이미 저장되어 있다', () async {
    final inner = _RecordingRepo();
    inner.onSubmit = () async {
      final saved = (await store.load()).single;
      expect(saved.phase, OrderPhase.submitted);
      expect(saved.orderNo, isNull);
    };
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40),
    );
    await _submitMoc(repo);
    expect((await store.load()).single.orderNo, 'OK');
  });

  test('접수 후 기록 실패는 성공을 유지하고 선기록이 재전송을 차단한다', () async {
    final failingStore = _ReceiptFailingStore();
    final failures = <OrderAuditFailure>[];
    final inner = _RecordingRepo();
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: failingStore,
      clock: () => clockAt(15, 40),
      onAuditFailure: failures.add,
    );
    expect((await _submitMoc(repo)).orderNo, 'OK');
    expect(inner.submitCount, 1);
    expect(failures, hasLength(1));
    expect((await failingStore.load()).single.orderNo, isNull);
    await expectLater(_submitMoc(repo), throwsA(isA<BusinessError>()));
    expect(inner.submitCount, 1);
  });

  test('예상하지 못한 전송 오류를 확정 거부로 기록하지 않는다', () async {
    final inner = _RecordingRepo()
      ..onSubmit = () async => throw StateError('lost response');
    final repo = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: store,
      clock: () => clockAt(15, 40),
    );
    await expectLater(
      _submitMoc(repo),
      throwsA(isA<OrderResultUnknownError>()),
    );
    expect((await store.load()).single.phase, OrderPhase.submitted);
    await expectLater(_submitMoc(repo), throwsA(isA<BusinessError>()));
    expect(inner.submitCount, 1);
  });
  test(
    'KIS LOC cancellation obeys ten-minute cutoff and stored trading date',
    () async {
      final inner = _RecordingRepo();
      var now = clockAt(15, 50);
      await store.append(
        TrackedOrder(
          id: 'existing',
          phase: OrderPhase.submitted,
          method: 'LOC',
          side: OrderSide.sell,
          qty: 5,
          price: 44,
          // An imported UTC timestamp on another civil date is not the trade date.
          createdAt: DateTime.utc(2026, 7, 15),
          tradingDate: '20260714',
          history: [],
          orderNo: 'S1',
          symbol: 'SOXL',
          exchange: 'NASD',
        ),
      );
      final repo = LifecycleTrackedBrokerRepository(
        inner: inner,
        store: store,
        clock: () => now,
      );
      Future<CancelResult> cancel() => repo.cancelOrder(
        orderNo: 'S1',
        symbol: 'SOXL',
        exchange: 'NASD',
        qty: '5',
        price: '44',
      );
      expect((await cancel()).cancelOrderNo, 'C1');
      now = clockAt(15, 51);
      await expectLater(cancel(), throwsA(isA<BusinessError>()));
      expect(inner.cancelCount, 1);
    },
  );
}

class _ReceiptFailingStore extends TrackedOrderStore {
  @override
  Future<List<TrackedOrder>> updateOrder(TrackedOrder updated) async =>
      throw const StorageError('receipt disk failure');
}
