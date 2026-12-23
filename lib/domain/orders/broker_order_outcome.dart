import '../../core/trading_date.dart';
import '../dongpa/dongpa_settlement.dart';

/// Explicit zero-fill termination. Absence and elapsed time are not evidence.
class BrokerOrderOutcome {
  BrokerOrderOutcome({
    required this.api,
    required this.date,
    required this.orderNo,
    required this.side,
    required this.qty,
    required this.price,
    required this.status,
    required this.evidence,
  }) {
    parseTradingDate(date);
    if (!{'TTTS3035R', 'ust21180'}.contains(api) ||
        orderNo.trim().isEmpty ||
        !{'buy', 'sell'}.contains(side) ||
        qty <= 0 ||
        qty > 1000000000 ||
        !{'expired', 'cancelled', 'rejected'}.contains(status) ||
        evidence.isEmpty) {
      throw const SettlementReviewRequired('주문 종료 증거가 불완전합니다.');
    }
    settlementMoney(price);
  }
  final String api, date, orderNo, side, price, status, evidence;
  final int qty;
  Map<String, dynamic> toJson() => {
    'api': api,
    'date': date,
    'orderNo': orderNo,
    'side': side,
    'qty': qty,
    'price': price,
    'status': status,
    'evidence': evidence,
  };
  factory BrokerOrderOutcome.fromJson(Map<String, dynamic> j) =>
      BrokerOrderOutcome(
        api: j['api'],
        date: j['date'],
        orderNo: j['orderNo'],
        side: j['side'],
        qty: j['qty'],
        price: j['price'],
        status: j['status'],
        evidence: j['evidence'],
      );
}

String _requiredText(Map<String, dynamic> row, String key) {
  final v = row[key];
  if (v is! String || v.trim().isEmpty) {
    throw SettlementReviewRequired('종료 API 필수 항목 누락: $key');
  }
  return v.trim();
}

int _integer(Map<String, dynamic> row, String key) {
  final text = _requiredText(row, key);
  if (!RegExp(r'^\d{1,12}$').hasMatch(text)) {
    throw const SettlementReviewRequired('종료 API 수량 오류');
  }
  return int.parse(text);
}

BrokerOrderOutcome? kisOrderOutcome(Map<String, dynamic> r) {
  if (r['pdno'] != 'SOXL') return null;
  final filled = _integer(r, 'ft_ccld_qty');
  final qty = _integer(r, 'ft_ord_qty');
  if (filled > qty || qty <= 0) {
    throw const SettlementReviewRequired('KIS 종료 수량 오류');
  }
  if (filled > 0) return null;
  final status = switch (r['prcs_stat_name']) {
    '만료' || '기간만료' => 'expired',
    '취소완료' => 'cancelled',
    '거부' => 'rejected',
    _ => null,
  };
  if (status == null) return null;
  if (_integer(r, 'nccs_qty') != 0 ||
      r['ovrs_excg_cd'] != 'AMEX' ||
      r['tr_crcy_cd'] != 'USD') {
    throw const SettlementReviewRequired('KIS 종료 잔량·거래소·통화 불일치');
  }
  return BrokerOrderOutcome(
    api: 'TTTS3035R',
    date: _requiredText(r, 'ord_dt'),
    orderNo: _requiredText(r, 'odno'),
    side: switch (r['sll_buy_dvsn_cd']) {
      '01' => 'sell',
      '02' => 'buy',
      _ => throw const SettlementReviewRequired('KIS 종료 방향 오류'),
    },
    qty: qty,
    price: _requiredText(r, 'ft_ord_unpr3'),
    status: status,
    evidence: 'prcs_stat_name=${r['prcs_stat_name']};ft_ccld_qty=0;nccs_qty=0',
  );
}

BrokerOrderOutcome? kiwoomOrderOutcome(Map<String, dynamic> r) {
  if (r['stk_cd'] != 'SOXL') return null;
  final filled = _integer(r, 'cntr_qty'), qty = _integer(r, 'ord_qty');
  if (filled > qty || qty <= 0) {
    throw const SettlementReviewRequired('키움 종료 수량 오류');
  }
  if (filled > 0) return null;
  // No documented expiry flag: only explicit full cancellation is terminal.
  if (_integer(r, 'cncl_qty') != qty ||
      _integer(r, 'ord_remnq') != 0 ||
      _integer(r, 'mdfy_qty') != 0) {
    return null;
  }
  if (r['crnc_code'] != 'USD' ||
      !{'AMEX', 'NA', '아멕스'}.contains(r['stex_nm'])) {
    throw const SettlementReviewRequired('키움 종료 거래소·통화 불일치');
  }
  return BrokerOrderOutcome(
    api: 'ust21180',
    date: _requiredText(r, 'ord_dt'),
    orderNo: _requiredText(r, 'ord_no'),
    side: switch (r['slby_tp_nm']) {
      '1' || '매도' => 'sell',
      '2' || '매수' => 'buy',
      _ => throw const SettlementReviewRequired('키움 종료 방향 오류'),
    },
    qty: qty,
    price: _requiredText(r, 'ord_uv'),
    status: 'cancelled',
    evidence: 'cncl_qty=$qty;cntr_qty=0;ord_remnq=0;mdfy_qty=0',
  );
}
