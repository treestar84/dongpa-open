import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/error.dart';
import '../broker/broker_dispatch.dart';
import '../broker/broker_http_error.dart';
import '../broker/outbound_rate_limiter.dart';
import '../../core/logger.dart';
import 'kiwoom_auth.dart';
import 'kiwoom_endpoints.dart';
import 'kiwoom_error_mapper.dart';

const _networkRetryDelay = Duration(milliseconds: 350);
const _authRetryKey = 'kiwoom.authRetried';
const kiwoomReadOnlyQueryExtraKey = 'kiwoom.readOnlyQuery';

const _readOnlyPaths = {
  KiwoomTrIds.usBalance: KiwoomEndpoints.balanceInquire,
  KiwoomTrIds.usDeposit: KiwoomEndpoints.depositInquire,
  KiwoomTrIds.usPendingOrders: KiwoomEndpoints.pendingOrderInquire,
  KiwoomTrIds.usFilledOrders: KiwoomEndpoints.filledOrderInquire,
  KiwoomTrIds.usTransactions: KiwoomEndpoints.filledOrderInquire,
  KiwoomTrIds.usCurrentPrice: KiwoomEndpoints.usCurrentPrice,
  KiwoomTrIds.usDailyChart: KiwoomEndpoints.usDailyChart,
  KiwoomTrIds.usFxRate: KiwoomEndpoints.usFxRate,
  KiwoomTrIds.usOrderableQty: KiwoomEndpoints.usOrderableQty,
};

