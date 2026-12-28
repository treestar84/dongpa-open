import 'dart:math';

import '../../core/error.dart';
import '../../core/logger.dart';
import '../../core/time.dart';
import 'order_cancellation.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/orders/order_execution_policy.dart';
import '../../domain/orders/reservation_submission.dart';
import '../../core/date_format.dart';
import 'tracked_order_store.dart';
import '../broker/broker_dispatch.dart';

class OrderAuditFailure {
  const OrderAuditFailure({
    required this.occurredAt,
    required this.orderId,
    required this.message,
  });

  final DateTime occurredAt;
  final String orderId;
  final String message;
}

/// [BrokerAccountRepository] 데코레이터. **실경로**(모의·페이퍼 아님) LOC/MOC
/// 제출 앞단에서 [canSubmitLocMoc] TIF 게이트를 강제하고, 모든 제출을
/// [TrackedOrder] 상태머신 전이로 [TrackedOrderStore]에 기록한다 — 상태머신이
/// 실경로에서 실제로 강제된다는 감사 증거를 남기는 것이 목적이다.
///
/// TIF 게이트는 시간에 결합되므로 검증·시뮬 용도인 모의(mock)·페이퍼 경로는
/// 이 데코레이터로 감싸지 않는다(호출측 [orderSubmissionRepositoryProvider]가
/// 실경로에만 이 래퍼를 적용한다). submitOrder 외 메서드는 모두 inner에 위임.
class LifecycleTrackedBrokerRepository
    implements
        BrokerAccountRepository,
        ManualOrderSubmission,
        ApprovedReservationSubmission {
  LifecycleTrackedBrokerRepository({
    required this.inner,
    required this.store,
    this.strategyId,
    DateTime Function()? clock,
    this.onAuditFailure,
    this.beforeSubmit,
    this.beforeBuy,
    this.beforeOrder,
    this.checkOrderPolicy,
    this.beforeCancel,
    this.requireManualApproval = false,
  }) : _clock = clock ?? nowEt;

  final BrokerAccountRepository inner;
  final TrackedOrderStore store;

  /// 이 제출을 낸 전략(예: 'dongpa_soxl'). null이면 레거시 호출부(전략 무관
  /// 경로)로 간주해 기록에도 null로 남긴다 — 추정하지 않는다.
  final String? strategyId;
  final DateTime Function() _clock;
  final void Function(OrderAuditFailure failure)? onAuditFailure;
  final Future<void> Function()? beforeSubmit;
  final Future<void> Function()? beforeBuy;
  final Future<void> Function()? beforeOrder;
  final Future<void> Function(TrackedOrder order)? checkOrderPolicy;
  final Future<void> Function()? beforeCancel;
  final bool requireManualApproval;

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
  }) => _submit(
    symbol: symbol,
    exchange: exchange,
    side: side,
    qty: qty,
    price: price,
    method: method,
  ).then((result) => result.order!);

  @override
  Future<OrderSubmitResult> submitApprovedOrder(ManualOrderApproval approval) =>
      _submit(
        symbol: approval.symbol,
        exchange: approval.exchange,
        side: approval.side,
        qty: approval.qty,
        price: approval.price,
        method: approval.method,
        approval: approval,
      ).then((result) => result.order!);

  @override
  Future<ReservationReceipt> submitApprovedReservation(
    ManualOrderApproval approval, {
    required String tradingDate,
  }) => _submit(
    symbol: approval.symbol,
    exchange: approval.exchange,
    side: approval.side,
    qty: approval.qty,
    price: approval.price,
    method: approval.method,
    approval: approval,
    reservationTradingDate: tradingDate,
  ).then((result) => result.reservation!);

  Future<({OrderSubmitResult? order, ReservationReceipt? reservation})>
  _submit({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    required String method,
    ManualOrderApproval? approval,
    String? reservationTradingDate,
  }) async {
    await beforeSubmit?.call();
    await approval?.checkPermission();
    if (requireManualApproval && approval == null) {
      throw const BusinessError('명시적으로 승인한 주문만 전송할 수 있습니다.');
    }
    if (approval != null &&
        approval.reservationTradingDate != reservationTradingDate) {
      throw const BusinessError('승인한 주문 전송 방식 또는 미국 대상 거래일이 다릅니다.');
    }
    if (side == 'buy') await beforeBuy?.call();
    await beforeOrder?.call();
    final now = _clock();
    final upperMethod = method.toUpperCase();
    final isCloseTif = upperMethod == 'LOC' || upperMethod == 'MOC';
    ReservationOrderRequest? reservationRequest;
    if (reservationTradingDate != null) {
      if (inner.brokerId != BrokerId.kis ||
          inner.isMock ||
          approval == null ||
          approval is PolicyOrderApproval ||
          inner is! BrokerReservationSubmitter) {
        throw const BusinessError('실전 KIS의 건별 승인 예약 경로만 사용할 수 있습니다.');
      }
      reservationRequest = ReservationOrderRequest(
        symbol: symbol,
        exchange: exchange,
        side: side,
        qty: qty,
        price: price,
        method: upperMethod,
        tradingDate: reservationTradingDate,
        receiptDate: dateCompact(now.toUtc().add(const Duration(hours: 9))),
      );
      (inner as BrokerReservationSubmitter).validateReservation(
        reservationRequest,
      );
      if (!canSubmitKisReservation(now, reservationTradingDate)) {
        throw const BusinessError(
          '예약 접수시간 또는 승인 거래일이 다릅니다. 한국시간 10:00부터, 점검 16:30~16:45 제외, 서머타임 22:20/그 외 23:20 전까지만 접수합니다.',
        );
      }
    }

    final parsedQty = int.tryParse(qty);
    final parsedPrice = double.tryParse(price);

    if (parsedQty == null ||
        parsedQty <= 0 ||
        parsedPrice == null ||
        !parsedPrice.isFinite ||
        parsedPrice < 0 ||
        (upperMethod != 'MOC' && parsedPrice == 0) ||
        !const {'buy', 'sell'}.contains(side) ||
        symbol.trim().isEmpty ||
        exchange.trim().isEmpty) {
      throw const BusinessError('주문 수량·가격·방향·종목을 확인하세요. 잘못된 값은 전송하지 않습니다.');
    }
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    // draft -> validated: 주문 접수 대상으로 검증됨.
    var tracked = TrackedOrder(
      id: 'ord-${now.microsecondsSinceEpoch}-$nonce',
      phase: OrderPhase.draft,
      method: upperMethod,
      side: side == 'sell' ? OrderSide.sell : OrderSide.buy,
      qty: parsedQty,
      price: parsedPrice,
      createdAt: now,
      symbol: symbol,
      exchange: exchange,
      strategyId: strategyId,
      tradingDate: reservationRequest == null
          ? dateCompact(now)
          : reservationTradingDate,
      isReservation: reservationRequest != null,
    ).transition(OrderPhase.validated, now);
    // TIF 게이트: LOC/MOC는 마감 동시호가 컷오프 이전에만 접수된다.
    if (isCloseTif && reservationRequest == null) {
      final tradingDate = DateTime(now.year, now.month, now.day);
      final canSubmit = canSubmitLocMoc(
        nowEt: now,
        tradingDate: tradingDate,
        method: upperMethod,
        broker: inner.brokerId,
        exchange: exchange,
      );
      if (!canSubmit) {
        // 시간창을 넘겨 접수 불가 — validated -> expired로 기록 후 거부.
        await _record(
          tracked.transition(
            OrderPhase.expired,
            now,
            note: '$upperMethod TIF 컷오프 경과',
          ),
          insert: true,
        );
        throw BusinessError(
          '$upperMethod 제출 가능 시간이 아닙니다 — 마감 동시호가 컷오프가 지났습니다.',
        );
      }
    }

    await checkOrderPolicy?.call(tracked);
    // Commit before sending. A crash now leaves a durable unresolved intent.
    tracked = tracked.transition(OrderPhase.submitted, now);
    if (approval == null) {
      await store.prepareSubmission(tracked);
    } else {
      approval.validate(tracked, _clock());
      OrderFundingEvidence? funding;
      if (side == 'buy') {
        if (upperMethod == 'MOC') {
          throw const BusinessError('매수 MOC는 가격 상한이 없어 자금 예약을 확정할 수 없습니다.');
        }
        final revision = await store.fundingRevision();
        final orderable = await inner.getOrderableAmount(
          symbol: symbol,
          exchange: exchange,
          price: price,
        );
        if (orderable.currency != 'USD') {
          throw const BusinessError('USD 주문가능 금액을 확인하세요.');
        }
        funding = OrderFundingEvidence(
          revision: revision,
          availableCents: availableCashCents(orderable.orderableAmountUsd),
          maxQty: orderable.maxOrderableQty,
        );
      }
      await beforeSubmit?.call();
      tracked = tracked.annotate(
        '[${approval is PolicyOrderApproval ? '정책승인' : '수동승인'}] 승인 시각 ${approval.approvedAt.toUtc().toIso8601String()}'
        '${side == 'buy' ? ' · 매수 원금 예약 \$${(orderCashCents(price, parsedQty) / 100).toStringAsFixed(2)}' : ''}',
        _clock(),
      );
      await store.prepareApprovedSubmission(
        tracked,
        approval,
        now: _clock(),
        funding: funding,
      );
    }
    Future<void> checkDispatch() async {
      await approval?.checkPermission();
      await checkOrderPolicy?.call(tracked);
      await store.validatePreparedSubmission(tracked, now: _clock());
      await beforeSubmit?.call();
      approval?.validate(tracked, _clock());
      if (reservationRequest != null &&
          !canSubmitKisReservation(_clock(), reservationRequest.tradingDate)) {
        throw const BusinessError('기록 저장 중 예약 접수시간이 지났습니다. 예약을 전송하지 않습니다.');
      }
      if (isCloseTif &&
          reservationRequest == null &&
          !canSubmitLocMoc(
            nowEt: _clock(),
            tradingDate: DateTime(now.year, now.month, now.day),
            method: upperMethod,
            broker: inner.brokerId,
            exchange: exchange,
          )) {
        throw const BusinessError('기록 저장 중 주문 마감이 지났습니다. 주문을 전송하지 않습니다.');
      }
    }

    var sent = false;
    try {
      if (reservationRequest != null) {
        final request = reservationRequest;
        final receipt = await BrokerDispatch.checked(checkDispatch, () {
          sent = true;
          return (inner as BrokerReservationSubmitter).submitReservation(
            request,
          );
        });
        if (receipt.date != reservationRequest.receiptDate) {
          throw const ParseError('예약 접수일이 다릅니다. 재접수하지 말고 증권사 내역을 확인하세요.');
        }
        await _record(
          tracked,
          outcome: (o) => o.attachReservationReceipt(receipt),
        );
        return (order: null, reservation: receipt);
      }
      final result = await BrokerDispatch.checked(checkDispatch, () {
        sent = true;
        return inner.submitOrder(
          symbol: symbol,
          exchange: exchange,
          side: side,
          qty: qty,
          price: price,
          method: method,
        );
      });
      if (result.orderNo.trim().isEmpty) {
        throw const ParseError('주문 접수번호를 확인할 수 없습니다. 브로커 내역 확인이 필요합니다.');
      }
      await _record(tracked, outcome: (o) => o.attachOrderNo(result.orderNo));
      return (order: result, reservation: null);
    } on KisOrderResultUnknownError catch (e) {
      // 결과불명(전송 타임아웃 등): 서버가 실제로 접수했을 수도 있어 확정
      // 거부로 기록하면 감사 로그가 왜곡된다. phase는 마지막으로 확인된
      // submitted로 유지하고, 노트에 결과불명 마커만 남긴다.
      await _record(
        tracked,
        outcome: (o) => o.annotate('[결과불명] ${e.message}', _clock()),
      );
      rethrow;
    } on OrderResultUnknownError catch (e) {
      await _record(
        tracked,
        outcome: (o) => o.annotate('[결과불명] ${e.message}', _clock()),
      );
      rethrow;
    } catch (e) {
      // Only an explicit rejection (or failure before the request) is final.
      // Response parsing / transport / unexpected errors may follow acceptance.
      final rejected =
          !sent ||
          e is KisApiError ||
          e is KiwoomApiError ||
          e is BusinessError ||
          e is KisAuthError ||
          e is KiwoomAuthError;
      await _record(
        tracked,
        outcome: (o) => rejected
            ? o.transition(OrderPhase.rejected, _clock(), note: e.toString())
            : o.annotate('[결과불명] ${e.runtimeType}', _clock()),
      );
      if (!rejected) throw const UnconfirmedOrderError();
      rethrow;
    }
  }

  Future<void> _record(
    TrackedOrder order, {
    bool insert = false,
    TrackedOrder Function(TrackedOrder)? outcome,
  }) async {
    try {
      if (insert) {
        await store.append(order);
      } else {
        await store.recordSubmissionOutcome(order, outcome!);
      }
    } catch (error, stackTrace) {
      // 감사 저장 실패가 이미 확정된 브로커 주문 결과를 뒤집어 재주문을
      // 유발하면 안 된다. 대신 로그와 상태 콜백으로 반드시 가시화한다.
      appLogger.e(
        '실주문 감사 기록 저장 실패: ${order.id}',
        error: error.runtimeType,
        stackTrace: stackTrace,
      );
      try {
        onAuditFailure?.call(
          OrderAuditFailure(
            occurredAt: _clock(),
            orderId: order.id,
            message: '주문 감사기록 저장 실패 (${error.runtimeType})',
          ),
        );
      } catch (reportError, reportStackTrace) {
        appLogger.e(
          '실주문 감사 실패 상태 보고 실패: ${order.id}',
          error: reportError,
          stackTrace: reportStackTrace,
        );
      }
    }
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    if (inner.brokerId == BrokerId.kis) {
      await checkKisCancellationWindow(
        store,
        _clock,
        orderNo: orderNo,
        symbol: symbol,
        exchange: exchange,
      );
    }
    await beforeCancel?.call();
    return inner.cancelOrder(
      orderNo: orderNo,
      symbol: symbol,
      exchange: exchange,
      qty: qty,
      price: price,
    );
  }
}
