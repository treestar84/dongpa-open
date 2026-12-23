import 'protection_models.dart';
import 'protections.dart';

/// ProtectionChain 구성 파라미터. JSON 직렬화 가능(설정 화면·영속화용).
/// 기본값은 전 가드 `enabled=false` — feature-flag off 원칙(신규 기능이
/// 기존 화면/동작을 바꾸지 않는다).
class ProtectionSettings {
  const ProtectionSettings({
    required this.stoplossGuardEnabled,
    required this.stoplossGuardLookbackDays,
    required this.stoplossGuardTradeLimit,
    required this.stoplossGuardStopDurationDays,
    required this.maxDrawdownGuardEnabled,
    required this.maxDrawdownGuardLookbackDays,
    required this.maxDrawdownGuardMaxDrawdownRate,
    required this.maxDrawdownGuardStopDurationDays,
    required this.cooldownPeriodEnabled,
    required this.cooldownPeriodDays,
    required this.exposureGateEnabled,
    required this.exposureGateMaxExposureRate,
    required this.exposureGateAllowOverride,
    required this.exposureOverrideActive,
    required this.stagnationBreakerEnabled,
    required this.stagnationBreakerSameErrorLimit,
    required this.stagnationBreakerNoProgressLimit,
  });

  final bool stoplossGuardEnabled;
  final int stoplossGuardLookbackDays;
  final int stoplossGuardTradeLimit;
  final int stoplossGuardStopDurationDays;

  final bool maxDrawdownGuardEnabled;
  final int maxDrawdownGuardLookbackDays;
  final double maxDrawdownGuardMaxDrawdownRate;
  final int maxDrawdownGuardStopDurationDays;

  final bool cooldownPeriodEnabled;
  final int cooldownPeriodDays;

  final bool exposureGateEnabled;
  final double exposureGateMaxExposureRate;
  final bool exposureGateAllowOverride;

  /// 사용자가 명시적으로 켠 노출 한도 초과 허용(오버라이드) 토글. 기본 false —
  /// 켜면 ExposureGate가 한도 초과에도 사유를 남긴 채 통과시킨다(1회성 아님).
  final bool exposureOverrideActive;

  final bool stagnationBreakerEnabled;
  final int stagnationBreakerSameErrorLimit;
  final int stagnationBreakerNoProgressLimit;

  /// 전 가드 비활성 상태의 기본값(신규 기능 feature-flag off).
  static const defaults = ProtectionSettings(
    stoplossGuardEnabled: false,
    stoplossGuardLookbackDays: 20,
    stoplossGuardTradeLimit: 3,
    stoplossGuardStopDurationDays: 5,
    maxDrawdownGuardEnabled: false,
    maxDrawdownGuardLookbackDays: 60,
    maxDrawdownGuardMaxDrawdownRate: 0.20,
    maxDrawdownGuardStopDurationDays: 10,
    cooldownPeriodEnabled: false,
    cooldownPeriodDays: 2,
    exposureGateEnabled: false,
    exposureGateMaxExposureRate: 0.8,
    exposureGateAllowOverride: true,
    exposureOverrideActive: false,
    stagnationBreakerEnabled: false,
    stagnationBreakerSameErrorLimit: 3,
    stagnationBreakerNoProgressLimit: 5,
  );

  /// 가드가 하나라도 활성이면 true. false면 GuardedBrokerRepository로
  /// 감쌀 필요가 없다(기존 동작과 100% 동일 보장 — feature-flag off).
  // stagnationBreaker는 '준비 중'이라 프로덕션 체인에 포함되지 않으므로 여기서도
  // 제외한다(활성 가드 판정 기준 = buildChain이 실제로 넣는 가드).
  bool get hasAnyEnabled =>
      stoplossGuardEnabled ||
      maxDrawdownGuardEnabled ||
      cooldownPeriodEnabled ||
      exposureGateEnabled;

