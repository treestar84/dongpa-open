part of 'backtest_run_history_store.dart';

/// These readers are only for saved run summaries. Missing fields which were
/// introduced after v1 can have a default. Malformed values never get one.
Never _invalid() => throw const FormatException('실행 기록의 형식과 값을 확인하세요.');

Map<String, dynamic> _object(Object? value) {
  if (value is! Map || value.keys.any((key) => key is! String)) _invalid();
  return Map<String, dynamic>.from(value);
}

String _string(Object? value) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.trim() != value ||
      _controls.hasMatch(value)) {
    _invalid();
  }
  return value;
}

final _controls = RegExp(r'[\x00-\x1f\x7f]');
final _ticker = RegExp(r'^[A-Z0-9]+([.-][A-Z0-9]+)*$');

double _number(Object? value, {double? min, double? max}) {
  if (value is! num ||
      !value.isFinite ||
      (min != null && value < min) ||
      (max != null && value > max)) {
    _invalid();
  }
  return value.toDouble();
}

int _integer(Object? value, {int min = 0}) {
  if (value is! int || value < min) _invalid();
  return value;
}

double _optionalNumber(
  Map<String, dynamic> json,
  String key, {
  double? min,
  double? max,
}) => json.containsKey(key) ? _number(json[key], min: min, max: max) : 0;
int _optionalCount(Map<String, dynamic> json, String key) =>
    json.containsKey(key) ? _integer(json[key]) : 0;

double _ratio(Object? value, {bool nonNegative = false}) => value == 'Infinity'
    ? double.infinity
    : _number(value, min: nonNegative ? 0 : null);

final _timestamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}):(\d{2})(?:\.\d{1,6})?(?:Z|[+-](\d{2}):?(\d{2}))?)?$',
);

/// DateTime.parse normalizes overflows such as February 30. Validate civil
/// fields first, independently of the device's time zone or the UTC offset.
DateTime _date(Object? value, {bool instant = false}) {
  final raw = _string(value);
  final match = _timestamp.firstMatch(raw);
  if (match == null) _invalid();
  int field(int n) => int.parse(match[n] ?? '0');
  final year = field(1), month = field(2), day = field(3);
  final civil = DateTime.utc(year, month, day);
  if (year < 1 ||
      civil.year != year ||
      civil.month != month ||
      civil.day != day ||
      field(4) > 23 ||
      field(5) > 59 ||
      field(6) > 59 ||
      field(7) > 14 ||
      field(8) > 59 ||
      field(7) == 14 && field(8) != 0) {
    _invalid();
  }
  final date = DateTime.tryParse(raw);
  if (date == null) _invalid();
  // An explicit offset describes an instant for executedAt/fetchedAt, but
  // must not move a session label to the preceding or following day.
  if (!instant &&
      (match[7] != null ||
          date.year != year ||
          date.month != month ||
          date.day != day)) {
    return civil;
  }
  return date;
}

BacktestHistoryMonteCarloSummary _monteCarloFromJson(Map<String, dynamic> m) {
  final result = BacktestHistoryMonteCarloSummary(
    pathCount: _integer(m['pathCount'], min: 1),
    tradeCount: _integer(m['tradeCount']),
    totalReturnP05: _number(m['totalReturnP05']),
    totalReturnP50: _number(m['totalReturnP50']),
    totalReturnP95: _number(m['totalReturnP95']),
    maxDrawdownP05: _number(m['maxDrawdownP05'], min: 0),
    maxDrawdownP50: _number(m['maxDrawdownP50'], min: 0),
    maxDrawdownP95: _number(m['maxDrawdownP95'], min: 0),
    lossProbability: _number(m['lossProbability'], min: 0, max: 1),
  );
  if (result.totalReturnP05 > result.totalReturnP50 ||
      result.totalReturnP50 > result.totalReturnP95 ||
      result.maxDrawdownP05 > result.maxDrawdownP50 ||
      result.maxDrawdownP50 > result.maxDrawdownP95) {
    _invalid();
  }
  return result;
}

