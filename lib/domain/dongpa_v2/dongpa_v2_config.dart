import '../../core/date_format.dart';

const dongpaV2StrategyId = 'dongpa_v2_soxl';
const dongpaV2SchemaVersion = 2;

enum DongpaV2SellTargetPolicy {
  /// Production V2: replay trigger and order price use the same cent-floor.
  floorToCent,

  /// Compatibility trigger testing unfloored fill*(1+rate) while displaying
  /// a cent-floored order target.
  rawUnflooredTrigger,
}

enum DongpaV2ExecutionPolicy { shadowOnly }

enum DongpaV2AdjustmentType { seedIncrease, manualWithdrawal }

class DongpaV2ConfigPeriod {
  const DongpaV2ConfigPeriod({
    required this.effectiveDate,
    required this.maxHorses,
    required this.profitCompoundRate,
    required this.lossCompoundRate,
    required this.monthlyWithdrawalRate,
    required this.monthlyWithdrawalDay,
    required this.commissionRate,
    required this.secFeeRate,
    required this.renewalPeriod,
    required this.aggressiveBuyRate,
    required this.aggressiveSellRate,
    required this.aggressiveHoldDays,
    required this.safeBuyRate,
    required this.safeSellRate,
    required this.safeHoldDays,
  });

  final DateTime effectiveDate;
  final int maxHorses;
  final double profitCompoundRate;
  final double lossCompoundRate;
  final double monthlyWithdrawalRate;
  final int monthlyWithdrawalDay;
  final double commissionRate;
  final double secFeeRate;
  final int renewalPeriod;
  final double aggressiveBuyRate;
  final double aggressiveSellRate;
  final int aggressiveHoldDays;
  final double safeBuyRate;
  final double safeSellRate;
  final int safeHoldDays;

  List<String> validate() {
    final errors = <String>[];
    if (!_isDateOnly(effectiveDate)) {
      errors.add('effectiveDate는 시간대 없는 자정 날짜여야 합니다');
    }
    if (maxHorses <= 0) errors.add('maxHorses는 1 이상이어야 합니다');
    if (renewalPeriod <= 0) errors.add('renewalPeriod는 1 이상이어야 합니다');
    if (monthlyWithdrawalDay < 1 || monthlyWithdrawalDay > 31) {
      errors.add('monthlyWithdrawalDay는 1~31이어야 합니다');
    }
    if (aggressiveHoldDays <= 0 || safeHoldDays <= 0) {
      errors.add('보유 거래일은 1 이상이어야 합니다');
    }
    final rates = <String, double>{
      'profitCompoundRate': profitCompoundRate,
      'lossCompoundRate': lossCompoundRate,
      'monthlyWithdrawalRate': monthlyWithdrawalRate,
      'commissionRate': commissionRate,
      'secFeeRate': secFeeRate,
      'aggressiveBuyRate': aggressiveBuyRate,
      'aggressiveSellRate': aggressiveSellRate,
      'safeBuyRate': safeBuyRate,
      'safeSellRate': safeSellRate,
    };
    for (final entry in rates.entries) {
      if (!entry.value.isFinite || entry.value < 0 || entry.value > 1) {
        errors.add('${entry.key}는 0~1의 유한값이어야 합니다');
      }
    }
    if (commissionRate + secFeeRate >= 1) {
      errors.add('매도 수수료율과 SEC 수수료율 합계는 1 미만이어야 합니다');
    }
    return errors;
  }

  Map<String, dynamic> toJson() => {
    'effective_date': dateDash(effectiveDate),
    'max_horses': maxHorses,
    'profit_compound_rate': profitCompoundRate,
    'loss_compound_rate': lossCompoundRate,
    'monthly_withdrawal_rate': monthlyWithdrawalRate,
    'monthly_withdrawal_day': monthlyWithdrawalDay,
    'commission_rate': commissionRate,
    'sec_fee_rate': secFeeRate,
    'renewal_period': renewalPeriod,
    'aggressive_buy_rate': aggressiveBuyRate,
    'aggressive_sell_rate': aggressiveSellRate,
    'aggressive_hold_days': aggressiveHoldDays,
    'safe_buy_rate': safeBuyRate,
    'safe_sell_rate': safeSellRate,
    'safe_hold_days': safeHoldDays,
  };

  factory DongpaV2ConfigPeriod.fromJson(Map<String, dynamic> json) {
    return DongpaV2ConfigPeriod(
      effectiveDate: _parseDate(_requiredString(json, 'effective_date')),
      maxHorses: _requiredInt(json, 'max_horses'),
      profitCompoundRate: _requiredDouble(json, 'profit_compound_rate'),
      lossCompoundRate: _requiredDouble(json, 'loss_compound_rate'),
      monthlyWithdrawalRate: _requiredDouble(json, 'monthly_withdrawal_rate'),
      monthlyWithdrawalDay: _requiredInt(json, 'monthly_withdrawal_day'),
      commissionRate: _requiredDouble(json, 'commission_rate'),
      secFeeRate: _requiredDouble(json, 'sec_fee_rate'),
      renewalPeriod: _requiredInt(json, 'renewal_period'),
      aggressiveBuyRate: _requiredDouble(json, 'aggressive_buy_rate'),
      aggressiveSellRate: _requiredDouble(json, 'aggressive_sell_rate'),
      aggressiveHoldDays: _requiredInt(json, 'aggressive_hold_days'),
      safeBuyRate: _requiredDouble(json, 'safe_buy_rate'),
      safeSellRate: _requiredDouble(json, 'safe_sell_rate'),
      safeHoldDays: _requiredInt(json, 'safe_hold_days'),
    );
  }

