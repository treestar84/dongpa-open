/// 큰루프 배분 계산(§5) — 순수 함수 [computeAllocationPlan].
///
/// 폐형식(순환 없음, C1 해소):
/// ```text
/// σ_target = (dial/100) × 0.20
/// n_i = (b_i/σ_i) / Σ_j(b_j/σ_j)      # 활성 위험 루프만
/// σ_rp = Σ_i (n_i × σ_i)
/// k    = (σ_target × drawdownFactor) / σ_rp
/// w_i  = n_i × min(k, 1 − BOND_FLOOR)
/// w_bond = 1 − Σ w_i                    # 항상 ≥ BOND_FLOOR
/// ```
/// I/O 없음. DateTime.now()/Random 사용 금지 — 시각·플랜ID는 호출자가 주입한다.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'bigloop_models.dart';
import 'market_assessment.dart';

/// §5.2 상수: k 상한 계산에 쓰이는 채권 최소 비중.
const double bondFloor = 0.15;

/// bond_sgov 전략 ID(§3).
const String bondStrategyId = 'bond_sgov';

/// 방어 슬리브 전략 ID.
const String bondIefStrategyId = 'bond_ief';
const String goldGldStrategyId = 'gold_gld';

/// A risk sleeve may receive one budget. Defensive sleeves receive the residual.
String? riskBudgetProblem(List<RiskBudget> budgets) {
  final ids = <String>{};
  const defense = {bondStrategyId, bondIefStrategyId, goldGldStrategyId};
  var total = 0.0;
  for (final b in budgets) {
    final id = b.strategyId;
    if (id.trim().isEmpty ||
        id != id.trim() ||
        defense.contains(id) ||
        !ids.add(id)) {
      return '위험 예산의 전략을 확인하세요. 빈 이름, 중복 전략 또는 방어 자산이 포함되어 있습니다.';
    }
    if (!b.budget.isFinite || b.budget < 0) {
      return '전략별 위험 예산은 0 이상의 유한한 수여야 합니다.';
    }
    total += b.budget;
  }
  return total.isFinite ? null : '위험 예산 합계를 확인하세요.';
}

/// 국면→방어분배 표. 각 행은 {sgov, ief, gld}
/// 비중 합이 1.0인 분배 비율이다. riskOn은 매트릭스가 개입하지 않는 국면이라
/// 표에 없다(호출부에서 별도 처리).
const Map<String, Map<String, double>> _defenseSplitTable = {
  'constructive': {
    bondStrategyId: 0.60,
    bondIefStrategyId: 0.30,
    goldGldStrategyId: 0.10,
  },
  'neutral': {
    bondStrategyId: 0.50,
    bondIefStrategyId: 0.30,
    goldGldStrategyId: 0.20,
  },
  'defensive': {
    bondStrategyId: 0.40,
    bondIefStrategyId: 0.35,
    goldGldStrategyId: 0.25,
  },
  'riskOff': {
    bondStrategyId: 0.50,
    bondIefStrategyId: 0.25,
    goldGldStrategyId: 0.25,
  },
};

/// [bondWeight](§5.2의 잔여 방어 비중 전체)를 국면([regimeLevel])에 따라
/// {bond_sgov, bond_ief, gold_gld}로 분배한다.
///
/// [verifiedDefenseSymbols]에 `bond_ief`/`gold_gld`가 없으면(M0 KIS LOC 미실측,
/// fail-closed 기본값) 국면과 무관하게 전액 `bond_sgov`로 간다 — 이 덕분에
/// 기존(방어 슬리브 확장 이전) 골든 테스트가 무변경으로 통과하고, 배분 계산
/// 레벨에서도 미검증 자산에 자본이 배정되지 않는 이중 안전장치가 된다.
/// riskOn 국면(또는 인식 불가한 레짐 문자열)은 매트릭스가 개입하지 않고
/// 전액 bond_sgov로 유지한다.
Map<String, double> computeDefenseSplit({
  required double bondWeight,
  required String regimeLevel,
  required Set<String> verifiedDefenseSymbols,
}) {
  final verifiedIef = verifiedDefenseSymbols.contains(bondIefStrategyId);
  final verifiedGld = verifiedDefenseSymbols.contains(goldGldStrategyId);
  final row = _defenseSplitTable[regimeLevel];

  if (!verifiedIef && !verifiedGld || row == null) {
    return {
      bondStrategyId: bondWeight,
      bondIefStrategyId: 0.0,
      goldGldStrategyId: 0.0,
    };
  }

  // 부분 검증(둘 중 하나만 locVerified)이면 미검증 자산의 몫을 sgov로 되돌린다
  // — 표 비율 자체를 재정규화하지 않는다(fail-closed, 검증 안 된 자산에는
  // 어떤 경우에도 자본을 배정하지 않는다는 불변조건을 최우선한다).
  final iefWeight = verifiedIef ? row[bondIefStrategyId]! : 0.0;
  final gldWeight = verifiedGld ? row[goldGldStrategyId]! : 0.0;
  final sgovWeight =
      row[bondStrategyId]! +
      (verifiedIef ? 0.0 : row[bondIefStrategyId]!) +
      (verifiedGld ? 0.0 : row[goldGldStrategyId]!);

  return {
    bondStrategyId: bondWeight * sgovWeight,
    bondIefStrategyId: bondWeight * iefWeight,
    goldGldStrategyId: bondWeight * gldWeight,
  };
}

