import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_auth.dart';
import 'package:trade_bot/data/kis/kis_endpoints.dart';

class _FakeSecureStorage extends Mock implements FlutterSecureStorage {}

class _FakeDio extends Mock implements Dio {}

Response<Map<String, dynamic>> _tokenResponse(String token, {int expiresIn = 21600}) {
  return Response(
    requestOptions: RequestOptions(path: KisEndpoints.tokenIssue),
    data: {'access_token': token, 'expires_in': expiresIn},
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

  KisAuth buildAuth() => KisAuth(
    baseUrl: KisBaseUrl.mock,
    appkey: 'appkey',
    appsecret: 'appsecret',
    secureStorage: storage,
    dio: dio,
  );

  test('issues token via oauth2/tokenP and caches it in memory', () async {
    when(
      () => dio.post<Map<String, dynamic>>(
        KisEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer((_) async => _tokenResponse('tok-1'));

    final auth = buildAuth();
    final token = await auth.token();
    expect(token, 'tok-1');

    final token2 = await auth.token();
    expect(token2, 'tok-1');
    verify(
      () => dio.post<Map<String, dynamic>>(
        KisEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).called(1);
  });

  test(
    '동시 token() 호출은 secure storage await 갭에서도 직렬화되어 발급 POST가 1회만 나간다',
    () async {
      // secure storage read를 인위적으로 지연시켜, 예전 KIS 구현이 갖고
      // 있던 "메모리 캐시 확인 이후 ~ storage await 완료 사이" 경합 창을
      // 재현한다. 이 갭에서 여러 token() 호출이 동시에 진입해도 첫 호출이
      // 즉시 completer를 세팅하므로 나머지는 그 completer를 기다려야 한다.
      when(() => storage.read(key: any(named: 'key'))).thenAnswer((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return null;
      });

      var callCount = 0;
      when(
        () => dio.post<Map<String, dynamic>>(
          KisEndpoints.tokenIssue,
          data: any(named: 'data'),
        ),
      ).thenAnswer((_) async {
        callCount++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _tokenResponse('concurrent-tok');
      });

      final auth = buildAuth();
      final results = await Future.wait([
        auth.token(),
        auth.token(),
        auth.token(),
      ]);

      expect(results, everyElement('concurrent-tok'));
      expect(callCount, 1);
      verify(
        () => dio.post<Map<String, dynamic>>(
          KisEndpoints.tokenIssue,
          data: any(named: 'data'),
        ),
      ).called(1);
    },
  );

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

  test('invalidate() forces the next token() call to refresh', () async {
    var callCount = 0;
    when(
      () => dio.post<Map<String, dynamic>>(
        KisEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer((_) async {
      callCount++;
      return _tokenResponse('tok-$callCount');
    });

    final auth = buildAuth();
    final first = await auth.token();
    auth.invalidate();
    final second = await auth.token();

    expect(first, 'tok-1');
    expect(second, 'tok-2');
    expect(callCount, 2);
  });

  test('auth failure maps to KisAuthError', () async {
    when(
      () => dio.post<Map<String, dynamic>>(
        KisEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenThrow(
      DioException(
        requestOptions: RequestOptions(path: KisEndpoints.tokenIssue),
        response: Response(
          requestOptions: RequestOptions(path: KisEndpoints.tokenIssue),
          statusCode: 401,
          data: {'msg1': '인증 실패'},
        ),
        type: DioExceptionType.badResponse,
      ),
    );

    final auth = buildAuth();
    await expectLater(auth.token(), throwsA(isA<AppError>()));
  });

  test(
    'HTTP 200 + access_token 없는 에러바디(EGW00201 등)는 명확한 예외로 마감되고 '
    '동시 대기자 전원이 같은 예외를 받는다(무한 대기 없음)',
    () async {
      when(
        () => dio.post<Map<String, dynamic>>(
          KisEndpoints.tokenIssue,
          data: any(named: 'data'),
        ),
      ).thenAnswer(
        (_) async => Response(
          requestOptions: RequestOptions(path: KisEndpoints.tokenIssue),
          statusCode: 200,
          data: {'msg_cd': 'EGW00201', 'msg1': '발급 한도를 초과하였습니다'},
        ),
      );

      final auth = buildAuth();
      // 동시 호출자 전원이 같은 예외로 완료돼야 하며, 무한 대기(타임아웃)에
      // 빠지면 안 된다.
      final results = await Future.wait([
        auth.token().then<Object?>((v) => v).catchError((Object e) => e),
        auth.token().then<Object?>((v) => v).catchError((Object e) => e),
        auth.token().then<Object?>((v) => v).catchError((Object e) => e),
      ]).timeout(const Duration(seconds: 5));

      for (final r in results) {
        expect(r, isA<KisAuthError>());
      }
    },
  );

  test('응답 바디 자체가 null이어도 예외로 마감된다', () async {
    when(
      () => dio.post<Map<String, dynamic>>(
        KisEndpoints.tokenIssue,
        data: any(named: 'data'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(path: KisEndpoints.tokenIssue),
        statusCode: 200,
        data: null,
      ),
    );

    final auth = buildAuth();
    await expectLater(
      auth.token().timeout(const Duration(seconds: 5)),
      throwsA(isA<KisAuthError>()),
    );
  });
}
