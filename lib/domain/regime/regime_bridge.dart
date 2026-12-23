import '../dongpa/dongpa_config.dart';
import '../indicators/indicator_models.dart';
import '../macro/macro_models.dart';
import 'regime_models.dart';
import 'regime_policy.dart';

/// 큰 루프 핵심 순수 함수. 거시·종목 지표 → 증거 수집 → 가중합 → 레벨 판정.
///
/// **룩어헤드 방지**: 사용한 데이터의 실제
/// 관측 시점(dataAsOf)이 평가 시점 [asOf]보다 미래이면 [ArgumentError]. dataAsOf는
/// 거시 지표의 실제 관측 시각([MacroIndicatorStatus.updatedAt] 중 최신)과 가격
/// 데이터 최신 거래일([priceDataLastDate]) 중 더 나중을 취한 "가장 정직한" 값이다.
/// [MacroDashboardSnapshot.fetchedAt](조회 시각 ≈ now)는 관측 시점이 아니므로
/// 가드에 쓰지 않는다 — 조회 시각으로는 미래 데이터 참조를 잡아낼 수 없었다(H2 수정).
/// 관측 시점이 하나도 없으면 fetchedAt로 폴백한다(비교 대상 없음 = 룩어헤드 위험 없음).
///
/// 히스테리시스는 [previousConfirmedLevel]/[consecutiveDays]를 입력으로 받는 순수
/// 설계 — 상태(확정 이력)는 호출자(regime_store)가 보관한다.
RegimeDecision evaluateRegime({
  required MacroDashboardSnapshot macro,
  required List<IndicatorStatus> indicators,
  required RegimePolicy policy,
  required DateTime asOf,
  DateTime? priceDataLastDate,
  RegimeLevel? previousConfirmedLevel,
  int consecutiveDays = 0,
}) {
  DateTime? observed;
  for (final status in macro.statuses) {
    if (!status.isAvailable) continue;
    final updatedAt = status.updatedAt;
    if (updatedAt == null) continue;
    if (observed == null || updatedAt.isAfter(observed)) observed = updatedAt;
  }
  if (priceDataLastDate != null &&
      (observed == null || priceDataLastDate.isAfter(observed))) {
    observed = priceDataLastDate;
  }
  final dataAsOf = observed ?? macro.fetchedAt;
  // 달력일 단위로 비교한다 — dataAsOf(FRED updatedAt·가격 최신 거래일)와 asOf가
  // 서로 다른 타임존 축일 수 있어 인스턴트 비교는 같은 날인데도 몇 시간 차로
  // 오탐(ArgumentError)을 낼 수 있다. 관측일이 평가일보다 '뒤 날짜'일 때만
  // 거부해 룩어헤드 보수성은 유지하되 시간대 잡음을 제거한다.
  final dataDay = DateTime.utc(dataAsOf.year, dataAsOf.month, dataAsOf.day);
  final asOfDay = DateTime.utc(asOf.year, asOf.month, asOf.day);
  if (dataDay.isAfter(asOfDay)) {
    throw ArgumentError(
      '룩어헤드: 데이터 관측일($dataDay)이 평가일($asOfDay)보다 미래입니다.',
    );
  }

  final evidence = <RegimeEvidence>[];

  for (final status in macro.statuses) {
    if (!status.isAvailable) continue;
    final stance = RegimePolicy.macroStance(status.state);
    final weight = policy.macroWeight(status.id, status.state);
    evidence.add(
      RegimeEvidence(
        sourceId: 'macro.${status.id.name}',
        stance: stance,
        weight: weight,
        rationale: '${status.title} · ${status.displayLabel}',
      ),
    );
  }

  for (final indicator in indicators) {
    if (indicator.availability != IndicatorAvailability.available) continue;
    final state = indicator.state;
    if (state == null) continue;
    final stance = RegimePolicy.indicatorStance(state);
    final weight = policy.indicatorWeight(indicator.family, state);
    evidence.add(
      RegimeEvidence(
        sourceId: 'indicator.${indicator.family.name}',
        stance: stance,
        weight: weight,
        rationale: '${indicator.title} · ${state.label}',
      ),
    );
  }

  var bullScore = 0.0;
  var bearScore = 0.0;
  for (final e in evidence) {
    switch (e.stance) {
      case RegimeStance.bull:
        bullScore += e.weight;
      case RegimeStance.bear:
        bearScore += e.weight;
      case RegimeStance.neutral:
        break;
    }
  }

  final total = bullScore + bearScore;
  final net = total <= 0 ? 0.0 : (bullScore - bearScore) / total;
  final rawLevel = policy.levelForNetScore(net);
  final level = policy.resolveLevel(
    raw: rawLevel,
    previousConfirmed: previousConfirmedLevel,
    consecutiveDays: consecutiveDays,
  );

  return RegimeDecision(
    level: level,
    bullScore: bullScore,
    bearScore: bearScore,
    topBull: _topByWeight(evidence, RegimeStance.bull),
    topBear: _topByWeight(evidence, RegimeStance.bear),
    asOf: asOf,
    dataAsOf: dataAsOf,
  );
}

/// 레짐 결정 → 동파 파라미터 조정 제안. 변경 없으면 null.
DongpaParamOverride? proposeOverride(
  RegimeDecision decision,
  DongpaConfig base,
  RegimePolicy policy,
) => policy.proposal(decision, base);

List<RegimeEvidence> _topByWeight(
  List<RegimeEvidence> evidence,
  RegimeStance stance,
) {
  final matching = evidence.where((e) => e.stance == stance).toList()
    ..sort((a, b) => b.weight.compareTo(a.weight));
  return matching.take(3).toList(growable: false);
}