/// §5.4 밴드 임계(비중 기준, 5%p).
const double allocationBandThreshold = 0.05;

/// §5.5 기본 리스크 예산(위험 루프만, 합 1.0) — b 정규화가 불가할 때 폴백.
/// 초기 비중의 적합성은 별도 검증이 필요하다.
const Map<String, double> defaultRiskBudgets = {
  'dongpa_soxl': 0.45,
  'dongpa_tqqq': 0.25,
  'breakout_soxl': 0.30,
};

const String _operatingRunMode = 'operating';

/// 다이얼·리스크 예산·시장 상태로부터 [AllocationPlan]을 산출한다.
///
/// [totalCapital] ≤ 0 이거나 비유한이면 플랜 생성을 거부하고 `null`을 반환한다
/// (REQ-014 — fail-closed, "플랜 없음"이 안전한 기본 상태).
/// [drawdownFactor]가 (0,1] 밖이거나 비유한이면 0.25로 대체하고 rationale에 남긴다
/// (REQ-015). [planIdSeed]는 호출자가 만든 결정적 ID 문자열이며 이 함수는 그대로
/// planId로 사용한다 — DateTime.now()로 생성하지 않는다.
AllocationPlan? computeAllocationPlan({
  required int dial,
  required List<RiskBudget> riskBudgets,
  required Map<String, double> sigmaByStrategy,
  required double totalCapital,
  required double drawdownFactor,
  required Map<String, double> currentNotionalByStrategy,
  required Map<String, String> runModeByStrategy,
  required DateTime asOf,
  required String planIdSeed,
  MarketAssessment? marketReview,
  String regimeLevel = 'neutral',
  Set<String> verifiedDefenseSymbols = const {},
}) {
  // REQ-014: 총자본 이상치는 플랜 생성 자체를 거부한다.
  if (!totalCapital.isFinite ||
      totalCapital <= 0 ||
      riskBudgetProblem(riskBudgets) != null) {
    return null;
  }

  final rationale = <String>[];

  final clampedDial = dial.clamp(0, 100);
  if (marketReview != null &&
      (marketReview.abstained || !marketReview.evidence.validAt(asOf))) {
    return null;
  }
  final riskScale = marketReview?.riskScale ?? 1.0;
  final sigmaTarget = (clampedDial / 100) * 0.20 * riskScale;
  rationale.add(
    'σ_target = dial($clampedDial/100) × 0.20${marketReview == null ? "" : " × $riskScale"} = ${_fmt(sigmaTarget)}',
  );

  // REQ-015: drawdownFactor 이상치는 0.25로 대체한다.
  var ddf = drawdownFactor;
  if (!ddf.isFinite || ddf <= 0 || ddf > 1) {
    rationale.add('drawdownFactor 이상치($drawdownFactor) → 0.25로 대체');
    ddf = 0.25;
  }

  // REQ-003: 위험 루프만 대상으로 b 합 1.0 정규화. 합 0 → 수동 기본 예산 폴백.
  final rawBSum = riskBudgets.fold<double>(0.0, (s, b) => s + b.budget);
  final Map<String, double> normalizedB;
  if (marketReview != null && rawBSum == 0) {
    normalizedB = const {};
  } else if (rawBSum == 0) {
    rationale.add('리스크 예산 합이 0이라 등록된 기본 예산으로 폴백');
    normalizedB = Map.of(defaultRiskBudgets);
  } else {
    normalizedB = {
      for (final b in riskBudgets) b.strategyId: b.budget / rawBSum,
    };
  }

  // 활성 위험 루프 판별: runMode == operating 이고 σ가 유효(양수·유한)한 루프만
  // (REQ-016/M7 — 무효 σ·비활성 루프는 n 정규화 집합 진입 전에 제외).
  final activeIds = <String>[];
  for (final b in riskBudgets) {
    final sigma = sigmaByStrategy[b.strategyId];
    final runMode = runModeByStrategy[b.strategyId];
    final isOperating = runMode == _operatingRunMode;
    final validSigma = sigma != null && sigma > 0 && sigma.isFinite;
    if (isOperating && validSigma) {
      activeIds.add(b.strategyId);
    } else if (!isOperating) {
      rationale.add(
        '${b.strategyId}: runMode=$runMode(operating 아님) → 제외, enroll 제안',
      );
    } else {
      rationale.add('${b.strategyId}: σ 무효($sigma) → 제외, enroll 제안');
    }
  }

  // n_i = (b_i/σ_i) / Σ_j(b_j/σ_j) — 활성 루프만의 정규화 가중(REQ-010, 출력 w와 무관).
  final ratios = <String, double>{};
  var ratioSum = 0.0;
  for (final id in activeIds) {
    final budget = normalizedB[id] ?? 0.0;
    if (marketReview != null &&
        budget > 0 &&
        !marketReview.scores.containsKey(id)) {
      return null;
    }
    final score = marketReview == null ? 1.0 : marketReview.scores[id] ?? 0.0;
    final r = budget * score / sigmaByStrategy[id]!;
    ratios[id] = r;
    ratioSum += r;
  }
  final activeUsable =
      activeIds.isNotEmpty && ratioSum.isFinite && ratioSum > 0;
  if (activeIds.isNotEmpty && !activeUsable) {
    rationale.add('활성 루프 예산 합이 0/비유한이라 전액 bond로 처리');
  }
  if (activeIds.isEmpty) {
    rationale.add('활성 위험 루프 없음 → 전액 bond 플랜(REQ-016)');
  }

  final n = <String, double>{};
  var sigmaRp = 0.0;
  var k = 0.0;
  if (activeUsable) {
    for (final id in activeIds) {
      n[id] = ratios[id]! / ratioSum;
    }
    for (final id in activeIds) {
      sigmaRp += n[id]! * sigmaByStrategy[id]!;
    }
    k = (sigmaTarget * ddf) / sigmaRp;
    final riskCeiling = (1 - bondFloor) * riskScale;
    final kCapped = k < riskCeiling ? k : riskCeiling;
    rationale.add(
      'k = (σ_target × drawdownFactor) / σ_rp = ${_fmt(k)}'
      '${kCapped != k ? " → 상한 ${_fmt(kCapped)}로 캡" : ""}',
    );
    k = kCapped;
  }

  final targetWeights = <String, double>{};
  var totalRiskWeight = 0.0;
  if (activeUsable) {
    for (final id in activeIds) {
      final w = n[id]! * k;
      targetWeights[id] = w;
      totalRiskWeight += w;
    }
  }
  final bySymbol = <String, double>{};
  if (marketReview != null) {
    rationale.addAll(marketReview.audit);
    for (final sleeve in marketReview.evidence.policy.sleeves) {
      bySymbol.update(
        sleeve.symbol,
        (w) => w + (targetWeights[sleeve.id] ?? 0),
        ifAbsent: () => targetWeights[sleeve.id] ?? 0,
      );
    }
  }
  final bondWeight = 1.0 - totalRiskWeight;

  final allocations = <PlannedAllocation>[];
  for (final b in riskBudgets) {
    final isActive = activeIds.contains(b.strategyId);
    final targetWeight = isActive ? (targetWeights[b.strategyId] ?? 0.0) : 0.0;
    final targetNotional = targetWeight * totalCapital;
    final currentNotional = currentNotionalByStrategy[b.strategyId] ?? 0.0;
    final currentWeight = currentNotional / totalCapital;
    final withinBand =
        (targetWeight - currentWeight).abs() <= allocationBandThreshold;

    final AllocationAction action;
    if (!isActive) {
      // 비활성 루프는 항상 enroll 제안만(§5.2) — 밴드/증감 판정 대상이 아니다.
      action = AllocationAction.enroll;
    } else if (targetWeight == 0 && currentNotional > 0) {
      action = AllocationAction.retire;
    } else if (withinBand) {
      action = AllocationAction.hold;
    } else if (targetWeight > currentWeight) {
      action = AllocationAction.increase;
    } else {
      action = AllocationAction.decrease;
    }

    allocations.add(
      PlannedAllocation(
        strategyId: b.strategyId,
        targetWeight: targetWeight,
        targetNotional: targetNotional,
        currentNotional: currentNotional,
        withinBand: withinBand,
        action: action,
      ),
    );
  }

  // 방어 슬리브: 잔여(bondWeight) 흡수, 항상 ≥ BOND_FLOOR(k 상한 덕분).
  // 국면 분배 — locVerified 안 된 자산은
  // computeDefenseSplit이 자동으로 sgov에 되돌린다(fail-closed).
  final defenseSplit = computeDefenseSplit(
    bondWeight: bondWeight,
    regimeLevel: regimeLevel,
    verifiedDefenseSymbols: verifiedDefenseSymbols,
  );
  for (final entry in defenseSplit.entries) {
    final strategyId = entry.key;
    final weight = entry.value;
    final currentNotional = currentNotionalByStrategy[strategyId] ?? 0.0;
    final currentWeight = currentNotional / totalCapital;
    final withinBand =
        (weight - currentWeight).abs() <= allocationBandThreshold;
    final AllocationAction action;
    if (withinBand) {
      action = AllocationAction.hold;
    } else if (weight > currentWeight) {
      action = AllocationAction.increase;
    } else {
      action = AllocationAction.decrease;
    }
    allocations.add(
      PlannedAllocation(
        strategyId: strategyId,
        targetWeight: weight,
        targetNotional: weight * totalCapital,
        currentNotional: currentNotional,
        withinBand: withinBand,
        action: action,
      ),
    );
  }

  final inputsHash = _computeInputsHash(
    dial: dial,
    riskBudgets: riskBudgets,
    sigmaByStrategy: sigmaByStrategy,
    totalCapital: totalCapital,
    drawdownFactor: drawdownFactor,
    currentNotionalByStrategy: currentNotionalByStrategy,
    runModeByStrategy: runModeByStrategy,
    regimeLevel: regimeLevel,
    verifiedDefenseSymbols: verifiedDefenseSymbols,
    marketReview: marketReview,
  );

  return AllocationPlan(
    planId: planIdSeed,
    asOf: asOf,
    dialValue: clampedDial,
    sigmaTarget: sigmaTarget,
    drawdownFactor: ddf,
    totalCapital: totalCapital,
    allocations: allocations,
    instrumentWeights: bySymbol,
    archivedMarketDecision: marketReview?.archivedDecision,
    rationale: rationale,
    verdict: AllocationVerdict.proposed,
    inputsHash: inputsHash,
  );
}