  static DongpaV2ConfigPeriod get standardDefault => DongpaV2ConfigPeriod(
    effectiveDate: DateTime(2025, 1, 1),
    maxHorses: 7,
    profitCompoundRate: 0.75,
    lossCompoundRate: 0.30,
    monthlyWithdrawalRate: 0.05,
    monthlyWithdrawalDay: 20,
    commissionRate: 0,
    secFeeRate: 0,
    renewalPeriod: 10,
    aggressiveBuyRate: 0.05,
    aggressiveSellRate: 0.025,
    aggressiveHoldDays: 7,
    safeBuyRate: 0.03,
    safeSellRate: 0.002,
    safeHoldDays: 30,
  );
}

class DongpaV2CashAdjustment {
  const DongpaV2CashAdjustment({
    required this.id,
    required this.date,
    required this.type,
    required this.amount,
    required this.createdAt,
    this.note = '',
  });

  final String id;
  final DateTime date;
  final DongpaV2AdjustmentType type;
  final double amount;
  final DateTime createdAt;
  final String note;

  List<String> validate() {
    final errors = <String>[];
    if (id.trim().isEmpty) errors.add('조정 ID가 비어 있습니다');
    if (id != id.trim()) errors.add('조정 ID 앞뒤에 공백을 둘 수 없습니다');
    if (!_isDateOnly(date)) {
      errors.add('조정일은 시간대 없는 자정 날짜여야 합니다');
    }
    if (!amount.isFinite || amount <= 0) {
      errors.add('조정 금액은 0보다 큰 유한값이어야 합니다');
    }
    if (!createdAt.isUtc) errors.add('조정 생성시각은 UTC여야 합니다');
    return errors;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'date': dateDash(date),
    'type': type.name,
    'amount': amount,
    'created_at': createdAt.toUtc().toIso8601String(),
    'note': note,
  };

  factory DongpaV2CashAdjustment.fromJson(Map<String, dynamic> json) {
    return DongpaV2CashAdjustment(
      id: _requiredString(json, 'id'),
      date: _parseDate(_requiredString(json, 'date')),
      type: _requiredEnum(DongpaV2AdjustmentType.values, json, 'type'),
      amount: _requiredDouble(json, 'amount'),
      createdAt: _requiredDateTime(json, 'created_at'),
      note: json['note'] as String? ?? '',
    );
  }
}

class DongpaV2Settings {
  DongpaV2Settings({
    required this.startDate,
    required this.initialCapital,
    required List<DongpaV2ConfigPeriod> periods,
    List<DongpaV2CashAdjustment> adjustments = const [],
    this.sellTargetPolicy = DongpaV2SellTargetPolicy.floorToCent,
    this.executionPolicy = DongpaV2ExecutionPolicy.shadowOnly,
    this.schemaVersion = dongpaV2SchemaVersion,
  }) : periods = List.unmodifiable(periods),
       adjustments = List.unmodifiable(adjustments) {
    final errors = validate();
    if (errors.isNotEmpty) throw FormatException(errors.join('; '));
  }

  final int schemaVersion;
  final DateTime startDate;
  final double initialCapital;
  final List<DongpaV2ConfigPeriod> periods;
  final List<DongpaV2CashAdjustment> adjustments;
  final DongpaV2SellTargetPolicy sellTargetPolicy;
  final DongpaV2ExecutionPolicy executionPolicy;

  List<String> validate() {
    final errors = <String>[];
    if (schemaVersion != dongpaV2SchemaVersion) {
      errors.add('지원하지 않는 V2 스키마 버전: $schemaVersion');
    }
    if (!initialCapital.isFinite || initialCapital <= 0) {
      errors.add('initialCapital은 0보다 큰 유한값이어야 합니다');
    }
    if (!_isDateOnly(startDate)) {
      errors.add('startDate는 시간대 없는 자정 날짜여야 합니다');
    }
    if (executionPolicy != DongpaV2ExecutionPolicy.shadowOnly) {
      errors.add('V2는 shadowOnly 실행 정책만 허용합니다');
    }
    if (periods.isEmpty) {
      errors.add('유효일자 설정이 하나 이상 필요합니다');
    } else {
      final dates = <String>{};
      DateTime? previous;
      for (final period in periods) {
        errors.addAll(period.validate());
        final key = dateDash(period.effectiveDate);
        if (!dates.add(key)) errors.add('중복 유효일자: $key');
        if (previous != null && !period.effectiveDate.isAfter(previous)) {
          errors.add('유효일자 설정은 날짜 오름차순이어야 합니다');
        }
        previous = period.effectiveDate;
      }
      if (periods.first.effectiveDate.isAfter(startDate)) {
        errors.add('첫 설정 유효일자는 시작일보다 늦을 수 없습니다');
      }
    }
    final ids = <String>{};
    for (final adjustment in adjustments) {
      errors.addAll(adjustment.validate());
      if (!ids.add(adjustment.id)) errors.add('중복 조정 ID: ${adjustment.id}');
      if (adjustment.date.isBefore(startDate)) {
        errors.add('조정일은 시작일보다 빠를 수 없습니다: ${adjustment.id}');
      }
    }
    return errors;
  }

