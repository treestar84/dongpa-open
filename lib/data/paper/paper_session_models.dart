/// 모듈 E — PaperSession 데이터 모델 (실시세 조회 + 가상 체결 + 시뮬레이션 지갑).
library;

/// 가상 보유 종목 한 건. 평균단가(avgPrice)는 매수 체결마다 가중평균으로
/// 갱신된다.
class PaperHolding {
  const PaperHolding({
    required this.qty,
    required this.avgPrice,
    required this.exchange,
  });

  final int qty;
  final double avgPrice;
  final String exchange;

  PaperHolding copyWith({int? qty, double? avgPrice, String? exchange}) {
    return PaperHolding(
      qty: qty ?? this.qty,
      avgPrice: avgPrice ?? this.avgPrice,
      exchange: exchange ?? this.exchange,
    );
  }

  factory PaperHolding.fromJson(Map<String, dynamic> json) => PaperHolding(
    qty: (json['qty'] as num?)?.toInt() ?? 0,
    avgPrice: (json['avgPrice'] as num?)?.toDouble() ?? 0,
    exchange: json['exchange'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'qty': qty,
    'avgPrice': avgPrice,
    'exchange': exchange,
  };
}

/// 가상 지갑: 현금 + 보유종목 맵(symbol → holding).
class PaperWallet {
  const PaperWallet({required this.cashUsd, required this.holdings});

  final double cashUsd;
  final Map<String, PaperHolding> holdings;

  static const empty = PaperWallet(cashUsd: 0, holdings: {});

  PaperWallet copyWith({double? cashUsd, Map<String, PaperHolding>? holdings}) {
    return PaperWallet(
      cashUsd: cashUsd ?? this.cashUsd,
      holdings: holdings ?? this.holdings,
    );
  }

  factory PaperWallet.fromJson(Map<String, dynamic> json) {
    final rawHoldings = json['holdings'] as Map<String, dynamic>? ?? const {};
    return PaperWallet(
      cashUsd: (json['cashUsd'] as num?)?.toDouble() ?? 0,
      holdings: rawHoldings.map(
        (symbol, value) => MapEntry(
          symbol,
          PaperHolding.fromJson(value as Map<String, dynamic>),
        ),
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'cashUsd': cashUsd,
    'holdings': holdings.map((symbol, h) => MapEntry(symbol, h.toJson())),
  };
}

/// 가상 주문 상태. [rejected]는 체결 자격은 있었으나(LOC/MOC 조건 충족)
/// 매수 여력(현금) 부족으로 미체결 처리된 경우 — [expired](자격 미달)와
/// 구분된다.
enum PaperOrderStatus { pending, filled, cancelled, expired, rejected }

PaperOrderStatus _statusFromJson(String? value) {
  for (final status in PaperOrderStatus.values) {
    if (status.name == value) return status;
  }
  return PaperOrderStatus.pending;
}

/// 가상 주문 한 건. [method]는 'LOC' | 'MOC' | 'LIMIT', [side]는 'buy' | 'sell'
/// — 기존 BrokerAccountRepository.submitOrder 시그니처와 동일 문자열 규약을
/// 그대로 따른다.
class PaperOrder {
  const PaperOrder({
    required this.id,
    required this.submittedAt,
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.qty,
    required this.price,
    required this.method,
    required this.status,
    this.fillPrice,
    this.filledAt,
    this.rejectionReason,
  });

  final String id;
  final DateTime submittedAt;
  final String symbol;
  final String exchange;
  final String side;
  final int qty;
  final double price;
  final String method;
  final PaperOrderStatus status;
  final double? fillPrice;
  final DateTime? filledAt;

  /// [PaperOrderStatus.rejected]일 때의 거부 사유(한국어). 그 외 상태는 null.
  final String? rejectionReason;

  PaperOrder copyWith({
    PaperOrderStatus? status,
    double? fillPrice,
    DateTime? filledAt,
    String? rejectionReason,
  }) {
    return PaperOrder(
      id: id,
      submittedAt: submittedAt,
      symbol: symbol,
      exchange: exchange,
      side: side,
      qty: qty,
      price: price,
      method: method,
      status: status ?? this.status,
      fillPrice: fillPrice ?? this.fillPrice,
      filledAt: filledAt ?? this.filledAt,
      rejectionReason: rejectionReason ?? this.rejectionReason,
    );
  }

  factory PaperOrder.fromJson(Map<String, dynamic> json) => PaperOrder(
    id: json['id'] as String? ?? '',
    submittedAt:
        DateTime.tryParse(json['submittedAt'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    symbol: json['symbol'] as String? ?? '',
    exchange: json['exchange'] as String? ?? '',
    side: json['side'] as String? ?? 'buy',
    qty: (json['qty'] as num?)?.toInt() ?? 0,
    price: (json['price'] as num?)?.toDouble() ?? 0,
    method: json['method'] as String? ?? 'LOC',
    status: _statusFromJson(json['status'] as String?),
    fillPrice: (json['fillPrice'] as num?)?.toDouble(),
    filledAt: json['filledAt'] == null
        ? null
        : DateTime.tryParse(json['filledAt'] as String),
    rejectionReason: json['rejectionReason'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'submittedAt': submittedAt.toIso8601String(),
    'symbol': symbol,
    'exchange': exchange,
    'side': side,
    'qty': qty,
    'price': price,
    'method': method,
    'status': status.name,
    'fillPrice': fillPrice,
    'filledAt': filledAt?.toIso8601String(),
    'rejectionReason': rejectionReason,
  };
}

/// 체결 리포트 한 건. [deviationFromClose]는 체결가 − 당일 종가로, 현재
/// 체결 규칙상(LOC/MOC/LIMIT 전부 종가 체결) 항상 0이지만 향후 체결 모델이
/// 정밀화되어도 리포트 스키마가 깨지지 않도록 유지한다.
class PaperFillReport {
  PaperFillReport({
    required this.order,
    required this.fillPrice,
    required this.deviationFromClose,
    int? filledQty,
  }) : filledQty = filledQty ?? order.qty;

  final PaperOrder order;
  final double fillPrice;
  final double deviationFromClose;

  /// 실제 체결 수량. 매도가 보유수량 초과로 clamp된 경우 [order.qty](원 요청
  /// 수량)보다 작을 수 있다 — 체결 이력·보고는 항상 이 값을 써야 한다.
  final int filledQty;

  factory PaperFillReport.fromJson(Map<String, dynamic> json) {
    final order = PaperOrder.fromJson(json['order'] as Map<String, dynamic>);
    return PaperFillReport(
      order: order,
      fillPrice: (json['fillPrice'] as num?)?.toDouble() ?? 0,
      deviationFromClose: (json['deviationFromClose'] as num?)?.toDouble() ?? 0,
      filledQty: (json['filledQty'] as num?)?.toInt() ?? order.qty,
    );
  }

  Map<String, dynamic> toJson() => {
    'order': order.toJson(),
    'fillPrice': fillPrice,
    'deviationFromClose': deviationFromClose,
    'filledQty': filledQty,
  };
}
