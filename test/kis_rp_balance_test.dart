import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/account/holdings.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';

class _Client extends Mock implements KisClient {}

void main() {
  setUpAll(() => registerFallbackValue(<String, String>{}));
  _Client client({
    bool mock = false,
    List<Map<String, dynamic>> currencies = const [
      {'crcy_cd': 'USD', 'frcr_dncl_amt_2': '0'},
    ],
    Object? assetError,
    List<Map<String, dynamic>> positions = const [],
    Map<String, dynamic> stockSummary = const {},
  }) {
    final c = _Client();
    when(() => c.isMock).thenReturn(mock);
    when(() => c.accountNo).thenReturn('12345678');
    when(() => c.accountProductCode).thenReturn('01');
    when(() => c.trId(any(), any())).thenReturn(TrIds.presentBalanceReal);
    when(
      () => c.getPaged(
        KisEndpoints.presentBalanceInquire,
        trId: any(named: 'trId'),
        baseParams: any(named: 'baseParams'),
        arrayKey: 'output1',
        requiresContext: false,
      ),
    ).thenAnswer((i) async {
      final won =
          (i.namedArguments[#baseParams] as Map)['WCRC_FRCR_DVSN_CD'] == '01';
      return KisPagedResponse(
        rows: [],
        bodies: [
          {
            'output1': won ? [] : positions,
            'output2': won ? [] : currencies,
            'output3': {
              if (!won) ...stockSummary,
              'tot_asst_amt': won ? '13000000' : '10000',
              'tot_dncl_amt': won ? '13000000' : '10000',
            },
          },
        ],
      );
    });
    when(
      () => c.get(
        KisEndpoints.accountAssetsInquire,
        trId: TrIds.accountAssetsReal,
        params: any(named: 'params'),
      ),
    ).thenAnswer((_) async {
      if (assetError != null) throw assetError;
      return {
        'output1': List.generate(
          20,
          (i) => {'evlu_amt': i == 7 ? '12000000' : '0'},
        ),
        'output2': {'tot_asst_amt': '13000000', 'cma_evlu_amt': '100000'},
      };
    });
    return c;
  }

  test(
    'only reported USD stock amounts and fields can prove allocation',
    () async {
      final row = {
        'pdno': 'QQQ',
        'ovrs_cblc_qty': '2',
        'ord_psbl_qty': '0',
        'ovrs_stck_evlu_amt': '100.00',
        'frcr_evlu_pfls_amt': '-2.00',
        'pchs_avg_pric': '51.00',
        'tr_crcy_cd': 'USD',
        'ovrs_excg_cd': 'NASD',
      };
      Future<Holdings> read({
        String? omit,
        Map<String, String> summary = const {'evlu_amt_smtl': '100.00'},
        bool dropped = false,
      }) async {
        final balance = await KisRepository(
          client: client(
            mock: true,
            positions: [
              {...row}..remove(omit),
              if (dropped) {'pdno': 'ABC'},
            ],
            stockSummary: summary,
          ),
        ).getBalance();
        return Holdings(balance, current: true);
      }

      final heldWithoutAverage = {...row, 'ovrs_cblc_qty': '0'}
        ..remove('pchs_avg_pric');
      final report = await KisRepository(
        client: client(
          mock: true,
          positions: [heldWithoutAverage],
          stockSummary: {'evlu_amt_smtl': '100.00'},
        ),
      ).getBalance();
      final view = Holdings(report, current: true);
      expect(view.rows.single.average, isNull);
      expect(view.issue, AllocationIssue.quantity);
      final list = await read();
      expect(list.issue, isNull);
      expect(list.rows.single.orderable, 0);
      expect(list.rows.single.current, isNull);
      expect(list.rows.single.profitPercent, closeTo(-1.96078, .0001));
      final absent = await read(omit: 'ord_psbl_qty');
      expect(absent.issue, isNull);
      expect(absent.rows.single.hasOrderable, isFalse);
      expect((await read(omit: 'tr_crcy_cd')).issue, AllocationIssue.currency);
      expect(
        (await read(omit: 'ovrs_excg_cd')).issue,
        AllocationIssue.identity,
      );
      expect(
        (await read(omit: 'ovrs_stck_evlu_amt')).issue,
        AllocationIssue.amount,
      );
      expect(
        (await read(omit: 'frcr_evlu_pfls_amt')).issue,
        AllocationIssue.amount,
      );
      expect((await read(summary: {})).issue, AllocationIssue.total);
      expect(
        (await read(
          summary: {'frcr_evlu_tota': '0', 'evlu_amt_smtl': '100'},
        )).issue,
        AllocationIssue.total,
      );
      expect((await read(dropped: true)).issue, AllocationIssue.total);
    },
  );

  test(
    'USD zero is authoritative even when integrated buying power is positive; missing currency fails closed',
    () async {
      for (final hasCurrency in [true, false]) {
        final c = client();
        when(
          () => c.get(
            KisEndpoints.orderableInquire,
            trId: any(named: 'trId'),
            params: any(named: 'params'),
          ),
        ).thenAnswer(
          (_) async => {
            'output': {
              if (hasCurrency) 'tr_crcy_cd': 'USD',
              'ovrs_ord_psbl_amt': '0',
              'ord_psbl_frcr_amt': '9000',
              'frcr_ord_psbl_amt1': '20000',
              'max_ord_psbl_qty': '0',
              'ovrs_max_ord_psbl_qty': '500',
              'exrt': '1300',
            },
          },
        );
        final future = KisRepository(
          client: c,
        ).getOrderableAmount(symbol: 'SOXL', exchange: 'AMEX', price: '40');
        if (hasCurrency) {
          final amount = await future;
          expect(amount.orderableAmountUsd, 0);
          expect(amount.maxOrderableQty, 0);
        } else {
          await expectLater(future, throwsA(isA<ParseError>()));
        }
      }
    },
  );

  test(
    'real query exposes RP/CMA and settlement total but never spends RP as USD',
    () async {
      final c = client();
      final b = await KisRepository(client: c).getBalance();
      expect(b.rpAmountKrw, 12000000);
      expect(b.cmaAmountKrw, 100000);
      expect(b.accountTotalAssetsKrw, 13000000);
      expect(b.totalAssets, 10000);
      expect(b.rpIncludesPromissoryNotes, isTrue);
      expect(b.cashUsd, 0);
      expect(b.cashUsdVerified, isTrue);
      expect(b.notices, isEmpty);
      final call = verify(
        () => c.get(
          KisEndpoints.accountAssetsInquire,
          trId: TrIds.accountAssetsReal,
          params: captureAny(named: 'params'),
        ),
      );
      expect(call.captured.single, {
        'CANO': '12345678',
        'ACNT_PRDT_CD': '01',
        'INQR_DVSN_1': '',
        'BSPR_BF_DT_APLY_YN': '',
      });
      verifyNever(
        () => c.post(
          any(),
          trId: any(named: 'trId'),
          body: any(named: 'body'),
        ),
      );
    },
  );
  test(
    'RP supplemental query failure retains stocks/USD and reports unknown instead of zero',
    () async {
      final b = await KisRepository(
        client: client(
          currencies: [
            {'crcy_cd': 'USD', 'frcr_dncl_amt_2': '321'},
          ],
          assetError: const NetworkError('offline'),
        ),
      ).getBalance();
      expect(b.cashUsd, 321);
      expect(b.cashUsdVerified, isTrue);
      expect(b.rpAmountKrw, isNull);
      expect(b.accountTotalAssetsKrw, isNull);
      expect(b.notices.single, contains('RP 계좌자산 조회 미확인'));
    },
  );
  test(
    'JPY rows and positive account totals cannot masquerade as USD',
    () async {
      for (final rows in <List<Map<String, dynamic>>>[
        [],
        [
          {'crcy_cd': 'JPY', 'frcr_dncl_amt_2': '90000'},
        ],
      ]) {
        final b = await KisRepository(
          client: client(currencies: rows),
        ).getBalance();
        expect(b.cashUsd, 0);
        expect(b.cashUsdVerified, isFalse);
        expect(b.rpAmountKrw, 12000000);
        expect(b.notices.single, contains('USD 예수금 통화별 조회 미확인'));
      }
    },
  );
  test('an omitted USD amount is not a verified zero', () async {
    await expectLater(
      KisRepository(
        client: client(
          currencies: [
            {'crcy_cd': 'USD'},
          ],
        ),
      ).getBalance(),
      throwsA(isA<ParseError>()),
    );
  });
  test('mock has no supported RP endpoint and never invokes it', () async {
    final c = client(mock: true);
    final b = await KisRepository(client: c).getBalance();
    expect(b.rpAmountKrw, isNull);
    verifyNever(
      () => c.get(
        KisEndpoints.accountAssetsInquire,
        trId: any(named: 'trId'),
        params: any(named: 'params'),
      ),
    );
  });
}