/// 경제적 입력의 canonical JSON sha256(REQ-004). 맵은 키 정렬로 순회 순서 의존을
/// 제거한다. asOf·planIdSeed는 **의도적으로 제외**한다 — 해시는 "같은 경제적
/// 입력인가"의 판별자이며, 재계산 시각이 달라도 입력이 같으면 같은 해시여야
/// REQ-050(동일 입력 재제안 생략)과 REQ-056(승인 시점 해시 재검)이 성립한다.
String _computeInputsHash({
  required int dial,
  required List<RiskBudget> riskBudgets,
  required Map<String, double> sigmaByStrategy,
  required double totalCapital,
  required double drawdownFactor,
  required Map<String, double> currentNotionalByStrategy,
  required Map<String, String> runModeByStrategy,
  required String regimeLevel,
  required Set<String> verifiedDefenseSymbols,
  required MarketAssessment? marketReview,
}) {
  final sortedBudgets = riskBudgets.toList()
    ..sort((a, b) => a.strategyId.compareTo(b.strategyId));
  final sortedVerified = verifiedDefenseSymbols.toList()..sort();
  final canonical = <String, dynamic>{
    'dial': dial,
    'risk_budgets': [for (final b in sortedBudgets) b.toJson()],
    'sigma': _sortedMap(sigmaByStrategy),
    'total_capital': totalCapital,
    'drawdown_factor': drawdownFactor,
    'current_notional': _sortedMap(currentNotionalByStrategy),
    'run_mode': _sortedMap(runModeByStrategy),
    'regime_level': regimeLevel,
    'verified_defense_symbols': sortedVerified,
    if (marketReview != null) 'market_decision': marketReview.decisionHash,
  };
  // sigmaByStrategy 등에 NaN/Infinity가 섞여 있을 수 있다(§5.3 엣지케이스 입력) —
  // jsonEncode는 비유한 double을 그대로 못 받으므로 문자열로 정규화해 인코딩한다.
  final encoded = jsonEncode(
    canonical,
    toEncodable: (dynamic obj) => obj is double ? obj.toString() : obj,
  );
  return sha256.convert(utf8.encode(encoded)).toString();
}

Map<String, Object?> _sortedMap<V>(Map<String, V> input) {
  final keys = input.keys.toList()..sort();
  return {for (final key in keys) key: input[key]};
}

String _fmt(double v) => v.toStringAsFixed(6);
