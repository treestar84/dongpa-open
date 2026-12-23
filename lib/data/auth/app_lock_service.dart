import 'package:local_auth/local_auth.dart';

/// 생체인증(또는 기기 PIN 등) 게이트를 여는 공용 서비스. 주문 게이트(operations
/// 탭)와 앱 진입 잠금(설정 탭 토글)이 동일 로직을 공유한다.
class AppLockService {
  AppLockService([LocalAuthentication? localAuth])
    : _localAuth = localAuth ?? LocalAuthentication();

  final LocalAuthentication _localAuth;

  /// 기기 PIN/생체인증의 명시적인 성공만 허용한다. 미지원·취소·플랫폼 오류는
  /// 인증 성공이 아니며, 잠금 설정은 인증을 확인한 뒤에만 활성화한다.
  Future<bool> authenticate({required String reason}) async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      if (!supported) return false;
      return await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(biometricOnly: false),
      );
    } catch (_) {
      return false;
    }
  }
}
