import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/error.dart';
import 'kis_endpoints.dart';
import 'kis_error_mapper.dart';

const _refreshBufferMinutes = 10;

class KisAuth {
  KisAuth({
    required this.baseUrl,
    required this.appkey,
    required this.appsecret,
    required FlutterSecureStorage? secureStorage,
    Dio? dio,
  }) : _secureStorage = secureStorage,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: baseUrl,
               followRedirects: false,
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
             ),
           );

  final String baseUrl;
  final String appkey;
  final String appsecret;
  final FlutterSecureStorage? _secureStorage;
  // 테스트에서 네트워크 호출 없이 검증할 수 있도록 주입 가능하게 뒀다
  // (kiwoom_auth.dart와 동일 패턴).
  final Dio _dio;

  String? _cachedToken;
  DateTime? _expiresAt;
  Future<String>? _pending;
  bool _allowStoredToken = true;

  String get _tokenKey {
    final digest = sha1.convert(utf8.encode('$baseUrl:$appkey'));
    return 'kis_token_v2_${digest.toString().substring(0, 16)}';
  }

  String get _tokenExpiryKey => '${_tokenKey}_expiry';

  /// A rejected credential must not be restored from its unexpired disk cache.
  Future<String> token() async {
    final cached = _cachedToken;
    if (cached != null && _expiresAt != null && _isValid(_expiresAt!)) {
      return cached;
    }
    return _pending ??= _resolveToken().whenComplete(() => _pending = null);
  }

  Future<String> _resolveToken() async {
    if (_allowStoredToken) {
      try {
        final token = await _secureStorage?.read(key: _tokenKey);
        final expiry = DateTime.tryParse(
          await _secureStorage?.read(key: _tokenExpiryKey) ?? '',
        );
        if (_allowStoredToken &&
            token != null &&
            token.isNotEmpty &&
            expiry != null &&
            _isValid(expiry)) {
          _cachedToken = token;
          _expiresAt = expiry;
          return token;
        }
      } catch (_) {
        // Unavailable cache: request a fresh credential.
      }
    }
    return _refresh();
  }

  bool _isValid(DateTime expiresAt) {
    return DateTime.now().isBefore(
      expiresAt.subtract(const Duration(minutes: _refreshBufferMinutes)),
    );
  }

  Future<String> _refresh() async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        KisEndpoints.tokenIssue,
        data: {
          'grant_type': 'client_credentials',
          'appkey': appkey,
          'appsecret': appsecret,
        },
      );

      // KIS는 발급 한도 초과(EGW00201) 등 에러 상황에서도 HTTP 200과 함께
      // access_token 없는 에러바디를 반환할 수 있다. nullable 캐스트로
      // 가드해 명시적 예외로 전환한다 (kiwoom_auth.dart와 동일 패턴).
      final data = resp.data;
      final accessToken = data?['access_token'] as String?;
      if (accessToken == null || accessToken.isEmpty) {
        final msgCd = data?['msg_cd']?.toString();
        final msg1 = data?['msg1']?.toString();
        final detail = [?msgCd, ?msg1].join(' ');
        throw KisAuthError(
          detail.isEmpty
              ? '토큰 발급 응답에 access_token 필드가 없습니다'
              : '토큰 발급 실패: $detail',
        );
      }
      final expiresIn = data?['expires_in'] as int? ?? 21600;
      final expiresAt = DateTime.now().add(Duration(seconds: expiresIn));

      await _secureStorage?.write(key: _tokenKey, value: accessToken);
      await _secureStorage?.write(
        key: _tokenExpiryKey,
        value: expiresAt.toIso8601String(),
      );

      _cachedToken = accessToken;
      _expiresAt = expiresAt;
      return accessToken;
    } on DioException catch (e) {
      final mapped = mapKisDioError(e);
      final err = switch (mapped) {
        NetworkError() => mapped,
        KisAuthError() => mapped,
        _ => KisAuthError('토큰 발급 실패: ${mapped.message}'),
      };

      throw err;
    } catch (e) {
      final err = e is KisAuthError ? e : KisAuthError('토큰 발급 실패: $e');

      throw err;
    }
  }

  void invalidate({String? authorization}) {
    if (authorization != null && authorization != 'Bearer $_cachedToken') {
      return;
    }
    _allowStoredToken = false;
    _cachedToken = null;
    _expiresAt = null;
  }
}
