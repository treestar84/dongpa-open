import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_client.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_endpoints.dart';

class _FakeSecureStorage extends Mock implements FlutterSecureStorage {}

class _FakeDio extends Mock implements Dio {}

class _FakeAdapter extends Mock implements HttpClientAdapter {}

ResponseBody _jsonBody(
  Map<String, dynamic> data, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(data)));
  return ResponseBody.fromBytes(
    bytes,
    statusCode,
    headers: {
      'content-type': ['application/json'],
      ...?headers,
    },
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(RequestOptions(path: ''));
    registerFallbackValue(Options());
  });

  late _FakeSecureStorage storage;
  late _FakeDio authDio;
  late _FakeAdapter adapter;

  setUp(() {
    storage = _FakeSecureStorage();
    authDio = _FakeDio();
    adapter = _FakeAdapter();
    when(
      () => storage.read(key: any(named: 'key')),
    ).thenAnswer((_) async => null);
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((_) async {});
    // 클라이언트 테스트는 토큰 발급 자체를 검증 대상으로 삼지 않으므로,
    // 인증용 dio는 항상 즉시 유효한 토큰을 반환하도록 고정한다.
    when(
      () => authDio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(path: KiwoomEndpoints.tokenIssue),
        data: {
          'token': 'test-token',
          'token_type': 'Bearer',
          'expires_dt': _farFutureExpiresDt(),
        },
      ),
    );
  });

  KiwoomClient buildClient({bool isMock = true}) => KiwoomClient(
    appkey: 'appkey',
    secretkey: 'secretkey',
    accountNo: '1234567890',
    isMock: isMock,
    secureStorage: storage,
    authDio: authDio,
    testHttpClientAdapter: adapter,
  );

  test('POST 결과불명(send/receive timeout)은 재시도 없이 즉시 매핑된다', () async {
    var fetchCount = 0;
    when(() => adapter.fetch(any(), any(), any())).thenAnswer((
      invocation,
    ) async {
      fetchCount++;
      final options = invocation.positionalArguments[0] as RequestOptions;
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    });

    final client = buildClient();
    await expectLater(
      client.post(
        KiwoomEndpoints.usOrderSubmit,
        apiId: KiwoomTrIds.usBuy,
        body: {'foo': 'bar'},
      ),
      throwsA(isA<KiwoomOrderResultUnknownError>()),
    );
    expect(fetchCount, 1, reason: 'POST는 결과불명 상황에서도 재전송하지 않아야 한다');
  });

  test('POST는 재시도 가능한 네트워크 오류라도 재시도하지 않는다', () async {
    var fetchCount = 0;
    when(() => adapter.fetch(any(), any(), any())).thenAnswer((
      invocation,
    ) async {
      fetchCount++;
      final options = invocation.positionalArguments[0] as RequestOptions;
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    });

    final client = buildClient();
    await expectLater(
      client.post(
        KiwoomEndpoints.usOrderCancel,
        apiId: KiwoomTrIds.usCancel,
        body: {'foo': 'bar'},
      ),
      throwsA(isA<KiwoomOrderResultUnknownError>()),
    );
    expect(fetchCount, 1);
  });

  test('GET은 재시도 가능한 네트워크 오류를 1회 재시도한다', () async {
    var fetchCount = 0;
    when(() => adapter.fetch(any(), any(), any())).thenAnswer((
      invocation,
    ) async {
      fetchCount++;
      final options = invocation.positionalArguments[0] as RequestOptions;
      if (fetchCount == 1) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      return _jsonBody({
        'output': {'cur_prc': '123.45'},
      });
    });

    final client = buildClient();
    final result = await client.get(
      KiwoomEndpoints.usCurrentPrice,
      apiId: KiwoomTrIds.usCurrentPrice,
      params: {'stk_cd': 'AAPL'},
    );
    expect(result['output']['cur_prc'], '123.45');
    expect(fetchCount, 2);
  });

  test('cont-yn/next-key 페이지네이션이 헤더를 통해 이어진다', () async {
    final seenHeaders = <Map<String, dynamic>>[];
    when(() => adapter.fetch(any(), any(), any())).thenAnswer((
      invocation,
    ) async {
      final options = invocation.positionalArguments[0] as RequestOptions;
      seenHeaders.add(Map<String, dynamic>.from(options.headers));

      if (seenHeaders.length == 1) {
        return _jsonBody(
          {
            'output': [
              {'a': 1},
            ],
          },
          headers: {
            KiwoomPagingHeaders.contYn: ['Y'],
            KiwoomPagingHeaders.nextKey: ['nk-1'],
          },
        );
      }
      return _jsonBody(
        {
          'output': [
            {'a': 2},
          ],
        },
        headers: {
          KiwoomPagingHeaders.contYn: ['N'],
        },
      );
    });

    final client = buildClient();
    final rows = await client.getAll(
      KiwoomEndpoints.usDailyExecutions,
      apiId: KiwoomTrIds.usDailyExecutions,
      baseParams: {'stk_cd': 'AAPL'},
      arrayKey: 'output',
    );

    expect(rows, [
      {'a': 1},
      {'a': 2},
    ]);
    expect(seenHeaders.length, 2);
    // 첫 요청은 이어보기 헤더가 없다.
    expect(seenHeaders[0].containsKey(KiwoomPagingHeaders.contYn), isFalse);
    // 두 번째 요청은 첫 응답의 cont-yn/next-key를 그대로 실어 보낸다.
    expect(seenHeaders[1][KiwoomPagingHeaders.contYn], 'Y');
    expect(seenHeaders[1][KiwoomPagingHeaders.nextKey], 'nk-1');
  });

  test('401 응답 시 토큰을 무효화하지만 POST는 자동 재전송하지 않는다', () async {
    var fetchCount = 0;
    when(() => adapter.fetch(any(), any(), any())).thenAnswer((
      invocation,
    ) async {
      fetchCount++;
      final options = invocation.positionalArguments[0] as RequestOptions;
      throw DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: 401,
          data: {'return_msg': '토큰 만료'},
        ),
        type: DioExceptionType.badResponse,
      );
    });

    final client = buildClient();
    await expectLater(
      client.post(
        KiwoomEndpoints.usOrderSubmit,
        apiId: KiwoomTrIds.usBuy,
        body: {'foo': 'bar'},
      ),
      throwsA(isA<KiwoomAuthError>()),
    );
    expect(fetchCount, 1, reason: 'POST는 401 이후에도 재전송하면 안 된다');
  });

  test(
    '읽기 전용 POST(query)는 401 응답 시 토큰 재발급 후 1회 자동 재시도하며 appsecret 헤더를 노출하지 않는다',
    () async {
      var fetchCount = 0;
      final seenHeaders = <Map<String, dynamic>>[];
      when(() => adapter.fetch(any(), any(), any())).thenAnswer((
        invocation,
      ) async {
        fetchCount++;
        final options = invocation.positionalArguments[0] as RequestOptions;
        seenHeaders.add(Map<String, dynamic>.from(options.headers));
        if (fetchCount == 1) {
          throw DioException(
            requestOptions: options,
            response: Response(
              requestOptions: options,
              statusCode: 401,
              data: {'return_msg': '토큰 만료'},
            ),
            type: DioExceptionType.badResponse,
          );
        }
        return _jsonBody({'return_code': 0, 'cur_prc': '45.67'});
      });

      final client = buildClient();
      final res = await client.query(
        KiwoomEndpoints.usCurrentPrice,
        apiId: KiwoomTrIds.usCurrentPrice,
        body: {'stk_cd': 'SOXL', 'stex_tp': 'NA'},
      );
      expect(res['cur_prc'], '45.67');
      expect(fetchCount, 2);
      expect(seenHeaders.first.containsKey('appsecret'), isFalse);
      expect(seenHeaders.first.containsKey('appkey'), isFalse);
    },
  );

  test('mutation ID and wrong path cannot be marked retryable by metadata', () {
    for (final method in ['POST', 'PATCH', 'DELETE', 'PUT']) {
      final opts = RequestOptions(
        path: KiwoomEndpoints.usOrderSubmit,
        method: method,
        headers: {'api-id': KiwoomTrIds.usBuy},
        extra: {kiwoomReadOnlyQueryExtraKey: true},
      );
      expect(shouldResendKiwoomRequestAfter401(opts), isFalse);
      opts.headers['api-id'] = KiwoomTrIds.usCurrentPrice;
      expect(shouldResendKiwoomRequestAfter401(opts), isFalse);
    }
  });

  test(
    'paged POST refreshes only once and preserves the second rejection',
    () async {
      var called = 0;
      when(() => adapter.fetch(any(), any(), any())).thenAnswer((call) async {
        called++;
        expect(
          (call.positionalArguments.first as RequestOptions).headers['cont-yn'],
          'N',
        );
        return _jsonBody({
          'return_code': -1,
          'return_msg': 'blocked',
        }, statusCode: called == 1 ? 401 : 429);
      });
      await expectLater(
        buildClient().queryPaged(
          KiwoomEndpoints.balanceInquire,
          apiId: KiwoomTrIds.usBalance,
          body: {},
        ),
        throwsA(isA<KiwoomApiError>()),
      );
      expect(called, 2);
    },
  );

  test('주문 변이 POST의 HTTP 400 거절은 결과불명이 아닌 KiwoomApiError로 매핑된다', () async {
    when(() => adapter.fetch(any(), any(), any())).thenAnswer((
      invocation,
    ) async {
      final options = invocation.positionalArguments[0] as RequestOptions;
      throw DioException.badResponse(
        requestOptions: options,
        statusCode: 400,
        response: Response(
          requestOptions: options,
          statusCode: 400,
          data: {'return_code': -101, 'return_msg': '주문가능금액 부족'},
        ),
      );
    });

    final client = buildClient();
    await expectLater(
      client.post(
        KiwoomEndpoints.usOrderSubmit,
        apiId: KiwoomTrIds.usBuy,
        body: {'stk_cd': 'SOXL'},
      ),
      throwsA(
        isA<KiwoomApiError>().having((e) => e.message, 'message', '주문가능금액 부족'),
      ),
    );
  });
}

String _farFutureExpiresDt() {
  final future = DateTime.now().add(const Duration(hours: 6));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${future.year}${two(future.month)}${two(future.day)}'
      '${two(future.hour)}${two(future.minute)}${two(future.second)}';
}
