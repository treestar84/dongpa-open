/// DrawdownGate 상태머신(§6) — 순수 전이 함수 [advance].
///
/// 낙폭에 따라 4단계(NORMAL/SOFT/HARD/CRITICAL)를 오가며, 각 단계는 전략 자본
/// 배분에 곱해지는 [DrawdownGateLevel.factor]를 갖는다. 악화는 즉시 전이하고
/// (REQ-030), 회복은 현재 단계 진입 임계 −3%p 미만을 10거래일 연속 충족해야
/// 한 단계씩만 상향한다(REQ-031, 히스테리시스). 신고점 갱신 시 즉시 NORMAL로
/// 복귀하는 fast-path(REQ-035)와, 잔고 조회 실패 시 상태 동결 후 3연속 시
/// CRITICAL 강제(REQ-033)를 포함한다. I/O 없음, DateTime.now() 사용 금지.
library;

/// 회복 히스테리시스 목표 연속일수(REQ-031).
const int recoveryStreakTarget = 10;

/// 잔고 조회 실패가 CRITICAL을 강제하기까지의 연속 횟수(REQ-033).
const int consecutiveFailureLimit = 3;

/// DrawdownGate 4단계. factor는 전략 자본 배분에 곱해지는 축소 계수.
enum DrawdownGateLevel {
  normal,
  soft,
  hard,
  critical;

  double get factor => switch (this) {
    DrawdownGateLevel.normal => 1.0,
    DrawdownGateLevel.soft => 0.75,
    DrawdownGateLevel.hard => 0.50,
    DrawdownGateLevel.critical => 0.25,
  };
}

/// DrawdownGate의 영속 상태. peak는 append-only(REQ-032)이며, 수동 리셋은
/// [resetPeak]로만 가능하다(감사 기록은 P1 몫).
class DrawdownGateState {
  const DrawdownGateState({
    required this.level,
    required this.peakAssets,
    required this.recoveryStreak,
    required this.consecutiveFailures,
  });

  final DrawdownGateLevel level;

  /// 전고점. append-only — [advance]/[resetPeak] 모두 감소시키지 않는다.
  final double peakAssets;

  /// 현재 단계 진입 임계 −3%p 미만을 연속 충족한 일수(회복 히스테리시스 카운터).
  final int recoveryStreak;

  /// 잔고 조회 연속 실패 횟수. 성공 시 0으로 리셋(REQ-033).
  final int consecutiveFailures;

  /// 초기 상태(자산 스냅샷을 최초 전고점으로 삼는다).
  factory DrawdownGateState.initial(double startingAssets) => DrawdownGateState(
    level: DrawdownGateLevel.normal,
    peakAssets: startingAssets,
    recoveryStreak: 0,
    consecutiveFailures: 0,
  );

  Map<String, dynamic> toJson() => {
    'level': level.name,
    'peak_assets': peakAssets,
    'recovery_streak': recoveryStreak,
    'consecutive_failures': consecutiveFailures,
  };

  factory DrawdownGateState.fromJson(Map<String, dynamic> json) {
    final peakAssets = (json['peak_assets'] as num?)?.toDouble();
    if (peakAssets == null || !peakAssets.isFinite || peakAssets <= 0) {
      // A damaged high-water mark must remain blocked, including after restart.
      throw FormatException('peak_assets 손상 또는 누락: ${json['peak_assets']}');
    }
    final recovery = json['recovery_streak'];
    final failures = json['consecutive_failures'];
    if (recovery is! int ||
        recovery < 0 ||
        recovery >= recoveryStreakTarget ||
        failures is! int ||
        failures < 0) {
      throw const FormatException('낙폭 게이트의 회복/실패 횟수가 손상되었습니다.');
    }
    return DrawdownGateState(
      level: _levelByName(json['level'] as String?),
      peakAssets: peakAssets,
      recoveryStreak: recovery,
      consecutiveFailures: failures,
    );
  }
}

