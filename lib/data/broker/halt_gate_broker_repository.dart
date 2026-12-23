import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/orders/reservation_submission.dart';
import '../orders/halt_switch.dart';

/// [BrokerAccountRepository] 데코레이터. 실경로 주문 제출 직전마다
/// [HaltSwitch]의 센티널 파일 존재를 확인해, 트립 상태면 제출을 거부한다.
/// 조회·취소는 통과시킨다 — 취소는 리스크를 줄이는 방향이라 중단 중에도
/// 허용한다. 호출측([orderSubmissionRepositoryProvider])이 실경로에서만
/// 최외곽으로 감싼다.
class HaltGateBrokerRepository
    implements
        BrokerAccountRepository,
        ManualOrderSubmission,
        ApprovedReservationSubmission {
  const HaltGateBrokerRepository({required this.inner, required this.halt});

  final BrokerAccountRepository inner;
  final HaltSwitch halt;

  @override
  BrokerId get brokerId => inner.brokerId;

  @override
  bool get isMock => inner.isMock;

  @override
  String get accountNo => inner.accountNo;

  @override
  Future<AccountBalance> getBalance() => inner.getBalance();

  @override
  Future<List<PendingOrder>> getPendingOrders() => inner.getPendingOrders();

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) => inner.getFilledOrders(fromDate: fromDate, toDate: toDate);

  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) => inner.getCurrentPrice(symbol: symbol, exchange: exchange);

  @override
  Future<double> getUsdKrwRate() => inner.getUsdKrwRate();

  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) => inner.getOrderableAmount(
    symbol: symbol,
    exchange: exchange,
    price: price,
  );

  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    if (await halt.isTripped()) {
      final reason = await halt.reason();
      throw BusinessError(
        'HALT 상태 — 실주문이 전량 차단되어 있습니다. 설정에서 해제하기 전까지 '
        '제출되지 않습니다.${reason == null ? '' : ' (사유: $reason)'}',
      );
    }
    return inner.submitOrder(
      symbol: symbol,
      exchange: exchange,
      side: side,
      qty: qty,
      price: price,
      method: method,
    );
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) => inner.cancelOrder(
    orderNo: orderNo,
    symbol: symbol,
    exchange: exchange,
    qty: qty,
    price: price,
  );

  @override
  Future<OrderSubmitResult> submitApprovedOrder(
    ManualOrderApproval approval,
  ) async {
    if (await halt.isTripped()) {
      throw const BusinessError('HALT 상태에서는 새 주문을 보낼 수 없습니다.');
    }
    final target = inner;
    if (target is! ManualOrderSubmission) {
      throw const BusinessError('승인 기록을 지원하지 않는 실주문 경로입니다.');
    }
    return (target as ManualOrderSubmission).submitApprovedOrder(approval);
  }

  @override
  Future<ReservationReceipt> submitApprovedReservation(
    ManualOrderApproval approval, {
    required String tradingDate,
  }) async {
    if (await halt.isTripped()) {
      throw const BusinessError('HALT 상태에서는 새 예약을 보낼 수 없습니다.');
    }
    final target = inner;
    if (target is! ApprovedReservationSubmission) {
      throw const BusinessError('승인 기록을 지원하지 않는 예약 경로입니다.');
    }
    return (target as ApprovedReservationSubmission).submitApprovedReservation(
      approval,
      tradingDate: tradingDate,
    );
  }
}
