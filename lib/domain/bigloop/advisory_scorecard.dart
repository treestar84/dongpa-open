/// 어드바이저리 스코어카드(§7, REQ-040~044) — 순수 함수.
///
/// 지표 판정을 {+1, 0, −1}로 접은 입력을 카테고리(추세/모멘텀/변동성/거시)별로
/// 평균 → 가중합 → 추천 다이얼 값으로 변환한다. **report-only 계약(REQ-045)**:
/// 이 파일은 저장소·provider를 일절 import하지 않는 self-contained 순수 계산이며,
/// 추천은 어떤 경로로도 다이얼·플랜·주문에 자동 반영되지 않는다.
///
/// 판정 접기(7단계 → ±1/0)는 기존 RegimePolicy.indicatorStance/macroStance를
/// 어댑터(provider 계층)가 재사용한다 — 여기서는 접힌 결과만 받는다.
library;

/// 스코어카드 카테고리와 가중치(§7.1 표).
enum AdvisoryCategory {
  trend,
  momentum,
  volatility,
  macro;

  double get weight => switch (this) {
    AdvisoryCategory.trend => 0.30,
    AdvisoryCategory.momentum => 0.25,
    AdvisoryCategory.volatility => 0.25,
    AdvisoryCategory.macro => 0.20,
  };

  String get label => switch (this) {
    AdvisoryCategory.trend => '추세',
    AdvisoryCategory.momentum => '모멘텀',
    AdvisoryCategory.volatility => '변동성',
    AdvisoryCategory.macro => '거시',
  };
}

/// 지표 1개의 접힌 판정. [stance]는 +1(강세)/0(중립)/−1(약세)만 허용하며,
/// 결측·stale 지표는 [isValid]=false로 표시해 분모에서 제외한다(REQ-043).
class AdvisoryInput {
  const AdvisoryInput({
    required this.sourceId,
    required this.category,
    required this.stance,
    required this.isValid,
  });

  final String sourceId;
  final AdvisoryCategory category;
  final int stance;
  final bool isValid;
}

/// 추천 근거 1건(UI "왜?" 펼침용).
class AdvisoryEvidence {
  const AdvisoryEvidence({
    required this.sourceId,
    required this.category,
    required this.stance,
  });

  final String sourceId;
  final AdvisoryCategory category;
  final int stance;
}

/// 스코어카드 산출물(§4 AdvisoryOpinion). [recommendedDial]이 null이면
/// "판단 보류"다(REQ-044 — 숫자 미제시).
class AdvisoryOpinion {
  const AdvisoryOpinion({
    required this.asOf,
    required this.recommendedDial,
    required this.confidenceBand,
    required this.regimeLevel,
    required this.topEvidence,
    required this.caveats,
    required this.compositeScore,
    required this.categoryScores,
    this.validCount = 0,
    this.inputCount = 0,
  });

  final DateTime asOf;
  final int validCount;
  final int inputCount;

  /// [10, 90] 범위의 추천 다이얼. null = 판단 보류(유효율 60% 미만).
  final int? recommendedDial;

  /// 'low' | 'medium' | 'high' — 백분율 숫자를 쓰지 않는다(§7.4 캘리브레이션
  /// 함정 회피).
  final String confidenceBand;

  /// 기존 RegimeLevel.name (riskOff/defensive/neutral/constructive/riskOn).
  final String regimeLevel;

  final List<AdvisoryEvidence> topEvidence;
  final List<String> caveats;

  /// [−1, +1] 종합 점수(디버그·감사용).
  final double compositeScore;

  /// 카테고리별 점수. 무효 카테고리는 키 자체가 없다.
  final Map<AdvisoryCategory, double> categoryScores;

  bool get isOnHold => recommendedDial == null;
}

/// 레짐 게이트 상한(REQ-042): riskOff→30, defensive→50, 그 외 무제한.
int _regimeCap(String regimeLevel) => switch (regimeLevel) {
  'riskOff' => 30,
  'defensive' => 50,
  _ => 100,
};

