import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../account/account_models.dart';
import 'broker_order_outcome.dart';

/// A broker reservation receipt is not an exchange order or a strategy lot.
/// Unknown status codes are retained, never interpreted as expiry or execution.
class BrokerReservation {
  const BrokerReservation({
    required this.receiptDate,
    required this.receiptNo,
    required this.actualOrderDate,
    required this.actualBranch,
    required this.actualOrderNo,
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.qty,
    required this.price,
    required this.filledQty,
    required this.cancelled,
    required this.statusCode,
    required this.statusName,
    required this.forwardedTime,
  });
  final String receiptDate, receiptNo;
  final String? actualOrderDate, actualBranch, actualOrderNo;
  final String symbol, exchange, side;
  final int qty, filledQty;
  final double price;
  final bool cancelled;
  final String statusCode, statusName, forwardedTime;
  String get key => '$receiptDate:$receiptNo';
  bool get cancelledBeforeForwarding =>
      cancelled &&
      actualOrderNo == null &&
      actualOrderDate == null &&
      filledQty == 0 &&
      (forwardedTime.isEmpty || RegExp(r'^0+$').hasMatch(forwardedTime));

  Map<String, dynamic> toJson() => {
    'receiptDate': receiptDate,
    'receiptNo': receiptNo,
    'actualOrderDate': actualOrderDate,
    'actualBranch': actualBranch,
    'actualOrderNo': actualOrderNo,
    'symbol': symbol,
    'exchange': exchange,
    'side': side,
    'qty': qty,
    'price': price,
    'filledQty': filledQty,
    'cancelled': cancelled,
    'statusCode': statusCode,
    'statusName': statusName,
    'forwardedTime': forwardedTime,
  };

  factory BrokerReservation.fromJson(Map<String, dynamic> j) {
    String text(String field, {bool empty = false}) {
      final v = j[field];
      if (v is! String || (!empty && v.trim().isEmpty) || v.length > 256) {
        throw const FormatException('예약 식별자/상태 오류');
      }
      return v.trim();
    }

    String? optional(String field) => j[field] == null ? null : text(field);
    final date = text('receiptDate');
    parseTradingDate(date);
    final actualDate = optional('actualOrderDate');
    if (actualDate != null) parseTradingDate(actualDate);
    final no = optional('actualOrderNo'), branch = optional('actualBranch');
    final qty = j['qty'], filled = j['filledQty'], price = j['price'];
    if (qty is! int ||
        qty <= 0 ||
        qty > 1000000000 ||
        filled is! int ||
        filled < 0 ||
        filled > qty ||
        price is! num ||
        !price.isFinite ||
        price < 0 ||
        j['cancelled'] is! bool ||
        !const {'buy', 'sell'}.contains(j['side']) ||
        !const {'NASD', 'NYSE', 'AMEX'}.contains(j['exchange']) ||
        (no != null && (actualDate == null || branch == null)) ||
        (no == null && filled > 0)) {
      throw const FormatException('예약 주문 수량/실주문 연결 오류');
    }
    return BrokerReservation(
      receiptDate: date,
      receiptNo: text('receiptNo'),
      actualOrderDate: actualDate,
      actualBranch: branch,
      actualOrderNo: no,
      symbol: text('symbol'),
      exchange: text('exchange'),
      side: text('side'),
      qty: qty,
      price: price.toDouble(),
      filledQty: filled,
      cancelled: j['cancelled'],
      statusCode: text('statusCode'),
      statusName: text('statusName', empty: true),
      forwardedTime: text('forwardedTime', empty: true),
    );
  }
}

abstract interface class BrokerReservationReader {
  Future<List<BrokerReservation>> getReservations({
    required String fromDate,
    required String toDate,
  });
  Future<List<BrokerOrderOutcome>> getReservationOutcomes(String date);
}

enum ReservationMatchKind {
  observed,
  cancelledBeforeForwarding,
  actualOrderTerminated,
  unresolved,
  conflict,
}

class ReservationMatch {
  const ReservationMatch(this.kind, {this.filledQty = 0});
  final ReservationMatchKind kind;
  final int filledQty;
}

