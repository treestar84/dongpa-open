import 'package:flutter/services.dart';

/// Android FLAG_SECURE(스크린샷·최근 앱 미리보기 차단) 토글 채널. iOS 등
/// 네이티브 구현이 없는 플랫폼에서는 호출이 조용히 무시된다 — 화면 가림
/// 오버레이만으로 최근 앱 스냅샷 노출은 이미 막혀 있다.
class ScreenProtectionChannel {
  const ScreenProtectionChannel();

  static const _channel = MethodChannel('com.dongpa.trade_bot/security');

  Future<void> setEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setSecureFlag', {
        'enabled': enabled,
      });
    } catch (_) {
      // iOS/미구현 플랫폼: 무시
    }
  }
}
