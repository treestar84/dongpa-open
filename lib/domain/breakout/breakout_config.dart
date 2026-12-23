import '../../core/date_format.dart';

/// 돌파매매(Breakout) 엔진 설정 — 순수 불변 값 객체.
///
/// 참조 시스템: **터틀 트레이딩 규칙**(Richard Dennis / William Eckhardt, 공개
/// 도메인 지식). 돈치안 채널 돌파 진입, ATR(N) 변동성 유닛 사이징, 2N 손절,
/// 반대 채널 청산, 0.5N 간격 피라미딩 및 자본×리스크/변동성 사이징.
///
/// `DongpaConfig`와 동일한
/// 관례(불변 + copyWith + toJson/fromJson + defaultConfig)를 따라 후속 UI/스윕
/// 통합이 대칭 구조로 이뤄지도록 한다.
class BreakoutConfig {
  const BreakoutConfig({
    required this.startDate,
    required this.initialCapital,
    this.entryChannelDays = 20,
    this.exitChannelDays = 10,
    this.longEntryChannelDays = 55,
    this.longExitChannelDays = 20,
    this.useDualSystem = false,
    this.atrPeriod = 20,
    this.riskPerTradeRate = 0.01,
    this.stopLossAtrMultiple = 2.0,
    this.maxUnits = 4,
    this.pyramidSpacingAtrMultiple = 0.5,
    this.commissionRate = 0.0007,
    this.secFeeRate = 0.0,
  });

  /// 리플레이 시작일. 이 날짜 이전 봉은 워밍업(채널/ATR)용으로만 사용된다.
  final DateTime startDate;
  final double initialCapital;

  /// 시스템1 진입 채널(터틀 20일). 오늘 종가가 직전 [entryChannelDays]일 종가
  /// 최고를 초과하면 돌파.
  final int entryChannelDays;

  /// 시스템1 청산 채널(터틀 10일). 오늘 종가가 직전 [exitChannelDays]일 종가
  /// 최저 미만이면 이탈.
  final int exitChannelDays;

  /// 시스템2 진입 채널(터틀 55일). [useDualSystem]과 짝을 이루는 필드로,
  /// 시스템2 자체가 아직 `breakout_simulator.dart`에 구현되지 않아 현재는
  /// 직렬화만 되고 계산에서 읽히지 않는다(useDualSystem 미구현과 동일 사유
  /// — 후속 확장 여지로 필드만 유지).
  final int longEntryChannelDays;

  /// 시스템2 청산 채널(터틀 20일). [longEntryChannelDays]와 동일하게 현재
  /// 계산 미참조.
  final int longExitChannelDays;

  /// 터틀 이중 시스템: 직전 시스템1 신호가 수익이었으면 시스템1을 skip하고
  /// 55일 시스템2만 사용하는 필터. 단순화를 위해 기본 false(시스템1만)로 두되
  /// 필드는 유지해 후속 확장 여지를 남긴다. **현재 시스템2 신호 로직 자체가
  /// 미구현**이라 true이면 엔진이 계산을 거부한다 —
  /// [longEntryChannelDays]/[longExitChannelDays]도 같은 이유로 미참조.
  final bool useDualSystem;

  /// N(변동성) = 종가 절대변화분의 Wilder 평활 기간. 종가 시계열만 가용하므로
  /// 참 범위(고저-전일종가) 대신 |종가 - 전일종가|를 쓰는 close-only 변형이다.
  final int atrPeriod;

  /// 1회 거래 리스크 비율(자기자본 대비). 터틀 유닛 사이징의 기본 1%.
  final double riskPerTradeRate;

  /// 손절 폭 = [stopLossAtrMultiple] × N (터틀 2N).
  final double stopLossAtrMultiple;

  /// 한 포지션의 최대 유닛 수(피라미딩 상한, 터틀 4).
  final int maxUnits;

  /// 피라미딩 간격 = [pyramidSpacingAtrMultiple] × N (터틀 0.5N).
  final double pyramidSpacingAtrMultiple;

  final double commissionRate;
  final double secFeeRate;