/// §7 스코어카드 본체.
///
/// 1) 카테고리별: 유효 지표 stance 평균. 유효 지표가 그 카테고리의 50% 미만이면
///    카테고리 무효(REQ-044 전단).
/// 2) 종합: 유효 카테고리만 가중합하되 가중치를 재정규화해 [−1,+1] 범위를
///    보존한다(무효 카테고리가 0점으로 오염되는 것을 막는다).
/// 3) 추천 = clamp(round(50 + 종합×40), 10, 90) (REQ-041) 후 레짐 캡(REQ-042).
/// 4) 전체 유효율 < 60% → 판단 보류(recommendedDial=null, REQ-044).
AdvisoryOpinion computeAdvisoryOpinion({
  required List<AdvisoryInput> inputs,
  required String regimeLevel,
  required DateTime asOf,
}) {
  final caveats = <String>[];

  final byCategory = <AdvisoryCategory, List<AdvisoryInput>>{};
  for (final input in inputs) {
    byCategory.putIfAbsent(input.category, () => []).add(input);
  }

  final categoryScores = <AdvisoryCategory, double>{};
  for (final entry in byCategory.entries) {
    final total = entry.value.length;
    final valid = entry.value.where((i) => i.isValid).toList();
    if (total == 0) continue;
    if (valid.length * 2 < total) {
      caveats.add(
        '${entry.key.label} 카테고리 무효 — 유효 지표 ${valid.length}/$total(50% 미만)',
      );
      continue;
    }
    final sum = valid.fold<int>(0, (s, i) => s + i.stance);
    categoryScores[entry.key] = sum / valid.length;
  }

  final invalidSources = [
    for (final i in inputs)
      if (!i.isValid) i.sourceId,
  ];
  if (invalidSources.isNotEmpty) {
    caveats.add(
      '자료가 없거나 기준일이 지난 지표 ${invalidSources.length}개 제외: '
      '${invalidSources.take(5).join(', ')}'
      '${invalidSources.length > 5 ? ' 외 ${invalidSources.length - 5}개' : ''}',
    );
  }

  final totalCount = inputs.length;
  final validCount = inputs.where((i) => i.isValid).length;
  final validRate = totalCount == 0 ? 0.0 : validCount / totalCount;

  // 종합: 유효 카테고리 가중치 재정규화 가중합.
  double composite = 0.0;
  final weightSum = categoryScores.keys.fold<double>(
    0.0,
    (s, c) => s + c.weight,
  );
  if (weightSum > 0) {
    for (final entry in categoryScores.entries) {
      composite += (entry.key.weight / weightSum) * entry.value;
    }
  }

  // 근거: 유효·비중립 지표를 (카테고리 가중 → |stance|) 순으로 상위 5개.
  final evidenceCandidates =
      inputs
          .where(
            (i) =>
                i.isValid &&
                i.stance != 0 &&
                categoryScores.containsKey(i.category),
          )
          .toList()
        ..sort((a, b) {
          final w = b.category.weight.compareTo(a.category.weight);
          if (w != 0) return w;
          return b.stance.abs().compareTo(a.stance.abs());
        });
  final topEvidence = [
    for (final i in evidenceCandidates.take(5))
      AdvisoryEvidence(
        sourceId: i.sourceId,
        category: i.category,
        stance: i.stance,
      ),
  ];

  // 판단 보류(REQ-044): 전체 유효율 60% 미만이거나 유효 카테고리가 하나도 없음.
  final onHold = validRate < 0.6 || categoryScores.isEmpty;
  if (onHold) {
    caveats.add('전체 지표 유효율 ${(validRate * 100).toStringAsFixed(0)}% — 판단 보류');
    return AdvisoryOpinion(
      asOf: asOf,
      validCount: validCount,
      inputCount: totalCount,
      recommendedDial: null,
      confidenceBand: 'low',
      regimeLevel: regimeLevel,
      topEvidence: topEvidence,
      caveats: caveats,
      compositeScore: composite,
      categoryScores: categoryScores,
    );
  }

  var recommended = (50 + composite * 40).round().clamp(10, 90);
  final cap = _regimeCap(regimeLevel);
  if (recommended > cap) {
    caveats.add('레짐($regimeLevel) 상한 적용 — 추천을 $cap으로 캡');
    recommended = cap;
  }

  final allCategoriesValid =
      categoryScores.length == AdvisoryCategory.values.length;
  final confidenceBand = (validRate >= 0.9 && allCategoriesValid)
      ? 'high'
      : (validRate >= 0.75 && categoryScores.length >= 3)
      ? 'medium'
      : 'low';

  return AdvisoryOpinion(
    asOf: asOf,
    validCount: validCount,
    inputCount: totalCount,
    recommendedDial: recommended,
    confidenceBand: confidenceBand,
    regimeLevel: regimeLevel,
    topEvidence: topEvidence,
    caveats: caveats,
    compositeScore: composite,
    categoryScores: categoryScores,
  );
}
