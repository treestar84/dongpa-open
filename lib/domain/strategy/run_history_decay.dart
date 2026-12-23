// 실행 기록 감쇠 상태 파생 로직. 같은 입력(configHash)으로 반복 실행한
// 백테스트 기록열에서 성과가 시간에 따라 감쇠하는지를 히스테리시스 상태
// 머신([decay_state_machine.dart])으로 판정한다. 순수 함수만 담는다 —
// 시뮬레이터·주문 경로·저장소를 참조하지 않는다. report-only: 상태를
// 계산해 반환할 뿐 전략 설정이나 주문을 자동 변경하지 않는다.
import 'decay_state_machine.dart';

/// 감쇠 판정에 쓰는 단일 관측점: 실행 시각과 그때의 샤프비율.
class RunHistoryDecayPoint {
  const RunHistoryDecayPoint({required this.executedAt, required this.sharpe});

  final DateTime executedAt;
  final double sharpe;
}

/// 같은 configHash를 공유하는 실행 기록열([points], 2건 이상)에서 최종 감쇠
/// 상태를 파생한다.
///
/// 기준선(baseline)은 시간상 가장 이른 실행의 샤프다. 기준선이 0 이하이거나
/// 비유한값이면 성과비율이 정의되지 않으므로 `null`을 반환한다(판정 불가).
/// 이후 실행마다 성과비율(샤프/기준선)과 롤링 샤프로 심각도를 판정하고
/// 히스테리시스 카운터를 전진시켜 상태를 전이한다. 시작 상태는 active.
DecayState? deriveRunHistoryDecayState(List<RunHistoryDecayPoint> points) {
  if (points.length < 2) return null;
  final sorted = [...points]
    ..sort((a, b) => a.executedAt.compareTo(b.executedAt));
  final baseline = sorted.first.sharpe;
  if (!baseline.isFinite || baseline <= 0) return null;

  var state = DecayState.active;
  var counters = const DecayCounters();
  for (var i = 1; i < sorted.length; i++) {
    final sharpe = sorted[i].sharpe;
    final ratio = sharpe / baseline;
    final severity = classifySeverity(
      performanceRatio: ratio,
      rollingSharpe: sharpe,
    );
    counters = counters.advance(severity);
    final transition = stepDecayState(
      current: state,
      severity: severity,
      consecutiveWorsening: counters.consecutiveWorsening,
      consecutiveCritical: counters.consecutiveCritical,
    );
    state = transition.next;
  }
  return state;
}
