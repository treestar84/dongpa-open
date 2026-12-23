import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import 'paper_session_models.dart';
import 'paper_session_store.dart';

/// `BrokerAccountRepository`의 세 번째 구현체(모듈 E — PaperSession).
/// KIS/키움 실계좌와 나란히 꽂히는 완전한 페이퍼트레이딩 브로커다.
///
/// 원칙: **시세류는 실시세, 체결/지갑은 가상**.
/// [innerRepo]는 실제 시세·환율 조회를 위임받는 실계좌
/// repository이고, 이 클래스는 그 위에 가상 체결 큐/지갑만 얹는다.
class PaperBrokerRepository implements BrokerAccountRepository {
  PaperBrokerRepository({
    required this.brokerId,
    required BrokerAccountRepository innerRepo,
    required PaperSessionStore sessionStore,
    this.clock = DateTime.now,
  }) : _innerRepo = innerRepo,
       _store = sessionStore;

  @override
  final BrokerId brokerId;

  final BrokerAccountRepository _innerRepo;
  final PaperSessionStore _store;
  final DateTime Function() clock;

  static int _orderSeq = 0;

  @override
  bool get isMock => true;

  @override
  String get accountNo => 'PAPER-${brokerId.storageKey}';

  @override
  Future<AccountBalance> getBalance() async {
    final wallet = await _store.loadWallet();
    final positions = <Position>[];
    var totalEval = 0.0;
    var totalPnl = 0.0;

    for (final entry in wallet.holdings.entries) {
      final symbol = entry.key;
      final holding = entry.value;
      if (holding.qty <= 0) continue;

      double currentPrice = holding.avgPrice;
      try {
        final quote = await _innerRepo.getCurrentPrice(
          symbol: symbol,
          exchange: holding.exchange,
        );
        currentPrice = quote.price;
      } catch (_) {
        // 실시세 조회 실패 시 평균단가로 폴백(가상 평가금액이라도 표시).
      }

      final evalUsd = currentPrice * holding.qty;
      final pnlUsd = evalUsd - holding.avgPrice * holding.qty;
      totalEval += evalUsd;
      totalPnl += pnlUsd;

      positions.add(
        Position(
          symbol: symbol,
          exchange: holding.exchange,
          qty: holding.qty.toString(),
          avgPrice: holding.avgPrice,
          evalUsd: evalUsd,
          pnlUsd: pnlUsd,
          currentPrice: currentPrice,
        ),
      );
    }

    return AccountBalance(
      cashUsd: wallet.cashUsd,
      totalEvalUsd: totalEval,
      unrealizedPnlUsd: totalPnl,
      positions: positions,
    );
  }

  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    final queue = await _store.loadQueue();
    return queue
        .where((o) => o.status == PaperOrderStatus.pending)
        .map(
          (o) => PendingOrder(
            orderNo: o.id,
            symbol: o.symbol,
            exchange: o.exchange,
            side: o.side,
            qty: o.qty.toString(),
            remainingQty: o.qty.toString(),
            price: o.price,
            orderTime: o.submittedAt.toIso8601String(),
          ),
        )
        .toList();
  }

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async {
    final history = await _store.loadFillHistory();
    return history
        .where((f) {
          final filledAt = f.order.filledAt;
          if (filledAt == null) return false;
          final key = dateCompact(filledAt);
          return key.compareTo(fromDate.replaceAll('-', '')) >= 0 &&
              key.compareTo(toDate.replaceAll('-', '')) <= 0;
        })
        .map(
          (f) => FilledOrder(
            orderNo: f.order.id,
            symbol: f.order.symbol,
            exchange: f.order.exchange,
            side: f.order.side,
            ordQty: f.order.qty.toString(),
            filledQty: f.filledQty.toString(),
            filledPrice: f.fillPrice,
            orderTime: f.order.filledAt!.toIso8601String(),
            tradingDate: dateCompact(f.order.filledAt!),
          ),
        )
        .toList();
  }

  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) => _innerRepo.getCurrentPrice(symbol: symbol, exchange: exchange);

  @override
  Future<double> getUsdKrwRate() => _innerRepo.getUsdKrwRate();

  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    final unit = double.tryParse(price);
    if (unit == null || !unit.isFinite || unit <= 0) {
      throw const BusinessError('양수인 USD 주문가를 입력하세요.');
    }
    final cash = await _store.availableCashUsd();
    return OrderableAmount(
      currency: 'USD',
      orderableAmountUsd: cash,
      maxOrderableQty: (cash / (unit * (1 + _store.commissionRate))).floor(),
      exchangeRate: 0,
    );
  }

  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    final quantity = int.tryParse(qty), limit = double.tryParse(price);
    if (symbol.trim().isEmpty ||
        exchange.trim().isEmpty ||
        !{'buy', 'sell'}.contains(side) ||
        !{'LOC', 'MOC', 'LIMIT'}.contains(method) ||
        quantity == null ||
        quantity <= 0 ||
        limit == null ||
        !limit.isFinite ||
        limit < 0 ||
        (method != 'MOC' && limit == 0)) {
      throw const BusinessError('종목·거래소·주문 방식·양수 주수와 가격을 확인하세요.');
    }
    final now = clock().toUtc();
    final id = 'PAPER-${now.microsecondsSinceEpoch}-${_orderSeq++}';
    final order = PaperOrder(
      id: id,
      submittedAt: now,
      symbol: symbol,
      exchange: exchange,
      side: side,
      qty: quantity,
      price: limit,
      method: method,
      status: PaperOrderStatus.pending,
    );
    await _store.appendOrder(order);
    return OrderSubmitResult(orderNo: id, orderTime: now.toIso8601String());
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    await _store.cancelOrder(orderNo);
    return CancelResult(
      cancelOrderNo: 'CANCEL-$orderNo',
      originalOrderNo: orderNo,
    );
  }
}