/// Connects only the explicit actual-order identity. It does not adopt external
/// orders into a strategy, infer LOC/MOC, or declare an unfilled order terminal.
ReservationMatch matchReservation(
  BrokerReservation r, {
  required List<FilledOrder> fills,
  required List<PendingOrder> pending,
  List<BrokerOrderOutcome> outcomes = const [],
}) {
  if (r.cancelledBeforeForwarding) {
    return const ReservationMatch(
      ReservationMatchKind.cancelledBeforeForwarding,
    );
  }
  if (r.actualOrderNo == null) {
    return const ReservationMatch(ReservationMatchKind.unresolved);
  }
  bool identity(
    String no,
    String? date,
    String symbol,
    String exchange,
    String side,
    String qty,
  ) =>
      no == r.actualOrderNo &&
      date == r.actualOrderDate &&
      symbol == r.symbol &&
      exchange == r.exchange &&
      side == r.side &&
      double.tryParse(qty) == r.qty;
  final f = fills
      .where(
        (f) => identity(
          f.orderNo,
          f.tradingDate,
          f.symbol,
          f.exchange,
          f.side,
          f.ordQty,
        ),
      )
      .toList();
  final p = pending
      .where(
        (p) => identity(
          p.orderNo,
          p.tradingDate,
          p.symbol,
          p.exchange,
          p.side,
          p.qty,
        ),
      )
      .toList();
  if (f.length > 1 || p.length > 1) {
    return const ReservationMatch(ReservationMatchKind.conflict);
  }
  if (f.isEmpty && p.isEmpty) {
    final terminal = outcomes
        .where(
          (o) =>
              r.symbol == 'SOXL' &&
              r.exchange == 'AMEX' &&
              o.api == 'TTTS3035R' &&
              o.orderNo == r.actualOrderNo &&
              o.date == r.actualOrderDate &&
              o.side == r.side &&
              o.qty == r.qty &&
              double.tryParse(o.price) == r.price,
        )
        .toList();
    if (terminal.length > 1 || (terminal.isNotEmpty && r.filledQty != 0)) {
      return const ReservationMatch(ReservationMatchKind.conflict);
    }
    return ReservationMatch(
      terminal.length == 1
          ? ReservationMatchKind.actualOrderTerminated
          : ReservationMatchKind.unresolved,
    );
  }
  final executed = f.isEmpty ? 0 : int.tryParse(f.single.filledQty);
  if (executed == null || executed < r.filledQty || executed > r.qty) {
    return const ReservationMatch(ReservationMatchKind.conflict);
  }
  if (p.isNotEmpty &&
      (double.tryParse(p.single.remainingQty) ?? -1) + executed != r.qty) {
    return const ReservationMatch(ReservationMatchKind.conflict);
  }
  return ReservationMatch(ReservationMatchKind.observed, filledQty: executed);
}

/// A missing outstanding receipt is not a cancellation/expiry proof.
void requireReservationContinuity(
  List<BrokerReservation> before,
  List<BrokerReservation> after,
) {
  final keys = after.map((r) => r.key).toSet();
  if (keys.length != after.length) throw const ParseError('중복 예약 접수번호입니다.');
  for (final old in before) {
    if (!keys.contains(old.key) &&
        !old.cancelledBeforeForwarding &&
        old.actualOrderNo == null) {
      throw const BusinessError(
        '이전에 확인한 미전달 예약이 조회에서 사라졌습니다. 예약 종료·취소 내역을 확인하세요. 자동 재접수하지 않습니다.',
      );
    }
    final current = after.where((r) => r.key == old.key).firstOrNull;
    if (current != null &&
        (current.symbol != old.symbol ||
            current.exchange != old.exchange ||
            current.side != old.side ||
            current.qty != old.qty ||
            current.price != old.price ||
            current.filledQty < old.filledQty ||
            (old.actualOrderNo != null &&
                (current.actualOrderNo != old.actualOrderNo ||
                    current.actualOrderDate != old.actualOrderDate ||
                    current.actualBranch != old.actualBranch)))) {
      throw const BusinessError(
        '예약 내용 또는 실제 주문 연결이 변경되었습니다. 증권사 정정 내역을 확인하세요.',
      );
    }
  }
}
