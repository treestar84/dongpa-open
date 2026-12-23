// 전략 건강도 감쇠(decay) 히스테리시스 상태 머신.
//
// 순수 함수·상태 없는 로직만 담는다 — 시뮬레이터·계산 엔진·주문 경로를 절대
// 참조하지 않는다. 이 상태는 표시·알림용이며 전략 설정이나 주문을 자동
// 변경하지 않는다. 상태 전이 여부만 계산해 반환하고, 반영 여부는 항상
// 호출부(사용자 확인 UI 등)의 몫이다.

/// 전략 감쇠 상태.
enum DecayState { active, monitoring, decayed, disabled }

/// 단일 관측(observation)의 심각도. 선언 순서가 곧 심각도 순서
/// (healthy < warning < decayed < critical) — worst-of 비교에 `.index`를
/// 그대로 사용한다.
enum DecaySeverity { healthy, warning, decayed, critical }

/// 감쇠 판정에 쓰는 임계값 묶음. 두 축(성과비율, 롤링 샤프)을 각각
/// 4단계로 나눈다.
class DecayThresholds {
  const DecayThresholds({
    this.healthyRatio = 0.7,
    this.warningRatio = 0.5,
    this.decayedRatio = 0.3,
    this.healthySharpe = 1.0,
    this.warningSharpe = 0.5,
    this.decayedSharpe = 0.0,
  });

  /// 롤링 성과 / 기준 성과 비율. 이 값 이상이면 healthy.
  final double healthyRatio;

  /// 이 값 이상 [healthyRatio] 미만이면 warning.
  final double warningRatio;

  /// 이 값 이상 [warningRatio] 미만이면 decayed, 미만이면 critical.
  final double decayedRatio;

  /// 롤링 샤프비율. 이 값 이상이면 healthy.
  final double healthySharpe;

  /// 이 값 이상 [healthySharpe] 미만이면 warning.
  final double warningSharpe;

  /// 이 값 이상 [warningSharpe] 미만이면 decayed, 미만이면 critical.
  final double decayedSharpe;
}

/// 성과비율([performanceRatio]) / 롤링 샤프([rollingSharpe]) 중 제공된
/// 지표만 각각 독립 판정한 뒤 더 나쁜(worse) 쪽을 채택한다.
///
/// 둘 다 `null`이면 판정 근거가 없다는 뜻이므로 healthy로 본다(판단 유보 —
/// 벌점이 아니다). 반대로 NaN/Infinity 같은 손상값은 fail-closed 원칙에 따라
/// 해당 지표를 critical로 취급한다 — 손상값이 healthy로 조용히 통과하면
/// 안 된다.
DecaySeverity classifySeverity({
  double? performanceRatio,
  double? rollingSharpe,
  DecayThresholds thresholds = const DecayThresholds(),
}) {
  DecaySeverity? worst;
  void consider(DecaySeverity s) {
    if (worst == null || s.index > worst!.index) worst = s;
  }

  if (performanceRatio != null) {
    consider(_classifyRatio(performanceRatio, thresholds));
  }
  if (rollingSharpe != null) {
    consider(_classifySharpe(rollingSharpe, thresholds));
  }
  return worst ?? DecaySeverity.healthy;
}

DecaySeverity _classifyRatio(double ratio, DecayThresholds t) {
  if (!ratio.isFinite) return DecaySeverity.critical;
  if (ratio >= t.healthyRatio) return DecaySeverity.healthy;
  if (ratio >= t.warningRatio) return DecaySeverity.warning;
  if (ratio >= t.decayedRatio) return DecaySeverity.decayed;
  return DecaySeverity.critical;
}

DecaySeverity _classifySharpe(double sharpe, DecayThresholds t) {
  if (!sharpe.isFinite) return DecaySeverity.critical;
  if (sharpe >= t.healthySharpe) return DecaySeverity.healthy;
  if (sharpe >= t.warningSharpe) return DecaySeverity.warning;
  if (sharpe >= t.decayedSharpe) return DecaySeverity.decayed;
  return DecaySeverity.critical;
}

/// 히스테리시스 전이에 쓰는 연속 관측 카운터. 호출부가 관측마다 갱신해
/// 다음 호출에 넘겨준다(이 파일은 상태를 들고 있지 않는다).
class DecayCounters {
  const DecayCounters({
    this.consecutiveWorsening = 0,
    this.consecutiveCritical = 0,
  });

