import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/nyse/nyse_calendar_store.dart';
import '../data/backtest/sweep_driver.dart';
import '../domain/backtest/sweep_models.dart';
import '../domain/regime/regime_models.dart';
import '../domain/regime/risk_gate.dart';
import 'dongpa_provider.dart';

/// 후보 override 하나에 대한 [BacktestEvidence]를 만드는 함수 시그니처.
/// 테스트는 [regimeEvidenceBuilderProvider]를 override해 실제 스윕 없이
/// 통제된 근거(승인/거부)를 주입한다.
typedef RegimeEvidenceBuilder =
    Future<BacktestEvidence?> Function(DongpaParamOverride override);

/// L2 confirm 흐름 ①단계: 제안 override를 단일 후보로 [runSweep] 1회 리플레이해
/// 후보 vs base의 worst-drawdown을 [BacktestEvidence]로 만든다.
///
/// override의 조정 필드만 스윕 축으로 세팅하므로 그리드는 정확히 후보 1개다.
/// 자동 적용은 없다(report-only) — 결과는 RiskGate 근거로만 쓰인다.
final regimeEvidenceBuilderProvider = Provider<RegimeEvidenceBuilder>((ref) {
  return (override) async {
    final base = await ref.read(dongpaConfigProvider.future);
    final state = await ref.read(dongpaStateProvider.future);
    final prices = state.prices
        .map((bar) => (bar.date, bar.close))
        .toList(growable: false);
    if (prices.isEmpty) return null;

    final today = dongpaOperatingDate(base, now: ref.read(dongpaNowProvider));
    final spec = SweepSpec(
      seedSplits: override.seedSplit != null ? [override.seedSplit!] : const [],
      aggressiveBuyRates: override.aggressiveBuyRate != null
          ? [override.aggressiveBuyRate!]
          : const [],
      safeHoldDaysList: override.safeHoldDays != null
          ? [override.safeHoldDays!]
          : const [],
      aggressiveHoldDaysList: override.aggressiveHoldDays != null
          ? [override.aggressiveHoldDays!]
          : const [],
      objective: SweepObjective.maxDrawdown,
    );

    final result = await runSweep(
      spec: spec,
      baseConfig: base,
      prices: prices,
      weekModes: state.weekModes,
      holidays: NyseCalendarStore.holidays,
      today: today,
    );
    final candidate = result.rows.isEmpty ? result.baseRow : result.rows.first;
    return BacktestEvidence(
      candidateWorstDrawdown: candidate.stats.maxDrawdownRate,
      baseWorstDrawdown: result.baseRow.stats.maxDrawdownRate,
    );
  };
});
