import '../../core/trading_date.dart';

/// A human-confirmed REAL opening/closing basis. Never constructed from SimRow.
class DongpaOperatingLot {
  const DongpaOperatingLot({
    required this.id,
    required this.buyDate,
    required this.qty,
    required this.costBasis,
    required this.targetPrice,
    required this.stopDate,
    required this.evidence,
  });
  final String id;
  final String buyDate;
  final int qty;

  /// Remaining acquisition cost INCLUDING actual costs confirmed by the user.
  final double costBasis;
  final double targetPrice;
  final String stopDate;
  final String evidence;

  Map<String, dynamic> toJson() => {
    'id': id,
    'buyDate': buyDate,
    'qty': qty,
    'costBasis': costBasis,
    'targetPrice': targetPrice,
    'stopDate': stopDate,
    'evidence': evidence,
  };
  factory DongpaOperatingLot.fromJson(Map<String, dynamic> j) {
    final lot = DongpaOperatingLot(
      id: j['id'] as String,
      buyDate: j['buyDate'] as String,
      qty: j['qty'] as int,
      costBasis: (j['costBasis'] as num).toDouble(),
      targetPrice: (j['targetPrice'] as num).toDouble(),
      stopDate: j['stopDate'] as String,
      evidence: j['evidence'] as String,
    );
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,80}$').hasMatch(lot.id) ||
        lot.qty <= 0 ||
        !validOperatingMoney(lot.costBasis, positive: true) ||
        !validOperatingMoney(lot.targetPrice, positive: true) ||
        lot.evidence.trim().isEmpty ||
        !parseTradingDate(
          lot.stopDate,
        ).isAfter(parseTradingDate(lot.buyDate))) {
      throw const FormatException('회차 수량·원가·목표가·날짜·증빙을 확인하세요.');
    }
    return lot;
  }
}

bool validOperatingMoney(double value, {bool positive = false}) =>
    value.isFinite &&
    value >= (positive ? 0.000001 : 0) &&
    value <= 90000000000;

class DongpaOperatingState {
  static const maxRecordedLots = 100;

  DongpaOperatingState({
    required this.asOf,
    required this.capital,
    required this.cash,
    required this.completedDays,
    required this.season,
    required this.outsideQty,
    required List<DongpaOperatingLot> lots,
    required this.note,
  }) : lots = List.unmodifiable(lots);
  final String asOf;
  final double capital;
  final double cash;
  final int completedDays;
  final int season;

  /// SOXL shares belonging to other strategies/external holdings, explicitly confirmed.
  final int outsideQty;
  final List<DongpaOperatingLot> lots;
  final String note;
  int get holdingQty => lots.fold(0, (sum, lot) => sum + lot.qty);
  Map<String, dynamic> toJson() => {
    'asOf': asOf,
    'capital': capital,
    'cash': cash,
    'completedDays': completedDays,
    'season': season,
    'outsideQty': outsideQty,
    'lots': lots.map((e) => e.toJson()).toList(),
    'note': note,
  };

  factory DongpaOperatingState.fromJson(Map<String, dynamic> j) {
    final state = DongpaOperatingState(
      asOf: j['asOf'] as String,
      capital: (j['capital'] as num).toDouble(),
      cash: (j['cash'] as num).toDouble(),
      completedDays: j['completedDays'] as int,
      season: j['season'] as int,
      outsideQty: j['outsideQty'] as int,
      note: j['note'] as String,
      lots: (j['lots'] as List)
          .map(
            (l) => DongpaOperatingLot.fromJson(
              Map<String, dynamic>.from(l as Map),
            ),
          )
          .toList(),
    );
    parseTradingDate(state.asOf);
    if (!validOperatingMoney(state.capital) ||
        !validOperatingMoney(state.cash) ||
        state.completedDays < 0 ||
        state.completedDays > 100000 ||
        state.season < 1 ||
        state.outsideQty < 0 ||
        state.note.trim().isEmpty ||
        state.lots.length > maxRecordedLots ||
        !state.lots
            .fold<BigInt>(
              BigInt.from(state.outsideQty),
              (total, lot) => total + BigInt.from(lot.qty),
            )
            .isValidInt ||
        state.lots.map((l) => l.id).toSet().length != state.lots.length ||
        state.lots.map((l) => l.buyDate).toSet().length != state.lots.length ||
        state.lots.any((l) => l.buyDate.compareTo(state.asOf) > 0)) {
      throw const FormatException('실제 회차·현금·운용 상태의 필수 값이 잘못되었습니다.');
    }
    return state;
  }
}

class DongpaOperatingLine {
  const DongpaOperatingLine({
    required this.id,
    required this.side,
    required this.qty,
    required this.price,
    required this.method,
    this.lotId,
  });
  final String id;
  final String side;
  final int qty;
  final double price;
  final String method;
  final String? lotId;
  Map<String, dynamic> toJson() => {
    'id': id,
    'side': side,
    'qty': qty,
    'price': price,
    'method': method,
    'lotId': lotId,
  };
  factory DongpaOperatingLine.fromJson(Map<String, dynamic> j) {
    final line = DongpaOperatingLine(
      id: j['id'] as String,
      side: j['side'] as String,
      qty: j['qty'] as int,
      price: (j['price'] as num).toDouble(),
      method: j['method'] as String,
      lotId: j['lotId'] as String?,
    );
    if (!RegExp(r'^(buy|sell):[0-9]{8}$').hasMatch(line.id) ||
        !line.id.startsWith('${line.side}:') ||
        !const {'buy', 'sell'}.contains(line.side) ||
        line.qty <= 0 ||
        !const {'LOC', 'MOC'}.contains(line.method) ||
        !validOperatingMoney(line.price) ||
        (line.method == 'LOC' && line.price <= 0) ||
        (line.method == 'MOC' && (line.side != 'sell' || line.price != 0))) {
      throw const FormatException('실제 주문표의 수량·가격·방향이 잘못되었습니다.');
    }
    parseTradingDate(line.id.split(':').last);
    return line;
  }
}
