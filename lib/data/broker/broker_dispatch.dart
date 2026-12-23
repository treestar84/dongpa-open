import 'dart:async';
import '../../core/error.dart';

/// Carry the originating approval to the HTTP adapter, including across token
/// acquisition. Concurrent submissions each retain their own checks.
class BrokerDispatch {
  static final _key = Object();

  /// The auth interceptor has not handed this mutation to the HTTP adapter yet.
  static Object preflightError(Object error) {
    if (error is BusinessError ||
        error is KisAuthError ||
        error is KiwoomAuthError) {
      return error;
    }
    return const BusinessError('주문 전 인증·계좌 검사를 완료하지 못해 증권사에 전송하지 않았습니다.');
  }

  static Future<T> checked<T>(
    Future<void> Function() check,
    Future<T> Function() send,
  ) async {
    await check();
    final parent = Zone.current[_key] as Future<void> Function()?;
    return runZoned(
      send,
      zoneValues: {
        _key: () async {
          await parent?.call();
          await check();
        },
      },
    );
  }

  static Future<void> Function()? get currentCheck =>
      Zone.current[_key] as Future<void> Function()?;
}
