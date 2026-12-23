import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../broker/broker_dispatch.dart';
import 'tracked_order_store.dart';
import 'cancellation_journal.dart';

/// Account-scoped interlock shared by the Today, strategy and pending-order views.
class OrderCancellationService {
  OrderCancellationService(
    this.store,
    this.clock, {
    this.journal,
    this.onChange,
  });
  final CancellationJournal? journal;
  final void Function()? onChange;
  final TrackedOrderStore store;
  final DateTime Function() clock;
  final _attempts =
      <(BrokerId, String, bool, String?, String, String, String)>{};

  Future<CancelResult> cancel({
    required BrokerAccountRepository origin,
    required PendingOrder original,
    required bool Function() isCurrent,
  }) async {
    void checkAccount() {
      if (!isCurrent()) {
        throw const BusinessError('주문 계좌 또는 운용 모드가 변경되었습니다. 현재 미체결 목록을 확인하세요.');
      }
    }

    checkAccount();
    if (original.orderNo.trim().isEmpty ||
        (!origin.isMock && original.tradingDate == null)) {
      throw const BusinessError('원주문번호와 미국 거래일을 확인하세요.');
    }
    final key = (
      origin.brokerId,
      origin.accountNo,
      origin.isMock,
      original.tradingDate,
      original.exchange,
      original.symbol,
      original.orderNo,
    );
    if (!_attempts.add(key)) {
      throw const BusinessError('이미 취소를 요청했습니다. 증권사에서 접수 결과와 잔여 수량을 확인하세요.');
    }
    var dispatched = false;
    var claimed = false;
    try {
      final pending = await origin.getPendingOrders();
      final matches = pending
          .where(
            (p) =>
                p.orderNo == original.orderNo &&
                p.symbol == original.symbol &&
                p.exchange == original.exchange &&
                p.side == original.side &&
                (p.tradingDate == original.tradingDate ||
                    (origin.isMock && p.tradingDate == null)) &&
                double.tryParse(p.qty) == double.tryParse(original.qty) &&
                p.price == original.price,
          )
          .toList();
      final remaining = matches.length == 1
          ? double.tryParse(matches.single.remainingQty)
          : null;
      final approved = double.tryParse(original.remainingQty);
      final quantity = double.tryParse(original.qty);
      if (remaining == null ||
          !remaining.isFinite ||
          remaining <= 0 ||
          remaining != remaining.truncateToDouble() ||
          approved == null ||
          !approved.isFinite ||
          quantity == null ||
          !quantity.isFinite ||
          remaining > approved ||
          remaining > quantity) {
        throw const BusinessError(
          '같은 원주문의 잔여 수량을 확인할 수 없습니다. 체결·정정 내역을 확인하세요.',
        );
      }
      if (!origin.isMock) {
        final persistence = journal;
        if (persistence == null) {
          throw const StorageError('계좌별 취소 기록 저장소가 필요합니다.');
        }
        await persistence.claim(original, remaining.toInt(), clock());
        claimed = true;
        onChange?.call();
      }
      final result = await BrokerDispatch.checked(
        () async {
          if (!origin.isMock && origin.brokerId == BrokerId.kis) {
            await checkKisCancellationWindow(
              store,
              clock,
              orderNo: original.orderNo,
              symbol: original.symbol,
              exchange: original.exchange,
              tradingDate: original.tradingDate,
            );
          }
          checkAccount();
        },
        () {
          dispatched = true;
          return origin.cancelOrder(
            orderNo: original.orderNo,
            symbol: original.symbol,
            exchange: original.exchange,
            qty: remaining.toInt().toString(),
            price: original.price.toString(),
          );
        },
      );
      if (result.cancelOrderNo.trim().isEmpty ||
          result.originalOrderNo != original.orderNo) {
        throw const UnconfirmedOrderError();
      }
      if (claimed) {
        try {
          await journal!.acknowledge(original, result.cancelOrderNo);
        } on Exception {
          // The durable pre-send marker continues to block replay.
        }
        onChange?.call();
      }
      return result;
    } catch (e) {
      if (!dispatched ||
          e is BusinessError ||
          e is KisApiError ||
          e is KiwoomApiError ||
          e is KisAuthError ||
          e is KiwoomAuthError) {
        _attempts.remove(key);
        if (claimed) {
          await journal!.release(original);
          onChange?.call();
        }
        rethrow;
      }
      // The broker may already be processing the request. Keep the session lock.
      throw const UnconfirmedOrderError();
    }
  }
}

Future<void> checkKisCancellationWindow(
  TrackedOrderStore store,
  DateTime Function() clock, {
  required String orderNo,
  required String symbol,
  required String exchange,
  String? tradingDate,
}) async {
  final matches = (await store.load())
      .where(
        (o) =>
            o.orderNo == orderNo &&
            o.symbol == symbol &&
            o.exchange == exchange &&
            (tradingDate == null || o.tradingDate == tradingDate) &&
            (o.phase == OrderPhase.submitted ||
                o.phase == OrderPhase.partiallyFilled),
      )
      .toList();
  if (matches.length > 1) {
    throw const BusinessError('취소할 주문 식별이 모호합니다. 거래일·접수 내역을 확인하세요.');
  }
  if (matches.length == 1 &&
      const {'LOC', 'MOC'}.contains(matches.single.method) &&
      !canSubmitLocMoc(
        nowEt: clock(),
        tradingDate: parseTradingDate(matches.single.tradingDate),
        method: matches.single.method,
        broker: BrokerId.kis,
        exchange: exchange,
        action: CloseOrderAction.cancel,
      )) {
    throw const BusinessError(
      'KIS LOC/MOC 정정·취소 마감(장 종료10분 전)을 벗어났습니다. 취소를 전송하지 않았습니다.',
    );
  }
}
