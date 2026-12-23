/// bond_sgov(채권/현금 전환 루프, §9.2) 원장·상태 타입. `DongpaState`/
/// `BreakoutState`와 대칭 구조를 따른다.
library;

/// 원장 항목 종류. buy/sell은 리밸런싱 체결, dividend는 사용자가 수동 입력하는
/// 월 배당(REQ-066/068).
enum BondSgovLedgerEntryType { buy, sell, dividend }

/// 원장 한 건(append-only, REQ-066).
class BondSgovLedgerEntry {
  const BondSgovLedgerEntry({
    required this.date,
    required this.type,
    required this.qty,
    required this.price,
    required this.amount,
    this.note = '',
  });

  /// yyyy-MM-dd.
  final String date;
  final BondSgovLedgerEntryType type;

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

  factory BondSgovLedgerEntry.fromJson(Map<String, dynamic> j) =>
      BondSgovLedgerEntry(
        date: j['date'] as String? ?? '',
        type: BondSgovLedgerEntryType.values.firstWhere(
          (t) => t.name == j['type'],
          orElse: () => BondSgovLedgerEntryType.buy,
        ),
        qty: (j['qty'] as num?)?.toInt() ?? 0,
        price: (j['price'] as num?)?.toDouble() ?? 0.0,
        amount: (j['amount'] as num?)?.toDouble() ?? 0.0,
        note: j['note'] as String? ?? '',
      );
}

/// 미체결 예정 주문 한 건. `DongpaOrderLine`/`BreakoutOrderLine` 대칭.
class BondSgovOrderLine {
  const BondSgovOrderLine({
    required this.orderType,
    required this.price,
    required this.qty,
    required this.reason,
    required this.sourceDate,
  });

  /// 'LOC 매수' / 'LOC 매도' (§9.2 — LOC만).
  final String orderType;
  final double price;
  final int qty;
  final String reason;
  final String sourceDate;
}

/// bond_sgov 루프 상태 요약.
class BondSgovState {
  const BondSgovState({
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

  /// 원장에 기록된 배당 누적 수령액.
  final double totalDividends;

  /// 다음 거래일에 낼 미체결 예정 주문(0~1건).
  final List<BondSgovOrderLine> orderLines;

  final String? lastPriceDate;
  final double? lastClose;
  final String? lastRebalanceDate;

  /// 이번 달 배당 리마인더를 아직 안 봤으면 true(REQ-068).
  final bool pendingDividendReminder;
}
