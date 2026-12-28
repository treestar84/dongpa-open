import '../../core/error.dart';
import '../../core/time.dart';
import '../../core/broker_fields.dart';
import '../../domain/orders/pending_identity.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../broker/broker_dispatch.dart';
import 'tracked_order_store.dart';
import 'cancellation_journal.dart';

/// Mock responses live in memory. For live accounts the journal is primary,
/// and this is a fallback only when its final write could not be confirmed.
typedef SessionCancelAttempt = ({String? receipt, bool releaseFailed});

/// These writes follow a successful durable claim. A storage failure must
/// neither turn a confirmed broker result into an unknown one nor replace
/// the original refusal. A new claim is never covered by this helper.
Future<bool> _finishClaim(Future<void> Function() write) async {
  try {
    await write();
    return true;
  } on StorageError {
    return false;
  } on Exception {
    return false;
  }
}

/// Account-scoped interlock shared by the Today, strategy and pending-order views.
class OrderCancellationService {
  OrderCancellationService(
    this.store,
    this.clock, {
    this.journal,
    this.onChange,
    this.onSessionChange,
  });
  final CancellationJournal? journal;
  final void Function()? onChange;
  final void Function()? onSessionChange;
  final TrackedOrderStore store;
  final DateTime Function() clock;
  final _inFlight = <(BrokerId, String, bool, CancellationTarget)>{};
  // A slot exists from the start of preflight. Only publish a result after
  // the adapter's last dispatch check, never while it is validating itself.
  final _attempts =
      <(BrokerId, String, bool, CancelOrderKey), SessionCancelAttempt?>{};

  SessionCancelAttempt? sessionAttempt(
    BrokerAccountRepository origin,
    CancelOrderKey order,
  ) {
    return _attempts[(origin.brokerId, origin.accountNo, origin.isMock, order)];
  }