  BreakoutConfig copyWith({
    DateTime? startDate,
    double? initialCapital,
    int? entryChannelDays,
    int? exitChannelDays,
    int? longEntryChannelDays,
    int? longExitChannelDays,
    bool? useDualSystem,
    int? atrPeriod,
    double? riskPerTradeRate,
    double? stopLossAtrMultiple,
    int? maxUnits,
    double? pyramidSpacingAtrMultiple,
    double? commissionRate,
    double? secFeeRate,
  }) => BreakoutConfig(
    startDate: startDate ?? this.startDate,
    initialCapital: initialCapital ?? this.initialCapital,
    entryChannelDays: entryChannelDays ?? this.entryChannelDays,
    exitChannelDays: exitChannelDays ?? this.exitChannelDays,
    longEntryChannelDays: longEntryChannelDays ?? this.longEntryChannelDays,
    longExitChannelDays: longExitChannelDays ?? this.longExitChannelDays,
    useDualSystem: useDualSystem ?? this.useDualSystem,
    atrPeriod: atrPeriod ?? this.atrPeriod,
    riskPerTradeRate: riskPerTradeRate ?? this.riskPerTradeRate,
    stopLossAtrMultiple: stopLossAtrMultiple ?? this.stopLossAtrMultiple,
    maxUnits: maxUnits ?? this.maxUnits,
    pyramidSpacingAtrMultiple:
        pyramidSpacingAtrMultiple ?? this.pyramidSpacingAtrMultiple,
    commissionRate: commissionRate ?? this.commissionRate,
    secFeeRate: secFeeRate ?? this.secFeeRate,
  );

  /// 동파와 동일한 공개 예제용 시작 조건.
  static BreakoutConfig get defaultConfig => BreakoutConfig(
    startDate: DateTime(2026, 1, 2),
    initialCapital: 10000.0,
    commissionRate: 0.0007,
  );

  Map<String, dynamic> toJson() => {
    'start_date': dateDash(startDate),
    'initial_capital': initialCapital,
    'entry_channel_days': entryChannelDays,
    'exit_channel_days': exitChannelDays,
    'long_entry_channel_days': longEntryChannelDays,
    'long_exit_channel_days': longExitChannelDays,
    'use_dual_system': useDualSystem,
    'atr_period': atrPeriod,
    'risk_per_trade_rate': riskPerTradeRate,
    'stop_loss_atr_multiple': stopLossAtrMultiple,
    'max_units': maxUnits,
    'pyramid_spacing_atr_multiple': pyramidSpacingAtrMultiple,
    'commission_rate': commissionRate,
    'sec_fee_rate': secFeeRate,
  };

  factory BreakoutConfig.fromJson(Map<String, dynamic> j) => BreakoutConfig(
    startDate: _parseDate(j['start_date'] as String? ?? '2026-01-02'),
    initialCapital: (j['initial_capital'] as num?)?.toDouble() ?? 10000.0,
    entryChannelDays: (j['entry_channel_days'] as num?)?.toInt() ?? 20,
    exitChannelDays: (j['exit_channel_days'] as num?)?.toInt() ?? 10,
    longEntryChannelDays: (j['long_entry_channel_days'] as num?)?.toInt() ?? 55,
    longExitChannelDays: (j['long_exit_channel_days'] as num?)?.toInt() ?? 20,
    useDualSystem: j['use_dual_system'] as bool? ?? false,
    atrPeriod: (j['atr_period'] as num?)?.toInt() ?? 20,
    riskPerTradeRate: (j['risk_per_trade_rate'] as num?)?.toDouble() ?? 0.01,
    stopLossAtrMultiple:
        (j['stop_loss_atr_multiple'] as num?)?.toDouble() ?? 2.0,
    maxUnits: (j['max_units'] as num?)?.toInt() ?? 4,
    pyramidSpacingAtrMultiple:
        (j['pyramid_spacing_atr_multiple'] as num?)?.toDouble() ?? 0.5,
    commissionRate: (j['commission_rate'] as num?)?.toDouble() ?? 0.0007,
    secFeeRate: (j['sec_fee_rate'] as num?)?.toDouble() ?? 0.0,
  );

  static DateTime _parseDate(String s) {
    final parts = s.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }
}
