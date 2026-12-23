/// 중기국채 전환 루프(bond_ief) 설정 — 순수 불변 값 객체. `bond_sgov_config.dart`
/// 와 동일 관례(불변 + copyWith + toJson/fromJson + defaultConfig)를 따른다.
class BondIefConfig {
  const BondIefConfig({
    this.symbol = 'IEF',
    this.cashBufferRate = 0.02,
    this.bandShares = 1,
  });

  /// 매매 대상 심볼. 설정으로 노출하지 않고 고정값으로 두되, 필드로 유지해
  /// 후속 교체 여지를 남긴다.
  final String symbol;

  /// 목표 주수 계산 시 남겨두는 현금 버퍼 비율(98% = 1 − 0.02).
  final double cashBufferRate;

  /// 목표-현재 차이가 이 주수를 초과해야 주문을 낸다(±1주 초과).
  final int bandShares;

  BondIefConfig copyWith({
    String? symbol,
    double? cashBufferRate,
    int? bandShares,
  }) => BondIefConfig(
    symbol: symbol ?? this.symbol,
    cashBufferRate: cashBufferRate ?? this.cashBufferRate,
    bandShares: bandShares ?? this.bandShares,
  );

  static const BondIefConfig defaultConfig = BondIefConfig();

  Map<String, dynamic> toJson() => {
    'symbol': symbol,
    'cash_buffer_rate': cashBufferRate,
    'band_shares': bandShares,
  };

  factory BondIefConfig.fromJson(Map<String, dynamic> j) => BondIefConfig(
    symbol: j['symbol'] as String? ?? 'IEF',
    cashBufferRate: (j['cash_buffer_rate'] as num?)?.toDouble() ?? 0.02,
    bandShares: (j['band_shares'] as num?)?.toInt() ?? 1,
  );
}

/// 분배 리마인더가 마지막으로 사용자에게 표시된 월(yyyy-MM). 같은 달에
/// 중복 알림을 내지 않는 데만 쓰는 최소 상태라 별도 클래스로 분리한다.
class BondIefDividendReminderState {
  const BondIefDividendReminderState({this.lastNotifiedMonth});

  /// 'yyyy-MM' 형식. null이면 아직 알림을 낸 적 없음.
  final String? lastNotifiedMonth;

  Map<String, dynamic> toJson() => {'last_notified_month': lastNotifiedMonth};

  factory BondIefDividendReminderState.fromJson(Map<String, dynamic> j) =>
      BondIefDividendReminderState(
        lastNotifiedMonth: j['last_notified_month'] as String?,
      );
}

/// [date]의 'yyyy-MM' 표현(분배 리마인더 월 키).
String bondIefMonthKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';