  Future<CancelResult> cancel({
    required BrokerAccountRepository origin,
    required PendingOrder original,
    required bool Function() isCurrent,
    String? expectedOrderId,
    bool Function()? isAttemptCurrent,
  }) async {
    var claimed = false;
    void checkAccount() {
      if (!isCurrent() || (!claimed && isAttemptCurrent?.call() == false)) {
        throw const BusinessError('주문 계좌 또는 운용 모드가 변경되었습니다. 현재 미체결 목록을 확인하세요.');
      }
    }

    checkAccount();
    if (!validPendingFields(original, mockWithoutDate: origin.isMock)) {
      throw const BusinessError('원주문번호와 미국 거래일을 확인하세요.');
    }
    final key = (
      origin.brokerId,
      origin.accountNo,
      origin.isMock,
      cancelOrderKey(original),
    );
    final target = (
      origin.brokerId,
      origin.accountNo,
      origin.isMock,
      cancellationTarget(original),
    );
    if (_inFlight.contains(target) || _attempts.containsKey(key)) {
      throw const BusinessError('이미 취소를 요청했습니다. 증권사에서 접수 결과와 잔여 수량을 확인하세요.');
    }
    _attempts[key] = null;
    _inFlight.add(target);
    void publishSession(String? receipt, {bool releaseFailed = false}) {
      _attempts[key] = (receipt: receipt, releaseFailed: releaseFailed);
      onSessionChange?.call();
    }

    var dispatched = false;
    try {
      final pending = await origin.getPendingOrders();
      checkAccount();
      final fresh = uniquePending(
        pending,
        original,
        mockWithoutDate: origin.isMock,
      );
      if (fresh == null) {
        throw const BusinessError(
          '같은 원주문의 잔여 수량을 확인할 수 없습니다. 체결·정정 내역을 확인하세요.',
        );
      }
      final remaining = exactShares(fresh.remainingQty)!;
      // Read the same ownership and deadline evidence before reserving a
      // durable attempt and at each subsequent broker dispatch checkpoint.
      final needsOwnerCheck =
          !origin.isMock ||
          original.tradingDate != null ||
          expectedOrderId != null;
      var verified = false;
      String? ownerId;
      Future<DateTime> validateOwner() async {
        final ownership = pendingOwnership(await store.load(), original);
        checkAccount();
        final id = ownership.owner?.id;
        if (!ownership.safe ||
            (expectedOrderId != null && id != expectedOrderId) ||
            (verified && id != ownerId)) {
          throw const BusinessError('원주문 기록이 변경되었거나 모호합니다. 원장을 다시 확인하세요.');
        }
        ownerId = id;
        verified = true;
        final now = clock();
        if (origin.brokerId == BrokerId.kis && ownership.owner != null) {
          _checkKisDeadline(ownership.owner!, now, original.exchange);
        }
        return now;
      }

      if (needsOwnerCheck) {
        final at = await validateOwner();
        checkAccount();
        if (!origin.isMock) {
          final persistence = journal;
          if (persistence == null) {
            throw const StorageError('계좌별 취소 기록 저장소가 필요합니다.');
          }
          await persistence.claim(original, remaining, at);
          claimed = true;
          onChange?.call();
        }
      }
      final result = await BrokerDispatch.checked(
        () async {
          if (needsOwnerCheck) await validateOwner();
          checkAccount();
        },
        () {
          dispatched = true;
          return origin.cancelOrder(
            orderNo: original.orderNo,
            symbol: original.symbol,
            exchange: original.exchange,
            qty: remaining.toString(),
            price: original.price.toString(),
          );
        },
      );
      if (!hasBrokerIdentifier(result.cancelOrderNo) ||
          result.originalOrderNo != original.orderNo) {
        throw const UnconfirmedOrderError();
      }
      if (claimed) {
        final stored = await _finishClaim(
          () => journal!.acknowledge(original, result.cancelOrderNo),
        );
        if (!stored) publishSession(result.cancelOrderNo);
        onChange?.call();
      } else {
        publishSession(result.cancelOrderNo);
      }
      return result;
    } catch (e) {
      if (!dispatched ||
          e is BusinessError ||
          e is KisApiError ||
          e is KiwoomApiError ||
          e is KisAuthError ||
          e is KiwoomAuthError) {
        final released =
            !claimed || await _finishClaim(() => journal!.release(original));
        if (released) {
          _attempts.remove(key);
        } else {
          // Keep the interlock until the failed cleanup has been checked.
          publishSession(null, releaseFailed: true);
        }
        if (claimed) onChange?.call();
        rethrow;
      }
      // The broker may already be processing the request. Keep the session lock.
      if (!claimed) publishSession(null);
      throw const UnconfirmedOrderError();
    } finally {
      _inFlight.remove(target);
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
  if (!hasBrokerIdentifier(orderNo) ||
      !hasBrokerIdentifier(symbol) ||
      !hasBrokerIdentifier(exchange)) {
    throw const BusinessError('원주문번호와 종목·거래소를 확인하세요.');
  }
  final matches = <TrackedOrder>[];
  for (final order in await store.load()) {
    if (order.phase != OrderPhase.submitted &&
        order.phase != OrderPhase.partiallyFilled) {
      continue;
    }
    if (order.orderNo?.trim().toUpperCase() != orderNo.toUpperCase()) continue;
    if (!hasBrokerIdentifier(order.symbol) ||
        !hasBrokerIdentifier(order.exchange) ||
        brokerDate(order.recordedTradingDate) == null) {
      throw const BusinessError('원주문 식별 정보가 불완전합니다. 거래일·접수 내역을 확인하세요.');
    }
    if (order.symbol!.toUpperCase() != symbol.toUpperCase() ||
        order.exchange!.toUpperCase() != exchange.toUpperCase()) {
      continue;
    }
    if (order.orderNo != orderNo ||
        order.symbol != symbol ||
        order.exchange != exchange) {
      throw const BusinessError('원주문 식별 정보가 일치하지 않습니다.');
    }
    matches.add(order);
  }
  if (matches.length > 1) {
    throw const BusinessError('취소할 주문 식별이 모호합니다. 거래일·접수 내역을 확인하세요.');
  }
  if (matches.isEmpty) return;
  final owner = matches.single;
  if (tradingDate != null && owner.recordedTradingDate != tradingDate) {
    throw const BusinessError('취소할 주문의 거래일을 확인하세요.');
  }
  _checkKisDeadline(owner, clock(), exchange);
}

void _checkKisDeadline(TrackedOrder order, DateTime now, String exchange) {
  final day = brokerDate(order.recordedTradingDate);
  if (day == null) {
    throw const BusinessError('취소할 주문의 거래일을 확인하세요.');
  }
  final method = order.method.trim().toUpperCase();
  if (const {'LOC', 'MOC'}.contains(method) &&
      !canSubmitLocMoc(
        nowEt: toEt(now.toUtc()),
        tradingDate: day,
        method: method,
        broker: BrokerId.kis,
        exchange: exchange,
        action: CloseOrderAction.cancel,
      )) {
    throw const BusinessError(
      'KIS LOC/MOC 정정·취소 마감(장 종료10분 전)을 벗어났습니다. 취소를 전송하지 않았습니다.',
    );
  }
}
