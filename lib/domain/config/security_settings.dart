class SecuritySettings {
  const SecuritySettings({
    required this.appLockEnabled,
    required this.screenProtectionEnabled,
  });

  /// 앱 시작·백그라운드 장시간 복귀 시 생체인증 요구. 기본 off.
  final bool appLockEnabled;

  /// Android FLAG_SECURE(스크린샷·최근 앱 미리보기 차단) 적용 여부. 사용자
  /// 스크린샷도 함께 막는 플래그라 토글로 노출한다. 기본 on.
  final bool screenProtectionEnabled;

  static const defaults = SecuritySettings(
    appLockEnabled: false,
    screenProtectionEnabled: true,
  );

  SecuritySettings copyWith({
    bool? appLockEnabled,
    bool? screenProtectionEnabled,
  }) => SecuritySettings(
    appLockEnabled: appLockEnabled ?? this.appLockEnabled,
    screenProtectionEnabled:
        screenProtectionEnabled ?? this.screenProtectionEnabled,
  );

  factory SecuritySettings.fromJson(Map<String, dynamic> json) {
    if (json['app_lock_enabled'] is! bool ||
        json['screen_protection_enabled'] is! bool) {
      throw const FormatException('보안 설정의 필수 항목을 확인할 수 없습니다.');
    }
    return SecuritySettings(
      appLockEnabled: json['app_lock_enabled'] as bool,
      screenProtectionEnabled: json['screen_protection_enabled'] as bool,
    );
  }

  Map<String, dynamic> toJson() => {
    'app_lock_enabled': appLockEnabled,
    'screen_protection_enabled': screenProtectionEnabled,
  };
}