BacktestStats _statsFromJson(Map<String, dynamic> m) {
  final annual = m['isAnnualized'];
  if (m.containsKey('isAnnualized') && annual is! bool) _invalid();
  final stats = BacktestStats(
    totalReturnRate: _number(m['totalReturnRate']),
    cagr: _number(m['cagr']),
    sharpe: _number(m['sharpe']),
    sortino: _number(m['sortino']),
    calmar: _ratio(m['calmar']),
    maxDrawdownRate: _number(m['maxDrawdownRate'], min: 0, max: 1),
    maxDrawdownDays: _integer(m['maxDrawdownDays']),
    sqn: _number(m['sqn']),
    meanProfitPValue: m['meanProfitPValue'] == null
        ? null
        : _number(m['meanProfitPValue'], min: 0, max: 1),
    profitFactor: _ratio(m['profitFactor'], nonNegative: true),
    winRate: _number(m['winRate'], min: 0, max: 1),
    maxConsecutiveWins: _integer(m['maxConsecutiveWins']),
    maxConsecutiveLosses: _integer(m['maxConsecutiveLosses']),
    tradeCount: _integer(m['tradeCount']),
    cashBlockedBuys: _optionalCount(m, 'cashBlockedBuys'),
    annualVolatility: _optionalNumber(m, 'annualVolatility', min: 0),
    exposureTimeRate: _optionalNumber(m, 'exposureTimeRate', min: 0, max: 1),
    avgHoldingDays: _optionalNumber(m, 'avgHoldingDays', min: 0),
    bestTradePnl: _optionalNumber(m, 'bestTradePnl'),
    worstTradePnl: _optionalNumber(m, 'worstTradePnl'),
    avgWinPnl: _optionalNumber(m, 'avgWinPnl'),
    avgLossPnl: _optionalNumber(m, 'avgLossPnl'),
    expectancy: _optionalNumber(m, 'expectancy'),
    kellyFraction: _optionalNumber(m, 'kellyFraction'),
    spanDays: _optionalCount(m, 'spanDays'),
    isAnnualized: annual == true,
    winCount: _optionalCount(m, 'winCount'),
    lossCount: _optionalCount(m, 'lossCount'),
  );
  if (stats.winCount + stats.lossCount > stats.tradeCount ||
      stats.maxConsecutiveWins > stats.tradeCount ||
      stats.maxConsecutiveLosses > stats.tradeCount ||
      !(stats.totalReturnRate * 100).isFinite ||
      !(stats.cagr * 100).isFinite) {
    _invalid();
  }
  return stats;
}

BenchmarkStats _benchmarkFromJson(Map<String, dynamic> m) => BenchmarkStats(
  totalReturnRate: _number(m['totalReturnRate']),
  cagr: _number(m['cagr']),
  maxDrawdownRate: _number(m['maxDrawdownRate'], min: 0, max: 1),
);

BacktestDataCoverage _coverageFromJson(Map<String, dynamic> m) {
  final issues = <BacktestDataIssue>[];
  final all = m['issues'] ?? const [];
  if (all is! List) _invalid();
  for (final raw in all) {
    final row = _object(raw);
    final level = BacktestIssueSeverity.values
        .where((e) => e.name == row['severity'])
        .firstOrNull;
    if (level == null) _invalid();
    issues.add(
      BacktestDataIssue(
        code: _string(row['code']),
        severity: level,
        message: _string(row['message']),
      ),
    );
  }
  final range = BacktestDataCoverage(
    requestedStart: _date(m['requestedStart']),
    requestedEnd: m['requestedEnd'] == null ? null : _date(m['requestedEnd']),
    availableStart: _date(m['availableStart']),
    availableEnd: _date(m['availableEnd']),
    effectiveStart: _date(m['effectiveStart']),
    effectiveEnd: _date(m['effectiveEnd']),
    baselineDate: _date(m['baselineDate']),
    engineInputBarCount: _integer(m['engineInputBarCount'], min: 1),
    warmupBarCount: _integer(m['warmupBarCount']),
    resultBarCount: _integer(m['resultBarCount'], min: 1),
    largestGapCalendarDays: _integer(m['largestGapCalendarDays']),
    issues: List.unmodifiable(issues),
  );
  if ((range.requestedEnd != null &&
          tradingDayKey(range.requestedEnd!) <
              tradingDayKey(range.requestedStart)) ||
      tradingDayKey(range.availableStart) >
          tradingDayKey(range.effectiveStart) ||
      tradingDayKey(range.availableEnd) < tradingDayKey(range.effectiveEnd) ||
      tradingDayKey(range.effectiveEnd) < tradingDayKey(range.effectiveStart) ||
      tradingDayKey(range.baselineDate) >=
          tradingDayKey(range.effectiveStart) ||
      range.resultBarCount > range.engineInputBarCount) {
    _invalid();
  }
  return range;
}

BacktestDataProvenance _provenanceFromJson(Map<String, dynamic> m) =>
    BacktestDataProvenance(
      source: _string(m['source']),
      sourceVersion: _textOrNull(m['sourceVersion']),
      fetchedAtUtc: m['fetchedAtUtc'] == null
          ? null
          : _date(m['fetchedAtUtc'], instant: true).toUtc(),
      marketDataSha256: _string(m['marketDataSha256']),
      engineVersion: _string(m['engineVersion']),
    );

