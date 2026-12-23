import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_client.dart';
import 'package:trade_bot/data/orders/broker_cost_reader.dart';
import 'broker_cost_statement_test.dart' show kisCostFixture, kiwoomCostFixture;

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final ResponseBody Function(RequestOptions) handler;
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) async => handler(o);
  @override
  void close({bool force = false}) {}
}

ResponseBody response(
  Map<String, dynamic> value, {
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(
  jsonEncode(value),
  200,
  headers: {
    'content-type': ['application/json'],
    ...headers,
  },
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dio auth;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    auth = Dio()
      ..httpClientAdapter = _Adapter(
        (_) => response({
          'return_code': 0,
          'token': 'fixture',
          'expires_dt': '20990101000000',
          'access_token': 'fixture',
          'expires_in': 86400,
        }),
      );
  });
  KisClient kis(_Adapter a, {bool mock = false}) => KisClient(
    appkey: 'fixture',
    appsecret: 'fixture',
    accountNo: 'fixture',
    accountProductCode: '01',
    isMock: mock,
    secureStorage: const FlutterSecureStorage(),
    authDio: auth,
    testHttpClientAdapter: a,
  );
  KiwoomClient kiwoom(_Adapter a) => KiwoomClient(
    appkey: 'fixture',
    secretkey: 'fixture',
    accountNo: 'fixture',
    isMock: true,
    secureStorage: const FlutterSecureStorage(),
    authDio: auth,
    testHttpClientAdapter: a,
  );
  test(
    'KIS GET cost query follows 100-key pages without 200-key leakage',
    () async {
      var count = 0;
      final client = kis(
        _Adapter((o) {
          count++;
          expect(o.method, 'GET');
          expect(
            o.path,
            '/uapi/overseas-stock/v1/trading/inquire-period-trans',
          );
          expect(o.headers['tr_id'], 'CTOS4001R');
          expect(o.queryParameters.containsKey('CTX_AREA_FK200'), isFalse);
          expect(o.queryParameters['PDNO'], 'SOXL');
          expect(o.queryParameters['CTX_AREA_FK100'], count == 1 ? '' : 'F');
          return response(
            {
              'rt_cd': '0',
              'output1': count == 1 ? [kisCostFixture()] : [],
              'ctx_area_fk100': 'F',
              'ctx_area_nk100': 'N',
            },
            headers: {
              'tr_cont': [count == 1 ? 'M' : 'D'],
            },
          );
        }),
      );
      expect(await KisCostReader(client).fetch('20261005'), hasLength(1));
      expect(count, 2);
    },
  );
  test(
    'KIS missing/repeated continuation never returns partial cost success',
    () async {
      for (final keys in [
        <String, String>{},
        {'ctx_area_fk100': 'F', 'ctx_area_nk100': 'N'},
      ]) {
        var count = 0;
        final client = kis(
          _Adapter((o) {
            count++;
            return response(
              {
                'rt_cd': '0',
                'output1': [kisCostFixture()],
                ...keys,
              },
              headers: {
                'tr_cont': ['M'],
              },
            );
          }),
        );
        await expectLater(
          KisCostReader(client).fetch('20261005'),
          throwsA(anything),
        );
        expect(count, lessThanOrEqualTo(2));
      }
    },
  );
  test(
    'KIS unsupported mock and missing success code are not fabricated',
    () async {
      var count = 0;
      final adapter = _Adapter((o) {
        count++;
        return response({
          'output1': [kisCostFixture()],
        });
      });
      await expectLater(
        KisCostReader(kis(adapter, mock: true)).fetch('20261005'),
        throwsA(anything),
      );
      expect(count, 0);
      await expectLater(
        KisCostReader(kis(adapter)).fetch('20261005'),
        throwsA(anything),
      );
    },
  );
  test(
    'Kiwoom read-only POST follows all pages and strips account output',
    () async {
      var count = 0;
      final client = kiwoom(
        _Adapter((o) {
          count++;
          expect(o.method, 'POST');
          expect(o.headers['api-id'], 'ust21100');
          expect(o.path, '/api/us/acnt');
          expect(o.data['tp'], '3');
          expect(o.data['stex_tp'], 'NA');
          if (count == 2) expect(o.headers['next-key'], 'K');
          return response(
            {
              'return_code': 0,
              'acnt_print': 'PRIVATE-DO-NOT-PERSIST',
              'result_list': count == 1 ? [kiwoomCostFixture()] : [],
            },
            headers: {
              'cont-yn': [count == 1 ? 'Y' : 'N'],
              'next-key': ['K'],
            },
          );
        }),
      );
      final result = await KiwoomCostReader(client).fetch('20261005');
      expect(count, 2);
      expect(
        jsonEncode(result.map((r) => r.toJson()).toList()),
        isNot(contains('PRIVATE')),
      );
    },
  );
  test('wrong trading date does not silently match settlement date', () async {
    final client = kiwoom(
      _Adapter(
        (o) => response(
          {
            'return_code': 0,
            'result_list': [kiwoomCostFixture()..['deal_dt'] = '20261006'],
          },
          headers: {
            'cont-yn': ['N'],
          },
        ),
      ),
    );
    await expectLater(
      KiwoomCostReader(client).fetch('20261005'),
      throwsA(anything),
    );
  });
  test(
    'terminal readers use official read-only routes and reject unknown status',
    () async {
      final k = KisCostReader(
        kis(
          _Adapter((o) {
            expect(o.method, 'GET');
            expect(o.headers['tr_id'], 'TTTS3035R');
            return response({
              'rt_cd': '0',
              'output': [
                {
                  'pdno': 'SOXL',
                  'ft_ccld_qty': '0',
                  'ft_ord_qty': '10',
                  'prcs_stat_name': '미체결',
                },
              ],
            });
          }),
        ),
      );
      expect(await k.fetchOutcomes('20261005'), isEmpty);
      final w = KiwoomCostReader(
        kiwoom(
          _Adapter((o) {
            expect(o.headers['api-id'], 'ust21180');
            expect(o.path.endsWith('/api/us/acnt'), isTrue);
            return response({
              'return_code': 0,
              'result_list': [
                {
                  'stk_cd': 'SOXL',
                  'cntr_qty': '0',
                  'ord_qty': '10',
                  'cncl_qty': '10',
                  'ord_remnq': '0',
                  'mdfy_qty': '0',
                  'crnc_code': 'USD',
                  'stex_nm': 'NA',
                  'ord_dt': '20261005',
                  'ord_no': 'fixture',
                  'slby_tp_nm': '2',
                  'ord_uv': '40',
                },
              ],
            });
          }),
        ),
      );
      expect((await w.fetchOutcomes('20261005')).single.status, 'cancelled');
    },
  );
}
