import '../../core/date_format.dart';

enum DongpaMode { safe, aggressive }

class DongpaConfig {
  const DongpaConfig({
    required this.startDate,
    required this.initialCapital,
    required this.seedSplit,
    required this.safeBuyRate,
    required this.safeSellRate,
    required this.safeHoldDays,
    required this.aggressiveBuyRate,
    required this.aggressiveSellRate,
    required this.aggressiveHoldDays,
    required this.renewalPeriod,
    required this.profitCompoundRate,
    required this.lossCompoundRate,
    required this.commissionRate,
    this.secFeeRate = 0.0,
    this.withdrawalInitialRate = 0.4,
    this.withdrawalFinalRate = 0.4,
    this.withdrawalMaxYears = 10.0,
    this.withdrawalExponent = 2.0,
    this.withdrawalStartDate,
    this.changeDateAt6am = false,
  });

  final DateTime startDate;
  final double initialCapital;
  final int seedSplit;
  final double safeBuyRate;
  final double safeSellRate;
  final int safeHoldDays;
  final double aggressiveBuyRate;
  final double aggressiveSellRate;
  final int aggressiveHoldDays;
  final int renewalPeriod;
  final double profitCompoundRate;
  final double lossCompoundRate;
  final double commissionRate;
  final double secFeeRate;
  final double withdrawalInitialRate;
  final double withdrawalFinalRate;
  final double withdrawalMaxYears;
  final double withdrawalExponent;
  final DateTime? withdrawalStartDate;
  final bool changeDateAt6am;

  DongpaConfig copyWith({
    DateTime? startDate,
    double? initialCapital,
    int? seedSplit,
    double? safeBuyRate,
    double? safeSellRate,
    int? safeHoldDays,
    double? aggressiveBuyRate,
    double? aggressiveSellRate,
    int? aggressiveHoldDays,
    int? renewalPeriod,
    double? profitCompoundRate,
    double? lossCompoundRate,
    double? commissionRate,
    double? secFeeRate,
    double? withdrawalInitialRate,
    double? withdrawalFinalRate,
    double? withdrawalMaxYears,
    double? withdrawalExponent,
    DateTime? withdrawalStartDate,
    bool clearWithdrawalStartDate = false,
    bool? changeDateAt6am,
  }) => DongpaConfig(
    startDate: startDate ?? this.startDate,
    initialCapital: initialCapital ?? this.initialCapital,
    seedSplit: seedSplit ?? this.seedSplit,
    safeBuyRate: safeBuyRate ?? this.safeBuyRate,
    safeSellRate: safeSellRate ?? this.safeSellRate,
    safeHoldDays: safeHoldDays ?? this.safeHoldDays,
    aggressiveBuyRate: aggressiveBuyRate ?? this.aggressiveBuyRate,
    aggressiveSellRate: aggressiveSellRate ?? this.aggressiveSellRate,
    aggressiveHoldDays: aggressiveHoldDays ?? this.aggressiveHoldDays,
    renewalPeriod: renewalPeriod ?? this.renewalPeriod,
    profitCompoundRate: profitCompoundRate ?? this.profitCompoundRate,
    lossCompoundRate: lossCompoundRate ?? this.lossCompoundRate,
    commissionRate: commissionRate ?? this.commissionRate,
    secFeeRate: secFeeRate ?? this.secFeeRate,
    withdrawalInitialRate: withdrawalInitialRate ?? this.withdrawalInitialRate,
    withdrawalFinalRate: withdrawalFinalRate ?? this.withdrawalFinalRate,
    withdrawalMaxYears: withdrawalMaxYears ?? this.withdrawalMaxYears,
    withdrawalExponent: withdrawalExponent ?? this.withdrawalExponent,
    withdrawalStartDate: clearWithdrawalStartDate
        ? null
        : withdrawalStartDate ?? this.withdrawalStartDate,
    changeDateAt6am: changeDateAt6am ?? this.changeDateAt6am,
  );

