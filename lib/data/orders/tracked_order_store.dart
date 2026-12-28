// JSON migration source and shared journal contract. Runtime providers use
// SqliteTrackedOrderStore; the JSON implementation remains for legacy tooling.
// Pre-submit writes are mandatory. Post-submit writes must preserve the broker
// result and surface any audit failure.

import '../../core/error.dart';
import '../../core/broker_fields.dart';
import '../../core/trading_date.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/orders/reservation_submission.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// [TrackedOrder]를 JSON으로 직렬화/역직렬화하고 최근 N건을 영속화한다.
class TrackedOrderStore {
  const TrackedOrderStore({this.brokerScope});

  final String? brokerScope;

  // 같은 파일에 대한 append(load→save) 경합 방지용 경로별 정적 락. 동시 append
  // 시 나중 쓰기가 앞 쓰기를 덮지 않도록 직렬화한다(const 생성자 유지를 위해
  // 인스턴스 필드 대신 정적 맵 사용).
  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String key, Future<T> Function() op) {
    final prev = _writeLocks[key] ?? Future<void>.value();
    final result = prev.then((_) => op());
    _writeLocks[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String> _filePath() =>
      AppPaths.trackedOrdersFile(brokerScope: brokerScope);

  /// 저장된 추적 주문(최신순). 파일이 없으면 빈 리스트.
  Future<List<TrackedOrder>> load() async {
    final raw = await JsonStore.readList(await _filePath());
    if (raw == null) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(trackedOrderFromJson)
        .toList(growable: false);
  }

  /// [order]를 최신 항목으로 추가하고 최근 [limit]건만 남긴다. 저장된 최신
  /// 리스트를 반환한다.
  Future<List<TrackedOrder>> append(
    TrackedOrder order, {
    int limit = 50,
  }) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final existing = await load();
      final updated = [order, ...existing].take(limit).toList(growable: false);
      await JsonStore.write(path, updated.map(trackedOrderToJson).toList());
      return updated;
    });
  }

  /// Persist before any broker mutation. Unlike post-submit audit writes,
  /// failure here must prevent submission.
  Future<void> prepareSubmission(TrackedOrder order) async {
    final path = await _filePath();
    await _serialized(path, () async {
      final existing = await load();
      checkSubmissionJournal(existing, order);
      await JsonStore.write(
        path,
        [order, ...existing].map(trackedOrderToJson).toList(),
      );
    });
  }

  Future<LegacyOrderReview?> pendingLegacyReview() async => null;

  Future<int> fundingRevision() async =>
      throw const StorageError('자금 예약 저장소가 필요합니다.');

  Future<Map<String, int>> heldCashReservations() async => const {};

  Future<void> prepareApprovedSubmission(
    TrackedOrder order,
    ManualOrderApproval approval, {
    required DateTime now,
    OrderFundingEvidence? funding,
  }) async => throw const StorageError('승인·자금 예약을 원자적으로 저장할 수 없습니다.');

  /// Final authority check after durable intent and before any broker mutation.
  Future<void> validatePreparedSubmission(
    TrackedOrder order, {
    required DateTime now,
  }) async {}

  Future<void> confirmLegacyReview(
    LegacyOrderReview review,
    Set<String> selectedIds,
  ) async => throw const StorageError('이 저장소는 이전 기록 이관을 지원하지 않습니다.');

  /// Apply the response to the latest journal entry. A reconciliation note can
  /// arrive between the committed intent and the HTTP response.
  Future<void> recordSubmissionOutcome(
    TrackedOrder intent,
    TrackedOrder Function(TrackedOrder) apply,
  ) async {
    await updateOrder(apply(intent));
  }

  /// 같은 [TrackedOrder.id]를 가진 기존 기록을 [updated]로 교체한다(위치
  /// 유지). id가 없으면 아무 것도 하지 않는다 — 대사(reconciliation) 등이
  /// 기존 감사 기록에 판정 노트를 덧붙일 때 새 항목을 append하지 않고 같은
  /// 레코드를 갱신하기 위한 경로.
  Future<List<TrackedOrder>> updateOrder(TrackedOrder updated) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final existing = await load();
      final next = existing
          .map((o) => o.id == updated.id ? updated : o)
          .toList(growable: false);
      await JsonStore.write(path, next.map(trackedOrderToJson).toList());
      return next;
    });
  }
}

Map<String, dynamic> trackedOrderToJson(TrackedOrder o) => {
  'id': o.id,
  'phase': o.phase.name,
  'method': o.method,
  'side': o.side.name,
  'qty': o.qty,
  'price': o.price,
  'createdAt': o.createdAt.toIso8601String(),
  'tradingDate': o.tradingDate,
  if (!o.hasRecordedTradingDate) 'tradingDateInferred': true,
  if (o.orderNo != null) 'orderNo': o.orderNo,
  if (o.isReservation) 'isReservation': true,
  if (o.reservationReceiptDate != null)
    'reservationReceiptDate': o.reservationReceiptDate,
  if (o.reservationReceiptNo != null)
    'reservationReceiptNo': o.reservationReceiptNo,
  if (o.symbol != null) 'symbol': o.symbol,
  if (o.exchange != null) 'exchange': o.exchange,
  if (o.strategyId != null) 'strategyId': o.strategyId,
  'history': o.history
      .map(
        (t) => {
          'from': t.from.name,
          'to': t.to.name,
          'at': t.at.toIso8601String(),
          if (t.note != null) 'note': t.note,
        },
      )
      .toList(),
};

