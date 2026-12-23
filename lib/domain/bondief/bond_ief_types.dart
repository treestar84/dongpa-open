/// 중기 국채 ETF 원장과 상태. SGOV 원장과 같은 구조를 사용한다.
library;

/// 원장 항목 종류. buy/sell은 리밸런싱 체결, dividend는 사용자가 수동 입력하는
/// 월 이자분배(IEF도 SGOV처럼 배당성 분배가 있는 채권 ETF).
enum BondIefLedgerEntryType { buy, sell, dividend }

/// 원장 한 건(append-only).
class BondIefLedgerEntry {
  const BondIefLedgerEntry({
    required this.date,
    required this.type,
    required this.qty,
    required this.price,
    required this.amount,
    this.note = '',
  });

  /// yyyy-MM-dd.
  final String date;
  final BondIefLedgerEntryType type;

  /// buy는 +, sell은 −. dividend는 0(현금성 항목이라 주수 변화 없음).
  final int qty;

  /// buy/sell 체결가. dividend는 0(참고용, 실제 값은 [amount]).
  final double price;

  /// buy/sell 매매대금(양수) 또는 dividend 수령액(양수).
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

  factory BondIefLedgerEntry.fromJson(Map<String, dynamic> j) =>
      BondIefLedgerEntry(
        date: j['date'] as String? ?? '',
        type: BondIefLedgerEntryType.values.firstWhere(
          (t) => t.name == j['type'],
          orElse: () => BondIefLedgerEntryType.buy,
        ),
        qty: (j['qty'] as num?)?.toInt() ?? 0,
        price: (j['price'] as num?)?.toDouble() ?? 0.0,
        amount: (j['amount'] as num?)?.toDouble() ?? 0.0,
        note: j['note'] as String? ?? '',
      );
}

/// 미체결 예정 주문 한 건.
class BondIefOrderLine {
  const BondIefOrderLine({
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

/// bond_ief 루프 상태 요약.
class BondIefState {
  const BondIefState({
    required this.holdingQty,
    required this.avgCost,
    required this.evaluationAmount,
    required this.totalDividends,
    required this.orderLines,
    this.lastPriceDate,
    this.lastClose,
    this.lastRebalanceDate,
    this.pendingDividendReminder = false,
  });

  final int holdingQty;
  final double avgCost;
  final double evaluationAmount;

  /// 원장에 기록된 이자분배 누적 수령액.
  final double totalDividends;

  /// 다음 거래일에 낼 미체결 예정 주문(0~1건).
  final List<BondIefOrderLine> orderLines;

  final String? lastPriceDate;
  final double? lastClose;
  final String? lastRebalanceDate;

  /// 이번 달 분배 리마인더를 아직 안 봤으면 true.
  final bool pendingDividendReminder;
}
