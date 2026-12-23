import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../dongpa/dongpa_sell_logic.dart';
import '../nyse/nyse_calendar_store.dart';

String marketDigest(Object data) =>
    sha256.convert(utf8.encode(jsonEncode(data))).toString();

class SleevePrinciple {
  const SleevePrinciple(
    this.id,
    this.label,
    this.symbol,
    this.principle,
    this.feeSchedule,
  );
  final String? feeSchedule;
  final String id, label, symbol, principle;

  Map<String, String> toJson() => {
    'id': id,
    'label': label,
    'symbol': symbol,
    'principle': principle,
    if (feeSchedule != null) 'feeEvidenceId': 'cost.$feeSchedule',
  };
}

class MarketPolicy {
  MarketPolicy.fromJson(Map<String, dynamic> json)
    : version = json['version'] as String,
      lookback = json['lookbackSessions'] as int,
      validity = Duration(minutes: json['reviewMinutes'] as int),
      maxAgeDays = json['maxObservationAgeDays'] as int,
      references = Map.unmodifiable(
        SplayTreeMap<String, String>.from(json['references'] as Map),
      ),
      sleeves = List.unmodifiable(
        (json['strategies'] as List)
            .map(
              (row) => SleevePrinciple(
                row['id'],
                row['label'],
                row['symbol'],
                row['principle'],
                row['feeSchedule'] as String?,
              ),
            )
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id)),
      ) {
    final rules = (json['funding'] as Map? ?? const {}).cast<String, dynamic>();
    final budgets = <String, double>{}, seeds = <String, double>{};
    final registered = sleeves.map((s) => s.id).toSet();
    for (final entry in rules.entries) {
      final rule = entry.value;
      if (!registered.contains(entry.key) || rule is! Map) {
        throw const FormatException('자본 배분 정책의 전략 ID를 확인하세요.');
      }
      final budget = rule['defaultRiskBudget'], sigma = rule['seedVolatility'];
      if (budget is! num ||
          !budget.isFinite ||
          budget < 0 ||
          budget > 1 ||
          (sigma != null && (sigma is! num || !sigma.isFinite || sigma <= 0))) {
        throw const FormatException('등록 위험 예산 또는 초기 변동성이 유효하지 않습니다.');
      }
      budgets[entry.key] = budget.toDouble();
      if (sigma is num) seeds[entry.key] = sigma.toDouble();
    }
    if (budgets.isNotEmpty &&
        (budgets.values.reduce((a, b) => a + b) - 1).abs() > 1e-9) {
      throw const FormatException('기본 위험 예산의 합은 1이어야 합니다.');
    }
    defaultBudgets = Map.unmodifiable(budgets);
    seedVolatility = Map.unmodifiable(seeds);
    final symbolPattern = RegExp(r'^[A-Z][A-Z0-9.-]{0,9}$');
    if (version.trim().isEmpty ||
        lookback < 2 ||
        lookback > 252 ||
        validity.inMinutes < 1 ||
        validity.inHours >= 24 ||
        maxAgeDays < 1 ||
        references.isEmpty ||
        sleeves.isEmpty ||
        sleeves.map((s) => s.id).toSet().length != sleeves.length ||
        sleeves.any(
          (s) => s.id.isEmpty || s.principle.isEmpty || s.label.isEmpty,
        ) ||
        symbols.any((symbol) => !symbolPattern.hasMatch(symbol))) {
      throw const FormatException('시장 분석 정책을 확인하세요.');
    }
  }
  final String version;
  late final Map<String, double> defaultBudgets, seedVolatility;
  final int lookback, maxAgeDays;
  final Duration validity;
  final Map<String, String> references;
  final List<SleevePrinciple> sleeves;
  List<String> get symbols =>
      ({...references.keys, ...sleeves.map((s) => s.symbol)}.toList()..sort());
}

DateTime completedMarketSession(DateTime instant) {
  final et = toEt(instant);
  final day = DateTime.utc(et.year, et.month, et.day);
  final holidays = NyseCalendarStore.holidays;
  if (day.year > NyseCalendarStore.lastCoveredYear ||
      day.year < holidays.map((d) => d.year).reduce(math.min)) {
    throw const FormatException('거래소 달력 검증 기간을 벗어났습니다.');
  }
  if (isTradingDay(day, holidays) &&
      et.hour * 60 + et.minute >= NyseCalendarStore.closeMinute(day)) {
    return day;
  }
  return prevTradingDay(day, holidays);
}

enum MarketFactKind { price, macro, correlation, cost }

class MarketFact {
  MarketFact(
    this.id,
    this.source,
    this.day,
    Map<String, double> values,
    this.digest,
    this.kind,
  ) : values = Map.unmodifiable(SplayTreeMap<String, double>.of(values)) {
    if (values.isEmpty || values.values.any((v) => !v.isFinite)) {
      throw FormatException('$id 관측값을 확인하세요.');
    }
  }
  final String id, source, day, digest;
  final MarketFactKind kind;
  final Map<String, double> values;
  Map<String, Object> toJson() => {
    'id': id,
    'kind': kind.name,
    'source': source,
    'dayET': day,
    'values': values,
    'sha256': digest,
  };
}

MarketFact modeledFees(
  String schedule,
  String day,
  double commission,
  double sellLevy,
) {
  if (!commission.isFinite ||
      !sellLevy.isFinite ||
      commission < 0 ||
      sellLevy < 0 ||
      commission + sellLevy >= 1) {
    throw const FormatException('전략 수수료율을 확인하세요.');
  }
  final values = {
    'commissionPerSide': commission,
    'sellLevy': sellLevy,
    'roundTripBreakEven': (1 + commission) / (1 - commission - sellLevy) - 1,
  };
  return MarketFact(
    'cost.$schedule',
    '전략 설정 · $schedule',
    day,
    values,
    marketDigest([schedule, commission, sellLevy]),
    MarketFactKind.cost,
  );
}

