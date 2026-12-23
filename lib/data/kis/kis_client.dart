import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/error.dart';
import '../broker/broker_dispatch.dart';
import '../broker/broker_http_error.dart';
import '../broker/outbound_rate_limiter.dart';
import '../../core/logger.dart';
import 'kis_auth.dart';
import 'kis_endpoints.dart';
import 'kis_error_mapper.dart';

const _networkRetryDelay = Duration(milliseconds: 350);
const _authRetryKey = 'kis.authRetried';

class KisClient {
  KisClient({
    required String appkey,
    required String appsecret,
    required String accountNo,
    required String accountProductCode,
    required bool isMock,
    required FlutterSecureStorage? secureStorage,
    HttpClientAdapter? testHttpClientAdapter,
    Dio? authDio,
    Duration? rateLimitInterval,
  }) : _accountNo = accountNo,
       _accountProductCode = accountProductCode,
       _isMock = isMock {
    final baseUrl = isMock ? KisBaseUrl.mock : KisBaseUrl.real;
    final limiter = rateLimitInterval != null || testHttpClientAdapter != null
        ? OutboundRateLimiter(minInterval: rateLimitInterval ?? Duration.zero)
        : isMock
        ? OutboundRateLimiter.kisMock
        : OutboundRateLimiter.kisLive;
    _auth = KisAuth(
      baseUrl: baseUrl,
      appkey: appkey,
      appsecret: appsecret,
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
        headers: {
          'Content-Type': 'application/json; charset=UTF-8',
          'Accept': 'text/plain',
          'charset': 'UTF-8',
          'appkey': appkey,
          'appsecret': appsecret,
          'custtype': 'P',
        },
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
  final String _accountProductCode;
  final bool _isMock;
  late final KisAuth _auth;
  late final Dio _dio;

  bool get isMock => _isMock;
  String get accountNo => _accountNo;
  String get accountProductCode => _accountProductCode;

  String trId(String mock, String real) => _isMock ? mock : real;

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
    required String trId,
    required Map<String, String> params,
  }) async {
    try {
      final resp = await _withNetworkRetry(
        () => _dio.get<Map<String, dynamic>>(
          path,
          queryParameters: params,
          options: Options(headers: {'tr_id': trId, 'tr_cont': ''}),
        ),
      );
      return _unwrap(resp.data!);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  /// 주문 제출/취소 등 변이 요청. 서버 상태를 바꿀 수 있으므로 자동 재시도하지 않는다.
  Future<Map<String, dynamic>> post(
    String path, {
    required String trId,
    required Map<String, dynamic> body,
  }) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        path,
        data: body,
        options: Options(
          extra: {'beforeDispatch': BrokerDispatch.currentCheck},
          headers: {'tr_id': trId, 'tr_cont': ''},
        ),
      );
      final result = resp.data;
      final code = result?['rt_cd'];
      if (result == null ||
          code is! String ||
          !RegExp(r'^\d+$').hasMatch(code)) {
        throw const KisOrderResultUnknownError();
      }
      return _unwrap(result);
    } on DioException catch (e) {
      if (isKisOrderResultUnknownError(e)) {
        throw const KisOrderResultUnknownError();
      }
      throw _mapDioError(e);
    }
  }

  /// GET 요청 + 페이지네이션 자동 처리 (tr_cont 루프)
  Future<List<Map<String, dynamic>>> getAll(
    String path, {
    required String trId,
    required Map<String, String> baseParams,
    required String arrayKey,
    int maxPages = 100,
    bool requiresContext = true,
  }) async {
    final paged = await getPaged(
      path,
      trId: trId,
      baseParams: baseParams,
      arrayKey: arrayKey,
      maxPages: maxPages,
      requiresContext: requiresContext,
    );
    return paged.rows;
  }

  /// GET 페이지네이션 결과의 원문 body와 배열 row를 함께 반환한다.
  ///
  /// KIS 연속조회 여부는 응답 body가 아니라 `tr_cont` 응답 헤더에 실린다.
  /// body의 `rt_cd`도 반드시 확인해야 API 오류를 빈 목록으로 숨기지 않는다.
  Future<KisPagedResponse> getPaged(
    String path, {
    required String trId,
    required Map<String, String> baseParams,
    required String arrayKey,
    int maxPages = 100,
    bool requiresContext = true,
    int contextSize = 200,
  }) async {
    if (maxPages < 1) throw ArgumentError.value(maxPages, 'maxPages');
    if (contextSize != 100 && contextSize != 200) {
      throw ArgumentError.value(contextSize, 'contextSize');
    }
    final fk = 'CTX_AREA_FK$contextSize', nk = 'CTX_AREA_NK$contextSize';
    final seen = <String>{};
    final all = <Map<String, dynamic>>[];
    final bodies = <Map<String, dynamic>>[];
    var ctxFk = baseParams[fk] ?? '';
    var ctxNk = baseParams[nk] ?? '';
    var trCont = '';

    for (var page = 0; page < maxPages; page++) {
      final params = {...baseParams};
      if (requiresContext || baseParams.containsKey(fk)) {
        params[fk] = ctxFk;
      }
      if (requiresContext || baseParams.containsKey(nk)) {
        params[nk] = ctxNk;
      }
      try {
        final resp = await _withNetworkRetry(
          () => _dio.get<Map<String, dynamic>>(
            path,
            queryParameters: params,
            options: Options(headers: {'tr_id': trId, 'tr_cont': trCont}),
          ),
        );
        final data = resp.data;
        if (data == null || data['rt_cd'] is! String) {
          throw const ParseError('KIS 연속조회 성공 코드를 확인할 수 없습니다.');
        }
        final body = _unwrap(data);
        bodies.add(body);
        final rows = body[arrayKey];
        if (rows is List) {
          if (rows.any((row) => row is! Map<String, dynamic>)) {
            throw const ParseError('KIS 조회 목록 형식이 잘못되었습니다.');
          }
          all.addAll(rows.cast<Map<String, dynamic>>());
        } else if (rows is Map<String, dynamic>) {
          all.add(rows);
        } else {
          throw const ParseError('KIS 조회 목록이 누락되었습니다.');
        }

        final cont = resp.headers.value('tr_cont') ?? '';
        if (cont != 'M' && cont != 'F') {
          return KisPagedResponse(rows: all, bodies: bodies);
        }
        trCont = 'N';
        ctxFk = _stringField(body, fk.toLowerCase(), fk);
        ctxNk = _stringField(body, nk.toLowerCase(), nk);
        if (requiresContext && ctxFk.trim().isEmpty && ctxNk.trim().isEmpty) {
          throw const ParseError('KIS 연속조회 키가 누락되었습니다.');
        }
        if (requiresContext && !seen.add('$ctxFk:$ctxNk')) {
          throw const ParseError('KIS 연속조회 키가 반복됩니다.');
        }
        await Future.delayed(const Duration(milliseconds: 200));
      } on DioException catch (e) {
        throw _mapDioError(e);
      }
    }
    throw const ParseError('KIS 전체 페이지를 확인하지 못했습니다. 조회 범위를 줄여 다시 확인하세요.');
  }

  String _stringField(Map<String, dynamic> body, String key, String altKey) {
    return (body[key] as String?) ?? (body[altKey] as String?) ?? '';
  }

  Map<String, dynamic> _unwrap(Map<String, dynamic> body) {
    final rtCd = body['rt_cd'] as String?;
    if (rtCd != null && rtCd != '0') {
      throw KisApiError(
        body['msg1'] as String? ?? '알 수 없는 오류',
        code: body['msg_cd'] as String?,
        rtCd: rtCd,
      );
    }
    return body;
  }

  AppError _mapDioError(DioException e) {
    return mapKisDioError(e);
  }

  Future<Response<T>> _withNetworkRetry<T>(
    Future<Response<T>> Function() request,
  ) async {
    try {
      return await request();
    } on DioException catch (e) {
      if (!isRetryableKisNetworkError(e)) rethrow;
      await Future.delayed(_networkRetryDelay);
      return request();
    }
  }
}