  DongpaV2ConfigPeriod effectiveAt(DateTime date) {
    DongpaV2ConfigPeriod? result;
    for (final period in periods) {
      if (period.effectiveDate.isAfter(date)) break;
      result = period;
    }
    if (result == null) {
      throw StateError('${dateDash(date)}에 적용할 V2 설정이 없습니다');
    }
    return result;
  }

  Map<String, dynamic> toJson() => {
    'schema_version': schemaVersion,
    'start_date': dateDash(startDate),
    'initial_capital': initialCapital,
    'periods': periods.map((e) => e.toJson()).toList(),
    'adjustments': adjustments.map((e) => e.toJson()).toList(),
    'sell_target_policy': sellTargetPolicy.name,
    'execution_policy': executionPolicy.name,
  };

  factory DongpaV2Settings.fromJson(Map<String, dynamic> json) {
    return DongpaV2Settings(
      schemaVersion: _requiredInt(json, 'schema_version'),
      startDate: _parseDate(_requiredString(json, 'start_date')),
      initialCapital: _requiredDouble(json, 'initial_capital'),
      periods: _parsePeriods(json['periods']),
      adjustments: _parseAdjustments(json['adjustments']),
      sellTargetPolicy: _requiredEnum(
        DongpaV2SellTargetPolicy.values,
        json,
        'sell_target_policy',
      ),
      executionPolicy: _requiredEnum(
        DongpaV2ExecutionPolicy.values,
        json,
        'execution_policy',
      ),
    );
  }

  static DongpaV2Settings get standardDefault => DongpaV2Settings(
    startDate: DateTime(2025, 1, 1),
    initialCapital: 10000,
    periods: [DongpaV2ConfigPeriod.standardDefault],
  );
}

DateTime _parseDate(String value) {
  final parts = value.split('-');
  if (parts.length != 3) throw FormatException('잘못된 날짜: $value');
  final date = DateTime(
    int.parse(parts[0]),
    int.parse(parts[1]),
    int.parse(parts[2]),
  );
  if (dateDash(date) != value) throw FormatException('잘못된 날짜: $value');
  return date;
}

List<DongpaV2ConfigPeriod> _parsePeriods(Object? raw) {
  if (raw is! List<dynamic>) {
    throw const FormatException('periods는 배열이어야 합니다');
  }
  return [
    for (var index = 0; index < raw.length; index++)
      if (raw[index] case final Map<String, dynamic> value)
        DongpaV2ConfigPeriod.fromJson(value)
      else
        throw FormatException('periods[$index]가 객체가 아닙니다'),
  ];
}

List<DongpaV2CashAdjustment> _parseAdjustments(Object? raw) {
  if (raw is! List<dynamic>) {
    throw const FormatException('adjustments는 배열이어야 합니다');
  }
  return [
    for (var index = 0; index < raw.length; index++)
      if (raw[index] case final Map<String, dynamic> value)
        DongpaV2CashAdjustment.fromJson(value)
      else
        throw FormatException('adjustments[$index]가 객체가 아닙니다'),
  ];
}

bool _isDateOnly(DateTime value) =>
    !value.isUtc &&
    value.hour == 0 &&
    value.minute == 0 &&
    value.second == 0 &&
    value.millisecond == 0 &&
    value.microsecond == 0;

String _requiredString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('$key 문자열이 필요합니다');
  }
  return value;
}

int _requiredInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! num || !value.isFinite || value != value.toInt()) {
    throw FormatException('$key 정수가 필요합니다');
  }
  return value.toInt();
}

double _requiredDouble(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! num || !value.isFinite) {
    throw FormatException('$key 유한 숫자가 필요합니다');
  }
  return value.toDouble();
}

DateTime _requiredDateTime(Map<String, dynamic> json, String key) {
  final raw = _requiredString(json, key);
  try {
    return DateTime.parse(raw);
  } on FormatException {
    throw FormatException('$key 날짜·시간 형식이 잘못되었습니다');
  }
}

T _requiredEnum<T extends Enum>(
  List<T> values,
  Map<String, dynamic> json,
  String key,
) {
  final raw = _requiredString(json, key);
  for (final value in values) {
    if (value.name == raw) return value;
  }
  throw FormatException('$key 값이 지원되지 않습니다: $raw');
}
