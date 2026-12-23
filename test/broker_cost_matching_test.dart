import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/orders/broker_cost_matching.dart';
import 'package:trade_bot/domain/orders/broker_cost_statement.dart';
import 'package:trade_bot/domain/orders/broker_order_outcome.dart';
import 'package:trade_bot/domain/account/account_models.dart';

void main() {
  FilledOrder fill(String no, int qty, double price) => FilledOrder(
    orderNo: no,
    symbol: 'SOXL',
    exchange: 'AMEX',
    side: 'sell',
    ordQty: '$qty',
    filledQty: '$qty',
    filledPrice: price,
    orderTime: '160000',
    tradingDate: '20261005',
  );
  BrokerCostRow cost(int qty, int gross, String ref) => BrokerCostRow(
    api: 'CTOS4001R',
    date: '20261005',
    symbol: 'SOXL',
    side: 'sell',
    qty: qty,
    grossUsd: '$gross',
    netUsd: '${gross - 1}',
    components: {'dmst_frcr_fee1': '1', 'frcr_fee1': '0'},
    reference: ref,
    currency: 'USD',
  );
  test('multiple lots match independently of API ordering', () {
    final rows = matchBrokerCosts(
      [fill('A', 10, 40), fill('B', 20, 40)],
      [cost(20, 800, 'B'), cost(10, 400, 'A')],
    );
    expect(rows.map((r) => r.reference), ['A', 'B']);
  });
  test(
    'ambiguous same-sized executions, missing rows and aggregates stay held',
    () {
      expect(
        () => matchBrokerCosts(
          [fill('A', 10, 40), fill('B', 10, 40)],
          [cost(10, 400, 'A'), cost(10, 400, 'B')],
        ),
        throwsA(anything),
      );
      expect(
        () => matchBrokerCosts(
          [fill('A', 10, 40), fill('B', 20, 40)],
          [cost(30, 1200, 'A')],
        ),
        throwsA(anything),
      );
      expect(
        () => matchBrokerCosts([fill('A', 10, 40)], [cost(10, 401, 'A')]),
        throwsA(anything),
      );
      expect(matchBrokerCosts([], []), isEmpty);
    },
  );
  final kis = {
    'pdno': 'SOXL',
    'ft_ccld_qty': '0',
    'ft_ord_qty': '10',
    'prcs_stat_name': '기간만료',
    'nccs_qty': '0',
    'ovrs_excg_cd': 'AMEX',
    'tr_crcy_cd': 'USD',
    'ord_dt': '20261005',
    'odno': 'A',
    'sll_buy_dvsn_cd': '02',
    'ft_ord_unpr3': '40',
  };
  test('KIS explicit termination required; unfilled is not expiry', () {
    expect(kisOrderOutcome(kis)!.status, 'expired');
    expect(kisOrderOutcome({...kis, 'prcs_stat_name': '접수'}), isNull);
    expect(kisOrderOutcome({...kis, 'ft_ccld_qty': '5'}), isNull);
    expect(
      () => kisOrderOutcome({...kis, 'nccs_qty': '10'}),
      throwsA(anything),
    );
    expect(
      BrokerOrderOutcome.fromJson(kisOrderOutcome(kis)!.toJson()).orderNo,
      'A',
    );
  });
  test('Kiwoom cancellation must cover entire order without modifications', () {
    final row = {
      'stk_cd': 'SOXL',
      'cntr_qty': '0000',
      'ord_qty': '0010',
      'cncl_qty': '0010',
      'ord_remnq': '0',
      'mdfy_qty': '0',
      'crnc_code': 'USD',
      'stex_nm': 'AMEX',
      'ord_dt': '20261005',
      'ord_no': 'A',
      'slby_tp_nm': '매수',
      'ord_uv': '40.0000',
    };
    expect(kiwoomOrderOutcome(row)!.status, 'cancelled');
    expect(kiwoomOrderOutcome({...row, 'cncl_qty': '0'}), isNull);
    expect(kiwoomOrderOutcome({...row, 'mdfy_qty': '10'}), isNull);
    expect(
      () => kiwoomOrderOutcome({...row}..remove('ord_remnq')),
      throwsA(anything),
    );
  });
}