bool isKisOrderResultUnknownError(DioException e) =>
    isBrokerMutationUncertain(e, codeField: 'rt_cd');

bool isRetryableKisNetworkError(DioException e) {
  final nested = e.error;
  if (nested is AppError) return false;
  if (nested is DioException) return isRetryableKisNetworkError(nested);
  if (isKisFailedHostLookupError(e)) return false;
  return switch (e.type) {
    DioExceptionType.connectionError ||
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => true,
    _ => false,
  };
}

/// 401 인터셉터가 토큰 갱신 후 원요청을 자동 재전송해도 되는지 여부.
/// POST는 중복 주문 위험이 있어 재전송하지 않는다.
bool shouldResendKisRequestAfter401(RequestOptions options) {
  return options.method.toUpperCase() == 'GET' &&
      options.extra[_authRetryKey] != true;
}

class KisPagedResponse {
  const KisPagedResponse({required this.rows, required this.bodies});

  final List<Map<String, dynamic>> rows;
  final List<Map<String, dynamic>> bodies;
}

class _AuthInterceptor extends Interceptor {
  _AuthInterceptor(this._auth, this._dio, this._limiter);

  final OutboundRateLimiter _limiter;

  final KisAuth _auth;
  final Dio _dio;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      await _limiter.acquire(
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
      // POST(주문 제출/취소 등 변이 요청)는 자동 재전송하지 않는다. 원요청이 이미
      // 서버에 도달했을 수 있어 무조건 재전송하면 중복 주문 위험이 있다.
      if (shouldResendKisRequestAfter401(err.requestOptions)) {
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
    appLogger.d('KIS → ${options.method} ${options.path}');
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    appLogger.d('KIS ← ${response.statusCode} ${response.requestOptions.path}');
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final message =
        'KIS ✕ ${err.requestOptions.path}: ${mapKisDioError(err).runtimeType} · HTTP ${err.response?.statusCode}';
    if (isKisFailedHostLookupError(err)) {
      appLogger.w(message);
    } else {
      appLogger.e(message);
    }
    handler.next(err);
  }
}
