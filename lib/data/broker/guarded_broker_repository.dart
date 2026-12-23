import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/protections/protection_models.dart';
import '../../domain/protections/protections.dart';
import '../../domain/orders/reservation_submission.dart';

/// [BrokerAccountRepository] 데코레이터. 신규 매수(`side == 'buy'`) 제출
/// 앞단에서 [ProtectionChain]을 평가해 잠금 상태면 [BusinessError]로 거부한다.
///
/// exit_owner 규율: 기존 보유 청산(매도)은 동파 엔진이 단일 소유하므로
/// Protection은 절대 개입하지 않는다 — `side == 'sell'`은 무조건 통과.
/// 나머지 메서드는 모두 내부 저장소(inner)에 위임한다.
class GuardedBrokerRepository
    implements BrokerAccountRepository, BrokerReservationSubmitter {
  GuardedBrokerRepository({
    required this.inner,
    required this.chainBuilder,
    required this.contextBuilder,
  });

  final BrokerAccountRepository inner;
  final ProtectionChain Function() chainBuilder;
  final ProtectionContext Function() contextBuilder;

  ProtectionContext _contextForBuy(String qty, String price) {
    final quantity = int.tryParse(qty);
    final unitPrice = double.tryParse(price);
    if (quantity == null ||
        quantity <= 0 ||
        unitPrice == null ||
        !unitPrice.isFinite ||
        unitPrice <= 0 ||
        !(quantity * unitPrice).isFinite) {
      throw const BusinessError('매수 수량과 가격 상한을 확인할 수 없습니다.');
    }
    final context = contextBuilder();
    return ProtectionContext(
      recentClosedTrades: context.recentClosedTrades,
      equityCurve: context.equityCurve,
      currentExposure: context.currentExposure,
      totalAssets: context.totalAssets,
      proposedOrderNotional: quantity * unitPrice,
      recentSubmitAttempts: context.recentSubmitAttempts,
      asOf: context.asOf,
    );
  }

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
    if (side == 'buy') {
      final chain = chainBuilder();
      final ctx = _contextForBuy(qty, price);
      final lock = chain.firstLock(ctx);
      if (lock != null) {
        throw BusinessError(
          '[${lock.sourceId}] 신규 매수가 보호 규칙에 의해 차단되었습니다'
          '${lock.reason != null ? ' — ${lock.reason}' : ''}',
        );
      }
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
  void validateReservation(ReservationOrderRequest request) {
    final target = inner;
    if (target is! BrokerReservationSubmitter) {
      throw const BusinessError('예약 주문을 지원하지 않는 브로커 경로입니다.');
    }
    (target as BrokerReservationSubmitter).validateReservation(request);
  }

  @override
  Future<ReservationReceipt> submitReservation(
    ReservationOrderRequest request,
  ) async {
    validateReservation(request);
    if (request.side == 'buy') {
      final lock = chainBuilder().firstLock(
        _contextForBuy(request.qty, request.price),
      );
      if (lock != null) {
        throw BusinessError('[${lock.sourceId}] 신규 예약 매수가 보호 규칙에 의해 차단되었습니다.');
      }
    }
    return (inner as BrokerReservationSubmitter).submitReservation(request);
  }
}
