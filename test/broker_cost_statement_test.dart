import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/orders/broker_cost_statement.dart';
import 'package:trade_bot/domain/dongpa/dongpa_settlement.dart';

Map<String, dynamic> kisCostFixture() => {
  'trad_dt': '20261005',
  'sttl_dt': '20261006',
  'sll_buy_dvsn_cd': '02',
  'pdno': 'SOXL',
  'ccld_qty': '10',
  'tr_frcr_amt2': '300.00',
  'frcr_excc_amt_1': '300.21',
  'dmst_frcr_fee1': '0.20',
  'frcr_fee1': '0.01',
  'crcy_cd': 'USD',
};
Map<String, dynamic> kiwoomCostFixture() => {
  'deal_dt': '20261005',
  'deal_no': 'DEAL1',
  'rmrk_nm': '매수',
  'stk_cd': 'SOXL',
  'deal_qty': '000000000010',
  'fc_deal_amt': '300.00',
  'fc_exct_amt': '300.21',
  'fc_cmsn': '0.20',
  'fc_deal_tax': '0.01',
  'frgn_pay_txam': '0',
  'crnc_code': 'USD',
  'fc_uncl_ocr': '0',
  'fc_rpym_sum': '0',
  'fc_dly_sum': '0',
};
void main() {
  test(
    'official field contracts retain reported components without invented SEC',
    () {
      for (final row in [
        BrokerCostRow.fromKis(kisCostFixture()),
        BrokerCostRow.fromKiwoom(kiwoomCostFixture()),
      ]) {
        expect(row.total.toString(), '0.21');
        expect(row.qty, 10);
        expect(BrokerCostRow.fromJson(row.toJson()).toJson(), row.toJson());
        final costs = ExecutionCosts.aggregate(
          orderId: 'o',
          date: row.date,
          filledQty: row.qty,
          grossUsd: row.grossUsd,
          evidence: row.reference,
          components: row.components,
        );
        expect(costs.toJson().containsKey('secUsd'), isFalse);
        expect(ExecutionCosts.fromJson(costs.toJson()).total, row.total);
      }
    },
  );
  test('every fee is required, zero remains explicit', () {
    for (final k in ['dmst_frcr_fee1', 'frcr_fee1']) {
      final j = kisCostFixture()..remove(k);
      expect(() => BrokerCostRow.fromKis(j), throwsA(anything));
    }
    for (final k in [
      'fc_cmsn',
      'fc_deal_tax',
      'frgn_pay_txam',
      'fc_uncl_ocr',
      'fc_rpym_sum',
      'fc_dly_sum',
    ]) {
      final j = kiwoomCostFixture()..remove(k);
      expect(() => BrokerCostRow.fromKiwoom(j), throwsA(anything));
    }
    expect(
      BrokerCostRow.fromKis(
        kisCostFixture()..addAll({
          'dmst_frcr_fee1': '0',
          'frcr_fee1': '0',
          'frcr_excc_amt_1': '300',
        }),
      ).total.toString(),
      '0',
    );
  });
  test('sell costs subtract and tiny decimals are not rounded away', () {
    final row = BrokerCostRow.fromKis(
      kisCostFixture()..addAll({
        'sll_buy_dvsn_cd': '01',
        'dmst_frcr_fee1': '0.000001',
        'frcr_fee1': '0',
        'frcr_excc_amt_1': '299.999999',
      }),
    );
    expect(row.total.toString(), '0.000001');
  });
  test('invalid amounts and nonintegral shares never become zero', () {
    for (final v in [
      '',
      'NaN',
      '-1',
      '1e2',
      '90000000001',
      '0.0000000000001',
    ]) {
      expect(() => apiCostMoney(v), throwsA(anything));
    }
    expect(apiCostMoney('000000000000000000.01'), '0.01');
    expect(
      () => BrokerCostRow.fromKis(kisCostFixture()..['ccld_qty'] = '1.5'),
      throwsA(anything),
    );
  });
  test(
    'currency, finance, net amount and unsupported row kinds are blocked',
    () {
      for (final patch in [
        {'crnc_code': 'KRW'},
        {'fc_uncl_ocr': '1'},
        {'fc_exct_amt': '300.22'},
        {'rmrk_nm': '배당금입금'},
      ]) {
        expect(
          () => BrokerCostRow.fromKiwoom(kiwoomCostFixture()..addAll(patch)),
          throwsA(anything),
        );
      }
    },
  );
}
