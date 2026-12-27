// 구성 스윕(모듈 D)의 실행 접합점. dongpaConfig + 가격데이터를 조립해
// runSweep/runWalkForward(lib/data/backtest/sweep_driver.dart)를 호출만 한다.
// 자동 config 적용은 없다 — 결과는 세션 상태로만 유지되고 참고용이다(설계도 §3 D,
// L1 report-only). 시뮬레이터/엔진은 무변경.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backtest/backtest_input_digest.dart';
import '../data/dongpa/dongpa_mode.dart';
import '../data/backtest/backtest_data_preflight.dart';
import '../data/backtest/sweep_driver.dart';
import '../domain/backtest/sweep_models.dart';
import '../domain/dongpa/dongpa_config.dart';
import '../domain/dongpa/dongpa_types.dart';

DateTime _parseDate(String s) {
  final p = s.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

/// 스윕/워크포워드 드라이버가 요구하는 입력 묶음. `simulate()`가 소비하는
/// 것과 동일한 형태이며, `buildDongpaState` 경로와 같은 방식으로 조립한다.
typedef SweepInputs = ({
  List<(DateTime, double)> prices,
  List<WeekMode> weekModes,
  Set<DateTime> holidays,
  DateTime today,
});

/// [priceData]에서 스윕 입력(가격/모드/휴일/기준일)을 조립한다. `today`는
/// 가용 가격 히스토리의 마지막 거래일이다(research=live: 있는 데이터 전 구간을
/// 리플레이). 가격이 없으면 `config.startDate`로 폴백한다.
SweepInputs buildSweepInputs(DongpaConfig config, DongpaPriceData priceData) {
  final prices = priceData.prices.map((e) => (_parseDate(e.$1), e.$2)).toList()
    ..sort((a, b) => a.$1.compareTo(b.$1));
  final today = prices.isEmpty ? config.startDate : prices.last.$1;
  final weekModes = computeWeekModes(
    priceData.prices,
    priceData.rsiPrices,
    config.startDate,
    weeklyRsiValues: priceData.weeklyRsiValues,
    through: today,
  );
  return (
    prices: prices,
    weekModes: weekModes,
    holidays: buildObservedClosedWeekdays(prices),
    today: today,
  );
}

/// 실제 스윕/워크포워드 엔진 입력과 같은 범위의 canonical 데이터 해시.
/// WFO는 직전 실험과 이 값이 달라지면 다른 데이터에 대한 검증이 되므로
/// 실행을 거부한다.
String sweepMarketDataSha256(DongpaConfig config, DongpaPriceData priceData) {
  final inputs = buildSweepInputs(config, priceData);
  return marketDataSha256(
    symbol: 'SOXL',
    prices: inputs.prices,
    simulationEnd: inputs.today,
    weekModes: inputs.weekModes,
  );
}

/// [spec] 그리드를 [config]/[priceData] 위에서 스윕한다. 순수 조립 + runSweep
/// 위임이라 단위 테스트가 실제 그리드를 돌려 검증할 수 있다. [candidates]를
/// 넘기면 그리드 대신 그 후보 목록으로 리플레이한다(랜덤 서치 경로).
Future<SweepResult> runConfigSweep({
  required SweepSpec spec,
  required DongpaConfig config,
  required DongpaPriceData priceData,
  List<SweepCandidate>? candidates,
  void Function(int completed, int total)? onCandidateDone,
}) {
  final inputs = buildSweepInputs(config, priceData);
  return runSweep(
    spec: spec,
    baseConfig: config,
    prices: inputs.prices,
    weekModes: inputs.weekModes,
    holidays: inputs.holidays,
    today: inputs.today,
    candidates: candidates,
    onCandidateDone: onCandidateDone,
    marketDataSha256: marketDataSha256(
      symbol: 'SOXL',
      prices: inputs.prices,
      simulationEnd: inputs.today,
      weekModes: inputs.weekModes,
    ),
  );
}

/// [spec] 그리드로 워크포워드 검증을 수행한다. 자동 적용 없음.
/// [trainMonths]/[validateMonths]는 [runWalkForward]로 그대로 전달된다
/// (기본 24/6 — 하위호환).
Future<WalkForwardResult> runConfigWalkForward({
  required SweepSpec spec,
  required DongpaConfig config,
  required DongpaPriceData priceData,
  int trainMonths = 24,
  int validateMonths = 6,
  List<SweepCandidate>? candidates,
}) {
  final inputs = buildSweepInputs(config, priceData);
  return runWalkForward(
    spec: spec,
    baseConfig: config,
    prices: inputs.prices,
    weekModes: inputs.weekModes,
    holidays: inputs.holidays,
    today: inputs.today,
    trainMonths: trainMonths,
    validateMonths: validateMonths,
    candidates: candidates,
  );
}

/// 스윕 실행기. UI는 이 provider가 노출한 함수를 호출한다 — 위젯 테스트는
/// override로 fake 결과를 즉시 주입한다(실제 Isolate 리플레이 없이 표 렌더 검증).
class SweepRunner {
  const SweepRunner();

  Future<SweepResult> run({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    void Function(int completed, int total)? onCandidateDone,
  }) => runConfigSweep(
    spec: spec,
    config: config,
    priceData: priceData,
    onCandidateDone: onCandidateDone,
  );

  /// 랜덤 서치 경로 — 그리드 대신 미리 뽑은 [candidates]로 리플레이한다.
  /// [run]과 별도 메서드인 이유: 시그니처 분리로 기존 경로/오버라이드 영향을
  /// 최소화하기 위함(테스트 fake는 시그니처 변경 시 함께 갱신한다).
  Future<SweepResult> runCandidates({
    required List<SweepCandidate> candidates,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    SweepObjective objective = SweepObjective.calmar,
    void Function(int completed, int total)? onCandidateDone,
  }) => runConfigSweep(
    spec: SweepSpec(objective: objective),
    config: config,
    priceData: priceData,
    candidates: candidates,
    onCandidateDone: onCandidateDone,
  );

  Future<WalkForwardResult> walkForward({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    int trainMonths = 24,
    int validateMonths = 6,
  }) => runConfigWalkForward(
    spec: spec,
    config: config,
    priceData: priceData,
    trainMonths: trainMonths,
    validateMonths: validateMonths,
  );

  /// 직전 스윕에서 실제 실행한 후보군으로 워크포워드를 수행한다. 기존
  /// [walkForward] override 시그니처를 보존하기 위해 별도 메서드로 둔다.
  Future<WalkForwardResult> walkForwardCandidates({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    required List<SweepCandidate> candidates,
    int trainMonths = 24,
    int validateMonths = 6,
  }) => runConfigWalkForward(
    spec: spec,
    config: config,
    priceData: priceData,
    candidates: candidates,
    trainMonths: trainMonths,
    validateMonths: validateMonths,
  );
}

final sweepRunnerProvider = Provider<SweepRunner>((_) => const SweepRunner());

/// 세션 내 스윕 결과 보관(영속 불필요). 카드가 실행 후 여기에 써넣고, 표는
/// 이 값을 읽어 렌더한다. 탭 전환/카드 접힘 사이에도 결과가 유지된다.
final sweepResultProvider = StateProvider<SweepResult?>((_) => null);

/// 세션 내 워크포워드 결과 보관.
final walkForwardResultProvider = StateProvider<WalkForwardResult?>(
  (_) => null,
);

/// 스윕 실행의 후보당 소요시간(ms) 이동평균. `runSweep`/`runCandidates`는
/// 후보별 완료 콜백을 제공하지 않아(구현 §sweep_driver.dart) 실행 중에는
/// 실제 완료 개수를 알 수 없다 — 대신 직전 실행들의 (elapsed÷후보수)로 이번
/// 실행의 예상 진행률을 외삽하는 데만 쓴다(ETA 진행링, 설계도 §3.7). 값이
/// 없으면(첫 실행) 진행률 추정 없이 경과시간만 노출한다.
final sweepMsPerCandidateProvider = StateProvider<double?>((_) => null);
