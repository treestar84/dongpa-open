import '../dongpa/dongpa_config.dart';
import 'regime_models.dart';
import 'regime_policy.dart';

/// 백테스트 근거(모듈 D SweepDriver 리플레이 결과). worst-drawdown은 양수 규모로
/// 해석한다 — 값이 클수록 낙폭이 크다(악화).
class BacktestEvidence {
  const BacktestEvidence({
    required this.candidateWorstDrawdown,
    required this.baseWorstDrawdown,
  });

  final double candidateWorstDrawdown;
  final double baseWorstDrawdown;
}

/// 승인 게이트 판정. [violations]는 위반 규칙 키 + 한국어 설명, [checkedRules]는
/// 실제로 평가한 규칙 키 목록.
class RiskGateVerdict {
  RiskGateVerdict({
    required this.approved,
    required List<String> violations,
    required List<String> checkedRules,
  }) : violations = List.unmodifiable(violations),
       checkedRules = List.unmodifiable(checkedRules);

  final bool approved;
  final List<String> violations;
  final List<String> checkedRules;
}

/// 파라미터 변경 제안을 검증하는 결정론적 리스크 승인 게이트(기본 거부 원칙).
///
/// [override]가 통과해야 할 규칙:
///  1. 화이트리스트/clamp: 조정 필드가 허용범위 내 (화이트리스트는 타입으로 강제됨).
///  2. 변경폭 제한: seedSplit ±1스텝, 7일 내 재변경 금지, 매수율 ±20% 이내.
///  3. 보유중(currentHoldingQty>0) seedSplit 축소(값 감소) 금지 — 시즌 카운터 무결성.
///  4. 백테스트 근거 필수(없으면 기본 거부), 있고 worst-drawdown 악화면 거부.
RiskGateVerdict evaluateOverride({
  required DongpaParamOverride override,
  required DongpaConfig current,
  required int currentHoldingQty,
  DateTime? lastAppliedAt,
  required DateTime asOf,
  BacktestEvidence? evidence,
}) {
  // 변경 없음 → 적용 불필요, 규칙 평가 생략.
  if (override.isEmpty) {
    return RiskGateVerdict(
      approved: true,
      violations: const [],
      checkedRules: const ['no_change'],
    );
  }

  final checkedRules = <String>[];
  final violations = <String>[];

  // 규칙 1: clamp 허용범위.
  checkedRules.add('whitelist_clamp');
  final seedSplit = override.seedSplit;
  if (seedSplit != null &&
      (seedSplit < RegimePolicy.seedSplitMin ||
          seedSplit > RegimePolicy.seedSplitMax)) {
    violations.add(
      'clamp_seed_split: seedSplit $seedSplit 이 허용범위'
      '(${RegimePolicy.seedSplitMin}~${RegimePolicy.seedSplitMax})를 벗어남',
    );
  }
  final buyRate = override.aggressiveBuyRate;
  if (buyRate != null &&
      (buyRate < RegimePolicy.buyRateMin ||
          buyRate > RegimePolicy.buyRateMax)) {
    violations.add(
      'clamp_buy_rate: 매수율 $buyRate 이 허용범위'
      '(${RegimePolicy.buyRateMin}~${RegimePolicy.buyRateMax})를 벗어남',
    );
  }
  for (final entry in <String, int?>{
    'safe_hold_days': override.safeHoldDays,
    'aggressive_hold_days': override.aggressiveHoldDays,
  }.entries) {
    final days = entry.value;
    if (days != null &&
        (days < RegimePolicy.holdDaysMin || days > RegimePolicy.holdDaysMax)) {
      violations.add(
        'clamp_${entry.key}: 보유일 $days 이 허용범위'
        '(${RegimePolicy.holdDaysMin}~${RegimePolicy.holdDaysMax})를 벗어남',
      );
    }
  }

  // 규칙 2: 변경폭 제한.
  checkedRules.add('change_magnitude');
  if (seedSplit != null) {
    final step = (seedSplit - current.seedSplit).abs();
    if (step > 1) {
      violations.add('seed_split_step: seedSplit 변경폭 $step 스텝 > 주당 1스텝 한도');
    }
    if (seedSplit != current.seedSplit &&
        lastAppliedAt != null &&
        asOf.difference(lastAppliedAt).inDays < 7) {
      violations.add('seed_split_weekly: 최근 7일 내 seedSplit 재변경 불가');
    }
  }
  if (buyRate != null && current.aggressiveBuyRate > 0) {
    final change =
        ((buyRate - current.aggressiveBuyRate) / current.aggressiveBuyRate)
            .abs();
    if (change > 0.20 + 1e-9) {
      violations.add(
        'buy_rate_magnitude: 매수율 변경폭 ${(change * 100).round()}% > 20% 한도',
      );
    }
  }

  // 규칙 3: 보유중 seedSplit 축소 금지 (남은시드 = 시드분할−보유수 무결성 보호).
  checkedRules.add('holding_seed_split');
  if (currentHoldingQty > 0 &&
      seedSplit != null &&
      seedSplit < current.seedSplit) {
    violations.add(
      'holding_seed_split_reduce: 보유 포지션($currentHoldingQty주) 존재 중 '
      'seedSplit 축소($seedSplit<${current.seedSplit}) 불가 — 진행 웨이브/시즌 무결성',
    );
  }

  // 규칙 4: 백테스트 근거 (Maker/Checker — 검증자 기본 거부).
  checkedRules.add('backtest_evidence');
  if (evidence == null) {
    violations.add('evidence_required: 백테스트 근거 필요 (검증자 기본 거부)');
  } else if (evidence.candidateWorstDrawdown >
      evidence.baseWorstDrawdown + 1e-12) {
    violations.add(
      'drawdown_regression: 후보 최악낙폭 ${evidence.candidateWorstDrawdown} '
      '> 기준 ${evidence.baseWorstDrawdown} (악화)',
    );
  }

  return RiskGateVerdict(
    approved: violations.isEmpty,
    violations: violations,
    checkedRules: checkedRules,
  );
}
