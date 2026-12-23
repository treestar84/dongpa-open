import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';

class _MockKisClient extends Mock implements KisClient {}

void main() {
  setUpAll(() => registerFallbackValue(<String, String>{}));

  late _MockKisClient client;
  late KisRepository repository;

  setUp(() {
    client = _MockKisClient();
    repository = KisRepository(client: client);
    when(() => client.accountNo).thenReturn('12345678');
    when(() => client.accountProductCode).thenReturn('01');
    when(() => client.isMock).thenReturn(true);
    when(
      () => client.trId(TrIds.orderableMock, TrIds.orderableReal),
    ).thenReturn(TrIds.orderableMock);
    when(
      () => client.trId(TrIds.presentBalanceMock, TrIds.presentBalanceReal),
    ).thenReturn(TrIds.presentBalanceMock);
  });

  test('현재가 필수 숫자가 손상되면 0 대신 ParseError를 반환한다', () async {
    when(
      () => client.get(
        KisEndpoints.currentPrice,
        trId: TrIds.overseasPrice,
        params: any(named: 'params'),
      ),
    ).thenAnswer(
      (_) async => {
        'output': {'last': 'bad', 'base': '100', 'rate': '0'},
      },
    );

    await expectLater(
      repository.getCurrentPrice(symbol: 'SOXL', exchange: 'AMEX'),
      throwsA(isA<ParseError>()),
    );
  });

  test('주문가능 필드는 정상 0을 허용하되 손상 문자열은 ParseError로 차단한다', () async {
    when(
      () => client.get(
        KisEndpoints.orderableInquire,
        trId: TrIds.orderableMock,
        params: any(named: 'params'),
      ),
    ).thenAnswer(
      (_) async => {
        'output': {
          'tr_crcy_cd': 'USD',
          'ovrs_ord_psbl_amt': '0',
          'max_ord_psbl_qty': 'broken',
          'exrt': '1300',
        },
      },
    );

    await expectLater(
      repository.getOrderableAmount(
        symbol: 'SOXL',
        exchange: 'AMEX',
        price: '10',
      ),
      throwsA(isA<ParseError>()),
    );

    when(
      () => client.get(
        KisEndpoints.orderableInquire,
        trId: TrIds.orderableMock,
        params: any(named: 'params'),
      ),
    ).thenAnswer(
      (_) async => {
        'output': {
          'tr_crcy_cd': 'USD',
          'ovrs_ord_psbl_amt': '0',
          'max_ord_psbl_qty': '0',
          'exrt': '1300',
        },
      },
    );

    final zero = await repository.getOrderableAmount(
      symbol: 'SOXL',
      exchange: 'AMEX',
      price: '10',
    );
    expect(zero.orderableAmountUsd, 0);
    expect(zero.maxOrderableQty, 0);
  });

  test('실전 당일환율이 손상되면 전일환율로 대신하지 않는다', () async {
    when(() => client.isMock).thenReturn(false);
    when(
      () => client.get(
        KisEndpoints.priceDetail,
        trId: TrIds.overseasPriceDetail,
        params: any(named: 'params'),
      ),
    ).thenAnswer(
      (_) async => {
        'output': {'t_rate': 'NaN', 'p_rate': '1370'},
      },
    );

    await expectLater(repository.getUsdKrwRate(), throwsA(isA<ParseError>()));
  });

  test('잔고의 보유수량이 손상되면 종목을 0주로 숨기지 않는다', () async {
    when(
      () => client.getPaged(
        KisEndpoints.presentBalanceInquire,
        trId: TrIds.presentBalanceMock,
        baseParams: any(named: 'baseParams'),
        arrayKey: 'output1',
        requiresContext: false,
      ),
    ).thenAnswer((invocation) async {
      final params =
          invocation.namedArguments[#baseParams] as Map<String, String>;
      if (params['WCRC_FRCR_DVSN_CD'] == '02') {
        return const KisPagedResponse(
          rows: [],
          bodies: [
            {
              'output1': [
                {
                  'pdno': 'SOXL',
                  'cblc_qty13': 'broken',
                  'frcr_evlu_amt2': '100',
                  'avg_unpr3': '10',
                },
              ],
              'output3': {'tot_asst_amt': '100'},
            },
          ],
        );
      }
      return const KisPagedResponse(
        rows: [],
        bodies: [
          {
            'output3': {'tot_asst_amt': '130000'},
          },
        ],
      );
    });

    await expectLater(repository.getBalance(), throwsA(isA<ParseError>()));
  });
  test(
    'missing filled quantity never falls back to ordered quantity',
    () async {
      when(
        () => client.trId(TrIds.ccnlMock, TrIds.ccnlReal),
      ).thenReturn(TrIds.ccnlMock);
      for (final qty in [null, '0', '6', '11', 'NaN']) {
        when(
          () => client.getAll(
            KisEndpoints.ccnlInquire,
            trId: TrIds.ccnlMock,
            baseParams: any(named: 'baseParams'),
            arrayKey: 'output',
          ),
        ).thenAnswer(
          (_) async => [
            {
              'odno': 'B1',
              'ord_dt': '20261002',
              'pdno': 'SOXL',
              'ovrs_excg_cd': 'AMEX',
              'sll_buy_dvsn_cd': '02',
              'ft_ord_qty': '10',
              'ft_ccld_qty': ?qty,
              'ft_ccld_unpr3': qty == '0' ? '0' : '30',
            },
          ],
        );
        final result = repository.getFilledOrders(
          fromDate: '20261001',
          toDate: '20261004',
        );
        if (qty == '0') {
          expect(await result, isEmpty);
        } else if (qty == '6') {
          final f = (await result).single;
          expect(f.ordQty, '10');
          expect(f.filledQty, '6');
        } else {
          await expectLater(result, throwsA(isA<ParseError>()));
        }
      }
    },
  );
  test('unknown pending order side must not default to buy', () async {
    when(() => client.isMock).thenReturn(false);
    when(
      () => client.getAll(
        KisEndpoints.nccsInquire,
        trId: TrIds.nccsReal,
        baseParams: any(named: 'baseParams'),
        arrayKey: 'output',
      ),
    ).thenAnswer(
      (_) async => [
        {
          'odno': '10001',
          'ord_dt': '20261001',
          'pdno': 'SOXL',
          'ovrs_excg_cd': 'AMEX',
          'sll_buy_dvsn_cd': 'unknown',
          'ft_ord_qty': '10',
          'ft_ord_unpr3': '30',
          'nccs_qty': '4',
        },
      ],
    );
    await expectLater(
      repository.getPendingOrders(),
      throwsA(isA<ParseError>()),
    );
  });
}
