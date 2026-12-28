import 'package:collection/collection.dart';

import '../../domain/backtest/backtest_data_contract.dart';
import '../../domain/backtest/backtest_result_review.dart';
import 'backtest_run_history_store.dart';

enum ComparisonBlock {
  selection,
  legacy,
  strategy,
  symbol,
  missingRange,
  period,
  baseline,
  sessions,
  missingMarket,
  market,
  missingEngine,
  engine,
  missingCost,
}

enum ConfigurationMatch { same, different, incomplete }

/// Compare the actual sessions, never the request for "latest". The full
/// market data identifier is compared even if the UI shows a short prefix.
/// Settings and explicit cost differences are intentional experiment inputs.
class BacktestHistoryComparison {
  BacktestHistoryComparison(List<BacktestRunHistoryEntry> records)
    : entries = List.unmodifiable(records);

  final List<BacktestRunHistoryEntry> entries;

  late final Map<ComparisonBlock, List<int>> blocks = _inspect();
  bool get comparable => blocks.isEmpty;
  bool get differentSurcharges =>
      entries.map((e) => e.slippageBps).toSet().length > 1;

  late final ConfigurationMatch configuration = _configuration();

  ConfigurationMatch _configuration() {
    if (entries.isEmpty) return ConfigurationMatch.incomplete;
    const deep = DeepCollectionEquality();
    final reference = entries.first;
    if (entries.any(
      (entry) =>
          entry.strategy != reference.strategy ||
          !deep.equals(entry.configSnapshot, reference.configSnapshot),
    )) {
      return ConfigurationMatch.different;
    }
    final settings = entries
        .map((e) => e.engineConfigSnapshot)
        .whereType<Map<String, dynamic>>()
        .where((snapshot) => snapshot.isNotEmpty)
        .toList();
    if (settings.any((item) => !deep.equals(item, settings.first))) {
      return ConfigurationMatch.different;
    }
    return settings.length == entries.length
        ? ConfigurationMatch.same
        : ConfigurationMatch.incomplete;
  }

  Map<ComparisonBlock, List<int>> _inspect() {
    if (entries.length < 2 ||
        entries.length > 3 ||
        entries.map((e) => e.id).toSet().length != entries.length) {
      return const {ComparisonBlock.selection: []};
    }
    final issues = <ComparisonBlock, List<int>>{};
    final first = entries.first;
    // A missing field is a problem with that row alone. Compare each field
    // against its first usable value, even if the earliest row was incomplete.
    BacktestDataCoverage? base;
    String? market, engine;
    for (final (index, entry) in entries.indexed) {
      void block(ComparisonBlock why) =>
          issues.putIfAbsent(why, () => []).add(index);
      if (entry.strategy != first.strategy) block(ComparisonBlock.strategy);
      if (entry.symbol != first.symbol) block(ComparisonBlock.symbol);
      if (entry.schemaVersion < 2 || entry.schemaVersion > 3) {
        block(ComparisonBlock.legacy);
        continue;
      }
      final range = entry.coverage;
      if (range == null ||
          !range.canExecute ||
          range.resultBarCount <= 0 ||
          tradingDayKey(range.baselineDate) >=
              tradingDayKey(range.effectiveStart) ||
          tradingDayKey(range.effectiveStart) >
              tradingDayKey(range.effectiveEnd)) {
        block(ComparisonBlock.missingRange);
      } else if (base == null) {
        base = range;
      } else {
        if (tradingDayKey(range.effectiveStart) !=
                tradingDayKey(base.effectiveStart) ||
            tradingDayKey(range.effectiveEnd) !=
                tradingDayKey(base.effectiveEnd)) {
          block(ComparisonBlock.period);
        }
        if (tradingDayKey(range.baselineDate) !=
            tradingDayKey(base.baselineDate)) {
          block(ComparisonBlock.baseline);
        }
        if (range.resultBarCount != base.resultBarCount) {
          block(ComparisonBlock.sessions);
        }
      }
      final source = entry.provenance;
      if (source == null || source.marketDataSha256.trim().isEmpty) {
        block(ComparisonBlock.missingMarket);
      } else if (market == null) {
        market = source.marketDataSha256;
      } else if (source.marketDataSha256 != market) {
        block(ComparisonBlock.market);
      }
      if (source == null || source.engineVersion.trim().isEmpty) {
        block(ComparisonBlock.missingEngine);
      } else if (engine == null) {
        engine = source.engineVersion;
      } else if (source.engineVersion != engine) {
        block(ComparisonBlock.engine);
      }
      final cost = entry.costModel;
      if (cost == null ||
          !cost.extraCostPerSideBps.isFinite ||
          cost.extraCostPerSideBps != entry.slippageBps) {
        block(ComparisonBlock.missingCost);
      }
    }
    return Map.unmodifiable(
      issues.map((k, v) => MapEntry(k, List<int>.unmodifiable(v))),
    );
  }
}
