import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_auth.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_endpoints.dart';

class _FakeSecureStorage extends Mock implements FlutterSecureStorage {}

class _FakeDio extends Mock implements Dio {}

String _farFutureExpiresDt() {
  final future = DateTime.now().add(const Duration(hours: 6));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${future.year}${two(future.month)}${two(future.day)}'
      '${two(future.hour)}${two(future.minute)}${two(future.second)}';
}

Response<Map<String, dynamic>> _tokenResponse(String token, String expiresDt) {
  return Response(
    requestOptions: RequestOptions(path: KiwoomEndpoints.tokenIssue),
    data: {'token': token, 'token_type': 'Bearer', 'expires_dt': expiresDt},
  );
}

void main() {
  late _FakeSecureStorage storage;
  late _FakeDio dio;

  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    storage = _FakeSecureStorage();
    dio = _FakeDio();
    when(
      () => storage.read(key: any(named: 'key')),
    ).thenAnswer((_) async => null);
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((_) async {});
  });

  KiwoomAuth buildAuth() => KiwoomAuth(
    baseUrl: KiwoomBaseUrl.mock,
    appkey: 'appkey',
    secretkey: 'secretkey',
    secureStorage: storage,
    dio: dio,
  );

  test('issues token via oauth2/token and caches it in memory', () async {
    when(
      () => dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer((_) async => _tokenResponse('tok-1', _farFutureExpiresDt()));

    final auth = buildAuth();
    final token = await auth.token();
    expect(token, 'tok-1');

    // memory cache 재사용 — 두 번째 호출은 네트워크를 다시 타지 않는다.
    final token2 = await auth.token();
    expect(token2, 'tok-1');
    verify(
      () => dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).called(1);
  });

  test('request body carries grant_type/appkey/secretkey per spec', () async {
    when(
      () => dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer((_) async => _tokenResponse('tok-1', _farFutureExpiresDt()));

    final auth = buildAuth();
    await auth.token();

    final captured = verify(
      () => dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: captureAny(named: 'data'),
      ),
    ).captured.single as Map<String, dynamic>;
    expect(captured, {
      'grant_type': 'client_credentials',
      'appkey': 'appkey',
      'secretkey': 'secretkey',
    });
  });

  test('expired persisted cache triggers a fresh refresh', () async {
    when(
      () => storage.read(key: any(named: 'key')),
    ).thenAnswer((invocation) async {
      final key = invocation.namedArguments[#key] as String;
      // 영속화 캐시는 ISO8601로 저장/파싱된다(오목 발급 응답의 expires_dt와는
      // 다른 형식) — DateTime.tryParse로 읽는 실제 코드 경로에 맞춘다.
      if (key.endsWith('_expiry')) {
        return DateTime.now()
            .subtract(const Duration(hours: 1))
            .toIso8601String();
      }
      return 'stale-token';
    });
    when(
      () => dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer((_) async => _tokenResponse('fresh', _farFutureExpiresDt()));

    final auth = buildAuth();
    final token = await auth.token();
    expect(token, 'fresh');
  });

  test('valid persisted cache avoids a network call', () async {
    when(
      () => storage.read(key: any(named: 'key')),
    ).thenAnswer((invocation) async {
      final key = invocation.namedArguments[#key] as String;
      if (key.endsWith('_expiry')) {
        return DateTime.now()
            .add(const Duration(hours: 6))
            .toIso8601String();
      }
      return 'persisted-token';
    });

    final auth = buildAuth();
    final token = await auth.token();
    expect(token, 'persisted-token');
    verifyNever(
      () => dio.post<Map<String, dynamic>>(
        any(),
        data: any(named: 'data'),
      ),
    );
  });

  test(
    'concurrent token() calls are serialized — only one refresh fires',
    () async {
      var callCount = 0;
      when(
        () => dio.post<Map<String, dynamic>>(
          KiwoomEndpoints.tokenIssue,
          data: any(named: 'data'),
        ),
      ).thenAnswer((_) async {
        callCount++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _tokenResponse('concurrent-tok', _farFutureExpiresDt());
      });

      final auth = buildAuth();
      final results = await Future.wait([
        auth.token(),
        auth.token(),
        auth.token(),
      ]);

      expect(results, everyElement('concurrent-tok'));
      expect(callCount, 1);
    },
  );

  test('invalidate() forces the next token() call to refresh', () async {
    var callCount = 0;
    when(
      () => dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer((_) async {
      callCount++;
      return _tokenResponse('tok-$callCount', _farFutureExpiresDt());
    });

    final auth = buildAuth();
    final first = await auth.token();
    auth.invalidate();
    final second = await auth.token();

    expect(first, 'tok-1');
    expect(second, 'tok-2');
    expect(callCount, 2);
  });

  test('auth failure maps to KiwoomAuthError', () async {
    when(
      () => dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenThrow(
      DioException(
        requestOptions: RequestOptions(path: KiwoomEndpoints.tokenIssue),
        response: Response(
          requestOptions: RequestOptions(path: KiwoomEndpoints.tokenIssue),
          statusCode: 401,
          data: {'return_msg': '인증 실패'},
        ),
        type: DioExceptionType.badResponse,
      ),
    );

    final auth = buildAuth();
    await expectLater(auth.token(), throwsA(isA<AppError>()));
  });
}
