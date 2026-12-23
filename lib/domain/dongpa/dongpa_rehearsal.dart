import 'dart:convert';
import 'package:crypto/crypto.dart';

import '../../core/date_format.dart';
import '../../core/trading_date.dart';
import 'dongpa_config.dart';
import 'dongpa_settlement.dart';
import 'dongpa_sell_logic.dart';
import '../nyse/nyse_calendar_store.dart';

String rehearsalDigest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

enum RehearsalScenario {
  normal,
  partialFill,
  missingCosts,
  balanceMismatch,
  unknownReceipt,
}

class RehearsalDay {
  const RehearsalDay({
    required this.date,
    required this.close,
    required this.mode,
    this.closeMinute = 960,
  });
  final String date;
  final double close;
  final DongpaMode mode;

  /// Explicit test calendar, not a live exchange-calendar verification.
  final int closeMinute;
  Map<String, dynamic> toJson() => {
    'date': date,
    'close': close,
    'mode': mode.name,
    'closeMinute': closeMinute,
  };
  factory RehearsalDay.fromJson(Map<String, dynamic> j) {
    final day = RehearsalDay(
      date: j['date'] as String,
      close: (j['close'] as num).toDouble(),
      mode: DongpaMode.values.byName(j['mode'] as String),
      closeMinute: j['closeMinute'] as int,
    );
    parseTradingDate(day.date);
    if (day.close <= 0 ||
        !day.close.isFinite ||
        day.closeMinute < 600 ||
        day.closeMinute > 960) {
      throw const FormatException('가상 시세/세션 시간 오류');
    }
    return day;
  }
}

