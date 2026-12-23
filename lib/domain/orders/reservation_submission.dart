import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../../core/date_format.dart';
import '../../core/time.dart';
import 'manual_order_approval.dart';
import 'us_order_session.dart';

/// Submission receipt, never an exchange order number or execution evidence.
class ReservationReceipt {
  ReservationReceipt({required this.date, required this.number}) {
    parseTradingDate(date);
    if (!RegExp(r'^\d{1,20}$').hasMatch(number) ||
        !RegExp(r'[1-9]').hasMatch(number)) {
      throw const ParseError('예약 접수번호를 확인하지 못했습니다. 재접수 전에 증권사 내역을 확인하세요.');
    }
  }
  final String date;
  final String number;
}

class ReservationOrderRequest {
  ReservationOrderRequest({
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.qty,
    required this.price,
    required this.method,
    required this.tradingDate,
    required this.receiptDate,
  }) {
    parseTradingDate(tradingDate);
    parseTradingDate(receiptDate);
    final amount = double.tryParse(price);
    final quantity = int.tryParse(qty);
    if (!RegExp(r'^[A-Z][A-Z0-9.\-]{0,19}$').hasMatch(symbol) ||
        !const {'NASD', 'NYSE', 'AMEX'}.contains(exchange) ||
        !const {'buy', 'sell'}.contains(side) ||
        quantity == null ||
        quantity <= 0 ||
        quantity > 1000000000 ||
        amount == null ||
        !amount.isFinite ||
        amount < 0 ||
        !const {'LIMIT', 'LOC', 'MOC'}.contains(method) ||
        (method == 'MOC' ? side != 'sell' || amount != 0 : amount <= 0)) {
      throw const BusinessError('예약 주문의 종목·거래소·방향·수량·가격·유형을 확인하세요.');
    }
  }
  final String symbol, exchange, side, qty, price, method;
  final String tradingDate, receiptDate;
}

abstract interface class BrokerReservationSubmitter {
  /// Must fail before intent preparation if the broker contract is unverified.
  void validateReservation(ReservationOrderRequest request);
  Future<ReservationReceipt> submitReservation(ReservationOrderRequest request);
}

abstract interface class ApprovedReservationSubmission {
  Future<ReservationReceipt> submitApprovedReservation(
    ManualOrderApproval approval, {
    required String tradingDate,
  });
}

/// Reception uses KST; the intended exchange session uses ET. The regular
/// LOC/MOC closing cutoff cannot authorize a morning reservation.
bool canSubmitKisReservation(DateTime instant, String tradingDate) {
  final korea = instant.toUtc().add(const Duration(hours: 9));
  final minute = korea.hour * 60 + korea.minute;
  final et = toEt(instant);
  final cutoff = et.timeZoneOffset == const Duration(hours: -4)
      ? 22 * 60 + 20
      : 23 * 60 + 20;
  if (minute < 10 * 60 ||
      minute >= cutoff ||
      (minute >= 16 * 60 + 30 && minute < 16 * 60 + 45)) {
    return false;
  }
  // Reject holidays/rollover rather than silently changing approved terms.
  return tradingDate == dateCompact(nextUsOrderSession(instant)) &&
      tradingDate == dateCompact(korea);
}
