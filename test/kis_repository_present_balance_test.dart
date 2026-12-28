import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/domain/account/holdings.dart';

class _MockKisClient extends Mock implements KisClient {}

void main() {
  setUpAll(() {
    registerFallbackValue(<String, String>{});
  });

  test(
    'present balance maps KIS output3 account totals before row sums',
    () async {
      final client = _MockKisClient();
      when(() => client.isMock).thenReturn(true);
      when(() => client.accountNo).thenReturn('12345678');
      when(() => client.accountProductCode).thenReturn('01');
      when(
        () => client.trId(TrIds.presentBalanceMock, TrIds.presentBalanceReal),
      ).thenReturn(TrIds.presentBalanceReal);
      when(
        () => client.getPaged(
          KisEndpoints.presentBalanceInquire,
          trId: TrIds.presentBalanceReal,
          baseParams: any(named: 'baseParams'),
          arrayKey: 'output1',
          requiresContext: false,
        ),
      ).thenAnswer((invocation) async {
        final params =
            invocation.namedArguments[#baseParams] as Map<String, String>;
        final division = params['WCRC_FRCR_DVSN_CD'];
        if (division == '02') {
          return const KisPagedResponse(
            rows: [],
            bodies: [
              {
                'output1': [
                  {
                    'pdno': 'SOXL',
                    'cblc_qty13': '10',
                    'ord_psbl_qty1': '0',
                    'frcr_pchs_amt': '420.00',
                    'frcr_evlu_amt2': '470.00',
                    'evlu_pfls_amt2': '50.00',
                    'avg_unpr3': '42.00',
                    'buy_crcy_cd': 'USD',
                    'ovrs_excg_cd': 'NASD',
                  },
                ],
                'output2': [
                  {'crcy_cd': 'USD', 'frcr_dncl_amt_2': '9500.00'},
                ],
                'output3': {
                  'tot_asst_amt': '10070.00',
                  'tot_dncl_amt': '9580.00',
                  'frcr_evlu_tota': '480.00',
                  'evlu_amt_smtl': '470.00',
                  'pchs_amt_smtl': '420.00',
                  'evlu_pfls_amt_smtl': '60.00',
                },
              },
            ],
          );
        }
        return const KisPagedResponse(
          rows: [],
          bodies: [
            {
              'output1': [
                {
                  'pdno': 'SOXL',
                  'cblc_qty13': '10',
                  'frcr_evlu_amt2': '620000',
                  'evlu_pfls_amt2': '77500',
                },
              ],
              'output3': {
                'tot_asst_amt': '13000000',
                'tot_dncl_amt': '12380000',
                'cma_evlu_amt': '440000',
                'frcr_evlu_tota': '620000',
                'evlu_amt_smtl_amt': '610000',
                'pchs_amt_smtl_amt': '542500',
                'tot_evlu_pfls_amt': '77500',
                'evlu_erng_rt1': '14.29',
              },
            },
          ],
        );
      });

      final balance = await KisRepository(client: client).getBalance();

      expect(balance.totalAssets, 10070);
      expect(balance.cashUsd, 9500);
      expect(balance.totalEvalUsd, 480);
      expect(balance.reportedStockTotalUsd, '480.00');
      expect(Holdings(balance, current: true).issue, AllocationIssue.mismatch);
      expect(balance.positions.single.orderableQty, '0');
      expect(balance.positions.single.currentPrice, isNull);
      expect(balance.unrealizedPnlUsd, 60);
      expect(balance.totalAssetsKrw, 13000000);
      expect(balance.totalEvalKrw, 620000);
      expect(balance.totalPurchaseKrw, 542500);
      expect(balance.cmaAmountKrw, 440000);
      expect(balance.rpAmountKrw, isNull);
      expect(balance.unrealizedPnlPct, 14.29);
    },
  );
}