/// Frozen, bounded permission for a LOCAL rehearsal only. No live account or
/// broker repository can be encoded into this manifest.
class DongpaRehearsalDefinition {
  DongpaRehearsalDefinition({
    required this.config,
    required this.initialAsOf,
    required this.previousClose,
    required List<RehearsalDay> days,
    required this.maxOrderUsd,
    required this.maxDailyBuyUsd,
    required this.maxDailyOrders,
    this.scenario = RehearsalScenario.normal,
    this.sellPriority = false,
  }) : days = List.unmodifiable(days);
  final DongpaConfig config;
  final String initialAsOf;
  final double previousClose;
  final List<RehearsalDay> days;
  final String maxOrderUsd, maxDailyBuyUsd;
  final int maxDailyOrders;
  final RehearsalScenario scenario;
  final bool sellPriority;
  Map<String, dynamic> toJson() => {
    'mode': 'offline-only',
    'strategyId': 'dongpa_soxl',
    'config': config.toJson(),
    'initialAsOf': initialAsOf,
    'previousClose': previousClose,
    'days': days.map((d) => d.toJson()).toList(),
    'maxOrderUsd': maxOrderUsd,
    'maxDailyBuyUsd': maxDailyBuyUsd,
    'maxDailyOrders': maxDailyOrders,
    'scenario': scenario.name,
    'sellPriority': sellPriority,
  };
  factory DongpaRehearsalDefinition.fromJson(Map<String, dynamic> j) {
    final raw = Map<String, dynamic>.from(j['config'] as Map);
    if (j['mode'] != 'offline-only' ||
        j['strategyId'] != 'dongpa_soxl' ||
        !raw.keys.toSet().containsAll(
          DongpaConfig.defaultConfig.toJson().keys,
        )) {
      throw const FormatException('리허설 모드/설정이 잘못되었습니다.');
    }
    final value = DongpaRehearsalDefinition(
      config: DongpaConfig.fromJson(raw),
      initialAsOf: j['initialAsOf'] as String,
      previousClose: (j['previousClose'] as num).toDouble(),
      days: (j['days'] as List)
          .map(
            (d) => RehearsalDay.fromJson(Map<String, dynamic>.from(d as Map)),
          )
          .toList(),
      maxOrderUsd: j['maxOrderUsd'] as String,
      maxDailyBuyUsd: j['maxDailyBuyUsd'] as String,
      maxDailyOrders: j['maxDailyOrders'] as int,
      scenario: RehearsalScenario.values.byName(j['scenario'] as String),
      sellPriority: j['sellPriority'] as bool,
    );
    if (rehearsalDigest(raw) != rehearsalDigest(value.config.toJson())) {
      throw const FormatException('설정 누락·기본값 대체·날짜 정규화를 허용하지 않습니다.');
    }
    if (value.days.isEmpty ||
        value.days.length > 260 ||
        value.maxDailyOrders < 1 ||
        value.maxDailyOrders > 100 ||
        value.previousClose <= 0 ||
        !value.previousClose.isFinite ||
        settlementMoney(value.maxOrderUsd).toDouble() <= 0 ||
        settlementMoney(value.maxDailyBuyUsd).toDouble() <= 0 ||
        value.config.seedSplit <= 0 ||
        value.config.seedSplit > 100 ||
        value.config.renewalPeriod <= 0 ||
        value.config.safeHoldDays <= 0 ||
        value.config.aggressiveHoldDays <= 0) {
      throw const FormatException('리허설 기간·한도·설정을 확인하세요.');
    }
    for (final rate in [
      value.config.commissionRate,
      value.config.secFeeRate,
      value.config.safeBuyRate,
      value.config.aggressiveBuyRate,
      value.config.safeSellRate,
      value.config.aggressiveSellRate,
      value.config.profitCompoundRate,
      value.config.lossCompoundRate,
      value.config.withdrawalInitialRate,
      value.config.withdrawalFinalRate,
      value.config.withdrawalExponent,
      value.config.withdrawalMaxYears,
    ]) {
      if (!rate.isFinite || rate < 0 || rate > 100) {
        throw const FormatException('리허설 비율/기간 범위 오류');
      }
    }
    DongpaLedger.fromJson(
      DongpaLedger.initial(value.config, value.initialAsOf).toJson(),
    );
    var prior = parseTradingDate(value.initialAsOf);
    for (final day in value.days) {
      if (day.date !=
              dateCompact(nextTradingDay(prior, NyseCalendarStore.holidays)) ||
          parseTradingDate(day.date).year > NyseCalendarStore.lastCoveredYear ||
          parseTradingDate(day.date).year < 2024) {
        throw const FormatException('가상 거래일이 연속적이지 않거나 달력 범위를 벗어났습니다.');
      }
      prior = parseTradingDate(day.date);
    }
    return value;
  }
}

DongpaRehearsalDefinition sampleDongpaRehearsal({
  RehearsalScenario scenario = RehearsalScenario.normal,
  bool sellPriority = false,
}) {
  final config = DongpaConfig.defaultConfig.copyWith(
    initialCapital: 13000, // Fixed rehearsal budget, independent of user defaults.
    startDate: DateTime(2026, 6, 1),
  );
  var day = DateTime(2026, 5, 29);
  final days = <RehearsalDay>[];
  const closes = [
    40.0,
    39.0,
    38.0,
    39.5,
    41.0,
    40.0,
    39.0,
    38.5,
    40.0,
    42.0,
    41.0,
    43.0,
    40.0,
    39.0,
    42.0,
  ];
  for (var i = 0; i < closes.length; i++) {
    day = nextTradingDay(day, NyseCalendarStore.holidays);
    days.add(
      RehearsalDay(
        date: dateCompact(day),
        close: closes[i],
        mode: DongpaMode.safe,
      ),
    );
  }
  return DongpaRehearsalDefinition(
    config: config,
    initialAsOf: '20260529',
    previousClose: 40,
    days: days,
    maxOrderUsd: '3000',
    maxDailyBuyUsd: '3000',
    maxDailyOrders: 6,
    scenario: scenario,
    sellPriority: sellPriority,
  );
}
