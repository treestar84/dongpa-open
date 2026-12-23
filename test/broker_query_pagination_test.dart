import 'dart:convert';
import 'dart:async';
import 'package:trade_bot/data/broker/broker_dispatch.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/config/kiwoom_config.dart';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_client.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) => handler(o);
  @override
  void close({bool force = false}) {}
}

ResponseBody response(
  Map<String, dynamic> data, {
  int statusCode = 200,
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(
  jsonEncode(data),
  statusCode,
  headers: {
    'content-type': ['application/json'],
    ...headers,
  },
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  late Dio auth;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    auth = Dio()
      ..httpClientAdapter = _Adapter(
        (_) async => response({
          'return_code': 0,
          'token': 'fixture',
          'expires_dt': '20990101000000',
          'access_token': 'fixture',
          'expires_in': 86400,
        }),
      );
  });
  KiwoomClient kiwoom(_Adapter a) => KiwoomClient(
    appkey: 'fixture',
    secretkey: 'fixture',
    accountNo: 'test',
    isMock: true,
    secureStorage: storage,
    authDio: auth,
    testHttpClientAdapter: a,
  );
  KisClient kis(_Adapter a, {bool mock = true}) => KisClient(
    appkey: 'fixture',
    appsecret: 'fixture',
    accountNo: 'test',
    accountProductCode: '01',
    isMock: mock,
    secureStorage: storage,
    authDio: auth,
    testHttpClientAdapter: a,
  );
  test(
    'KIS market orders reject a limit price, mock or buy before dispatch',
    () async {
      final requests = <RequestOptions>[];
      final adapter = _Adapter((options) async {
        requests.add(options);
        return response({
          'rt_cd': '0',
          'output': {'ODNO': '00000041'},
        });
      });
      for (final (mock, side, price) in [
        (false, 'buy', '0'),
        (false, 'sell', '39.5'),
        (true, 'sell', '0'),
        (true, 'sell', '39.5'),
      ]) {
        final user = KisRepository(client: kis(adapter, mock: mock));
        await expectLater(
          user.submitOrder(
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: side,
            qty: '1',
            price: price,
            method: 'MOC',
          ),
          throwsA(isA<BusinessError>()),
        );
      }
      expect(requests, isEmpty);
      final user = KisRepository(client: kis(adapter, mock: false));
      await user.submitOrder(
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'sell',
        qty: '1',
        price: '0.00',
        method: 'MOC',
      );
      final order = requests.single.data as Map;
      expect(order['OVRS_ORD_UNPR'], '0');
      expect(order['ORD_DVSN'], '33');
      expect(requests.single.headers['tr_id'], 'TTTT1006U');
    },
  );

  test(
    'KIS mock LOC is a positive limit and MOC cannot enter a dry run',
    () async {
      final requests = <RequestOptions>[];
      final user = KisRepository(
        client: kis(
          _Adapter((options) async {
            requests.add(options);
            return response({
              'rt_cd': '0',
              'output': {'ODNO': '00000042'},
            });
          }),
        ),
      );
      await user.submitOrder(
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'sell',
        qty: '1',
        price: '12.50',
        method: 'LOC',
      );
      final order = requests.single.data as Map;
      expect(requests.single.headers['tr_id'], 'VTTT1001U');
      expect(order['OVRS_ORD_UNPR'], '12.50');
      expect(order['ORD_DVSN'], '00');
      final preview = buildKisOrderRequestPreview(
        config: null,
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'sell',
        qty: '1',
        price: '0',
        method: 'MOC',
      );
      expect(preview.isValid, isFalse);
      expect(
        preview.validationErrors,
        contains(contains('시장가 주문을 지원하지 않습니다.')),
      );
    },
  );

  test(
    'KIS mock FX reads only the USD row on the supported balance endpoint',
    () async {
      final requests = <RequestOptions>[];
      final repository = KisRepository(
        client: kis(
          _Adapter((o) async {
            requests.add(o);
            return response({
              'rt_cd': '0',
              'output1': [],
              'output2': [
                {'crcy_cd': 'JPY', 'frst_bltn_exrt': '9.99'},
                {
                  'crcy_cd': 'USD',
                  'frst_bltn_exrt': requests.length == 1 ? '1,384.25' : '0',
                },
              ],
            });
          }),
        ),
      );
      expect(await repository.getUsdKrwRate(), 1384.25);
      await expectLater(repository.getUsdKrwRate(), throwsA(isA<ParseError>()));
      expect(requests, hasLength(2));
      for (final req in requests) {
        expect(req.path, endsWith('/inquire-present-balance'));
        expect(req.headers['tr_id'], 'VTRP6504R');
        expect(req.queryParameters['WCRC_FRCR_DVSN_CD'], '02');
      }
    },
  );

  Map<String, dynamic> pending(String venue) => {
    'odno': '100',
    'pdno': 'TEST',
    'ovrs_excg_cd': venue,
    'sll_buy_dvsn_cd': '02',
    'ft_ord_qty': '3',
    'ft_ccld_qty': '2',
    'ft_ord_unpr3': '17.5',
    'nccs_qty': '1',
    'ord_dt': '20261201',
    'ord_tmd': '153000',
  };

  test(
    'KIS mock combines all US venues from paged history, including partial fills',
    () async {
      final visited = <RequestOptions>[];
      final repository = KisRepository(
        marketClock: () => DateTime(2026, 12, 1),
        client: kis(
          _Adapter((o) async {
            visited.add(o);
            if (visited.length == 1) {
              return response(
                {
                  'rt_cd': '0',
                  'output': [
                    pending('NASD'),
                    {
                      ...pending('NYSE'),
                      'odno': '200',
                      'ft_ccld_qty': '3',
                      'nccs_qty': '0',
                    },
                    {
                      ...pending('NYSE'),
                      'odno': '300',
                      'nccs_qty': '0',
                      'prcs_stat_name': '취소완료',
                    },
                    pending('SEHK'),
                  ],
                  'ctx_area_fk200': 'a',
                  'ctx_area_nk200': 'b',
                },
                headers: {
                  'tr_cont': ['M'],
                },
              );
            }
            return response({
              'rt_cd': '0',
              'output': [
                pending('NASD'),
                pending('NYSE'),
                {
                  ...pending('AMEX'),
                  'sll_buy_dvsn_cd': '01',
                  'ft_ccld_qty': '0',
                  'nccs_qty': '3.0000',
                },
                {...pending('NASD'), 'ord_dt': '20261130'},
              ],
            });
          }),
        ),
      );
      final rows = await repository.getPendingOrders();
      expect(visited, hasLength(2));
      for (final req in visited) {
        expect(req.path, endsWith('/inquire-ccnl'));
        expect(req.headers['tr_id'], 'VTTS3035R');
        expect(req.queryParameters, containsPair('OVRS_EXCG_CD', ''));
        expect(req.queryParameters, containsPair('ORD_STRT_DT', '20261102'));
        expect(req.queryParameters, containsPair('ORD_END_DT', '20261201'));
        expect(req.queryParameters, containsPair('CCLD_NCCS_DVSN', '00'));
      }
      expect(visited.last.headers['tr_cont'], 'N');
      expect(visited.last.queryParameters['CTX_AREA_NK200'], 'b');
      expect(rows.map((p) => p.exchange), ['NASD', 'NYSE', 'AMEX', 'NASD']);
      expect(rows.map((p) => p.remainingQty), ['1', '1', '3', '1']);
      expect(rows[2].side, 'sell');
      expect(rows.last.tradingDate, '20261130');
    },
  );

  test(
    'KIS live queries the pending endpoint using NASD for all US venues',
    () async {
      final seen = <RequestOptions>[];
      final repository = KisRepository(
        client: kis(
          _Adapter((o) async {
            seen.add(o);
            return response({
              'rt_cd': '0',
              'output': [pending('AMEX'), pending('NYSE')],
            });
          }),
          mock: false,
        ),
      );
      expect((await repository.getPendingOrders()).map((e) => e.exchange), [
        'AMEX',
        'NYSE',
      ]);
      expect(seen.single.path, endsWith('/inquire-nccs'));
      expect(seen.single.headers['tr_id'], 'TTTS3018R');
      expect(seen.single.queryParameters['OVRS_EXCG_CD'], 'NASD');
      expect(seen.single.queryParameters['SORT_SQN'], '');
    },
  );

  test(
    'KIS rejects missing, contradictory, or out-of-window residual evidence',
    () async {
      final row = pending('AMEX');
      for (final bad in [
        {...row}..remove('nccs_qty'),
        {...row}..remove('ft_ccld_qty'),
        {...row, 'nccs_qty': 'NaN'},
        {...row, 'nccs_qty': '0.5'},
        {...row, 'nccs_qty': '3'},
        {...row, 'prcs_stat_name': '거부'},
        {...row, 'rvse_cncl_dvsn': '02'},
        {...row, 'ord_dt': '20261202'},
        {...row, 'ord_dt': '20261101'},
        {...row, 'ord_dt': '20261131'},
        {...row, 'ovrs_excg_cd': ''},
        {...row, 'odno': ''},
      ]) {
        final repository = KisRepository(
          marketClock: () => DateTime(2026, 12, 1),
          client: kis(
            _Adapter(
              (o) async => response({
                'rt_cd': '0',
                'output': [bad],
              }),
            ),
          ),
        );
        await expectLater(
          repository.getPendingOrders(),
          throwsA(isA<ParseError>()),
        );
      }
    },
  );

  test(
    'KIS pending rejects inconsistent duplicates and missing success codes',
    () async {
      final row = pending('AMEX');
      for (final body in <Map<String, dynamic>>[
        {'output': []},
        {
          'rt_cd': '0',
          'output': [
            row,
            {...row, 'nccs_qty': '0'},
          ],
        },
        {
          'rt_cd': '0',
          'output': [
            row,
            {...row, 'pdno': 'OTHER'},
          ],
        },
      ]) {
        final repository = KisRepository(
          marketClock: () => DateTime(2026, 12, 1),
          client: kis(_Adapter((o) async => response(body))),
        );
        await expectLater(
          repository.getPendingOrders(),
          throwsA(isA<ParseError>()),
        );
      }
    },
  );

  for (final broker in ['KIS', 'Kiwoom']) {
    for (final (status, hint) in [(400, '입력값'), (403, '권한'), (429, '호출 한도')]) {
      test(
        '$broker explains an unstructured HTTP $status without echoing HTML',
        () async {
          var sent = 0;
          final adapter = _Adapter((o) async {
            sent++;
            expect(o.followRedirects, isFalse);
            return ResponseBody.fromString(
              '<html>untrusted gateway body</html>',
              status,
              headers: {
                'content-type': ['text/html'],
              },
            );
          });
          final request = broker == 'KIS'
              ? kis(adapter).post('/order', trId: 'TEST', body: {})
              : kiwoom(adapter).post('/order', apiId: 'TEST', body: {});
          await expectLater(
            request,
            throwsA(
              isA<AppError>()
                  .having((e) => e.message, 'advice', contains(hint))
                  .having((e) => e.message, 'status', contains('HTTP $status'))
                  .having((e) => e.message, 'raw body', isNot(contains('html')))
                  .having(isOrderResultUnknown, 'unknown', isFalse),
            ),
          );
          expect(sent, 1);
        },
      );
    }
    for (final status in [307, 409, 422, 499]) {
      test(
        '$broker preserves ambiguity for redirects, conflicts, conflicting success and proxy aborts ($status)',
        () async {
          var sent = 0;
          final adapter = _Adapter((o) async {
            sent++;
            expect(o.followRedirects, isFalse);
            return response(
              status == 422 ? {'rt_cd': '0', 'return_code': 0} : {},
              statusCode: status,
            );
          });
          final request = broker == 'KIS'
              ? kis(adapter).post('/order', trId: 'TEST', body: {})
              : kiwoom(adapter).post('/order', apiId: 'TEST', body: {});
          await expectLater(
            request,
            throwsA(
              isA<AppError>().having(isOrderResultUnknown, 'unknown', isTrue),
            ),
          );
          expect(sent, 1);
        },
      );
    }

    for (final status in [400, 403, 408, 422, 429, 500, 503]) {
      test(
        '$broker HTTP $status order result is classified without replay',
        () async {
          var sent = 0;
          final adapter = _Adapter((o) async {
            sent++;
            return response({
              'rt_cd': '1',
              'msg1': 'rejected',
              'return_code': -101,
              'return_msg': 'rejected',
            }, statusCode: status);
          });
          final uncertain = status == 408 || status >= 500;
          final request = broker == 'KIS'
              ? kis(adapter).post('/order', trId: 'TEST', body: {})
              : kiwoom(adapter).post('/order', apiId: 'TEST', body: {});
          final matcher = broker == 'KIS'
              ? (uncertain
                    ? isA<KisOrderResultUnknownError>()
                    : isA<KisApiError>())
              : (uncertain
                    ? isA<KiwoomOrderResultUnknownError>()
                    : isA<KiwoomApiError>());
          await expectLater(request, throwsA(matcher));
          expect(sent, 1);
        },
      );
    }
  }

  test('unknown environment cannot create a live broker connection', () {
    expect(
      const KisConfig(
        environment: 'typo',
        appkey: 'fixture',
        appsecret: 'fixture',
        accountNo: '12345678',
        accountProductCode: '01',
      ).isConfigured,
      isFalse,
    );
    expect(
      const KiwoomConfig(
        environment: 'typo',
        appkey: 'fixture',
        secretkey: 'fixture',
        accountNo: '12345678',
      ).isConfigured,
      isFalse,
    );
  });

  test('KIS cancellation sends zero price and requires a receipt', () async {
    final bodies = <Map>[];
    final repo = KisRepository(
      client: kis(
        _Adapter((request) async {
          bodies.add(Map.of(request.data as Map));
          return response({
            'rt_cd': '0',
            'output': {'ODNO': '0000000000'},
          });
        }),
      ),
    );
    await expectLater(
      repo.cancelOrder(
        orderNo: '0123',
        symbol: 'SOXL',
        exchange: 'AMEX',
        price: '45.20',
        qty: '2',
      ),
      throwsA(isA<KisOrderResultUnknownError>()),
    );
    expect(bodies.single['OVRS_ORD_UNPR'], '0');
  });

  for (final broker in ['KIS', 'Kiwoom']) {
    test(
      '$broker stop during token acquisition blocks the mutation at the adapter',
      () async {
        final waiting = Completer<void>(), release = Completer<void>();
        var active = true, mutations = 0;
        auth.httpClientAdapter = _Adapter((_) async {
          waiting.complete();
          await release.future;
          return response({
            'access_token': 'fixture',
            'token': 'fixture',
            'expires_in': 86400,
            'return_code': 0,
          });
        });
        final adapter = _Adapter((_) async {
          mutations++;
          return response({'rt_cd': '0', 'return_code': 0});
        });
        final send = BrokerDispatch.checked(
          () async {
            if (!active) throw const BusinessError('정지');
          },
          () => broker == 'KIS'
              ? kis(adapter).post('/order', trId: 'TEST', body: {})
              : kiwoom(adapter).post('/order', apiId: 'TEST', body: {}),
        );
        await waiting.future;
        active = false;
        release.complete();
        await expectLater(send, throwsA(isA<BusinessError>()));
        expect(mutations, 0);
      },
    );
    test('$broker refresh replaces the rejected persisted token', () async {
      var issued = 0;
      auth.httpClientAdapter = _Adapter((_) async {
        final token = 'fixture-${++issued}';
        return response({
          'token': token,
          'access_token': token,
          'expires_in': 86400,
        });
      });
      final adapter = _Adapter(
        (o) async => response(
          {},
          statusCode: o.headers['authorization'] == 'Bearer fixture-2'
              ? 200
              : 401,
        ),
      );
      if (broker == 'KIS') {
        await kis(adapter).get('/query', trId: 'TEST', params: {});
      } else {
        await kiwoom(adapter).get('/query', apiId: 'TEST', params: {});
      }
      expect(issued, 2);
    });

    for (final scenario in [
      'persistent-401',
      'refresh-success',
      'mutation-401',
    ]) {
      test('$broker auth retry is bounded: $scenario', () async {
        var calls = 0;
        final adapter = _Adapter((_) async {
          calls++;
          // End a buggy retry loop deterministically, without a hanging test.
          final unauthorized = scenario == 'refresh-success'
              ? calls == 1
              : calls <= 3;
          return response(
            unauthorized
                ? {'msg1': 'unauthorized', 'return_msg': 'unauthorized'}
                : {'rt_cd': '0', 'return_code': 0},
            statusCode: unauthorized ? 401 : 200,
          );
        });
        final Future<Map<String, dynamic>> request;
        if (broker == 'KIS') {
          final client = kis(adapter);
          request = scenario == 'mutation-401'
              ? client.post('/order', trId: 'TEST', body: {})
              : client.get('/query', trId: 'TEST', params: {});
        } else {
          final client = kiwoom(adapter);
          request = scenario == 'mutation-401'
              ? client.post('/order', apiId: 'TEST', body: {})
              : client.get('/query', apiId: 'TEST', params: {});
        }
        if (scenario == 'refresh-success') {
          await request;
        } else {
          await expectLater(request, throwsA(isA<AppError>()));
        }
        expect(calls, scenario == 'mutation-401' ? 1 : 2);
      });
    }
  }
  test(
    'Kiwoom query uses POST body and continues with exact header key',
    () async {
      final seen = <RequestOptions>[];
      final client = kiwoom(
        _Adapter((o) async {
          seen.add(o);
          return response(
            {
              'return_code': 0,
              'result_list': [
                {'ord_no': '${seen.length}'},
              ],
            },
            headers: {
              'cont-yn': [seen.length == 1 ? 'Y' : 'N'],
              'next-key': ['key1'],
            },
          );
        }),
      );
      final pages = await client.queryPaged(
        '/api/us/acnt',
        apiId: 'ust21180',
        body: {'strt_dt': '20261001', 'end_dt': '20261004'},
      );
      expect(pages.rows, hasLength(2));
      expect(
        seen.every((o) => o.method == 'POST' && o.queryParameters.isEmpty),
        true,
      );
      expect(seen.first.data, {'strt_dt': '20261001', 'end_dt': '20261004'});
      expect(seen.last.headers['next-key'], 'key1');
      expect(seen.last.headers['cont-yn'], 'Y');
    },
  );
  test('Kiwoom query cannot send a buy/cancel or wrong-path TR', () async {
    var calls = 0;
    final client = kiwoom(
      _Adapter((_) async {
        calls++;
        return response({});
      }),
    );
    for (final id in ['ust20000', 'ust20003', 'ust31302', 'ust21180']) {
      await expectLater(
        client.query('/api/us/ordr', apiId: id, body: {}),
        throwsA(isA<BusinessError>()),
      );
    }
    expect(calls, 0);
  });
  test('Kiwoom read-only POST retries a timeout; mutation does not', () async {
    var calls = 0;
    final client = kiwoom(
      _Adapter((o) async {
        if (++calls == 1) {
          throw DioException(
            requestOptions: o,
            type: DioExceptionType.receiveTimeout,
          );
        }
        return response({'return_code': 0, 'cur_prc': '30'});
      }),
    );
    expect(
      (await client.query(
        '/api/us/mrkcond',
        apiId: 'usa20100',
        body: {'stk_cd': 'SOXL', 'stex_tp': 'NA'},
      ))['cur_prc'],
      '30',
    );
    expect(calls, 2);
    calls = 0;
    await expectLater(
      client.post('/api/us/ordr', apiId: 'ust20000', body: {}),
      throwsA(isA<KiwoomOrderResultUnknownError>()),
    );
    expect(calls, 1);
  });
  test(
    'Kiwoom missing/repeated next key and page cap never return partial success',
    () async {
      for (final mode in ['missing', 'repeat', 'cap', 'bad-list']) {
        var calls = 0;
        final client = kiwoom(
          _Adapter((_) async {
            calls++;
            return response(
              {
                'return_code': 0,
                'result_list': mode == 'bad-list' ? 'bad' : [],
              },
              headers: {
                'cont-yn': ['Y'],
                'next-key': [mode == 'missing' ? '' : 'same'],
              },
            );
          }),
        );
        await expectLater(
          client.queryPaged(
            '/api/us/acnt',
            apiId: 'ust21180',
            body: {},
            maxPages: mode == 'cap' ? 1 : 3,
          ),
          throwsA(isA<ParseError>()),
        );
        expect(calls, lessThanOrEqualTo(2));
      }
    },
  );
  test(
    'KIS completes pages using response context; missing/repeated/capped pages fail',
    () async {
      for (final mode in ['ok', 'missing', 'repeat', 'cap', 'bad-list']) {
        var calls = 0;
        final seen = <RequestOptions>[];
        final client = kis(
          _Adapter((o) async {
            seen.add(o);
            calls++;
            return response(
              {
                'rt_cd': '0',
                'output': mode == 'bad-list'
                    ? null
                    : [
                        {'odno': '$calls'},
                      ],
                'ctx_area_fk200': mode == 'missing' ? '' : 'fk',
                'ctx_area_nk200': mode == 'missing' ? '' : 'nk',
              },
              headers: {
                'tr_cont': [mode == 'ok' && calls == 2 ? 'D' : 'M'],
              },
            );
          }),
        );
        final query = client.getPaged(
          '/query',
          trId: 'TEST',
          baseParams: {},
          arrayKey: 'output',
          maxPages: mode == 'cap' ? 1 : 3,
        );
        if (mode == 'ok') {
          expect((await query).rows, hasLength(2));
          expect(seen.last.headers['tr_cont'], 'N');
          expect(seen.last.queryParameters['CTX_AREA_NK200'], 'nk');
        } else {
          await expectLater(query, throwsA(isA<ParseError>()));
        }
      }
    },
  );
}