String? _textOrNull(Object? value) => value == null ? null : _string(value);

BacktestCostModelSnapshot _costModelFromJson(Map<String, dynamic> m) =>
    BacktestCostModelSnapshot(
      model: _string(m['model']),
      baseCommissionRate: _number(m['baseCommissionRate'], min: 0, max: 1),
      extraCostPerSideBps: _number(m['extraCostPerSideBps'], min: 0, max: 1000),
      effectiveCommissionRate: _number(
        m['effectiveCommissionRate'],
        min: 0,
        max: 1,
      ),
      secFeeRate: _number(m['secFeeRate'], min: 0, max: 1),
      valueSource: _string(m['valueSource']),
      calibrationId: _textOrNull(m['calibrationId']),
      calibrationPolicyVersion: _textOrNull(m['calibrationPolicyVersion']),
      calibrationBrokerScope: _textOrNull(m['calibrationBrokerScope']),
      calibrationSymbol: _textOrNull(m['calibrationSymbol']),
      calibrationBuySamples: m['calibrationBuySamples'] == null
          ? null
          : _integer(m['calibrationBuySamples']),
      calibrationSellSamples: m['calibrationSellSamples'] == null
          ? null
          : _integer(m['calibrationSellSamples']),
      calibrationBuyP75Bps: m['calibrationBuyP75Bps'] == null
          ? null
          : _number(m['calibrationBuyP75Bps']),
      calibrationSellP75Bps: m['calibrationSellP75Bps'] == null
          ? null
          : _number(m['calibrationSellP75Bps']),
      calibrationQuantile: m['calibrationQuantile'] == null
          ? null
          : _number(m['calibrationQuantile'], min: 0, max: 1),
      calibratedAtUtc: m['calibratedAtUtc'] == null
          ? null
          : _date(m['calibratedAtUtc'], instant: true).toUtc(),
    );

BacktestRunHistoryEntry _readEntry(Map<String, dynamic> m) {
  final version = m.containsKey('schemaVersion')
      ? _integer(m['schemaVersion'], min: 1)
      : 1;
  final strategy = BacktestStrategy.values
      .where((s) => s.name == m['strategy'])
      .firstOrNull;
  final start = _date(m['startDate']);
  final end = m['endDate'] == null ? null : _date(m['endDate']);
  final symbol = _string(m['symbol']);
  if (version > 3 ||
      strategy == null ||
      !_ticker.hasMatch(symbol) ||
      (end != null && tradingDayKey(end) < tradingDayKey(start))) {
    _invalid();
  }
  final config = <String, num>{};
  for (final item in _object(m['configSnapshot']).entries) {
    final value = item.value;
    if (value is! num || !value.isFinite) _invalid();
    config[_string(item.key)] = value;
  }
  T? readOptional<T>(String field, T Function(Map<String, dynamic>) parse) =>
      m[field] == null ? null : parse(_object(m[field]));
  final cost = readOptional('costModel', _costModelFromJson);
  final extra = _number(m['slippageBps'], min: 0, max: 1000);
  if (cost != null && cost.extraCostPerSideBps != extra) _invalid();
  final coverage = readOptional('coverage', _coverageFromJson);
  final snapshot = m['engineConfigSnapshot'];
  String revision;
  try {
    revision = sha256.convert(utf8.encode(jsonEncode(m))).toString();
  } on JsonUnsupportedObjectError {
    _invalid();
  }
  return BacktestRunHistoryEntry(
    sourceRevision: revision,
    id: _string(m['id']),
    executedAt: _date(m['executedAt'], instant: true),
    strategy: strategy,
    symbol: symbol,
    startDate: start,
    endDate: end,
    slippageBps: extra,
    configSnapshot: Map.unmodifiable(config),
    stats: _statsFromJson(_object(m['stats'])),
    benchmark: _benchmarkFromJson(_object(m['benchmark'])),
    monteCarlo: readOptional('monteCarlo', _monteCarloFromJson),
    schemaVersion: version,
    configHash: _textOrNull(m['configHash']),
    engineConfigSnapshot: snapshot == null
        ? null
        : Map.unmodifiable(_object(snapshot)),
    coverage: coverage,
    provenance: readOptional('provenance', _provenanceFromJson),
    costModel: cost,
    totalWealthStats: readOptional('totalWealthStats', _statsFromJson),
    cumulativeContributions: _optionalNumber(
      m,
      'cumulativeContributions',
      min: 0,
    ),
    cumulativeWithdrawals: _optionalNumber(m, 'cumulativeWithdrawals', min: 0),
    pendingForcedExitCount: _optionalCount(m, 'pendingForcedExitCount'),
  );
}
