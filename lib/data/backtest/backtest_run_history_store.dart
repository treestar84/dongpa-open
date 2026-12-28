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

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';

import '../../core/error.dart';
import '../../domain/backtest/backtest_result_review.dart';
import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_data_contract.dart';
import '../../domain/backtest/backtest_stats.dart';
import '../../domain/backtest/benchmark.dart';
import '../../domain/backtest/monte_carlo.dart';
import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

part 'backtest_history_reader.dart';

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

  factory BacktestHistoryMonteCarloSummary.fromJson(
    Map<String, dynamic> json,
  ) => _monteCarloFromJson(json);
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
    this.sourceRevision,
  });

  /// Only the summary and immutable settings go into history. The complete
  /// engine settings distinguish V2 runs with different later periods.
  factory BacktestRunHistoryEntry.fromPrepared(
    PreparedBacktestRun prepared,
    BacktestRunResult result, {
    required DateTime now,
  }) {
    final scenario = prepared.scenario;
    final dongpaBaseConfig = prepared.dongpaConfig;
    final dongpaV2Settings = prepared.dongpaV2Settings;
    final breakoutBaseConfig = prepared.breakoutConfig;
    final configSnapshot = switch (scenario.strategy) {
      BacktestStrategy.dongpa => dongpaConfigSnapshot(
        seedSplit: dongpaBaseConfig!.seedSplit,
        initialCapital: dongpaBaseConfig.initialCapital,
        safeBuyRate: dongpaBaseConfig.safeBuyRate,
        safeSellRate: dongpaBaseConfig.safeSellRate,
        safeHoldDays: dongpaBaseConfig.safeHoldDays,
        aggressiveBuyRate: dongpaBaseConfig.aggressiveBuyRate,
        aggressiveSellRate: dongpaBaseConfig.aggressiveSellRate,
        aggressiveHoldDays: dongpaBaseConfig.aggressiveHoldDays,
        renewalPeriod: dongpaBaseConfig.renewalPeriod,
        profitCompoundRate: dongpaBaseConfig.profitCompoundRate,
        lossCompoundRate: dongpaBaseConfig.lossCompoundRate,
        commissionRate: dongpaBaseConfig.commissionRate,
      ),
      BacktestStrategy.dongpaV2 => _dongpaV2ConfigSnapshot(
        dongpaV2Settings!,
        scenario.startDate,
      ),
      BacktestStrategy.breakout => breakoutConfigSnapshot(
        initialCapital: breakoutBaseConfig!.initialCapital,
        entryChannelDays: breakoutBaseConfig.entryChannelDays,
        exitChannelDays: breakoutBaseConfig.exitChannelDays,
        atrPeriod: breakoutBaseConfig.atrPeriod,
        riskPerTradeRate: breakoutBaseConfig.riskPerTradeRate,
        stopLossAtrMultiple: breakoutBaseConfig.stopLossAtrMultiple,
        maxUnits: breakoutBaseConfig.maxUnits,
        pyramidSpacingAtrMultiple: breakoutBaseConfig.pyramidSpacingAtrMultiple,
        commissionRate: breakoutBaseConfig.commissionRate,
      ),
    };

    final engineConfig = switch (scenario.strategy) {
      BacktestStrategy.dongpa => dongpaBaseConfig!.toJson(),
      BacktestStrategy.dongpaV2 => dongpaV2Settings!.toJson(),
      BacktestStrategy.breakout => breakoutBaseConfig!.toJson(),
    };
    return BacktestRunHistoryEntry(
      id: now.microsecondsSinceEpoch.toString(),
      executedAt: now.toUtc(),
      strategy: scenario.strategy,
      symbol: scenario.symbol,
      startDate: scenario.startDate,
      endDate: scenario.endDate,
      slippageBps: scenario.extraCostPerSideBps,
      configSnapshot: configSnapshot,
      configHash: computeBacktestConfigHash(
        symbol: scenario.symbol,
        startDate: scenario.startDate,
        endDate: scenario.endDate,
        slippageBps: scenario.extraCostPerSideBps,
        configSnapshot: configSnapshot,
        engineConfigSnapshot: engineConfig,
      ),
      stats: result.stats,
      benchmark: result.benchmark,
      monteCarlo: result.monteCarlo == null
          ? null
          : BacktestHistoryMonteCarloSummary.fromResult(result.monteCarlo!),
      schemaVersion:
          result.coverage != null &&
              result.provenance != null &&
              result.costModel != null
          ? 3
          : 1,
      // Prepared configs already include the one-way surcharge.
      engineConfigSnapshot: engineConfig,
      coverage: result.coverage,
      provenance: result.provenance,
      costModel: result.costModel,
      totalWealthStats: result.totalWealthStats,
      cumulativeContributions: result.cumulativeContributions,
      cumulativeWithdrawals: result.cumulativeWithdrawals,
      pendingForcedExitCount: result.pendingForcedExitCount,
    );
  }

  /// 실행 입력(설정 스냅샷·기간·비용)의 결정론적 해시 — 두 실행이 같은
  /// 입력이었는지 사후 감사에서 즉시 판별한다(run-card 재현성 계약).
  /// 레거시 기록은 null.
  final String? configHash;

  /// Only used to check deletion and selection against the exact loaded row.
  /// It includes unknown fields, and is neither persisted nor displayed.
  final String? sourceRevision;

  bool sameRecord(BacktestRunHistoryEntry other) {
    if (id != other.id) return false;
    if (sourceRevision != null || other.sourceRevision != null) {
      return sourceRevision == other.sourceRevision;
    }
    return const DeepCollectionEquality().equals(toJson(), other.toJson());
  }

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

  factory BacktestRunHistoryEntry.fromJson(Map<String, dynamic> json) =>
      _readEntry(json);
}

