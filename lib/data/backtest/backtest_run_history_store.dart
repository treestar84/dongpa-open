// 백테스트 랩(모듈 D) 실행 기록 저장소. 실행할 때마다 파라미터+통계 요약을
// 최근 [BacktestRunHistoryStore.maxEntries]건까지 남겨 "저장·비교" UI가 쓸 수
// 있게 한다. `series`(에쿼티/트레이드 전체)는 절대 담지 않는다 — 비교는 통계
// 요약으로 충분하고, series를 매 실행마다 쌓으면 파일이 무한정 커진다.
//
// BacktestScenario/BacktestStats/BenchmarkStats/MonteCarloResult는 도메인
// 모델이라 toJson/fromJson이 없다. 도메인 파일 오염을 최소화하기 위해 직렬화
// 헬퍼를 전부 이 파일에 둔다(계산 로직 lib/data/dongpa/, lib/domain/dongpa/,
// lib/domain/backtest/sweep_*는 이 작업에서 건드리지 않는다).
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_data_contract.dart';
import '../../domain/backtest/backtest_stats.dart';
import '../../domain/backtest/benchmark.dart';
import '../../domain/backtest/monte_carlo.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// 몬테카를로 결과 중 분위수 요약만 남긴 값(경로 전체는 버림).
class BacktestHistoryMonteCarloSummary {
  const BacktestHistoryMonteCarloSummary({
    required this.pathCount,
    required this.tradeCount,
    required this.totalReturnP05,
    required this.totalReturnP50,
    required this.totalReturnP95,
    required this.maxDrawdownP05,
    required this.maxDrawdownP50,
    required this.maxDrawdownP95,
    required this.lossProbability,
  });

  final int pathCount;
  final int tradeCount;
  final double totalReturnP05;
  final double totalReturnP50;
  final double totalReturnP95;
  final double maxDrawdownP05;
  final double maxDrawdownP50;
  final double maxDrawdownP95;
  final double lossProbability;

  factory BacktestHistoryMonteCarloSummary.fromResult(MonteCarloResult r) {
    return BacktestHistoryMonteCarloSummary(
      pathCount: r.pathCount,
      tradeCount: r.tradeCount,
      totalReturnP05: r.totalReturn.p05,
      totalReturnP50: r.totalReturn.p50,
      totalReturnP95: r.totalReturn.p95,
      maxDrawdownP05: r.maxDrawdown.p05,
      maxDrawdownP50: r.maxDrawdown.p50,
      maxDrawdownP95: r.maxDrawdown.p95,
      lossProbability: r.lossProbability,
    );
  }

  Map<String, dynamic> toJson() => {
    'pathCount': pathCount,
    'tradeCount': tradeCount,
    'totalReturnP05': totalReturnP05,
    'totalReturnP50': totalReturnP50,
    'totalReturnP95': totalReturnP95,
    'maxDrawdownP05': maxDrawdownP05,
    'maxDrawdownP50': maxDrawdownP50,
    'maxDrawdownP95': maxDrawdownP95,
    'lossProbability': lossProbability,
  };

