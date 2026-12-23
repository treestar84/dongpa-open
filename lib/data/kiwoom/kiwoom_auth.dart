import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/error.dart';
import 'kiwoom_endpoints.dart';
import 'kiwoom_error_mapper.dart';

const _refreshBufferMinutes = 10;
const _fallbackExpirySeconds = 21600; // expires_dt 파싱 실패 시 6시간 가정

class KiwoomAuth {
  KiwoomAuth({
    required this.baseUrl,
    required this.appkey,
    required this.secretkey,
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
  final String secretkey;
  final FlutterSecureStorage? _secureStorage;
  // 테스트에서 네트워크 호출 없이 검증할 수 있도록 주입 가능하게 뒀다.
  final Dio _dio;

  String? _cachedToken;
  DateTime? _expiresAt;
  Future<String>? _pending;
  bool _allowStoredToken = true;

  String get _tokenKey {
    final digest = sha1.convert(utf8.encode('$baseUrl:$appkey'));
    return 'kiwoom_token_v1_${digest.toString().substring(0, 16)}';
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
        KiwoomEndpoints.tokenIssue,
        data: {
          'grant_type': 'client_credentials',
          'appkey': appkey,
          'secretkey': secretkey,
        },
      );

      final data = resp.data!;
      final token = data['token'] as String? ?? data['access_token'] as String?;
      if (token == null || token.isEmpty) {
        final err = KiwoomAuthError('토큰 발급 응답에 token 필드가 없습니다');

        throw err;
      }
      final expiresAt = _parseExpiresDt(data);

      await _secureStorage?.write(key: _tokenKey, value: token);
      await _secureStorage?.write(
        key: _tokenExpiryKey,
        value: expiresAt.toIso8601String(),
      );

      _cachedToken = token;
      _expiresAt = expiresAt;
      return token;
    } on DioException catch (e) {
      final mapped = mapKiwoomDioError(e);
      final err = switch (mapped) {
        NetworkError() => mapped,
        KiwoomAuthError() => mapped,
        _ => KiwoomAuthError('토큰 발급 실패: ${mapped.message}'),
      };

      throw err;
    } on KiwoomAuthError {
      rethrow;
    } catch (_) {
      throw const KiwoomAuthError('토큰 응답 또는 보안 저장소를 확인하세요.');
    }
  }

  /// expires_dt 필드 형식은 [미검증]. 'yyyyMMddHHmmss'(14자리, KIS
  /// access_token_token_expired 관례) 및 ISO8601을 모두 시도하고, 둘 다
  /// 실패하면 6시간 뒤로 보수적으로 가정한다.
  DateTime _parseExpiresDt(Map<String, dynamic> data) {
    final raw = (data['expires_dt'] ?? data['expires_at'])?.toString().trim();
    if (raw == null || raw.isEmpty) {
      return DateTime.now().add(
        const Duration(seconds: _fallbackExpirySeconds),
      );
    }
    if (RegExp(r'^\d{14}$').hasMatch(raw)) {
      final year = int.parse(raw.substring(0, 4));
      final month = int.parse(raw.substring(4, 6));
      final day = int.parse(raw.substring(6, 8));
      final hour = int.parse(raw.substring(8, 10));
      final minute = int.parse(raw.substring(10, 12));
      final second = int.parse(raw.substring(12, 14));
      return DateTime(year, month, day, hour, minute, second);
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
    return DateTime.now().add(const Duration(seconds: _fallbackExpirySeconds));
  }

  void invalidate({String? authorization}) {
    if (authorization != null && authorization != 'Bearer $_cachedToken') {
      return;
    }
    _allowStoredToken = false;
    _cachedToken = null;
    _expiresAt = null;
  }

  /// 토큰 폐기(au10002). [미검증] 엔드포인트/바디 필드.
  Future<void> revoke() async {
    final token = _cachedToken;
    invalidate();
    if (token == null) return;
    try {
      await _dio.post<Map<String, dynamic>>(
        KiwoomEndpoints.tokenRevoke,
        data: {'appkey': appkey, 'secretkey': secretkey, 'token': token},
      );
    } catch (_) {
      // 폐기 실패는 로컬 캐시 무효화만으로도 안전 — 서버측 세션은
      // 만료 시각이 지나면 자동 소멸한다.
    }
  }
}