/// 순수 상태 전이. [totalAssets]가 null(조회 실패)이면 상태를 동결하고
/// 실패 카운트만 올리며, [consecutiveFailureLimit] 도달 시 CRITICAL을 강제한다
/// (REQ-033). 유효값이면 전고점을 갱신하고 낙폭 = 1 − assets/peak을 계산해
/// 신고점 fast-path(REQ-035) → 악화(REQ-030) → 회복 히스테리시스(REQ-031) 순으로
/// 판정한다.
DrawdownGateState advance(DrawdownGateState prev, double? totalAssets) {
  if (totalAssets == null || !totalAssets.isFinite) {
    final failures = prev.consecutiveFailures + 1;
    final forced = failures >= consecutiveFailureLimit;
    return DrawdownGateState(
      level: forced ? DrawdownGateLevel.critical : prev.level,
      peakAssets: prev.peakAssets,
      recoveryStreak: 0,
      consecutiveFailures: failures,
    );
  }

  final peak = totalAssets > prev.peakAssets ? totalAssets : prev.peakAssets;

  // REQ-035: 신고점(낙폭==0, assets≥peak) fast-path — 즉시 NORMAL.
  if (totalAssets >= prev.peakAssets) {
    return DrawdownGateState(
      level: DrawdownGateLevel.normal,
      peakAssets: peak,
      recoveryStreak: 0,
      consecutiveFailures: 0,
    );
  }

  final drawdown = 1.0 - (totalAssets / peak);

  // REQ-030: 악화는 즉시 전이(단계 순차 무관), recoveryStreak 리셋.
  final worsened = _worseningLevel(drawdown);
  if (worsened != null && _severity(worsened) > _severity(prev.level)) {
    return DrawdownGateState(
      level: worsened,
      peakAssets: peak,
      recoveryStreak: 0,
      consecutiveFailures: 0,
    );
  }

  if (prev.level == DrawdownGateLevel.normal) {
    return DrawdownGateState(
      level: DrawdownGateLevel.normal,
      peakAssets: peak,
      recoveryStreak: 0,
      consecutiveFailures: 0,
    );
  }

  // REQ-031: 회복 히스테리시스 — 현 단계 진입 임계 −3%p 미만을 연속 충족해야
  // 진행하며, 목표 도달 시 한 단계만 상향하고 streak을 리셋한다.
  final recoveryThreshold = _recoveryThreshold(prev.level);
  if (drawdown < recoveryThreshold) {
    final streak = prev.recoveryStreak + 1;
    if (streak >= recoveryStreakTarget) {
      return DrawdownGateState(
        level: _oneStepBetter(prev.level),
        peakAssets: peak,
        recoveryStreak: 0,
        consecutiveFailures: 0,
      );
    }
    return DrawdownGateState(
      level: prev.level,
      peakAssets: peak,
      recoveryStreak: streak,
      consecutiveFailures: 0,
    );
  }

  // 임계 이상 유지 → 회복 진행 리셋, 단계는 그대로.
  return DrawdownGateState(
    level: prev.level,
    peakAssets: peak,
    recoveryStreak: 0,
    consecutiveFailures: 0,
  );
}

/// Worsening and peaks are observed intraday; recovery/failure counts advance
/// only once per operating date. Callers supply fresh, cash-flow-adjusted NAV.
DrawdownGateState advanceOncePerDay({
  required DrawdownGateState prev,
  required double? totalAssets,
  required DateTime operatingDate,
  required DateTime? lastAdvancedDate,
}) {
  if (lastAdvancedDate != null &&
      DateTime(
        operatingDate.year,
        operatingDate.month,
        operatingDate.day,
      ).isBefore(
        DateTime(
          lastAdvancedDate.year,
          lastAdvancedDate.month,
          lastAdvancedDate.day,
        ),
      )) {
    throw const FormatException('낙폭 관측 거래일이 이전 기록보다 과거입니다.');
  }
  if (lastAdvancedDate != null &&
      _isSameDate(lastAdvancedDate, operatingDate)) {
    if (totalAssets == null || !totalAssets.isFinite) return prev;
    final evaluated = advance(prev, totalAssets);
    if (_severity(evaluated.level) > _severity(prev.level)) return evaluated;
    if (evaluated.peakAssets > prev.peakAssets) {
      return DrawdownGateState(
        level: prev.level,
        peakAssets: evaluated.peakAssets,
        recoveryStreak: prev.recoveryStreak,
        consecutiveFailures: prev.consecutiveFailures,
      );
    }
    return prev;
  }
  return advance(prev, totalAssets);
}

bool _isSameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 수동 전고점 리셋. peak 외 필드는 그대로 보존한다(감사 기록은 상위 계층 몫).
DrawdownGateState resetPeak(DrawdownGateState state, double newPeak) =>
    DrawdownGateState(
      level: state.level,
      peakAssets: newPeak,
      recoveryStreak: state.recoveryStreak,
      consecutiveFailures: state.consecutiveFailures,
    );

/// 낙폭이 어느 단계의 악화 임계를 넘는지. 넘지 않으면 null(악화 트리거 없음).
DrawdownGateLevel? _worseningLevel(double drawdown) {
  if (drawdown > 0.20) return DrawdownGateLevel.critical;
  if (drawdown > 0.15) return DrawdownGateLevel.hard;
  if (drawdown > 0.10) return DrawdownGateLevel.soft;
  return null;
}

int _severity(DrawdownGateLevel level) => switch (level) {
  DrawdownGateLevel.normal => 0,
  DrawdownGateLevel.soft => 1,
  DrawdownGateLevel.hard => 2,
  DrawdownGateLevel.critical => 3,
};

/// 현재 단계 진입 임계 −3%p (§6 표).
double _recoveryThreshold(DrawdownGateLevel level) => switch (level) {
  DrawdownGateLevel.soft => 0.07,
  DrawdownGateLevel.hard => 0.12,
  DrawdownGateLevel.critical => 0.17,
  DrawdownGateLevel.normal => 0.0,
};

DrawdownGateLevel _oneStepBetter(DrawdownGateLevel level) => switch (level) {
  DrawdownGateLevel.critical => DrawdownGateLevel.hard,
  DrawdownGateLevel.hard => DrawdownGateLevel.soft,
  DrawdownGateLevel.soft => DrawdownGateLevel.normal,
  DrawdownGateLevel.normal => DrawdownGateLevel.normal,
};

DrawdownGateLevel _levelByName(String? name) {
  for (final v in DrawdownGateLevel.values) {
    if (v.name == name) return v;
  }
  throw FormatException('낙폭 게이트 단계가 손상되었습니다: $name');
}
