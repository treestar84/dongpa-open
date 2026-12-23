/// 큰루프에서 방어 자산으로 사용할 수 있는 종목과 검증 상태.
///
/// 순수 데이터 상수 — I/O 없음. [locVerified]가 false인 자산은 실제로 얼마의
/// 자본이 배분되든(§5.2 방어분배) 실주문 라인이 생성되지 않는다(fail-closed,
/// `kiwoomUsOrderSpecVerified`와 동일한 게이트 패턴). 실측(KIS 모의계좌에서
/// 해당 심볼의 LOC 주문이 실제로 접수되는지 확인)은 사용자 몫이며, 확인되면
/// 이 파일의 상수 한 줄만 true로 바꾸면 된다 — 그 외 코드 변경은 불필요하다.
library;

/// 방어 슬리브 자산 하나. [strategyId]가 실행 모듈(bond_sgov류)의 전략 ID다.
class UniverseAsset {
  const UniverseAsset({
    required this.symbol,
    required this.strategyId,
    required this.locVerified,
  });

  final String symbol;
  final String strategyId;

  /// KIS 해외주식 LOC 주문이 이 심볼에서 실제로 접수되는지 실측 완료 여부.
  /// false면 §5.2 방어분배 계산에서 이 자산의 몫이 전액 bond_sgov로 흡수된다
  /// (computeDefenseSplit 참조) — 배분 계산 레벨의 이중 안전장치.
  final bool locVerified;
}

/// 방어 슬리브 전체 유니버스. 순서는 §5.2 표의 열 순서(sgov, ief, gld)와 같다.
///
/// - `bond_sgov`: 기존 운영 중인 루프. 이미 사다리를 밟고 있어 locVerified: true
///   유지(§18.2의 LOC 지원 실측 자체는 여전히 잔여이나, 기존 동작을 바꾸지
///   않는다는 원칙상 이 레지스트리 도입으로 새로 차단하지 않는다).
/// - `bond_ief`/`gold_gld`: 신규. 사용자가 KIS 모의계좌에서 LOC 접수를
///   직접 확인하기 전까지 locVerified: false로 유지한다(M0, fail-closed).
const List<UniverseAsset> defenseUniverse = [
  UniverseAsset(symbol: 'SGOV', strategyId: 'bond_sgov', locVerified: true),
  UniverseAsset(symbol: 'IEF', strategyId: 'bond_ief', locVerified: false),
  UniverseAsset(symbol: 'GLD', strategyId: 'gold_gld', locVerified: false),
];

/// 현재 locVerified인 방어 슬리브 strategyId 집합. AllocationPolicy
/// `computeDefenseSplit`의 `verifiedDefenseSymbols` 인자로 그대로 넘긴다.
Set<String> get verifiedDefenseStrategyIds => {
  for (final a in defenseUniverse)
    if (a.locVerified) a.strategyId,
};
