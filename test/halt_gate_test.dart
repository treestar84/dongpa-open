import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/broker/halt_gate_broker_repository.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';

class _CountingRepo implements BrokerAccountRepository {
  int submitCount = 0;
  int cancelCount = 0;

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
    return CancelResult(cancelOrderNo: 'c1', originalOrderNo: orderNo);
  }
}

void main() {
  late Directory tempDir;
  late HaltSwitch halt;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('halt_gate_test');
    halt = HaltSwitch(pathResolver: () async => '${tempDir.path}/HALT');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('HaltSwitch', () {
    test('기본 상태는 트립 아님', () async {
      expect(await halt.isTripped(), isFalse);
      expect(await halt.reason(), isNull);
    });

    test('trip 후 트립 상태, 사유 조회 가능', () async {
      await halt.trip('테스트 사유');
      expect(await halt.isTripped(), isTrue);
      expect(await halt.reason(), contains('테스트 사유'));
    });

    test('이미 트립된 상태의 trip은 첫 사유를 보존한다', () async {
      await halt.trip('첫 원인');
      await halt.trip('나중 원인');
      expect(await halt.reason(), contains('첫 원인'));
      expect(await halt.reason(), isNot(contains('나중 원인')));
    });

    test('해제 검토 중 다시 차단되면 이전 확인으로 해제할 수 없다', () async {
      await halt.trip('기존 사유');
      final first = await halt.review();
      await halt.trip('새 차단 요청');
      await expectLater(halt.clearReviewed(first), throwsStateError);
      expect(await halt.isTripped(), isTrue);
      await halt.clearReviewed(await halt.review());
      expect(await halt.isTripped(), isFalse);
    });
    test('clear로 해제된다', () async {
      await halt.trip('x');
      await halt.clear();
      expect(await halt.isTripped(), isFalse);
    });

    test('파일 내용이 비어 있어도(손상) 존재 자체가 트립이다', () async {
      await File('${tempDir.path}/HALT').writeAsString('');
      expect(await halt.isTripped(), isTrue);
      expect(await halt.reason(), isNull);
    });
  });

  group('HaltGateBrokerRepository', () {
    Future<OrderSubmitResult> submit(BrokerAccountRepository repo) =>
        repo.submitOrder(
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          qty: '1',
          price: '30.00',
        );

    test('트립 아니면 제출 통과', () async {
      final inner = _CountingRepo();
      final gate = HaltGateBrokerRepository(inner: inner, halt: halt);
      final result = await submit(gate);
      expect(result.orderNo, 'OK');
      expect(inner.submitCount, 1);
    });

    test('트립이면 제출을 BusinessError로 거부하고 inner에 닿지 않는다', () async {
      await halt.trip('대사 이상');
      final inner = _CountingRepo();
      final gate = HaltGateBrokerRepository(inner: inner, halt: halt);
      await expectLater(
        submit(gate),
        throwsA(
          isA<BusinessError>().having(
            (e) => e.toString(),
            'message',
            contains('HALT'),
          ),
        ),
      );
      expect(inner.submitCount, 0);
    });

    test('트립 중에도 취소는 통과한다(리스크 축소 방향)', () async {
      await halt.trip('x');
      final inner = _CountingRepo();
      final gate = HaltGateBrokerRepository(inner: inner, halt: halt);
      final result = await gate.cancelOrder(
        orderNo: 'n',
        symbol: 'SOXL',
        exchange: 'AMEX',
        qty: '1',
        price: '30.00',
      );
      expect(result.originalOrderNo, 'n');
      expect(inner.cancelCount, 1);
    });

    test('해제 후에는 다시 제출된다', () async {
      await halt.trip('x');
      await halt.clear();
      final inner = _CountingRepo();
      final gate = HaltGateBrokerRepository(inner: inner, halt: halt);
      await submit(gate);
      expect(inner.submitCount, 1);
    });
  });
}
