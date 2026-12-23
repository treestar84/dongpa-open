/// 백테스트 결과 재현에 영향을 주는 입력 조립·통계 정책의 버전.
///
/// 시뮬레이터 입력, 관측 세션 달력, 비용 정책, 시리즈/통계/벤치마크 수식이
/// 바뀌면 이 값을 올린다. UI 문구만 바뀌는 경우에는 올리지 않는다.
const backtestEngineVersion = 'backtest-engine-v3';

/// 스윕 목적함수·후보 검증 정책 버전. 백테스트 엔진 버전과 독립적으로 관리한다.
const sweepObjectiveVersion = 'sweep-objective-v2';
