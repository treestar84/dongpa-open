import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'kis_reservation_test.dart' show row;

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

ResponseBody response(Map<String, dynamic> j, {String cont = ''}) =>
    ResponseBody.fromString(
      jsonEncode(j),
      200,
      headers: {
        'content-type': ['application/json'],
        'tr_cont': [cont],
      },
    );
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  KisRepository repo(
    Future<ResponseBody> Function(RequestOptions) handler, {
    bool mock = false,
  }) => KisRepository(
    client: KisClient(
      appkey: 'fixture',
      appsecret: 'fixture',
      accountNo: 'test',
      accountProductCode: '01',
      isMock: mock,
      secureStorage: const FlutterSecureStorage(),
      testHttpClientAdapter: _Adapter(handler),
      authDio: Dio()
        ..httpClientAdapter = _Adapter(
          (_) async =>
              response({'access_token': 'fixture', 'expires_in': 86400}),
        ),
    ),
  );
  test(
    'real read-only TR uses all three exchanges and every page with exact query keys',
    () async {
      final requests = <RequestOptions>[];
      final repository = repo((o) async {
        requests.add(o);
        final ex = o.queryParameters['OVRS_EXCG_CD'];
        final first = ex == 'AMEX' && o.queryParameters['CTX_AREA_NK200'] == '';
        return response({
          'rt_cd': '0',
          'ctx_area_fk200': first ? 'fk' : '',
          'ctx_area_nk200': first ? 'nk' : '',
          'output': ex == 'AMEX' ? [row(receipt: first ? '91' : '92')] : [],
        }, cont: first ? 'M' : '');
      });
      final result = await repository.getReservations(
        fromDate: '20261012',
        toDate: '20261012',
      );
      expect(result, hasLength(2));
      expect(requests, hasLength(4));
      expect(
        requests.every(
          (o) =>
              o.method == 'GET' &&
              o.path == KisEndpoints.reservationInquire &&
              o.headers['tr_id'] == 'TTTT3039R',
        ),
        true,
      );
      expect(requests.last.headers['tr_cont'], 'N');
      expect(requests.last.queryParameters['CTX_AREA_NK200'], 'nk');
      expect(requests.first.queryParameters['INQR_DVSN_CD'], '00');
      expect(requests.first.queryParameters['INQR_STRT_DT'], '20261012');
      expect(requests.first.queryParameters['ACNT_PRDT_CD'], '01');
    },
  );
  test(
    'mock, reversed dates and long period fail before any broker request',
    () async {
      var calls = 0;
      Future<ResponseBody> handler(RequestOptions o) async {
        calls++;
        return response({});
      }

      await expectLater(
        repo(
          handler,
          mock: true,
        ).getReservations(fromDate: '20261012', toDate: '20261012'),
        throwsA(isA<BusinessError>()),
      );
      for (final range in [
        ('20261012', '20261011'),
        ('20260101', '20261012'),
      ]) {
        await expectLater(
          repo(handler).getReservations(fromDate: range.$1, toDate: range.$2),
          throwsA(isA<BusinessError>()),
        );
      }
      expect(calls, 0);
    },
  );
  test(
    'missing success code, malformed page or out-of-exchange row cannot be empty success',
    () async {
      for (final body in <Map<String, dynamic>>[
        {'output': []},
        {'rt_cd': '0', 'output': 'bad'},
        {
          'rt_cd': '0',
          'output': [row()],
        },
      ]) {
        await expectLater(
          repo(
            (_) async => response(body),
          ).getReservations(fromDate: '20261012', toDate: '20261012'),
          throwsA(isA<ParseError>()),
        );
      }
    },
  );
}
