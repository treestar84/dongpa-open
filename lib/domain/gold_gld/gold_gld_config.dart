/// 금 전환 루프(gold_gld) 설정 — 순수 불변 값 객체. `bond_sgov_config.dart`와
/// 동일 관례(불변 + copyWith + toJson/fromJson + defaultConfig)를 따른다.
/// GLD는 무배당이라 분배 리마인더 상태 클래스는 없다(bond_sgov/bond_ief와의
/// 차이).
class GoldGldConfig {
  const GoldGldConfig({
    this.symbol = 'GLD',
    this.cashBufferRate = 0.02,
    this.bandShares = 1,
  });

  /// 매매 대상 심볼. 설정으로 노출하지 않고 고정값으로 두되, 필드로 유지해
  /// 후속 교체(IAU 등) 여지를 남긴다.
  final String symbol;

  /// 목표 주수 계산 시 남겨두는 현금 버퍼 비율(98% = 1 − 0.02).
  final double cashBufferRate;

  /// 목표-현재 차이가 이 주수를 초과해야 주문을 낸다(±1주 초과).
  final int bandShares;

  GoldGldConfig copyWith({
    String? symbol,
    double? cashBufferRate,
    int? bandShares,
  }) => GoldGldConfig(
    symbol: symbol ?? this.symbol,
    cashBufferRate: cashBufferRate ?? this.cashBufferRate,
    bandShares: bandShares ?? this.bandShares,
  );

  static const GoldGldConfig defaultConfig = GoldGldConfig();

  Map<String, dynamic> toJson() => {
    'symbol': symbol,
    'cash_buffer_rate': cashBufferRate,
    'band_shares': bandShares,
  };

  factory GoldGldConfig.fromJson(Map<String, dynamic> j) => GoldGldConfig(
    symbol: j['symbol'] as String? ?? 'GLD',
    cashBufferRate: (j['cash_buffer_rate'] as num?)?.toDouble() ?? 0.02,
    bandShares: (j['band_shares'] as num?)?.toInt() ?? 1,
  );
}
