import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/broker/broker_http_error.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kis/kis_error_mapper.dart';

void main() {
  group('mapKisDioError', () {
    test('failed host lookup becomes actionable Korean network error', () {
      final error = mapKisDioError(
        DioException.connectionError(
          requestOptions: RequestOptions(
            path: '/uapi/overseas-stock/v1/trading/inquire-nccs',
            baseUrl: 'https://openapi.koreainvestment.com:9443',
          ),
          reason:
              "Failed host lookup: 'openapi.koreainvestment.com' This indicates an error which most likely cannot be solved by the library.",
        ),
      );

      expect(error, isA<NetworkError>());
      expect(error.message, contains('KIS 서버 주소(openapi.koreainvestment.com)'));
      expect(error.message, contains('Android INTERNET 권한'));
      expect(error.message, contains('DNS/Private DNS'));
      expect(
        isKisFailedHostLookupMessage(
          "Failed host lookup: 'openapi.koreainvestment.com'",
        ),
        isTrue,
      );
    });

    test('failed host lookup is not retried immediately', () {
      final error = DioException.connectionError(
        requestOptions: RequestOptions(
          path: '/uapi/overseas-stock/v1/trading/inquire-present-balance',
          baseUrl: 'https://openapi.koreainvestment.com:9443',
        ),
        reason:
            "Failed host lookup: 'openapi.koreainvestment.com' This indicates an error which most likely cannot be solved by the library.",
      );

      expect(isKisFailedHostLookupError(error), isTrue);
      expect(isRetryableKisNetworkError(error), isFalse);
    });

    test('timeouts remain retryable transport errors', () {
      final error = DioException.connectionTimeout(
        requestOptions: RequestOptions(
          path: '/uapi/overseas-stock/v1/trading/inquire-present-balance',
          baseUrl: 'https://openapi.koreainvestment.com:9443',
        ),
        timeout: const Duration(seconds: 10),
      );

      expect(isRetryableKisNetworkError(error), isTrue);
    });

    test('unauthorized invalidates auth and maps to auth error', () {
      var invalidated = false;
      final error = mapKisDioError(
        DioException.badResponse(
          requestOptions: RequestOptions(path: '/uapi/test'),
          response: Response(
            requestOptions: RequestOptions(path: '/uapi/test'),
            statusCode: 401,
          ),
          statusCode: 401,
        ),
        onUnauthorized: () => invalidated = true,
      );

      expect(invalidated, isTrue);
      expect(error, isA<KisAuthError>());
      expect(error.message, contains('인증 만료'));
    });

    test('bad response with null message uses KIS response body message', () {
      final request = RequestOptions(
        path: '/uapi/overseas-stock/v1/trading/inquire-present-balance',
        baseUrl: 'https://openapi.koreainvestment.com:9443',
      );
      final dioError = DioException.badResponse(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 500,
          data: const {
            'rt_cd': '1',
            'msg_cd': 'EGW00123',
            'msg1': '현재잔고 조회 오류',
          },
        ),
        statusCode: 500,
      );

      expect(describeKisDioError(dioError), contains('현재잔고 조회 오류'));
      expect(describeKisDioError(dioError), contains('EGW00123'));

      final error = mapKisDioError(dioError);
      expect(error, isA<NetworkError>());
      expect(error.message, contains('KIS 서버 응답 오류 (500): 현재잔고 조회 오류'));
      expect(error.message, contains('msg_cd=EGW00123'));
    });

    test('preserves nested AppError from auth interceptor', () {
      const nested = KisAuthError('토큰 발급 실패');
      final error = mapKisDioError(
        DioException(
          requestOptions: RequestOptions(path: '/uapi/test'),
          error: nested,
        ),
      );

      expect(identical(error, nested), isTrue);
    });

    test(
      'formats product unavailable connection errors with account guidance',
      () {
        const error = KisApiError('상품이 없습니다.');

        expect(isKisProductUnavailableError(error), isTrue);
        expect(formatKisConnectionError(error), contains('계좌 상품 정보를 찾지 못했습니다'));
        expect(formatKisConnectionError(error), contains('계좌번호 앞 8자리'));
        expect(formatKisConnectionError(error), contains('상품코드 뒤 2자리'));
      },
    );
  });

  group('KIS order POST safety', () {
    test(
      'POST send/receive timeouts are treated as order-result-unknown, not retryable',
      () {
        final sendTimeout = DioException.sendTimeout(
          requestOptions: RequestOptions(
            path: '/uapi/overseas-stock/v1/trading/order',
          ),
          timeout: const Duration(seconds: 10),
        );
        final receiveTimeout = DioException.receiveTimeout(
          requestOptions: RequestOptions(
            path: '/uapi/overseas-stock/v1/trading/order',
          ),
          timeout: const Duration(seconds: 20),
        );

        expect(isKisOrderResultUnknownError(sendTimeout), isTrue);
        expect(isKisOrderResultUnknownError(receiveTimeout), isTrue);
      },
    );

    test(
      'connection loss is ambiguous but a connect timeout is pre-dispatch',
      () {
        final connectionError = DioException.connectionError(
          requestOptions: RequestOptions(
            path: '/uapi/overseas-stock/v1/trading/order',
          ),
          reason: 'Connection refused',
        );
        final connectionTimeout = DioException.connectionTimeout(
          requestOptions: RequestOptions(
            path: '/uapi/overseas-stock/v1/trading/order',
          ),
          timeout: const Duration(seconds: 10),
        );

        expect(isKisOrderResultUnknownError(connectionError), isTrue);
        expect(isKisOrderResultUnknownError(connectionTimeout), isFalse);
      },
    );

    test(
      'HTTP 4xx pre-execution rejections are deterministic errors, while 5xx stays result-unknown',
      () {
        final req = RequestOptions(
          path: '/uapi/overseas-stock/v1/trading/order',
          method: 'POST',
        );
        final http400 = DioException.badResponse(
          requestOptions: req,
          statusCode: 400,
          response: Response(
            requestOptions: req,
            statusCode: 400,
            data: const {
              'rt_cd': '1',
              'msg_cd': 'APBK0656',
              'msg1': '주문가능금액이 부족합니다',
            },
          ),
        );
        final http502 = DioException.badResponse(
          requestOptions: req,
          statusCode: 502,
          response: Response(requestOptions: req, statusCode: 502),
        );

        expect(isKisOrderResultUnknownError(http400), isFalse);
        expect(isKisOrderResultUnknownError(http502), isTrue);

        final mapped400 = mapKisDioError(http400);
        expect(mapped400, isA<KisApiError>());
        expect(mapped400.message, '주문가능금액이 부족합니다');
      },
    );

    group('formatOrderSubmitFailure', () {
      test('증권사 거절은 응답 원문 대신 계좌·주문 조건 확인 경로를 표시한다', () {
        final text = formatOrderSubmitFailure(
          const KisApiError('기타 처리 오류', code: 'APBK9999', rtCd: '1'),
        );
        expect(text, contains('KIS에서 요청을 거절'));
        expect(text, isNot(contains('기타 처리 오류')));
        expect(text, isNot(contains('KisApiError')));
      });

      test('예수금/주문가능금액 부족 거부에는 증권사 확인 항목을 제시한다', () {
        final text = formatOrderSubmitFailure(
          const KisApiError('모의투자 주문가능금액이 부족합니다', code: 'APBK0656', rtCd: '1'),
        );
        expect(text, contains('주문가능금액이 부족'));
        expect(text, contains('환전'));
        expect(text, contains('예수금'));
      });

      test('자전거래/동일종목 거부에는 미체결 확인 안내를 덧붙인다', () {
        final text = formatOrderSubmitFailure(
          const KisApiError('동일종목 매수/매도 주문이 존재합니다', rtCd: '1'),
        );
        expect(text, contains('동일종목'));
        expect(text, contains('미체결 주문을 확인'));
      });

      test('주문 오류에 담긴 증권사 응답과 예외 원문은 표시하지 않는다', () {
        const marker = 'private-broker-detail';
        for (final error in [
          StateError(marker),
          Exception(marker),
          const KisApiError('주문가능금액이 부족합니다 $marker'),
          const KiwoomApiError('자전 $marker'),
          const KisOrderResultUnknownError(marker),
          const KiwoomOrderResultUnknownError(marker),
          const NetworkError(marker),
          const ParseError(marker),
          const KisAuthError(marker),
          const KiwoomAuthError(marker),
          const StorageError(marker),
        ]) {
          final text = formatOrderSubmitFailure(error);
          expect(text, isNot(contains(marker)));
          expect(text, contains('세요'));
        }
        expect(
          formatOrderSubmitFailure(const UnconfirmedOrderError()),
          contains('다시 보내지'),
        );
      });
      test('앱의 조치 안내와 HTTP 거절 사유는 유지한다', () {
        const message = '실제 주문표와 계좌 설정을 확인하세요.';
        expect(formatOrderSubmitFailure(const BusinessError(message)), message);
        for (final status in [403, 409, 429]) {
          final reason = brokerRejectionMessage('KIS', status);
          final text = formatOrderSubmitFailure(
            KisApiError('$reason private-broker-detail'),
          );
          expect(text, reason);
        }
      });
    });

    test('401 auth interceptor does not resend POST order requests', () {
      final postOptions = RequestOptions(
        path: '/uapi/overseas-stock/v1/trading/order',
        method: 'POST',
      );
      final getOptions = RequestOptions(
        path: '/uapi/overseas-stock/v1/trading/inquire-balance',
        method: 'GET',
      );

      expect(shouldResendKisRequestAfter401(postOptions), isFalse);
      expect(shouldResendKisRequestAfter401(getOptions), isTrue);
    });
  });
}