typedef PriceWindow = ({MarketFact fact, List<double> centeredReturns});

/// Use exactly lookback + 1 completed, contiguous closes. The current
/// intraday bar can exist in the supplier response and is never a close.
PriceWindow closeWindow({
  required String symbol,
  required List<(String, double)> bars,
  required DateTime session,
  required int lookback,
}) {
  final holidays = NyseCalendarStore.holidays;
  final dates = [session];
  for (var i = 0; i < lookback; i++) {
    dates.add(prevTradingDay(dates.last, holidays));
  }
  final expected = dates.reversed.map(dateDash).toList();
  final needed = expected.toSet();
  final values = <String, double>{};
  for (final (date, close) in bars) {
    if (!needed.contains(date)) continue;
    if (values.containsKey(date) || !close.isFinite || close <= 0) {
      throw FormatException('$symbol $date 종가가 중복되거나 유효하지 않습니다.');
    }
    values[date] = close;
  }
  final closes = <double>[];
  for (final date in expected) {
    final close = values[date];
    if (close == null) throw FormatException('$symbol $date 종가가 없습니다.');
    closes.add(close);
  }
  final returns = <double>[];
  var path = 0.0;
  for (var i = 1; i < closes.length; i++) {
    returns.add(math.log(closes[i] / closes[i - 1]));
    path += (closes[i] - closes[i - 1]).abs();
  }
  final mean = returns.reduce((a, b) => a + b) / lookback;
  final sumSquares = returns.fold(0.0, (s, r) => s + (r - mean) * (r - mean));
  final fact = MarketFact(
    'price.$symbol',
    'Yahoo Finance · $symbol',
    expected.last,
    {
      'return': closes.last / closes.first - 1,
      'annualVolatility': math.sqrt(252 * sumSquares / (lookback - 1)),
      'trendEfficiency': path == 0
          ? 0
          : (closes.last - closes.first).abs() / path,
      'drawdownFromWindowHigh': closes.last / closes.reduce(math.max) - 1,
    },
    marketDigest([
      for (final date in expected) [date, values[date]],
    ]),
    MarketFactKind.price,
  );
  return (
    fact: fact,
    centeredReturns: List<double>.unmodifiable(returns.map((r) => r - mean)),
  );
}

/// Same-session Pearson correlation of daily log returns. A constant series
/// has no defined correlation and supplies no diversification evidence.
MarketFact? returnCorrelation(PriceWindow a, PriceWindow b) {
  final x = a.centeredReturns, y = b.centeredReturns;
  if (a.fact.day != b.fact.day || x.length != y.length || x.length < 2) {
    throw const FormatException('상관계수 비교 기간이 다릅니다.');
  }
  var xy = 0.0, xx = 0.0, yy = 0.0;
  for (var i = 0; i < x.length; i++) {
    xy += x[i] * y[i];
    xx += x[i] * x[i];
    yy += y[i] * y[i];
  }
  if (xx == 0 || yy == 0) return null;
  final correlation = xy / math.sqrt(xx * yy);
  if (!correlation.isFinite) return null;
  return MarketFact(
    'correlation.${a.fact.id}.${b.fact.id}',
    '${a.fact.source} · ${b.fact.source}',
    a.fact.day,
    {'correlation': correlation.clamp(-1.0, 1.0)},
    marketDigest([a.fact.digest, b.fact.digest]),
    MarketFactKind.correlation,
  );
}

class MarketEvidence {
  MarketEvidence(this.policy, this.capturedAt, List<MarketFact> facts)
    : session = completedMarketSession(capturedAt),
      facts = List.unmodifiable(
        [...facts]..sort((a, b) => a.id.compareTo(b.id)),
      ) {
    final ids = {for (final f in facts) f.id: f.kind};
    if (ids.length != facts.length ||
        policy.symbols.any((s) => ids['price.$s'] != MarketFactKind.price) ||
        policy.sleeves.any(
          (s) =>
              s.feeSchedule != null &&
              ids['cost.${s.feeSchedule}'] != MarketFactKind.cost,
        )) {
      throw const FormatException('시장 자료에 중복 또는 누락이 있습니다.');
    }
  }
  final MarketPolicy policy;
  final DateTime capturedAt, session;
  final List<MarketFact> facts;
  late final DateTime expiresAt = _expiry();
  DateTime _expiry() {
    final next = nextTradingDay(session, NyseCalendarStore.holidays);
    final minute = NyseCalendarStore.closeMinute(next);
    final close = tz.TZDateTime(
      etZone,
      next.year,
      next.month,
      next.day,
      minute ~/ 60,
      minute % 60,
    );
    final deadline = capturedAt.add(policy.validity);
    return close.isBefore(deadline) ? close : deadline;
  }

  bool validAt(DateTime now) =>
      !now.isBefore(capturedAt) &&
      now.isBefore(expiresAt) &&
      completedMarketSession(now) == session;
  Map<String, Object> toJson() => {
    'policy': policy.version,
    'completedSessionET': dateDash(session),
    'lookbackSessions': policy.lookback,
    'reviewMinutes': policy.validity.inMinutes,
    'maxObservationAgeDays': policy.maxAgeDays,
    'benchmarks': policy.references,
    'registeredRiskModels': policy.seedVolatility.keys.toList()..sort(),
    'strategies': [for (final s in policy.sleeves) s.toJson()],
    'evidence': [for (final f in facts) f.toJson()],
  };
  late final String hash = marketDigest(toJson());
}
