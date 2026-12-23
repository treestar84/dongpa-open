import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/dto/balance_dto.dart';
import 'package:trade_bot/data/kis/dto/ccnl_dto.dart';
import 'package:trade_bot/data/kis/dto/nccs_dto.dart';
import 'package:trade_bot/data/kis/dto/order_dto.dart';
import 'package:trade_bot/data/kis/dto/present_balance_dto.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';
import 'package:trade_bot/data/kis/kis_hashkey.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/domain/config/kis_config.dart';

void main() {
  group('KIS official overseas account request spec', () {
    test('balance params match official inquire-balance contract', () {
      expect(kisBalanceExchangeCodes(isMock: false), const ['NASD']);
      expect(kisBalanceExchangeCodes(isMock: true), const [
        'NASD',
        'NYSE',
        'AMEX',
      ]);

      expect(
        buildKisBalanceInquireParams(
          accountNo: '12345678',
          accountProductCode: '01',
          exchange: 'nasd',
          currency: 'usd',
        ),
        const {
          'CANO': '12345678',
          'ACNT_PRDT_CD': '01',
          'OVRS_EXCG_CD': 'NASD',
          'TR_CRCY_CD': 'USD',
          'CTX_AREA_FK200': '',
          'CTX_AREA_NK200': '',
        },
      );
    });

    test('present-balance params match KIS app account balance source', () {
      expect(
        KisEndpoints.presentBalanceInquire,
        '/uapi/overseas-stock/v1/trading/inquire-present-balance',
      );
      expect(TrIds.presentBalanceReal, 'CTRP6504R');
      expect(TrIds.presentBalanceMock, 'VTRP6504R');
      expect(
        buildKisPresentBalanceInquireParams(
          accountNo: '12345678',
          accountProductCode: '01',
          wcrcFrcrDvsnCd: '02',
          nationCode: '000',
          marketCode: '00',
          inquiryDivisionCode: '00',
        ),
        const {
          'CANO': '12345678',
          'ACNT_PRDT_CD': '01',
          'WCRC_FRCR_DVSN_CD': '02',
          'NATN_CD': '000',
          'TR_MKET_CD': '00',
          'INQR_DVSN_CD': '00',
        },
      );
    });

    test('pending-order params do not send unsupported filters', () {
      final params = buildKisNccsInquireParams(
        accountNo: '12345678',
        accountProductCode: '01',
        exchange: 'nasd',
        sortSequence: 'ds',
      );

      expect(params, const {
        'CANO': '12345678',
        'ACNT_PRDT_CD': '01',
        'OVRS_EXCG_CD': 'NASD',
        'SORT_SQN': 'DS',
        'CTX_AREA_FK200': '',
        'CTX_AREA_NK200': '',
      });
      expect(params.keys, isNot(contains('ODNO')));
      expect(params.keys, isNot(contains('OVRS_STCK_SYMB')));
      expect(params.keys, isNot(contains('PDNO')));
    });

    test('filled-order params include all official nullable filters', () {
      expect(
        buildKisCcnlInquireParams(
          accountNo: '12345678',
          accountProductCode: '01',
          isMock: false,
          fromDate: '20260501',
          toDate: '20260523',
        ),
        const {
          'CANO': '12345678',
          'ACNT_PRDT_CD': '01',
          'PDNO': '%',
          'ORD_STRT_DT': '20260501',
          'ORD_END_DT': '20260523',
          'SLL_BUY_DVSN': '00',
          'CCLD_NCCS_DVSN': '00',
          'OVRS_EXCG_CD': '%',
          'SORT_SQN': 'DS',
          'ORD_DT': '',
          'ORD_GNO_BRNO': '',
          'ODNO': '',
          'CTX_AREA_FK200': '',
          'CTX_AREA_NK200': '',
        },
      );

      expect(
        buildKisCcnlInquireParams(
          accountNo: '12345678',
          accountProductCode: '01',
          isMock: true,
          fromDate: '20260501',
          toDate: '20260523',
        )['OVRS_EXCG_CD'],
        '',
      );
    });

    test('mock orders require a single, unfiltered all-venue history', () {
      final params = buildKisCcnlInquireParams(
        accountNo: '12345678',
        accountProductCode: '01',
        isMock: true,
        fromDate: '20261031',
        toDate: '20261102',
        side: '01',
        executionType: '02',
        sortSequence: 'AS',
      );
      expect(params['PDNO'], isEmpty);
      expect(params['OVRS_EXCG_CD'], isEmpty);
      expect(params['SLL_BUY_DVSN'], '00');
      expect(params['CCLD_NCCS_DVSN'], '00');
      expect(params['SORT_SQN'], isEmpty);
    });

    test('US mock sale follows the explicit virtual TR ID on all venues', () {
      for (final exchange in ['NASD', 'NYSE', 'AMEX']) {
        expect(
          kisOrderTrId(isMock: true, exchange: exchange, side: 'sell'),
          'VTTT1001U',
        );
        expect(
          kisOrderTrId(isMock: false, exchange: exchange, side: 'sell'),
          'TTTT1006U',
        );
      }
      expect(
        kisOrderTrId(isMock: true, exchange: 'SEHK', side: 'sell'),
        'VTTS1001U',
      );
    });

    test('US order TR IDs and body match official overseas order contract', () {
      expect(
        kisOrderTrId(isMock: false, exchange: 'NASD', side: 'buy'),
        'TTTT1002U',
      );
      expect(
        kisOrderTrId(isMock: true, exchange: 'NASD', side: 'buy'),
        'VTTT1002U',
      );
      expect(
        kisOrderTrId(isMock: false, exchange: 'NASD', side: 'sell'),
        'TTTT1006U',
      );
      expect(
        kisOrderTrId(isMock: true, exchange: 'NASD', side: 'sell'),
        'VTTT1001U',
      );
      expect(TrIds.sellReal, 'TTTT1006U');
      expect(TrIds.sellMock, 'VTTT1001U');

      final buyBody = KisOrderRequest(
        cano: '12345678',
        acntPrdtCd: '01',
        ovrsExcgCd: 'NASD',
        pdno: 'AAPL',
        ordQty: '1',
        ovrsOrdUnpr: '200.00',
        sllType: '',
        ordDvsn: '34',
      ).toJson();
      expect(buyBody, const {
        'CANO': '12345678',
        'ACNT_PRDT_CD': '01',
        'OVRS_EXCG_CD': 'NASD',
        'PDNO': 'AAPL',
        'ORD_QTY': '1',
        'OVRS_ORD_UNPR': '200.00',
        'CTAC_TLNO': '',
        'MGCO_APTM_ODNO': '',
        'SLL_TYPE': '',
        'ORD_SVR_DVSN_CD': '0',
        'ORD_DVSN': '34',
      });

      expect(kisOrderDivision(isMock: false, method: 'LOC'), '34');
      expect(kisOrderDivision(isMock: true, method: 'LOC'), '00');

      final cancelBody = KisCancelRequest(
        cano: '12345678',
        acntPrdtCd: '01',
        ovrsExcgCd: 'NASD',
        pdno: 'AAPL',
        orgOdno: '30135009',
        rvseQty: '1',
        ovrsOrdUnpr: '0',
      ).toJson();
      expect(
        cancelBody.keys,
        containsAll(['MGCO_APTM_ODNO', 'ORD_SVR_DVSN_CD']),
      );
      expect(cancelBody['RVSE_CNCL_DVSN_CD'], '02');
    });

    test(
      'price-detail endpoint is available for KIS USD/KRW t_rate lookup',
      () {
        expect(
          KisEndpoints.priceDetail,
          '/uapi/overseas-price/v1/quotations/price-detail',
        );
        expect(TrIds.overseasPriceDetail, 'HHDFS76200200');
      },
    );
    test('does not send locally forged hashkey for overseas order POST', () {
      expect(KisHashkey.requiredForOverseasOrder, isFalse);
    });

    test(
      'DTOs accept current official output field names and legacy aliases',
      () {
        final balance = KisBalanceOutput2.fromJson(const {
          'ovrs_pdno': 'AAPL',
          'ovrs_cblc_qty': '2',
          'pchs_avg_pric': '100.00',
          'ovrs_stck_evlu_amt': '240.00',
          'frcr_evlu_pfls_amt': '40.00',
          'ovrs_excg_cd': 'NASD',
          'frcr_pchs_amt1': '200.00',
        });
        final pending = KisNccsOutput.fromJson(const {
          'odno': '30135009',
          'orgn_odno': '',
          'pdno': 'MSFT',
          'sll_buy_dvsn_cd': '02',
          'ft_ord_qty': '3',
          'ft_ord_unpr3': '150.25',
          'ord_tmd': '123000',
          'ovrs_excg_cd': 'NASD',
          'rjct_rson': '',
          'nccs_qty': '1',
        });
        final filled = KisCcnlOutput.fromJson(const {
          'odno': '30135010',
          'pdno': 'TSLA',
          'sll_buy_dvsn_cd': '01',
          'ft_ord_qty': '5',
          'ft_ccld_qty': '4',
          'ft_ord_unpr3': '220.00',
          'ft_ccld_unpr3': '219.50',
          'ft_ccld_amt3': '878.00',
          'ovrs_excg_cd': 'NASD',
          'nccs_qty': '1',
          'ord_tmd': '124000',
        });
        final present = KisPresentBalancePosition.fromJson(const {
          'pdno': 'SOXL',
          'cblc_qty13': '10',
          'ord_psbl_qty1': '8',
          'frcr_pchs_amt': '420.00',
          'frcr_evlu_amt2': '430.00',
          'evlu_pfls_amt2': '10.00',
          'evlu_pfls_rt1': '2.38',
          'avg_unpr3': '42.00',
          'ovrs_now_pric1': '43.00',
          'buy_crcy_cd': 'USD',
          'ovrs_excg_cd': 'NASD',
        });
        final presentSummary = KisPresentBalanceSummary.fromJson(const {
          'tot_asst_amt': '13213200',
          'tot_dncl_amt': '12645600',
          'cma_evlu_amt': '300000',
          'evlu_amt_smtl_amt': '567600',
          'tot_evlu_pfls_amt': '13200',
          'evlu_erng_rt1': '47.86',
        });

        expect(balance.ovrsStkSymb, 'AAPL');
        expect(balance.ovrsStckEvluPflsAmt, '40.00');
        expect(balance.pchsAmt, '200.00');
        expect(pending.ovrsStkSymb, 'MSFT');
        expect(pending.ordQty, '3');
        expect(pending.ordUnpr, '150.25');
        expect(filled.ovrsStkSymb, 'TSLA');
        expect(filled.ftOrdQty, '4');
        expect(filled.ftCcldUnpr, '219.50');
        expect(filled.ftCcldAmt, '878.00');
        expect(present.symbol, 'SOXL');
        expect(present.foreignEvalAmount, '430.00');
        expect(present.orderableQty, '8');
        expect(presentSummary.totalAssetsAmount, '13213200');
        expect(presentSummary.cmaEvalAmount, '300000');
        expect(presentSummary.evalEarningRate, '47.86');
      },
    );
  });

  group('KisConfig account normalization', () {
    test('splits legacy full account values before API use', () {
      const hyphenated = KisConfig(
        environment: 'real',
        appkey: 'appkey',
        appsecret: 'secret',
        accountNo: '12345678-01',
        accountProductCode: '',
      );
      const compact = KisConfig(
        environment: 'real',
        appkey: 'appkey',
        appsecret: 'secret',
        accountNo: '1234567801',
        accountProductCode: '',
      );

      expect(hyphenated.normalized.accountNo, '12345678');
      expect(hyphenated.normalized.accountProductCode, '01');
      expect(hyphenated.isConfigured, isTrue);
      expect(compact.normalized.accountNo, '12345678');
      expect(compact.normalized.accountProductCode, '01');
      expect(compact.isConfigured, isTrue);
    });
  });
}
