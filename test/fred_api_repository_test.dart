import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/fred/fred_api_repository.dart';

void main() {
  test('FRED network failures do not expose the API key', () async {
    const secretKey = 'SECRET_FRED_KEY_SHOULD_NOT_LEAK';
    final dio = Dio(BaseOptions(baseUrl: 'https://api.stlouisfed.org'))
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException.connectionError(
                requestOptions: options,
                reason: "Failed host lookup: 'api.stlouisfed.org'",
              ),
            );
          },
        ),
      );
    final repository = FredApiRepository(apiKey: secretKey, dio: dio);

    await expectLater(
      repository.getSeriesBatch(const ['NFCI']),
      throwsA(
        isA<FredApiException>()
            .having((error) => error.message, 'message', contains('FRED 서버'))
            .having(
              (error) => error.message,
              'message',
              isNot(contains(secretKey)),
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('api_key')),
            ),
      ),
    );
  });

  test('FRED observation requests use a bounded lookback window', () async {
    Map<String, dynamic>? queryParameters;
    final dio = Dio(BaseOptions(baseUrl: 'https://api.stlouisfed.org'))
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            queryParameters = options.queryParameters;
            handler.reject(
              DioException.connectionError(
                requestOptions: options,
                reason: "Failed host lookup: 'api.stlouisfed.org'",
              ),
            );
          },
        ),
      );
    final repository = FredApiRepository(apiKey: 'test-key', dio: dio);

    await expectLater(
      repository.getSeries('NFCI'),
      throwsA(isA<FredApiException>()),
    );

    expect(queryParameters?['observation_start'], isA<String>());
    expect(queryParameters?['sort_order'], 'asc');
  });

  test('FRED bad responses redact echoed API keys', () async {
    const secretKey = 'SECRET_FRED_KEY_IN_RESPONSE';
    final dio = Dio(BaseOptions(baseUrl: 'https://api.stlouisfed.org'))
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException.badResponse(
                requestOptions: options,
                response: Response<Map<String, dynamic>>(
                  requestOptions: options,
                  statusCode: 400,
                  data: {
                    'error_message':
                        'bad url https://x.test?api_key=$secretKey and raw $secretKey',
                  },
                ),
                statusCode: 400,
              ),
            );
          },
        ),
      );
    final repository = FredApiRepository(apiKey: secretKey, dio: dio);

    await expectLater(
      repository.getSeries('NFCI'),
      throwsA(
        isA<FredApiException>()
            .having((error) => error.message, 'message', contains('[redacted]'))
            .having(
              (error) => error.message,
              'message',
              isNot(contains(secretKey)),
            ),
      ),
    );
  });
}