  factory BacktestHistoryMonteCarloSummary.fromJson(Map<String, dynamic> json) {
    return BacktestHistoryMonteCarloSummary(
      pathCount: (json['pathCount'] as num?)?.toInt() ?? 0,
      tradeCount: (json['tradeCount'] as num?)?.toInt() ?? 0,
      totalReturnP05: (json['totalReturnP05'] as num?)?.toDouble() ?? 0,
      totalReturnP50: (json['totalReturnP50'] as num?)?.toDouble() ?? 0,
      totalReturnP95: (json['totalReturnP95'] as num?)?.toDouble() ?? 0,
      maxDrawdownP05: (json['maxDrawdownP05'] as num?)?.toDouble() ?? 0,
      maxDrawdownP50: (json['maxDrawdownP50'] as num?)?.toDouble() ?? 0,
      maxDrawdownP95: (json['maxDrawdownP95'] as num?)?.toDouble() ?? 0,
      lossProbability: (json['lossProbability'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// 단일 백테스트 실행 기록. 저장·비교 UI는 이 리스트만 보고 렌더한다.
class BacktestRunHistoryEntry {
  const BacktestRunHistoryEntry({
    required this.id,
    required this.executedAt,
    required this.strategy,
    required this.symbol,
    required this.startDate,
    this.endDate,
    required this.slippageBps,
    required this.configSnapshot,
    required this.stats,
    required this.benchmark,
    this.monteCarlo,
    this.schemaVersion = 1,
    this.engineConfigSnapshot,
    this.coverage,
    this.provenance,
    this.costModel,
    this.totalWealthStats,
    this.cumulativeContributions = 0,
    this.cumulativeWithdrawals = 0,
    this.pendingForcedExitCount = 0,
    this.configHash,
  });

  /// 실행 입력(설정 스냅샷·기간·비용)의 결정론적 해시 — 두 실행이 같은
  /// 입력이었는지 사후 감사에서 즉시 판별한다(run-card 재현성 계약).
  /// 레거시 기록은 null.
  final String? configHash;

  /// 실행 시각(마이크로초) 문자열 — 정렬·삭제 키로 쓴다.
  final String id;
  final DateTime executedAt;
  final BacktestStrategy strategy;
  final String symbol;
  final DateTime startDate;
  final DateTime? endDate;
  final double slippageBps;

  /// 실행에 실제로 쓰인 config 주요 필드 요약. 전략별로 키 구성이 다르다
  /// ([dongpaConfigSnapshot]/[breakoutConfigSnapshot] 참조) — 원본 config
  /// 객체 전체를 저장하지 않고 비교에 필요한 숫자 필드만 담는다.
  final Map<String, num> configSnapshot;

  final BacktestStats stats;
  final BenchmarkStats benchmark;
  final BacktestHistoryMonteCarloSummary? monteCarlo;

  /// v1은 기존 일부 config/stats 요약, v2는 데이터 계약·재현성,
  /// v3는 V2 현금흐름·출금 포함 성과·종료 상태까지 보존한다.
  final int schemaVersion;

  /// 실제 엔진에 전달한 전체 config.toJson() 스냅샷(v2).
  final Map<String, dynamic>? engineConfigSnapshot;
  final BacktestDataCoverage? coverage;
  final BacktestDataProvenance? provenance;
  final BacktestCostModelSnapshot? costModel;
  final BacktestStats? totalWealthStats;
  final double cumulativeContributions;
  final double cumulativeWithdrawals;
  final int pendingForcedExitCount;

  bool get isLegacy =>
      schemaVersion < 2 || provenance == null || costModel == null;

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'id': id,
    'executedAt': executedAt.toIso8601String(),
    'strategy': strategy.name,
    'symbol': symbol,
    'startDate': startDate.toIso8601String(),
    'endDate': endDate?.toIso8601String(),
    'slippageBps': slippageBps,
    'configSnapshot': configSnapshot,
    if (configHash != null) 'configHash': configHash,
    'stats': _statsToJson(stats),
    'benchmark': _benchmarkToJson(benchmark),
    'monteCarlo': monteCarlo?.toJson(),
    if (engineConfigSnapshot != null)
      'engineConfigSnapshot': engineConfigSnapshot,
    if (coverage != null) 'coverage': _coverageToJson(coverage!),
    if (provenance != null) 'provenance': _provenanceToJson(provenance!),
    if (costModel != null) 'costModel': _costModelToJson(costModel!),
    if (totalWealthStats != null)
      'totalWealthStats': _statsToJson(totalWealthStats!),
    'cumulativeContributions': cumulativeContributions,
    'cumulativeWithdrawals': cumulativeWithdrawals,
    'pendingForcedExitCount': pendingForcedExitCount,
  };

  factory BacktestRunHistoryEntry.fromJson(Map<String, dynamic> json) {
    final mc = json['monteCarlo'];
    return BacktestRunHistoryEntry(
      id: json['id'] as String? ?? '',
      executedAt:
          DateTime.tryParse(json['executedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      strategy: BacktestStrategy.values.firstWhere(
        (e) => e.name == json['strategy'],
        orElse: () => BacktestStrategy.dongpa,
      ),
      symbol: json['symbol'] as String? ?? '',
      startDate:
          DateTime.tryParse(json['startDate'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      endDate: json['endDate'] == null
          ? null
          : DateTime.tryParse(json['endDate'] as String),
      slippageBps: (json['slippageBps'] as num?)?.toDouble() ?? 0.0,
      configSnapshot: ((json['configSnapshot'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k as String, (v as num?) ?? 0),
      ),
      stats: _statsFromJson((json['stats'] as Map?) ?? const {}),
      benchmark: _benchmarkFromJson((json['benchmark'] as Map?) ?? const {}),
      monteCarlo: mc == null
          ? null
          : BacktestHistoryMonteCarloSummary.fromJson(
              Map<String, dynamic>.from(mc as Map),
            ),
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      configHash: json['configHash'] as String?,
      engineConfigSnapshot: json['engineConfigSnapshot'] is Map
          ? Map<String, dynamic>.from(json['engineConfigSnapshot'] as Map)
          : null,
      coverage: json['coverage'] is Map
          ? _coverageFromJson(json['coverage'] as Map)
          : null,
      provenance: json['provenance'] is Map
          ? _provenanceFromJson(json['provenance'] as Map)
          : null,
      costModel: json['costModel'] is Map
          ? _costModelFromJson(json['costModel'] as Map)
          : null,
      totalWealthStats: json['totalWealthStats'] is Map
          ? _statsFromJson(json['totalWealthStats'] as Map)
          : null,
      cumulativeContributions: _d(json, 'cumulativeContributions'),
      cumulativeWithdrawals: _d(json, 'cumulativeWithdrawals'),
      pendingForcedExitCount: _i(json, 'pendingForcedExitCount'),
    );
  }
}

dynamic _jsonDouble(double value) {
  if (value.isFinite) return value;
  if (value.isNaN) return 'NaN';
  return value.isNegative ? '-Infinity' : 'Infinity';
}

double _doubleValue(dynamic value) {
  if (value is num) return value.toDouble();
  return switch (value) {
    'Infinity' => double.infinity,
    '-Infinity' => double.negativeInfinity,
    'NaN' => double.nan,
    _ => 0.0,
  };
}

Map<String, dynamic> _statsToJson(BacktestStats s) => {
  'totalReturnRate': _jsonDouble(s.totalReturnRate),
  'cagr': _jsonDouble(s.cagr),
  'sharpe': _jsonDouble(s.sharpe),
  'sortino': _jsonDouble(s.sortino),
  'calmar': _jsonDouble(s.calmar),
  'maxDrawdownRate': _jsonDouble(s.maxDrawdownRate),
  'maxDrawdownDays': s.maxDrawdownDays,
  'sqn': _jsonDouble(s.sqn),
  'meanProfitPValue': s.meanProfitPValue == null
      ? null
      : _jsonDouble(s.meanProfitPValue!),
  'profitFactor': _jsonDouble(s.profitFactor),
  'winRate': _jsonDouble(s.winRate),
  'maxConsecutiveWins': s.maxConsecutiveWins,
  'maxConsecutiveLosses': s.maxConsecutiveLosses,
  'tradeCount': s.tradeCount,
  'cashBlockedBuys': s.cashBlockedBuys,
  'annualVolatility': _jsonDouble(s.annualVolatility),
  'exposureTimeRate': _jsonDouble(s.exposureTimeRate),
  'avgHoldingDays': _jsonDouble(s.avgHoldingDays),
  'bestTradePnl': _jsonDouble(s.bestTradePnl),
  'worstTradePnl': _jsonDouble(s.worstTradePnl),
  'avgWinPnl': _jsonDouble(s.avgWinPnl),
  'avgLossPnl': _jsonDouble(s.avgLossPnl),
  'expectancy': _jsonDouble(s.expectancy),
  'kellyFraction': _jsonDouble(s.kellyFraction),
  'spanDays': s.spanDays,
  'isAnnualized': s.isAnnualized,
  'winCount': s.winCount,
  'lossCount': s.lossCount,
};

double _d(Map json, String key) => _doubleValue(json[key]);
int _i(Map json, String key) => (json[key] as num?)?.toInt() ?? 0;

BacktestStats _statsFromJson(Map json) => BacktestStats(
  totalReturnRate: _d(json, 'totalReturnRate'),
  cagr: _d(json, 'cagr'),
  sharpe: _d(json, 'sharpe'),
  sortino: _d(json, 'sortino'),
  calmar: _d(json, 'calmar'),
  maxDrawdownRate: _d(json, 'maxDrawdownRate'),
  maxDrawdownDays: _i(json, 'maxDrawdownDays'),
  sqn: _d(json, 'sqn'),
  meanProfitPValue: json['meanProfitPValue'] == null
      ? null
      : _doubleValue(json['meanProfitPValue']),
  profitFactor: _d(json, 'profitFactor'),
  winRate: _d(json, 'winRate'),
  maxConsecutiveWins: _i(json, 'maxConsecutiveWins'),
  maxConsecutiveLosses: _i(json, 'maxConsecutiveLosses'),
  tradeCount: _i(json, 'tradeCount'),
  cashBlockedBuys: _i(json, 'cashBlockedBuys'),
  annualVolatility: _d(json, 'annualVolatility'),
  exposureTimeRate: _d(json, 'exposureTimeRate'),
  avgHoldingDays: _d(json, 'avgHoldingDays'),
  bestTradePnl: _d(json, 'bestTradePnl'),
  worstTradePnl: _d(json, 'worstTradePnl'),
  avgWinPnl: _d(json, 'avgWinPnl'),
  avgLossPnl: _d(json, 'avgLossPnl'),
  expectancy: _d(json, 'expectancy'),
  kellyFraction: _d(json, 'kellyFraction'),
  spanDays: _i(json, 'spanDays'),
  isAnnualized: json['isAnnualized'] as bool? ?? false,
  winCount: _i(json, 'winCount'),
  lossCount: _i(json, 'lossCount'),
);

Map<String, dynamic> _benchmarkToJson(BenchmarkStats b) => {
  'totalReturnRate': _jsonDouble(b.totalReturnRate),
  'cagr': _jsonDouble(b.cagr),
  'maxDrawdownRate': _jsonDouble(b.maxDrawdownRate),
};

BenchmarkStats _benchmarkFromJson(Map json) => BenchmarkStats(
  totalReturnRate: _d(json, 'totalReturnRate'),
  cagr: _d(json, 'cagr'),
  maxDrawdownRate: _d(json, 'maxDrawdownRate'),
);

Map<String, dynamic> _coverageToJson(BacktestDataCoverage value) => {
  'requestedStart': value.requestedStart.toIso8601String(),
  'requestedEnd': value.requestedEnd?.toIso8601String(),
  'availableStart': value.availableStart.toIso8601String(),
  'availableEnd': value.availableEnd.toIso8601String(),
  'effectiveStart': value.effectiveStart.toIso8601String(),
  'effectiveEnd': value.effectiveEnd.toIso8601String(),
  'baselineDate': value.baselineDate.toIso8601String(),
  'engineInputBarCount': value.engineInputBarCount,
  'warmupBarCount': value.warmupBarCount,
  'resultBarCount': value.resultBarCount,
  'largestGapCalendarDays': value.largestGapCalendarDays,
  'issues': value.issues
      .map(
        (e) => {
          'code': e.code,
          'severity': e.severity.name,
          'message': e.message,
        },
      )
      .toList(),
};

DateTime _dateOrEpoch(dynamic value) =>
    DateTime.tryParse(value as String? ?? '') ??
    DateTime.fromMillisecondsSinceEpoch(0);

BacktestDataCoverage _coverageFromJson(Map json) {
  final issues = ((json['issues'] as List?) ?? const [])
      .whereType<Map>()
      .map(
        (e) => BacktestDataIssue(
          code: e['code'] as String? ?? '',
          severity: e['severity'] == BacktestIssueSeverity.blocking.name
              ? BacktestIssueSeverity.blocking
              : BacktestIssueSeverity.warning,
          message: e['message'] as String? ?? '',
        ),
      )
      .toList(growable: false);
  return BacktestDataCoverage(
    requestedStart: _dateOrEpoch(json['requestedStart']),
    requestedEnd: json['requestedEnd'] == null
        ? null
        : _dateOrEpoch(json['requestedEnd']),
    availableStart: _dateOrEpoch(json['availableStart']),
    availableEnd: _dateOrEpoch(json['availableEnd']),
    effectiveStart: _dateOrEpoch(json['effectiveStart']),
    effectiveEnd: _dateOrEpoch(json['effectiveEnd']),
    baselineDate: _dateOrEpoch(json['baselineDate']),
    engineInputBarCount: _i(json, 'engineInputBarCount'),
    warmupBarCount: _i(json, 'warmupBarCount'),
    resultBarCount: _i(json, 'resultBarCount'),
    largestGapCalendarDays: _i(json, 'largestGapCalendarDays'),
    issues: issues,
  );
}

Map<String, dynamic> _provenanceToJson(BacktestDataProvenance value) => {
  'source': value.source,
  'sourceVersion': value.sourceVersion,
  'fetchedAtUtc': value.fetchedAtUtc?.toIso8601String(),
  'marketDataSha256': value.marketDataSha256,
  'engineVersion': value.engineVersion,
};

BacktestDataProvenance _provenanceFromJson(Map json) => BacktestDataProvenance(
  source: json['source'] as String? ?? '',
  sourceVersion: json['sourceVersion'] as String?,
  fetchedAtUtc: json['fetchedAtUtc'] == null
      ? null
      : _dateOrEpoch(json['fetchedAtUtc']).toUtc(),
  marketDataSha256: json['marketDataSha256'] as String? ?? '',
  engineVersion: json['engineVersion'] as String? ?? '',
);

Map<String, dynamic> _costModelToJson(BacktestCostModelSnapshot value) => {
  'model': value.model,
  'baseCommissionRate': value.baseCommissionRate,
  'extraCostPerSideBps': value.extraCostPerSideBps,
  'effectiveCommissionRate': value.effectiveCommissionRate,
  'secFeeRate': value.secFeeRate,
  'valueSource': value.valueSource,
  'calibrationId': value.calibrationId,
  'calibrationPolicyVersion': value.calibrationPolicyVersion,
  'calibrationBrokerScope': value.calibrationBrokerScope,
  'calibrationSymbol': value.calibrationSymbol,
  'calibrationBuySamples': value.calibrationBuySamples,
  'calibrationSellSamples': value.calibrationSellSamples,
  'calibrationBuyP75Bps': value.calibrationBuyP75Bps,
  'calibrationSellP75Bps': value.calibrationSellP75Bps,
  'calibrationQuantile': value.calibrationQuantile,
  'calibratedAtUtc': value.calibratedAtUtc?.toIso8601String(),
};

BacktestCostModelSnapshot _costModelFromJson(Map json) =>
    BacktestCostModelSnapshot(
      model: json['model'] as String? ?? '',
      baseCommissionRate: _d(json, 'baseCommissionRate'),
      extraCostPerSideBps: _d(json, 'extraCostPerSideBps'),
      effectiveCommissionRate: _d(json, 'effectiveCommissionRate'),
      secFeeRate: _d(json, 'secFeeRate'),
      valueSource: json['valueSource'] as String? ?? '',
      calibrationId: json['calibrationId'] as String?,
      calibrationPolicyVersion: json['calibrationPolicyVersion'] as String?,
      calibrationBrokerScope: json['calibrationBrokerScope'] as String?,
      calibrationSymbol: json['calibrationSymbol'] as String?,
      calibrationBuySamples: (json['calibrationBuySamples'] as num?)?.toInt(),
      calibrationSellSamples: (json['calibrationSellSamples'] as num?)?.toInt(),
      calibrationBuyP75Bps: json['calibrationBuyP75Bps'] == null
          ? null
          : _d(json, 'calibrationBuyP75Bps'),
      calibrationSellP75Bps: json['calibrationSellP75Bps'] == null
          ? null
          : _d(json, 'calibrationSellP75Bps'),
      calibrationQuantile: json['calibrationQuantile'] == null
          ? null
          : _d(json, 'calibrationQuantile'),
      calibratedAtUtc: json['calibratedAtUtc'] == null
          ? null
          : _dateOrEpoch(json['calibratedAtUtc']).toUtc(),
    );

/// 백테스트 랩 실행 기록 저장소. `backtest_run_history.json` 하나에 최근
/// [maxEntries]건을 최신순으로 담는다 — 계좌 무관 전역 파일(리플레이 실험
/// 기록은 브로커 스코프 개념이 아니다).
class BacktestRunHistoryStore {
  const BacktestRunHistoryStore();

  static const int maxEntries = 30;
  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String path, Future<T> Function() operation) {
    final previous = _writeLocks[path] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>((_) {}, onError: (_, _) {});
    _writeLocks[path] = tail;
    tail.whenComplete(() {
      if (identical(_writeLocks[path], tail)) _writeLocks.remove(path);
    });
    return result;
  }

  Future<String> _filePath() => AppPaths.backtestRunHistoryFile();

  /// 최신순으로 정렬된 전체 기록.
  Future<List<BacktestRunHistoryEntry>> load() async {
    final raw = await JsonStore.readList(await _filePath());
    if (raw == null) return const [];
    final entries = raw
        .whereType<Map<String, dynamic>>()
        .map(BacktestRunHistoryEntry.fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList();
    entries.sort((a, b) => b.executedAt.compareTo(a.executedAt));
    return entries;
  }

  /// [entry]를 맨 앞에 추가하고 최신 [limit]건만 남긴다(오래된 것은 삭제).
  Future<List<BacktestRunHistoryEntry>> append(
    BacktestRunHistoryEntry entry, {
    int limit = maxEntries,
  }) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final existing = await load();
      final updated = [entry, ...existing].take(limit).toList();
      await _saveAt(path, updated);
      return updated;
    });
  }

  /// [id]에 해당하는 기록 하나를 지운다.
  Future<List<BacktestRunHistoryEntry>> delete(String id) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final existing = await load();
      final updated = existing.where((e) => e.id != id).toList();
      await _saveAt(path, updated);
      return updated;
    });
  }

  Future<void> _saveAt(
    String path,
    List<BacktestRunHistoryEntry> entries,
  ) async {
    await JsonStore.write(path, entries.map((e) => e.toJson()).toList());
  }
}

/// 동파 [DongpaConfig] 주요 필드 요약(비교 UI용). 원본은
/// `lib/domain/dongpa/dongpa_config.dart` — 이 함수는 그 파일을 참조만 하고
/// 절대 수정하지 않는다.
Map<String, num> dongpaConfigSnapshot({
  required int seedSplit,
  required double initialCapital,
  required double safeBuyRate,
  required double safeSellRate,
  required int safeHoldDays,
  required double aggressiveBuyRate,
  required double aggressiveSellRate,
  required int aggressiveHoldDays,
  required int renewalPeriod,
  required double profitCompoundRate,
  required double lossCompoundRate,
  required double commissionRate,
}) => {
  'seedSplit': seedSplit,
  'initialCapital': initialCapital,
  'safeBuyRate': safeBuyRate,
  'safeSellRate': safeSellRate,
  'safeHoldDays': safeHoldDays,
  'aggressiveBuyRate': aggressiveBuyRate,
  'aggressiveSellRate': aggressiveSellRate,
  'aggressiveHoldDays': aggressiveHoldDays,
  'renewalPeriod': renewalPeriod,
  'profitCompoundRate': profitCompoundRate,
  'lossCompoundRate': lossCompoundRate,
  'commissionRate': commissionRate,
};

/// 돌파매매 [BreakoutConfig] 주요 필드 요약(비교 UI용). 원본은
/// `lib/domain/breakout/breakout_config.dart` — 이 함수는 그 파일을 참조만
/// 하고 절대 수정하지 않는다.
Map<String, num> breakoutConfigSnapshot({
  required double initialCapital,
  required int entryChannelDays,
  required int exitChannelDays,
  required int atrPeriod,
  required double riskPerTradeRate,
  required double stopLossAtrMultiple,
  required int maxUnits,
  required double pyramidSpacingAtrMultiple,
  required double commissionRate,
}) => {
  'initialCapital': initialCapital,
  'entryChannelDays': entryChannelDays,
  'exitChannelDays': exitChannelDays,
  'atrPeriod': atrPeriod,
  'riskPerTradeRate': riskPerTradeRate,
  'stopLossAtrMultiple': stopLossAtrMultiple,
  'maxUnits': maxUnits,
  'pyramidSpacingAtrMultiple': pyramidSpacingAtrMultiple,
  'commissionRate': commissionRate,
};

/// 실행 입력의 결정론적 해시(run-card 재현성 계약). 맵 키를 재귀 정렬한
/// canonical JSON의 sha256 앞 16자 — 두 실행이 같은 입력이었는지 즉시 판별할
/// 수 있으면 충분하고, 전체 해시를 UI에 노출하기엔 길다.
String computeBacktestConfigHash({
  required String symbol,
  required DateTime startDate,
  DateTime? endDate,
  required double slippageBps,
  required Map<String, num> configSnapshot,
  Map<String, dynamic>? engineConfigSnapshot,
}) {
  Object? canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: canonical(value[k])};
    }
    if (value is List) return value.map(canonical).toList();
    return value;
  }

  final payload = jsonEncode(
    canonical({
      'symbol': symbol,
      'startDate': startDate.toIso8601String(),
      'endDate': endDate?.toIso8601String(),
      'slippageBps': slippageBps,
      'configSnapshot': configSnapshot,
      'engineConfigSnapshot': engineConfigSnapshot,
    }),
  );
  return sha256.convert(utf8.encode(payload)).toString().substring(0, 16);
}