TrackedOrder trackedOrderFromJson(Map<String, dynamic> json) {
  final id = json['id'];
  final method = json['method'];
  final side = json['side'];
  final qty = json['qty'];
  final price = json['price'];
  final createdRaw = json['createdAt'] as String? ?? '';
  final createdAt = DateTime.tryParse(createdRaw);
  final tradingDate =
      json['tradingDate'] as String? ??
      (createdRaw.length >= 10
          ? createdRaw.substring(0, 10).replaceAll('-', '')
          : '');
  if (id is! String ||
      id.isEmpty ||
      (json.containsKey('tradingDateInferred') &&
          json['tradingDateInferred'] is! bool) ||
      method is! String ||
      method.isEmpty ||
      !const {'buy', 'sell'}.contains(side) ||
      qty is! num ||
      qty <= 0 ||
      qty > maxExactShares ||
      !qty.isFinite ||
      qty != qty.roundToDouble() ||
      price is! num ||
      !price.isFinite ||
      price < 0 ||
      createdAt == null ||
      !RegExp(r'^\d{8}$').hasMatch(tradingDate)) {
    throw const FormatException('주문 기록의 필수 값이 손상되었습니다.');
  }
  parseTradingDate(tradingDate);
  final isReservation = json['isReservation'] ?? false;
  final receiptDate = json['reservationReceiptDate'];
  final receiptNo = json['reservationReceiptNo'];
  if (isReservation is! bool ||
      (receiptDate == null) != (receiptNo == null) ||
      (!isReservation && receiptNo != null) ||
      (isReservation && !const {'LIMIT', 'LOC', 'MOC'}.contains(method)) ||
      (isReservation && json['orderNo'] != null && receiptNo == null)) {
    throw const FormatException('예약 접수·실주문 식별 기록이 손상되었습니다.');
  }
  if (receiptNo != null) {
    if (receiptDate is! String || receiptNo is! String) {
      throw const FormatException('예약 접수 식별자가 손상되었습니다.');
    }
    ReservationReceipt(date: receiptDate, number: receiptNo);
  }
  final history = json['history'] as List? ?? const [];
  return TrackedOrder(
    id: id,
    phase: _phase(json['phase'] as String?),
    method: method,
    side: side == 'sell' ? OrderSide.sell : OrderSide.buy,
    qty: qty.toInt(),
    price: price.toDouble(),
    createdAt: createdAt,
    tradingDate: tradingDate,
    tradingDateInferred:
        json['tradingDate'] == null || json['tradingDateInferred'] == true,
    orderNo: json['orderNo'] as String?,
    isReservation: isReservation,
    reservationReceiptDate: receiptDate as String?,
    reservationReceiptNo: receiptNo as String?,
    symbol: json['symbol'] as String?,
    exchange: json['exchange'] as String?,
    strategyId: json['strategyId'] as String?,
    history: history
        .map((raw) {
          final item = Map<String, dynamic>.from(raw as Map);
          return PhaseTransition(
            from: _phase(item['from'] as String?),
            to: _phase(item['to'] as String?),
            at: DateTime.parse(item['at'] as String),
            note: item['note'] as String?,
          );
        })
        .toList(growable: false),
  );
}

OrderPhase _phase(String? name) {
  return OrderPhase.values.firstWhere(
    (phase) => phase.name == name,
    orElse: () => throw const FormatException('알 수 없는 주문 상태입니다.'),
  );
}

class LegacyOrderReview {
  const LegacyOrderReview({
    required this.sourceHash,
    required this.sourcePayload,
    required this.orders,
  });

  final String sourceHash;
  final String sourcePayload;
  final List<TrackedOrder> orders;
}

void checkSubmissionJournal(List<TrackedOrder> existing, TrackedOrder order) {
  for (final previous in existing) {
    if (previous.phase == OrderPhase.submitted &&
        (previous.orderNo == null || previous.orderNo!.isEmpty)) {
      throw const BusinessError(
        '접수 결과를 확인하지 못한 주문이 있습니다. 브로커 내역을 대사하기 전에는 새 주문을 보내지 않습니다.',
      );
    }
    final sameDay = previous.tradingDate == order.tradingDate;
    final openOrFilled = const {
      OrderPhase.submitted,
      OrderPhase.partiallyFilled,
      OrderPhase.filled,
    }.contains(previous.phase);
    if (previous.id == order.id ||
        (sameDay &&
            openOrFilled &&
            previous.strategyId == order.strategyId &&
            previous.symbol == order.symbol &&
            previous.exchange == order.exchange &&
            previous.side == order.side &&
            previous.method == order.method &&
            previous.qty == order.qty &&
            previous.price == order.price)) {
      throw const BusinessError(
        '같은 거래일에 동일 조건의 주문이 이미 기록되어 있습니다. 브로커 내역을 먼저 확인하세요.',
      );
    }
  }
}
