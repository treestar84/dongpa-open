/// 모듈 G — ReflectionStore 도메인 모델.
///
/// 결정 → 실현 결과 → 벤치마크 대비 회고를 다음 결정에 참고자료로 제공하는
/// 결정론적 회고 모델. [SimRow] 시퀀스에서 종결된 시즌
/// 구간을 뽑아 순수 함수로 통계·문장을 생성한다. 자동 파라미터 학습은 하지
/// 않는다 — 표시(참고자료)로만 다음 레짐 제안에 병기된다.
///
/// 이 파일은 순수 데이터 모델만 담는다. 구간 분리·통계 계산은
/// reflection_builder.dart, 영속화는 lib/data/reflection/reflection_store.dart 참조.
library;

import '../dongpa/dongpa_config.dart';
import '../regime/regime_models.dart';

/// 날짜 구간. [start]/[end] 모두 포함(inclusive)이다.
class DateRange {
  const DateRange({required this.start, required this.end});

  final DateTime start;
  final DateTime end;

  Map<String, dynamic> toJson() => {
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
  };

  factory DateRange.fromJson(Map<String, dynamic> j) => DateRange(
    start: _parseTs(j['start']),
    end: _parseTs(j['end']),
  );
}

/// 종결된 동파 시즌 1건의 회고 레코드.
///
/// "종결"의 정의는 reflection_builder.dart의 [buildSeasonReflections] 참조 —
/// [SimRow.season]이 다음 시즌으로 전환된 구간만 종결로 간주하고, 데이터의
/// 마지막 시즌(아직 다음 시즌으로 전환되지 않은 진행 중 구간)은 제외한다.
class SeasonReflection {
  const SeasonReflection({
    required this.seasonNo,
    required this.span,
    required this.configUsed,
    this.regimeAtStart,
    required this.realizedPnl,
    required this.benchmarkPnl,
    required this.alpha,
    required this.stopLossCount,
    required this.worstDrawdown,
    required this.note,
  });

  /// 시즌 번호 (진입 웨이브 카운터). [dongpa_types.dart]의
  /// `SimRow.season`과 동일한 값.
  final int seasonNo;

  /// 이 시즌 구간의 시작/종료일 (시즌 내 첫/마지막 SimRow.date).
  final DateRange span;

  /// 이 시즌이 진행되던 시점의 동파 설정값 (조정 전/후 비교 근거).
  final DongpaConfig configUsed;

  /// 이 시즌 시작 시점의 큰 루프 레짐 판단 (없으면 null — 레짐 브리지 도입 전
  /// 시즌이거나 해당 시점 판단이 없는 경우).
  final RegimeDecision? regimeAtStart;

  /// 시즌 구간 내 실현손익 합계 (SimRow.realizedPnl의 합).
  final double realizedPnl;

  /// 같은 구간 SOXL buy&hold 수익률 × 구간 시작 시점 capital.
  final double benchmarkPnl;

  /// realizedPnl - benchmarkPnl.
  final double alpha;

  /// 시즌 구간 내 손절(hold-days 강제청산) 체결 횟수. 판정 방식은
  /// reflection_builder.dart의 `isStopLossExit` 참조.
  final int stopLossCount;

  /// 시즌 구간 내 totalAssets 최대낙폭 (0..1 비율, peak-to-trough).
  final double worstDrawdown;

  /// 결정론적 1문단 한국어 요약 (buildReflectionNote로 생성). 방어적 해명
  /// 문구 없음(ADR-0001) — 사용자가 이후 이 필드를 직접 편집해 메모를 남길
  /// 수 있다는 전제이므로 store는 이 필드를 그대로 보존한다.
  final String note;

  SeasonReflection copyWith({String? note}) => SeasonReflection(
    seasonNo: seasonNo,
    span: span,
    configUsed: configUsed,
    regimeAtStart: regimeAtStart,
    realizedPnl: realizedPnl,
    benchmarkPnl: benchmarkPnl,
    alpha: alpha,
    stopLossCount: stopLossCount,
    worstDrawdown: worstDrawdown,
    note: note ?? this.note,
  );

  Map<String, dynamic> toJson() => {
    'season_no': seasonNo,
    'span': span.toJson(),
    'config_used': configUsed.toJson(),
    'regime_at_start': regimeAtStart?.toJson(),
    'realized_pnl': realizedPnl,
    'benchmark_pnl': benchmarkPnl,
    'alpha': alpha,
    'stop_loss_count': stopLossCount,
    'worst_drawdown': worstDrawdown,
    'note': note,
  };

  factory SeasonReflection.fromJson(Map<String, dynamic> j) => SeasonReflection(
    seasonNo: (j['season_no'] as num?)?.toInt() ?? 0,
    span: DateRange.fromJson((j['span'] as Map?)?.cast<String, dynamic>() ?? const {}),
    configUsed: DongpaConfig.fromJson(
      (j['config_used'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    regimeAtStart: j['regime_at_start'] == null
        ? null
        : RegimeDecision.fromJson(
            (j['regime_at_start'] as Map).cast<String, dynamic>(),
          ),
    realizedPnl: (j['realized_pnl'] as num?)?.toDouble() ?? 0.0,
    benchmarkPnl: (j['benchmark_pnl'] as num?)?.toDouble() ?? 0.0,
    alpha: (j['alpha'] as num?)?.toDouble() ?? 0.0,
    stopLossCount: (j['stop_loss_count'] as num?)?.toInt() ?? 0,
    worstDrawdown: (j['worst_drawdown'] as num?)?.toDouble() ?? 0.0,
    note: j['note'] as String? ?? '',
  );
}

DateTime _parseTs(Object? raw) {
  if (raw is String) {
    return DateTime.tryParse(raw) ?? DateTime.fromMillisecondsSinceEpoch(0);
  }
  return DateTime.fromMillisecondsSinceEpoch(0);
}