  ProtectionSettings copyWith({
    bool? stoplossGuardEnabled,
    int? stoplossGuardLookbackDays,
    int? stoplossGuardTradeLimit,
    int? stoplossGuardStopDurationDays,
    bool? maxDrawdownGuardEnabled,
    int? maxDrawdownGuardLookbackDays,
    double? maxDrawdownGuardMaxDrawdownRate,
    int? maxDrawdownGuardStopDurationDays,
    bool? cooldownPeriodEnabled,
    int? cooldownPeriodDays,
    bool? exposureGateEnabled,
    double? exposureGateMaxExposureRate,
    bool? exposureGateAllowOverride,
    bool? exposureOverrideActive,
    bool? stagnationBreakerEnabled,
    int? stagnationBreakerSameErrorLimit,
    int? stagnationBreakerNoProgressLimit,
  }) {
    return ProtectionSettings(
      stoplossGuardEnabled: stoplossGuardEnabled ?? this.stoplossGuardEnabled,
      stoplossGuardLookbackDays:
          stoplossGuardLookbackDays ?? this.stoplossGuardLookbackDays,
      stoplossGuardTradeLimit:
          stoplossGuardTradeLimit ?? this.stoplossGuardTradeLimit,
      stoplossGuardStopDurationDays:
          stoplossGuardStopDurationDays ?? this.stoplossGuardStopDurationDays,
      maxDrawdownGuardEnabled:
          maxDrawdownGuardEnabled ?? this.maxDrawdownGuardEnabled,
      maxDrawdownGuardLookbackDays:
          maxDrawdownGuardLookbackDays ?? this.maxDrawdownGuardLookbackDays,
      maxDrawdownGuardMaxDrawdownRate:
          maxDrawdownGuardMaxDrawdownRate ??
          this.maxDrawdownGuardMaxDrawdownRate,
      maxDrawdownGuardStopDurationDays:
          maxDrawdownGuardStopDurationDays ??
          this.maxDrawdownGuardStopDurationDays,
      cooldownPeriodEnabled:
          cooldownPeriodEnabled ?? this.cooldownPeriodEnabled,
      cooldownPeriodDays: cooldownPeriodDays ?? this.cooldownPeriodDays,
      exposureGateEnabled: exposureGateEnabled ?? this.exposureGateEnabled,
      exposureGateMaxExposureRate:
          exposureGateMaxExposureRate ?? this.exposureGateMaxExposureRate,
      exposureGateAllowOverride:
          exposureGateAllowOverride ?? this.exposureGateAllowOverride,
      exposureOverrideActive:
          exposureOverrideActive ?? this.exposureOverrideActive,
      stagnationBreakerEnabled:
          stagnationBreakerEnabled ?? this.stagnationBreakerEnabled,
      stagnationBreakerSameErrorLimit:
          stagnationBreakerSameErrorLimit ??
          this.stagnationBreakerSameErrorLimit,
      stagnationBreakerNoProgressLimit:
          stagnationBreakerNoProgressLimit ??
          this.stagnationBreakerNoProgressLimit,
    );
  }

  Map<String, dynamic> toJson() => {
    'stoplossGuardEnabled': stoplossGuardEnabled,
    'stoplossGuardLookbackDays': stoplossGuardLookbackDays,
    'stoplossGuardTradeLimit': stoplossGuardTradeLimit,
    'stoplossGuardStopDurationDays': stoplossGuardStopDurationDays,
    'maxDrawdownGuardEnabled': maxDrawdownGuardEnabled,
    'maxDrawdownGuardLookbackDays': maxDrawdownGuardLookbackDays,
    'maxDrawdownGuardMaxDrawdownRate': maxDrawdownGuardMaxDrawdownRate,
    'maxDrawdownGuardStopDurationDays': maxDrawdownGuardStopDurationDays,
    'cooldownPeriodEnabled': cooldownPeriodEnabled,
    'cooldownPeriodDays': cooldownPeriodDays,
    'exposureGateEnabled': exposureGateEnabled,
    'exposureGateMaxExposureRate': exposureGateMaxExposureRate,
    'exposureGateAllowOverride': exposureGateAllowOverride,
    'exposureOverrideActive': exposureOverrideActive,
    'stagnationBreakerEnabled': stagnationBreakerEnabled,
    'stagnationBreakerSameErrorLimit': stagnationBreakerSameErrorLimit,
    'stagnationBreakerNoProgressLimit': stagnationBreakerNoProgressLimit,
  };

