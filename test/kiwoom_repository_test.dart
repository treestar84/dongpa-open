import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/account/holdings.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_client.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_endpoints.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_repository.dart';

class _Client extends Mock implements KiwoomClient {}

// Synthetic values using the official schema (not live account captures).
Map<String, dynamic> order({String filled = '000000000006'}) => {
  'ord_no': '000001',
  'ord_dt': '20261002',
  'crnc_code': 'USD',
  'stk_cd': 'SOXL',
  'stex_nm': 'AMEX',
  'slby_tp_nm': '매수',
  'slby_tp': '2',
  'ord_qty': '000000000010',
  'cntr_qty': filled,
  'cntr_uv': '30.2500',
  'ord_uv': '30.5000',
  'ord_remnq': '000000000004',
  'ord_time': '15:49:00',
};
void main() {
  late _Client client;
  late KiwoomRepository repo;
  setUp(() {
    client = _Client();
    repo = KiwoomRepository(client: client);
    when(() => client.isMock).thenReturn(true);
  });
  void query(String path, String id, Map<String, dynamic> response) {
    when(
      () => client.query(
        path,
        apiId: id,
        body: any(named: 'body'),
      ),
    ).thenAnswer((_) async => response);
  }

  void paged(
    String id,
    List<Map<String, dynamic>> rows, {
    Map<String, dynamic> summary = const {},
  }) {
    when(
      () => client.queryPaged(
        '/api/us/acnt',
        apiId: id,
        body: any(named: 'body'),
      ),
    ).thenAnswer(
      (_) async => KiwoomPagedResponse(rows: rows, bodies: [summary]),
    );
  }

  test(
    'live mutations stay blocked; offline contract does not open gate',
    () async {
      when(() => client.isMock).thenReturn(false);
      expect(kiwoomUsOrderSpecVerified, false);
      await expectLater(
        repo.submitOrder(
          symbol: 'SOXL',
          exchange: 'AMEX',
          side: 'buy',
          qty: '1',
          price: '30',
        ),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        repo.cancelOrder(
          orderNo: '1',
          symbol: 'SOXL',
          exchange: 'AMEX',
          qty: '1',
          price: '30',
        ),
        throwsA(isA<BusinessError>()),
      );
      verifyNever(
        () => client.post(
          any(),
          apiId: any(named: 'apiId'),
          body: any(named: 'body'),
        ),
      );
    },
  );
  test(
    'LOC and sell MOC use official codes; account number is not sent',
    () async {
      when(
        () => client.post(
          '/api/us/ordr',
          apiId: any(named: 'apiId'),
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) async => {'ord_no': '123'});
      final result = await repo.submitOrder(
        symbol: 'soxl',
        exchange: 'AMEX',
        side: 'buy',
        qty: '2',
        price: '30',
      );
      expect(result.orderNo, '123');
      expect(result.orderTime, '');
      verify(
        () => client.post(
          '/api/us/ordr',
          apiId: 'ust20000',
          body: {
            'stk_cd': 'SOXL',
            'stex_tp': 'NA',
            'ord_qty': '2',
            'ord_uv': '30',
            'trde_tp': '30',
          },
        ),
      ).called(1);
      await repo.submitOrder(
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'sell',
        qty: '2',
        price: '0',
        method: 'MOC',
      );
      verify(
        () => client.post(
          '/api/us/ordr',
          apiId: 'ust20001',
          body: {
            'stk_cd': 'SOXL',
            'stex_tp': 'NA',
            'ord_qty': '2',
            'ord_uv': '',
            'trde_tp': '33',
          },
        ),
      ).called(1);
    },
  );
  test(
    'unsupported type, buy MOC, invalid side/quantity/price never send',
    () async {
      for (final args in [
        ['buy', 'MOC', '1', '0'],
        ['oops', 'LOC', '1', '30'],
        ['sell', 'STOP', '1', '30'],
        ['buy', 'LOC', '1.2', '30'],
        ['buy', 'LOC', '1', 'NaN'],
      ]) {
        await expectLater(
          repo.submitOrder(
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: args[0],
            method: args[1],
            qty: args[2],
            price: args[3],
          ),
          throwsA(isA<AppError>()),
        );
      }
      verifyNever(
        () => client.post(
          any(),
          apiId: any(named: 'apiId'),
          body: any(named: 'body'),
        ),
      );
    },
  );
  test('cancel uses whole order contract and requires receipt', () async {
    when(
      () => client.post(
        '/api/us/ordr',
        apiId: 'ust20003',
        body: any(named: 'body'),
      ),
    ).thenAnswer((_) async => {'ord_no': 'cancel1'});
    final r = await repo.cancelOrder(
      orderNo: '1',
      symbol: 'aapl',
      exchange: 'NASD',
      qty: '4',
      price: '30',
    );
    expect(r.cancelOrderNo, 'cancel1');
    verify(
      () => client.post(
        '/api/us/ordr',
        apiId: 'ust20003',
        body: {'orig_ord_no': '1', 'stk_cd': 'AAPL', 'stex_tp': 'ND'},
      ),
    ).called(1);
  });
  test('missing receipt fails visibly', () async {
    when(
      () => client.post(
        any(),
        apiId: any(named: 'apiId'),
        body: any(named: 'body'),
      ),
    ).thenAnswer((_) async => {});
    await expectLater(
      repo.submitOrder(
        symbol: 'AAPL',
        exchange: 'NASD',
        side: 'buy',
        qty: '1',
        price: '30',
      ),
      throwsA(isA<KiwoomOrderResultUnknownError>()),
    );
  });
  test(
    'quote root fields, signed price, FX and non-margin USD orderability',
    () async {
      query('/api/us/mrkcond', 'usa20100', {
        'cur_prc': '-30.5',
        'base_close_pric': '31',
        'flu_rt': '-1.61',
      });
      final q = await repo.getCurrentPrice(symbol: 'soxl', exchange: 'AMEX');
      expect(q.price, 30.5);
      expect(q.previousClose, 31);
      query('/api/us/exchange', 'ust31301', {'aplc_exrt': '1300.5'});
      query('/api/us/ordr', 'ust31490', {
        'crnc_code': 'USD',
        'min_ord_alowa': '100.5',
        'min_ord_alowq': '000003',
        'ord_alowa_50': '99999',
      });
      final a = await repo.getOrderableAmount(
        symbol: 'SOXL',
        exchange: 'AMEX',
        price: '30',
      );
      expect(a.orderableAmountUsd, 100.5);
      expect(a.maxOrderableQty, 3);
      expect(a.exchangeRate, 1300.5);
    },
  );
  test(
    'invalid numeric/currency values fail; valid zero orderability allowed',
    () async {
      query('/api/us/exchange', 'ust31301', {'aplc_exrt': '1300'});
      for (final value in ['NaN', '', '-1']) {
        query('/api/us/ordr', 'ust31490', {
          'crnc_code': 'USD',
          'min_ord_alowa': value,
          'min_ord_alowq': '0',
        });
        await expectLater(
          repo.getOrderableAmount(
            symbol: 'AAPL',
            exchange: 'NASD',
            price: '30',
          ),
          throwsA(isA<ParseError>()),
        );
      }
      query('/api/us/ordr', 'ust31490', {
        'crnc_code': 'USD',
        'min_ord_alowa': '0',
        'min_ord_alowq': '0',
      });
      expect(
        (await repo.getOrderableAmount(
          symbol: 'AAPL',
          exchange: 'NASD',
          price: '30',
        )).maxOrderableQty,
        0,
      );
    },
  );
  test(
    'period fills preserve broker date and partial qty, skip unfilled',
    () async {
      paged('ust21180', [order(), order(filled: '0')]);
      final f = (await repo.getFilledOrders(
        fromDate: '20261001',
        toDate: '20261003',
      )).single;
      expect(f.tradingDate, '20261002');
      expect(f.ordQty, '10');
      expect(f.filledQty, '6');
      expect(f.filledPrice, 30.25);
      verify(
        () => client.queryPaged(
          '/api/us/acnt',
          apiId: 'ust21180',
          body: {'strt_dt': '20261001', 'end_dt': '20261003', 'slby_tp': '0'},
        ),
      ).called(1);
    },
  );
  test('bad or out-of-range fill date and excessive fill qty fail', () async {
    for (final row in [
      {...order(), 'ord_dt': '20260230'},
      {...order(), 'ord_dt': '20260930'},
      order(filled: '11'),
      {...order(), 'slby_tp_nm': '?'},
    ]) {
      paged('ust21180', [row]);
      await expectLater(
        repo.getFilledOrders(fromDate: '20261001', toDate: '20261003'),
        throwsA(anyOf(isA<ParseError>(), isA<FormatException>())),
      );
    }
  });
  test(
    'pending preserves remaining qty; absent date is not invented',
    () async {
      paged('ust21050', [order()]);
      final p = (await repo.getPendingOrders()).single;
      expect(p.remainingQty, '4');
      expect(p.tradingDate, isNull);
    },
  );
  test(
    'balance includes unsettled holdings and USD deposit; no currency conversion guesses',
    () async {
      paged(
        'ust21070',
        [
          {
            'crnc_code': 'USD',
            'stex_nm': 'AMEX',
            'stk_cd': 'SOXL',
            'poss_qty': '6',
            'qty': '0',
            'sell_alowq': '6',
            'frgn_stk_book_uv': '30.25',
            'evlt_amt': '186',
            'pl_amt': '4.5',
          },
        ],
        summary: {
          'crnc_code': 'USD',
          'tot_evlt_amt': '186',
          'tot_prch_amt': '181.5',
          'tot_pl_amt': '4.5',
        },
      );
      paged(
        'ust21110',
        [
          {'crnc_code': 'USD', 'fc_entra': '1000'},
        ],
        summary: {'krw_entra': '50000'},
      );
      final b = await repo.getBalance();
      expect(b.cashUsd, 1000);
      expect(b.positions.single.qty, '6');
      expect(b.totalAssets, 1186);
      expect(b.reportedStockTotalUsd, '186');
      final holdings = Holdings(b, current: true);
      expect(holdings.issue, isNull);
      expect(holdings.share(holdings.rows.single), 1);
      expect(holdings.rows.single.orderable, 6);
      paged('ust21110', [], summary: {'krw_entra': '50000'});
      await expectLater(repo.getBalance(), throwsA(isA<ParseError>()));
    },
  );
}