  // Illustrative defaults for new installations; user-edited values from
  // DongpaConfigRepository take precedence.
  static DongpaConfig get defaultConfig => DongpaConfig(
    startDate: DateTime(2026, 1, 2),
    initialCapital: 10000.0,
    seedSplit: 5,
    safeBuyRate: 0.03,
    safeSellRate: 0.002,
    safeHoldDays: 30,
    aggressiveBuyRate: 0.05,
    aggressiveSellRate: 0.025,
    aggressiveHoldDays: 7,
    renewalPeriod: 10,
    profitCompoundRate: 0.80,
    lossCompoundRate: 0.30,
    commissionRate: 0.0007,
    changeDateAt6am: true,
  );

  Map<String, dynamic> toJson() => {
    'start_date': dateDash(startDate),
    'initial_capital': initialCapital,
    'seed_split': seedSplit,
    'safe_buy_rate': safeBuyRate,
    'safe_sell_rate': safeSellRate,
    'safe_hold_days': safeHoldDays,
    'aggressive_buy_rate': aggressiveBuyRate,
    'aggressive_sell_rate': aggressiveSellRate,
    'aggressive_hold_days': aggressiveHoldDays,
    'renewal_period': renewalPeriod,
    'profit_compound_rate': profitCompoundRate,
    'loss_compound_rate': lossCompoundRate,
    'commission_rate': commissionRate,
    'sec_fee_rate': secFeeRate,
    'withdrawal_initial_rate': withdrawalInitialRate,
    'withdrawal_final_rate': withdrawalFinalRate,
    'withdrawal_max_years': withdrawalMaxYears,
    'withdrawal_exponent': withdrawalExponent,
    'withdrawal_start_date': withdrawalStartDate != null
        ? dateDash(withdrawalStartDate!)
        : null,
    'change_date_at_6am': changeDateAt6am,
  };

  factory DongpaConfig.fromJson(Map<String, dynamic> j) => DongpaConfig(
    startDate: _parseDate(
      j['start_date'] as String? ?? dateDash(defaultConfig.startDate),
    ),
    initialCapital: (j['initial_capital'] as num?)?.toDouble() ?? 10000.0,
    seedSplit: (j['seed_split'] as int?) ?? defaultConfig.seedSplit,
    safeBuyRate: (j['safe_buy_rate'] as num?)?.toDouble() ?? 0.03,
    safeSellRate: (j['safe_sell_rate'] as num?)?.toDouble() ?? 0.002,
    safeHoldDays: (j['safe_hold_days'] as int?) ?? 30,
    aggressiveBuyRate: (j['aggressive_buy_rate'] as num?)?.toDouble() ?? 0.05,
    aggressiveSellRate:
        (j['aggressive_sell_rate'] as num?)?.toDouble() ?? 0.025,
    aggressiveHoldDays: (j['aggressive_hold_days'] as int?) ?? 7,
    renewalPeriod: (j['renewal_period'] as int?) ?? 10,
    profitCompoundRate: (j['profit_compound_rate'] as num?)?.toDouble() ?? 0.80,
    lossCompoundRate: (j['loss_compound_rate'] as num?)?.toDouble() ?? 0.30,
    commissionRate: (j['commission_rate'] as num?)?.toDouble() ?? 0.0007,
    secFeeRate: (j['sec_fee_rate'] as num?)?.toDouble() ?? 0.0,
    withdrawalInitialRate:
        (j['withdrawal_initial_rate'] as num?)?.toDouble() ?? 0.4,
    withdrawalFinalRate:
        (j['withdrawal_final_rate'] as num?)?.toDouble() ?? 0.4,
    withdrawalMaxYears: (j['withdrawal_max_years'] as num?)?.toDouble() ?? 10.0,
    withdrawalExponent: (j['withdrawal_exponent'] as num?)?.toDouble() ?? 2.0,
    withdrawalStartDate: j['withdrawal_start_date'] != null
        ? _parseDate(j['withdrawal_start_date'] as String)
        : null,
    changeDateAt6am:
        j['change_date_at_6am'] as bool? ?? defaultConfig.changeDateAt6am,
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