class KiwoomClient {
  KiwoomClient({
    required String appkey,
    required String secretkey,
    required String accountNo,
    required bool isMock,
    required FlutterSecureStorage? secureStorage,
    // 테스트 전용 훅: 실제 네트워크 없이 응답을 프로그래밍하기 위해 dio의
    // HttpClientAdapter를 교체할 수 있게 한다. 운영 코드 경로(인터셉터 포함)는
    // 그대로 유지된다.
    HttpClientAdapter? testHttpClientAdapter,
    Dio? authDio,
    Duration? rateLimitInterval,
  }) : _accountNo = accountNo,
       _isMock = isMock {
    final baseUrl = isMock ? KiwoomBaseUrl.mock : KiwoomBaseUrl.real;
    final limiter = rateLimitInterval != null || testHttpClientAdapter != null
        ? OutboundRateLimiter(minInterval: rateLimitInterval ?? Duration.zero)
        : isMock
        ? OutboundRateLimiter.kiwoomMock
        : OutboundRateLimiter.kiwoomLive;
    _auth = KiwoomAuth(
      baseUrl: baseUrl,
      appkey: appkey,
      secretkey: secretkey,
      secureStorage: secureStorage,
      dio: authDio,
    );
    _dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        followRedirects: false,
        connectTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 20),
        headers: {'Content-Type': 'application/json;charset=UTF-8'},
      ),
    );
    if (testHttpClientAdapter != null) {
      _dio.httpClientAdapter = testHttpClientAdapter;
    }
    _dio.interceptors.addAll([
      _AuthInterceptor(_auth, _dio, limiter),
      _LogInterceptor(),
    ]);
  }

  final String _accountNo;
  final bool _isMock;
  late final KiwoomAuth _auth;
  late final Dio _dio;

  bool get isMock => _isMock;
  String get accountNo => _accountNo;

  /// 토큰 발급이 성공하면 연결 정상으로 판단
  Future<void> testAuth() async {
    try {
      await _auth.token();
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Map<String, dynamic>> get(
    String path, {
    required String apiId,
    required Map<String, dynamic> params,
  }) async {
    try {
      final resp = await _withNetworkRetry(
        () => _dio.get<Map<String, dynamic>>(
          path,
          queryParameters: params,
          options: Options(headers: {'api-id': apiId}),
        ),
      );
      return unwrapKiwoomBody(resp.data!);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  /// 주문 제출/정정/취소 등 변이 요청. 서버 상태를 바꿀 수 있으므로 자동
  /// 재시도하지 않는다.
  Future<Map<String, dynamic>> post(
    String path, {
    required String apiId,
    required Map<String, dynamic> body,
  }) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        path,
        data: body,
        options: Options(
          extra: {'beforeDispatch': BrokerDispatch.currentCheck},
          headers: {'api-id': apiId},
        ),
      );
      final result = resp.data;
      final code = result?['return_code'];
      if (result == null ||
          code == null ||
          !RegExp(r'^-?\d+$').hasMatch(code.toString())) {
        throw const KiwoomOrderResultUnknownError();
      }
      return unwrapKiwoomBody(result);
    } on DioException catch (e) {
      if (isKiwoomOrderResultUnknownError(e)) {
        throw const KiwoomOrderResultUnknownError();
      }
      throw _mapDioError(e);
    }
  }

  /// Read-only POST. Only explicitly allowlisted query TRs may be retried.
  Future<Map<String, dynamic>> query(
    String path, {
    required String apiId,
    required Map<String, dynamic> body,
  }) async {
    _requireReadOnly(path, apiId);
    try {
      final response = await _withNetworkRetry(
        () => _dio.post<Map<String, dynamic>>(
          path,
          data: body,
          options: Options(
            extra: {kiwoomReadOnlyQueryExtraKey: true},
            headers: {'api-id': apiId},
          ),
        ),
      );
      return unwrapKiwoomBody(response.data!);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  void _requireReadOnly(String path, String apiId) {
    if (_readOnlyPaths[apiId] != path) {
      throw const BusinessError('허용되지 않은 조회 API입니다. 주문은 조회 경로로 보낼 수 없습니다.');
    }
  }

  /// All pages or an error: an incomplete account response is never success.
  Future<KiwoomPagedResponse> queryPaged(
    String path, {
    required String apiId,
    required Map<String, dynamic> body,
    String arrayKey = 'result_list',
    int maxPages = 100,
  }) async {
    _requireReadOnly(path, apiId);
    if (maxPages < 1) throw ArgumentError.value(maxPages, 'maxPages');
    final all = <Map<String, dynamic>>[];
    final bodies = <Map<String, dynamic>>[];
    final seen = <String>{};
    var nextKey = '';
    for (var page = 0; page < maxPages; page++) {
      try {
        final response = await _withNetworkRetry(
          () => _dio.post<Map<String, dynamic>>(
            path,
            data: body,
            options: Options(
              extra: {kiwoomReadOnlyQueryExtraKey: true},
              headers: {
                'api-id': apiId,
                'cont-yn': page == 0 ? 'N' : 'Y',
                'next-key': nextKey,
              },
            ),
          ),
        );
        final data = unwrapKiwoomBody(response.data!);
        final rows = data[arrayKey];
        if (rows is! List || rows.any((row) => row is! Map<String, dynamic>)) {
          throw const ParseError('키움 조회 목록 형식이 잘못되었습니다.');
        }
        all.addAll(rows.cast<Map<String, dynamic>>());
        bodies.add(data);
        final cont = response.headers.value('cont-yn')?.toUpperCase() ?? 'N';
        if (cont != 'Y') {
          if (cont != 'N' && cont.isNotEmpty) {
            throw const ParseError('키움 연속조회 상태가 잘못되었습니다.');
          }
          return KiwoomPagedResponse(rows: all, bodies: bodies);
        }
        nextKey = response.headers.value('next-key')?.trim() ?? '';
        if (nextKey.isEmpty || !seen.add(nextKey)) {
          throw const ParseError('키움 연속조회 키가 누락되거나 반복됩니다.');
        }
        if (page + 1 < maxPages) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      } on DioException catch (e) {
        throw _mapDioError(e);
      }
    }
    throw const ParseError('키움 전체 페이지를 확인하지 못했습니다. 조회 범위를 줄여 다시 확인하세요.');
  }

  /// GET 요청 + 페이지네이션 자동 처리(cont-yn/next-key 루프).
  Future<List<Map<String, dynamic>>> getAll(
    String path, {
    required String apiId,
    required Map<String, dynamic> baseParams,
    required String arrayKey,
    int maxPages = 10,
  }) async {
    final paged = await getPaged(
      path,
      apiId: apiId,
      baseParams: baseParams,
      arrayKey: arrayKey,
      maxPages: maxPages,
    );
    return paged.rows;
  }

  /// cont-yn/next-key 기반 GET 페이지네이션. 응답 헤더 cont-yn이 'Y'이면
  /// next-key를 다음 요청 헤더에 실어 반복 조회한다.
  Future<KiwoomPagedResponse> getPaged(
    String path, {
    required String apiId,
    required Map<String, dynamic> baseParams,
    required String arrayKey,
    int maxPages = 10,
  }) async {
    final all = <Map<String, dynamic>>[];
    final bodies = <Map<String, dynamic>>[];
    var nextKey = '';
    var contYn = 'N';

    for (var page = 0; page < maxPages; page++) {
      try {
        final headers = <String, String>{'api-id': apiId};
        if (page > 0) {
          headers[KiwoomPagingHeaders.contYn] = contYn;
          headers[KiwoomPagingHeaders.nextKey] = nextKey;
        }
        final resp = await _withNetworkRetry(
          () => _dio.get<Map<String, dynamic>>(
            path,
            queryParameters: baseParams,
            options: Options(headers: headers),
          ),
        );
        final body = unwrapKiwoomBody(resp.data!);
        bodies.add(body);
        final rows = body[arrayKey];
        if (rows is List) {
          all.addAll(rows.whereType<Map<String, dynamic>>());
        } else if (rows is Map<String, dynamic>) {
          all.add(rows);
        }

        final respContYn =
            resp.headers.value(KiwoomPagingHeaders.contYn) ?? 'N';
        if (respContYn.toUpperCase() != 'Y') break;
        contYn = respContYn;
        nextKey = resp.headers.value(KiwoomPagingHeaders.nextKey) ?? '';
        if (nextKey.trim().isEmpty) break;
        await Future.delayed(const Duration(milliseconds: 200));
      } on DioException catch (e) {
        throw _mapDioError(e);
      }
    }
    return KiwoomPagedResponse(rows: all, bodies: bodies);
  }

  AppError _mapDioError(DioException e) {
    return mapKiwoomDioError(e);
  }

  Future<Response<T>> _withNetworkRetry<T>(
    Future<Response<T>> Function() request,
  ) async {
    try {
      return await request();
    } on DioException catch (e) {
      if (!isRetryableKiwoomNetworkError(e)) rethrow;
      await Future.delayed(_networkRetryDelay);
      return request();
    }
  }
}

bool isKiwoomOrderResultUnknownError(DioException e) =>
    isBrokerMutationUncertain(e, codeField: 'return_code');

bool isRetryableKiwoomNetworkError(DioException e) {
  final nested = e.error;
  if (nested is AppError) return false;
  if (nested is DioException) return isRetryableKiwoomNetworkError(nested);
  if (isKiwoomFailedHostLookupError(e)) return false;
  return switch (e.type) {
    DioExceptionType.connectionError ||
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => true,
    _ => false,
  };
}

/// 401 인터셉터가 토큰 갱신 후 원요청을 자동 재전송해도 되는지 여부.
/// 주문 변이 POST는 중복 주문 위험이 있어 절대 재전송하지 않으며,
/// GET 및 화이트리스트 검증을 통과한 읽기 전용 조회 POST만 1회 재전송한다.
bool shouldResendKiwoomRequestAfter401(RequestOptions options) {
  final isReadOnly =
      options.method.toUpperCase() == 'GET' ||
      (options.method.toUpperCase() == 'POST' &&
          options.extra[kiwoomReadOnlyQueryExtraKey] == true &&
          _readOnlyPaths[options.headers['api-id']] == options.path);
  return isReadOnly && options.extra[_authRetryKey] != true;
}

class KiwoomPagedResponse {
  const KiwoomPagedResponse({required this.rows, required this.bodies});

  final List<Map<String, dynamic>> rows;
  final List<Map<String, dynamic>> bodies;
}

class _AuthInterceptor extends Interceptor {
  _AuthInterceptor(this._auth, this._dio, this._limiter);

  final OutboundRateLimiter _limiter;

  final KiwoomAuth _auth;
  final Dio _dio;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      await _limiter.acquire(
        fx: options.path == KiwoomEndpoints.usFxRate,
        prepare: () async {
          final token = await _auth.token();
          options.headers['authorization'] = 'Bearer $token';
          final check =
              options.extra['beforeDispatch'] as Future<void> Function()?;
          await check?.call();
        },
      );
      handler.next(options);
    } catch (e) {
      handler.reject(
        DioException(
          requestOptions: options,
          error: options.extra.containsKey('beforeDispatch')
              ? BrokerDispatch.preflightError(e)
              : e,
        ),
      );
    }
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (err.response?.statusCode == 401) {
      _auth.invalidate(
        authorization: err.requestOptions.headers['authorization'] as String?,
      );
      // POST(주문 제출/정정/취소 등 변이 요청)는 자동 재전송하지 않는다.
      // 원요청이 이미 서버에 도달했을 수 있어 무조건 재전송하면 중복 주문
      // 위험이 있다.
      if (shouldResendKiwoomRequestAfter401(err.requestOptions)) {
        err.requestOptions.extra[_authRetryKey] = true;
        try {
          // Re-enter the request interceptor for a fresh token and pacing.
          final resp = await _dio.fetch(err.requestOptions);
          handler.resolve(resp);
          return;
        } on DioException catch (retryError) {
          handler.next(retryError);
          return;
        }
      }
    }
    handler.next(err);
  }
}

class _LogInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    appLogger.d('Kiwoom → ${options.method} ${options.path}');
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    appLogger.d(
      'Kiwoom ← ${response.statusCode} ${response.requestOptions.path}',
    );
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final message =
        'Kiwoom ✕ ${err.requestOptions.path}: ${mapKiwoomDioError(err).runtimeType} · HTTP ${err.response?.statusCode}';
    if (isKiwoomFailedHostLookupError(err)) {
      appLogger.w(message);
    } else {
      appLogger.e(message);
    }
    handler.next(err);
  }
}
