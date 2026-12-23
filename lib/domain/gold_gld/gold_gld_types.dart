/// gold_gld(금 전환 루프) 원장·상태 타입.
/// `bond_sgov_types.dart`와 대칭 구조를 따르되, GLD(SPDR Gold Shares)는 실물
/// 금을 담보하는 무배당 ETF라 dividend 항목·리마인더가 없다.
library;

/// 원장 항목 종류. GLD는 무배당이라 buy/sell만 있다(bond_sgov/bond_ief와
/// 달리 dividend 분기 없음).
enum GoldGldLedgerEntryType { buy, sell }

/// 원장 한 건(append-only).
class GoldGldLedgerEntry {
  const GoldGldLedgerEntry({
    required this.date,
    required this.type,
    required this.qty,
    required this.price,
    required this.amount,
    this.note = '',
  });

  /// yyyy-MM-dd.
  final String date;
  final GoldGldLedgerEntryType type;

  /// buy는 +, sell은 −.
  final int qty;

  /// buy/sell 체결가.
  final double price;

  /// buy/sell 매매대금(양수).
  final double amount;

  final String note;

  Map<String, dynamic> toJson() => {
    'date': date,
    'type': type.name,
    'qty': qty,
    'price': price,
    'amount': amount,
    'note': note,
  };

  factory GoldGldLedgerEntry.fromJson(Map<String, dynamic> j) =>
      GoldGldLedgerEntry(
        date: j['date'] as String? ?? '',
        type: GoldGldLedgerEntryType.values.firstWhere(
          (t) => t.name == j['type'],
          orElse: () => GoldGldLedgerEntryType.buy,
        ),
        qty: (j['qty'] as num?)?.toInt() ?? 0,
        price: (j['price'] as num?)?.toDouble() ?? 0.0,
        amount: (j['amount'] as num?)?.toDouble() ?? 0.0,
        note: j['note'] as String? ?? '',
      );
}

/// 미체결 예정 주문 한 건.
class GoldGldOrderLine {
  const GoldGldOrderLine({
    required this.orderType,
    required this.price,
    required this.qty,
    required this.reason,
    required this.sourceDate,
  });

  /// 'LOC 매수' / 'LOC 매도' (LOC만).
  final String orderType;
  final double price;
  final int qty;
  final String reason;
  final String sourceDate;
}

/// gold_gld 루프 상태 요약. 무배당이라 totalDividends/pendingDividendReminder
/// 필드 자체가 없다(bond_sgov/bond_ief와의 유일한 구조 차이).
class GoldGldState {
  const GoldGldState({
    required this.holdingQty,
    required this.avgCost,
    required this.evaluationAmount,
    required this.orderLines,
    this.lastPriceDate,
    this.lastClose,
    this.lastRebalanceDate,
  });

  final int holdingQty;
  final double avgCost;
  final double evaluationAmount;

  /// 다음 거래일에 낼 미체결 예정 주문(0~1건).
  final List<GoldGldOrderLine> orderLines;

  final String? lastPriceDate;
  final double? lastClose;
  final String? lastRebalanceDate;
}
