import 'package:decimal/decimal.dart';
import '../../core/trading_date.dart';
import '../dongpa/dongpa_settlement.dart';

String apiCostMoney(Object? value) {
  if (value is! String ||
      !RegExp(r'^\d{1,24}(\.\d{1,12})?$').hasMatch(value.trim())) {
    throw const SettlementReviewRequired('비용 API 금액이 누락되거나 잘못되었습니다.');
  }
  return settlementMoney(Decimal.parse(value.trim()).toString()).toString();
}

String _text(Map<String, dynamic> row, String key) {
  final v = row[key];
  if (v is! String || v.trim().isEmpty) {
    throw SettlementReviewRequired('비용 API 필수 항목 누락: $key');
  }
  return v.trim();
}

int _qty(Object? v) {
  final n = settlementMoney(apiCostMoney(v));
  final i = n.toBigInt().toInt();
  if (i <= 0 || i > 1000000000 || n != Decimal.fromInt(i)) {
    throw const SettlementReviewRequired('비용 API 수량을 확인하세요.');
  }
  return i;
}

/// Not an order receipt: some APIs only identify a daily trade/group.
class BrokerCostRow {
  BrokerCostRow({
    required this.api,
    required this.date,
    required this.symbol,
    required this.side,
    required this.qty,
    required this.grossUsd,
    required this.netUsd,
    required Map<String, String> components,
    required this.reference,
    required this.currency,
  }) : components = Map.unmodifiable(components) {
    parseTradingDate(date);
    if (!const {'CTOS4001R', 'ust21100'}.contains(api) ||
        symbol != 'SOXL' ||
        currency != 'USD' ||
        !const {'buy', 'sell'}.contains(side) ||
        qty <= 0 ||
        reference.isEmpty ||
        components.isEmpty) {
      throw const SettlementReviewRequired('비용 API 종목·통화·방향을 확인하세요.');
    }
    final expected = api == 'CTOS4001R'
        ? {'dmst_frcr_fee1', 'frcr_fee1'}
        : {'fc_cmsn', 'fc_deal_tax', 'frgn_pay_txam'};
    if (components.length != expected.length ||
        !components.keys.toSet().containsAll(expected)) {
      throw const SettlementReviewRequired('비용 항목이 불완전합니다.');
    }
    final gross = settlementMoney(grossUsd), net = settlementMoney(netUsd);
    if (gross <= Decimal.zero ||
        (side == 'buy' ? gross + total : gross - total) != net) {
      throw const SettlementReviewRequired('비용 합계와 API 정산금액이 일치하지 않습니다.');
    }
  }
  final String api, date, symbol, side, grossUsd, netUsd, reference, currency;
  final int qty;
  final Map<String, String> components;
  Decimal get total => components.values.fold(
    Decimal.zero,
    (sum, v) => sum + settlementMoney(v),
  );
  String get group => '$date:$symbol:$side';
  Map<String, dynamic> toJson() => {
    'api': api,
    'date': date,
    'symbol': symbol,
    'side': side,
    'qty': qty,
    'grossUsd': grossUsd,
    'netUsd': netUsd,
    'components': components,
    'reference': reference,
    'currency': currency,
  };
  factory BrokerCostRow.fromJson(Map<String, dynamic> j) => BrokerCostRow(
    api: j['api'] as String,
    date: j['date'] as String,
    symbol: j['symbol'] as String,
    side: j['side'] as String,
    qty: j['qty'] as int,
    grossUsd: j['grossUsd'] as String,
    netUsd: j['netUsd'] as String,
    components: Map<String, String>.from(j['components'] as Map),
    reference: j['reference'] as String,
    currency: j['currency'] as String,
  );
  factory BrokerCostRow.fromKis(Map<String, dynamic> j) {
    final side = switch (_text(j, 'sll_buy_dvsn_cd')) {
      '01' => 'sell',
      '02' => 'buy',
      _ => throw const SettlementReviewRequired('KIS 비용 매매 구분 미확정'),
    };
    final date = _text(j, 'trad_dt');
    return BrokerCostRow(
      api: 'CTOS4001R',
      date: date,
      symbol: _text(j, 'pdno'),
      side: side,
      qty: _qty(j['ccld_qty']),
      grossUsd: apiCostMoney(j['tr_frcr_amt2']),
      netUsd: apiCostMoney(j['frcr_excc_amt_1']),
      components: {
        for (final k in ['dmst_frcr_fee1', 'frcr_fee1']) k: apiCostMoney(j[k]),
      },
      reference: '$date:${_text(j, 'sttl_dt')}:$side',
      currency: _text(j, 'crcy_cd'),
    );
  }
  factory BrokerCostRow.fromKiwoom(Map<String, dynamic> j) {
    final side = switch (_text(j, 'rmrk_nm')) {
      '매수' => 'buy',
      '매도' => 'sell',
      _ => throw const SettlementReviewRequired('키움 비용 매매 구분 미확정'),
    };
    // Financing/arrears are not strategy trading fees.
    for (final key in ['fc_uncl_ocr', 'fc_rpym_sum', 'fc_dly_sum']) {
      if (settlementMoney(apiCostMoney(j[key])) != Decimal.zero) {
        throw const SettlementReviewRequired('외화 미수·변제·연체 내역은 수동 확인이 필요합니다.');
      }
    }
    return BrokerCostRow(
      api: 'ust21100',
      date: _text(j, 'deal_dt'),
      symbol: _text(j, 'stk_cd'),
      side: side,
      qty: _qty(j['deal_qty']),
      grossUsd: apiCostMoney(j['fc_deal_amt']),
      netUsd: apiCostMoney(j['fc_exct_amt']),
      components: {
        for (final k in ['fc_cmsn', 'fc_deal_tax', 'frgn_pay_txam'])
          k: apiCostMoney(j[k]),
      },
      reference: _text(j, 'deal_no'),
      currency: _text(j, 'crnc_code'),
    );
  }
}