  /// healthy보다 나쁜(worse) 심각도가 연속 관측된 횟수.
  final int consecutiveWorsening;

  /// critical이 연속 관측된 횟수.
  final int consecutiveCritical;

  /// 새 관측 [s]를 반영한 다음 카운터. healthy는 둘 다 리셋하고,
  /// warning/decayed는 worsening만 증가시키며 critical 연속을 끊고,
  /// critical은 둘 다 증가시킨다.
  DecayCounters advance(DecaySeverity s) {
    switch (s) {
      case DecaySeverity.healthy:
        return const DecayCounters();
      case DecaySeverity.warning:
      case DecaySeverity.decayed:
        return DecayCounters(
          consecutiveWorsening: consecutiveWorsening + 1,
          consecutiveCritical: 0,
        );
      case DecaySeverity.critical:
        return DecayCounters(
          consecutiveWorsening: consecutiveWorsening + 1,
          consecutiveCritical: consecutiveCritical + 1,
        );
    }
  }
}

/// 상태 전이 판정 결과.
class DecayTransition {
  const DecayTransition({required this.next, required this.changed, this.note});

  /// 전이 후 다음 상태(변화 없으면 [DecayState.disabled] 등 입력과 동일).
  final DecayState next;

  /// 상태가 실제로 바뀌었는지 여부.
  final bool changed;

  /// 전이 사유(한국어). 변화가 없을 때는 `null`일 수 있다.
  final String? note;
}

/// 히스테리시스 규칙에 따라 다음 상태를 계산한다. 카운터([consecutiveWorsening],
/// [consecutiveCritical])는 이번 관측 [severity]가 이미 반영된 값을
/// 전달해야 한다(즉 호출부가 [DecayCounters.advance]로 먼저 갱신한 뒤 호출).
///
/// - active → monitoring: healthy보다 나쁜 관측이 3회 이상 연속일 때.
/// - monitoring → active: healthy 관측 1회만으로 즉시 복귀.
/// - monitoring → decayed: critical이 3회 이상 연속이거나, decayed 이상
///   심각도가 5회 이상 연속일 때.
/// - decayed → monitoring: healthy 관측 1회로 회복 경로 진입.
/// - decayed → disabled: 이미 decayed인 상태에서 critical이 3회 이상 연속.
/// - disabled: 자동 전이의 종착 상태 — 재활성화는 사용자 수동 조작만 가능하다.
DecayTransition stepDecayState({
  required DecayState current,
  required DecaySeverity severity,
  required int consecutiveWorsening,
  required int consecutiveCritical,
}) {
  switch (current) {
    case DecayState.disabled:
      return const DecayTransition(
        next: DecayState.disabled,
        changed: false,
        note: '비활성 상태는 자동으로 전이하지 않는다 — 재활성화는 사용자 수동 조작만 가능하다.',
      );

    case DecayState.active:
      if (consecutiveWorsening >= 3) {
        return const DecayTransition(
          next: DecayState.monitoring,
          changed: true,
          note: '건강 이하 상태가 3회 연속 관측되어 모니터링으로 전환한다.',
        );
      }
      return const DecayTransition(next: DecayState.active, changed: false);

    case DecayState.monitoring:
      if (severity == DecaySeverity.healthy) {
        return const DecayTransition(
          next: DecayState.active,
          changed: true,
          note: '건강 관측 1회로 활성 상태로 즉시 복귀한다.',
        );
      }
      if (consecutiveCritical >= 3 ||
          (severity.index >= DecaySeverity.decayed.index &&
              consecutiveWorsening >= 5)) {
        return const DecayTransition(
          next: DecayState.decayed,
          changed: true,
          note: '위험 상태가 3회 연속이거나 저하 이상 상태가 5회 연속이라 감쇠 상태로 전환한다.',
        );
      }
      return const DecayTransition(next: DecayState.monitoring, changed: false);

    case DecayState.decayed:
      if (consecutiveCritical >= 3) {
        return const DecayTransition(
          next: DecayState.disabled,
          changed: true,
          note: '감쇠 상태에서 위험 상태가 3회 이상 연속 관측되어 비활성화한다.',
        );
      }
      if (severity == DecaySeverity.healthy) {
        return const DecayTransition(
          next: DecayState.monitoring,
          changed: true,
          note: '건강 관측 1회로 모니터링 상태로 회복한다.',
        );
      }
      return const DecayTransition(next: DecayState.decayed, changed: false);
  }
}