dynamic _jsonDouble(double value) {
  if (value.isFinite) return value;
  if (value.isNaN) return 'NaN';
  return value.isNegative ? '-Infinity' : 'Infinity';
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

Map<String, dynamic> _benchmarkToJson(BenchmarkStats b) => {
  'totalReturnRate': _jsonDouble(b.totalReturnRate),
  'cagr': _jsonDouble(b.cagr),
  'maxDrawdownRate': _jsonDouble(b.maxDrawdownRate),
};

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

Map<String, dynamic> _provenanceToJson(BacktestDataProvenance value) => {
  'source': value.source,
  'sourceVersion': value.sourceVersion,
  'fetchedAtUtc': value.fetchedAtUtc?.toIso8601String(),
  'marketDataSha256': value.marketDataSha256,
  'engineVersion': value.engineVersion,
};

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

/// A first run is an empty writable list. An unreadable file is not.
class BacktestHistoryRead
    extends UnmodifiableListView<BacktestRunHistoryEntry> {
  BacktestHistoryRead(
    Iterable<BacktestRunHistoryEntry> entries, {
    this.rejected = 0,
    this.unreadable = false,
  }) : super(List<BacktestRunHistoryEntry>.unmodifiable(entries));
  final int rejected;
  final bool unreadable;
  bool get blocked => unreadable || rejected > 0;
}

typedef _HistoryFile = ({
  BacktestHistoryRead state,
  Map<String, Map<String, dynamic>> raw,
});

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

  Future<_HistoryFile> _readAt(String path) async {
    final List<dynamic> list;
    try {
      list = await JsonStore.readListStrict(path) ?? const [];
    } on StorageError {
      return (
        state: BacktestHistoryRead(const [], unreadable: true),
        raw: const <String, Map<String, dynamic>>{},
      );
    }
    final counts = <String, int>{};
    // Count IDs even on invalid rows. A malformed duplicate makes the
    // otherwise valid occurrence ambiguous too.
    for (final row in list) {
      if (row is Map && row['id'] is String) {
        final id = row['id'] as String;
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    final raw = <String, Map<String, dynamic>>{};
    final entries = <BacktestRunHistoryEntry>[];
    for (final row in list) {
      if (row is! Map<String, dynamic> || counts[row['id']] != 1) continue;
      try {
        final entry = BacktestRunHistoryEntry.fromJson(row);
        entries.add(entry);
        raw[entry.id] = row;
      } on FormatException {
        // Keep the source untouched and expose only the rejection count.
      }
    }
    entries.sort(_newestFirst);
    return (
      state: BacktestHistoryRead(
        entries,
        rejected: list.length - entries.length,
      ),
      raw: raw,
    );
  }

  static int _newestFirst(
    BacktestRunHistoryEntry a,
    BacktestRunHistoryEntry b,
  ) {
    final time = b.executedAt.compareTo(a.executedAt);
    return time == 0 ? b.id.compareTo(a.id) : time;
  }

  /// Partial reads are useful for inspection but cannot authorize writes.
  Future<BacktestHistoryRead> load() async {
    final path = await _filePath();
    return _serialized(path, () async => (await _readAt(path)).state);
  }

  Future<_HistoryFile> _writable(String path) async {
    final current = await _readAt(path);
    if (current.state.blocked) {
      throw const StorageError('실행 기록을 복구한 뒤 다시 시도하세요.');
    }
    return current;
  }

  Future<List<BacktestRunHistoryEntry>> append(
    BacktestRunHistoryEntry entry, {
    int limit = maxEntries,
  }) async {
    RangeError.checkValueInInterval(limit, 1, maxEntries, 'limit');
    final path = await _filePath();
    return _serialized(path, () async {
      final file = await _writable(path);
      if (file.raw.containsKey(entry.id)) {
        throw const StorageError('이미 같은 실행 기록이 있습니다.');
      }
      final encoded = entry.toJson();
      final BacktestRunHistoryEntry checked;
      try {
        checked = BacktestRunHistoryEntry.fromJson(encoded);
      } on FormatException {
        throw const StorageError('새 실행 기록의 내용을 확인할 수 없습니다.');
      }
      final sorted = [checked, ...file.state]..sort(_newestFirst);
      final updated = BacktestHistoryRead(sorted.take(limit));
      file.raw[entry.id] = encoded;
      await _saveAt(path, updated, file.raw);
      return updated;
    });
  }

  Future<List<BacktestRunHistoryEntry>> delete(
    String id, {
    BacktestRunHistoryEntry? expected,
  }) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final file = await _writable(path);
      final row = file.state.where((e) => e.id == id).firstOrNull;
      if (expected != null && (row == null || !expected.sameRecord(row))) {
        throw const StorageError('선택한 실행 기록이 변경됐습니다. 다시 확인하세요.');
      }
      if (row == null) return file.state;
      final updated = BacktestHistoryRead(file.state.where((e) => e.id != id));
      await _saveAt(path, updated, file.raw);
      return updated;
    });
  }

  // Unknown extension fields and absent legacy fields survive an unrelated
  // append or delete. Re-encoding all rows via toJson would discard them.
  Future<void> _saveAt(
    String path,
    BacktestHistoryRead entries,
    Map<String, Map<String, dynamic>> raw,
  ) async {
    try {
      await JsonStore.write(path, [
        for (final e in entries) raw[e.id]!,
      ], sensitive: true);
    } on StorageError {
      throw const StorageError('실행 기록을 저장하지 못했습니다.');
    }
  }
}

Map<String, num> _dongpaV2ConfigSnapshot(
  DongpaV2Settings settings,
  DateTime startDate,
) {
  final period = settings.effectiveAt(startDate);
  return {
    'initialCapital': settings.initialCapital,
    'maxHorses': period.maxHorses,
    'safeBuyRate': period.safeBuyRate,
    'safeSellRate': period.safeSellRate,
    'safeHoldDays': period.safeHoldDays,
    'aggressiveBuyRate': period.aggressiveBuyRate,
    'aggressiveSellRate': period.aggressiveSellRate,
    'aggressiveHoldDays': period.aggressiveHoldDays,
    'renewalPeriod': period.renewalPeriod,
    'profitCompoundRate': period.profitCompoundRate,
    'lossCompoundRate': period.lossCompoundRate,
    'monthlyWithdrawalRate': period.monthlyWithdrawalRate,
    'commissionRate': period.commissionRate,
    'secFeeRate': period.secFeeRate,
  };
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