  factory ProtectionSettings.fromJson(Map<String, dynamic> json) {
    final d = ProtectionSettings.defaults;
    return ProtectionSettings(
      stoplossGuardEnabled:
          json['stoplossGuardEnabled'] as bool? ?? d.stoplossGuardEnabled,
      stoplossGuardLookbackDays:
          json['stoplossGuardLookbackDays'] as int? ??
          d.stoplossGuardLookbackDays,
      stoplossGuardTradeLimit:
          json['stoplossGuardTradeLimit'] as int? ?? d.stoplossGuardTradeLimit,
      stoplossGuardStopDurationDays:
          json['stoplossGuardStopDurationDays'] as int? ??
          d.stoplossGuardStopDurationDays,
      maxDrawdownGuardEnabled:
          json['maxDrawdownGuardEnabled'] as bool? ?? d.maxDrawdownGuardEnabled,
      maxDrawdownGuardLookbackDays:
          json['maxDrawdownGuardLookbackDays'] as int? ??
          d.maxDrawdownGuardLookbackDays,
      maxDrawdownGuardMaxDrawdownRate:
          (json['maxDrawdownGuardMaxDrawdownRate'] as num?)?.toDouble() ??
          d.maxDrawdownGuardMaxDrawdownRate,
      maxDrawdownGuardStopDurationDays:
          json['maxDrawdownGuardStopDurationDays'] as int? ??
          d.maxDrawdownGuardStopDurationDays,
      cooldownPeriodEnabled:
          json['cooldownPeriodEnabled'] as bool? ?? d.cooldownPeriodEnabled,
      cooldownPeriodDays:
          json['cooldownPeriodDays'] as int? ?? d.cooldownPeriodDays,
      exposureGateEnabled:
          json['exposureGateEnabled'] as bool? ?? d.exposureGateEnabled,
      exposureGateMaxExposureRate:
          (json['exposureGateMaxExposureRate'] as num?)?.toDouble() ??
          d.exposureGateMaxExposureRate,
      exposureGateAllowOverride:
          json['exposureGateAllowOverride'] as bool? ??
          d.exposureGateAllowOverride,
      exposureOverrideActive:
          json['exposureOverrideActive'] as bool? ?? d.exposureOverrideActive,
      stagnationBreakerEnabled:
          json['stagnationBreakerEnabled'] as bool? ??
          d.stagnationBreakerEnabled,
      stagnationBreakerSameErrorLimit:
          json['stagnationBreakerSameErrorLimit'] as int? ??
          d.stagnationBreakerSameErrorLimit,
      stagnationBreakerNoProgressLimit:
          json['stagnationBreakerNoProgressLimit'] as int? ??
          d.stagnationBreakerNoProgressLimit,
    );
  }

  /// Persisted trading authority must not treat missing fields as feature OFF.
  /// The permissive parser above remains available for non-authoritative input.
  factory ProtectionSettings.fromStoredJson(Map<String, dynamic> json) {
    for (final field in defaults.toJson().entries) {
      final value = json[field.key];
      if (field.value is bool && value is! bool ||
          field.value is int && (value is! int || value <= 0) ||
          field.value is double &&
              (value is! num || !value.isFinite || value <= 0 || value > 1)) {
        throw FormatException('보호 설정이 손상되었습니다: ${field.key}');
      }
    }
    return ProtectionSettings.fromJson(json);
  }
}

/// [settings]에서 enabled인 가드만 담아 체인을 구성한다. 전부 disabled면
/// 빈 체인(항상 통과)이 만들어진다.
ProtectionChain buildChain(ProtectionSettings settings) {
  final protections = <Protection>[
    if (settings.stoplossGuardEnabled)
      StoplossGuard(
        lookbackDays: settings.stoplossGuardLookbackDays,
        tradeLimit: settings.stoplossGuardTradeLimit,
        stopDurationDays: settings.stoplossGuardStopDurationDays,
      ),
    if (settings.maxDrawdownGuardEnabled)
      MaxDrawdownGuard(
        lookbackDays: settings.maxDrawdownGuardLookbackDays,
        maxDrawdownRate: settings.maxDrawdownGuardMaxDrawdownRate,
        stopDurationDays: settings.maxDrawdownGuardStopDurationDays,
      ),
    if (settings.cooldownPeriodEnabled)
      CooldownPeriod(cooldownDays: settings.cooldownPeriodDays),
    if (settings.exposureGateEnabled)
      ExposureGate(
        maxExposureRate: settings.exposureGateMaxExposureRate,
        allowOverride: settings.exposureGateAllowOverride,
        overrideActive: settings.exposureOverrideActive,
      ),
    // StagnationBreaker는 '준비 중'(설정 UI 비노출)이라 프로덕션 체인에서
    // 제외한다 — 제출 이력에 실패/에러가 기록되지 않아 실전에서 발동할 수 없기
    // 때문(가짜 보호 제거). 제출 경로가 실패를 기록하기 시작하면 아래 분기를
    // 되살린다(로직·테스트·설정 필드는 유지):
    //   if (settings.stagnationBreakerEnabled)
    //     StagnationBreaker(
    //       sameErrorLimit: settings.stagnationBreakerSameErrorLimit,
    //       noProgressLimit: settings.stagnationBreakerNoProgressLimit,
    //     ),
  ];
  return ProtectionChain(protections);
}
