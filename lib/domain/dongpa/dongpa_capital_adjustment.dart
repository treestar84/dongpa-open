/// 큰루프 승인 플랜이 동파 자본에 반영될 때 쓰는 조정 레코드(REQ-058, DEC-8).
///
/// 동파 엔진은 전이력 재시뮬레이션 방식이라 자본 입력을 직접 바꾸면 과거 원장이
/// 소급 재작성된다. 대신 조정은 "발효일 이후 첫 투자금갱신(renewal) 경계"에서만
/// capital에 반영되고, 그 이전 구간의 행은 조정이 없을 때와 완전히 동일해야
/// 한다(골든 테스트로 증명). append-only로 영속화되어 재시뮬레이션이 언제나
/// 같은 결과를 재현한다.
/// replay/renewal 경계 지연 적용 규칙(§8.3 REQ-058)이 적용되는 동파 계열
/// strategyId 전체. bond/breakout류는 무상태라 이 규칙이 불필요(즉시 반영).
const List<String> dongpaFamilyStrategyIds = ['dongpa_soxl', 'dongpa_tqqq'];

class DongpaCapitalAdjustment {
  const DongpaCapitalAdjustment({
    required this.id,
    required this.effectiveFrom,
    required this.targetCapital,
    this.strategyId = 'dongpa_soxl',
  });

  /// 감사 조인 키(승인 플랜의 planId + strategyId 조합 — M4에서 dongpa_soxl과
  /// dongpa_tqqq가 같은 planId에서 각자 조정을 기록해야 해서 id만으로는
  /// 유일하지 않게 됨).
  final String id;

  /// 이 날짜 이후 도래하는 첫 갱신일에 반영된다.
  final DateTime effectiveFrom;

  /// 갱신일에 덮어쓸 목표 자본(= 승인 플랜의 해당 전략 targetNotional).
  final double targetCapital;

  /// 이 조정이 적용될 동파 계열 전략(replay/renewal 경계 구조를 공유하는
  /// 전략만 대상 — 'dongpa_soxl' | 'dongpa_tqqq'). 레거시 레코드(M4 이전
  /// 기록, strategyId 필드 없음)는 전부 'dongpa_soxl'이었으므로 기본값으로
  /// 안전하게 해석된다.
  final String strategyId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'effective_from': effectiveFrom.toIso8601String(),
    'target_capital': targetCapital,
    'strategy_id': strategyId,
  };

  factory DongpaCapitalAdjustment.fromJson(Map<String, dynamic> j) =>
      DongpaCapitalAdjustment(
        id: j['id'] as String? ?? '',
        effectiveFrom:
            DateTime.tryParse(j['effective_from'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        targetCapital: (j['target_capital'] as num?)?.toDouble() ?? 0.0,
        strategyId: j['strategy_id'] as String? ?? 'dongpa_soxl',
      );
}

/// [adjustments]를 발효일 오름차순으로 정렬해 시뮬레이터가 순서대로 소비할 수
/// 있게 한다. 손상 값(비유한·0 이하 자본)은 fail-closed로 제외한다 — 자본을
/// 0으로 덮어써 매수를 전면 차단하는 사고를 막는 쪽이 아니라, **조정 자체를
/// 무시해 직전 자본을 유지**하는 쪽이 동파 원장 보수적 기본이다.
List<DongpaCapitalAdjustment> sanitizeCapitalAdjustments(
  List<DongpaCapitalAdjustment> adjustments,
) {
  final valid = adjustments
      .where((a) => a.targetCapital.isFinite && a.targetCapital > 0)
      .toList();
  valid.sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
  return valid;
}
