import 'macro_models.dart';

/// 거시 지표 설명의 데이터 테이블 기반 3계층 규격.
///
/// 종목 지표(`indicator_guide.dart`)와 동형이되, 거시는 차트 오버레이가 아니라
/// 시계열 데이터를 판정에 쓰므로 [MacroDataGuide]가 차트 가이드를 대체한다.
/// 모달은 이 레지스트리만 소비하고, 지표별 커스텀 위젯이나 switch 분기를 두지 않는다.
///
/// 임계 구간([MacroThresholdBand])은 `macro_calculators.dart`의 실제 판정 사다리를
/// 그대로 옮긴 것이다(값 구간 → [MacroSignalState] 매핑). 계산기 임계값이 바뀌면
/// 이 표도 함께 고쳐야 하며, `macro_guide_test.dart`가 대조 가능한 지표를 검증한다.
final class MacroGuide {
  const MacroGuide({
    required this.plainTitle,
    required this.summaryLine,
    required this.data,
    required this.plain,
    required this.technical,
  });

  /// 모달 헤더 제목(일반인 눈높이). 그리드 셀의 `title`과 다를 수 있다.
  final String plainTitle;

  /// 헤더 부제 한 줄 — 이 지표로 무엇을 보는지.
  final String summaryLine;

  final MacroDataGuide data;
  final MacroPlainGuide plain;
  final MacroTechnicalGuide technical;
}

/// 값 구간 → 상태 한 행. 표로 렌더링되며 [state]가 색과 라벨을 결정한다.
final class MacroThresholdBand {
  const MacroThresholdBand({
    required this.range,
    required this.meaning,
    required this.state,
  });

  /// 값 구간 표현 (예: 'NFCI ≤ -0.7', '5.5 ~ 7.0%').
  final String range;

  /// 짧은 해석 (예: '자금 조달 매우 원활').
  final String meaning;

  /// 이 구간이 매핑되는 판정 상태 — 색/라벨의 단일 진실원.
  final MacroSignalState state;
}

/// [데이터·판정 기준] 계층 — 원천 시계열과 판정 구간 표.
final class MacroDataGuide {
  const MacroDataGuide({
    required this.source,
    required this.updateCadence,
    required this.thresholds,
    required this.history,
  });

  /// 원천 데이터 (FRED 시리즈 ID / CBOE / KIS 등, 원문 코드 유지).
  final String source;

  /// 갱신 주기 (일간/주간/월간/이벤트).
  final String updateCadence;

  /// 값 구간 → 상태 매핑 표.
  final List<MacroThresholdBand> thresholds;

  /// 구간 해석·과거 맥락 한두 문장.
  final String history;
}

/// [상세설명] 계층 — 일반 이용자용 "무엇을 보나 / 어떻게 읽나 / 주의".
final class MacroPlainGuide {
  const MacroPlainGuide({
    required this.whatItSees,
    required this.howToRead,
    required this.caution,
  });

  final String whatItSees;
  final String howToRead;
  final String caution;

  /// 현재 판정 상태를 문장으로 옮긴 행동 참고. 상태 버킷 기준이라 지표 공통이다.
  String postureFor(MacroSignalState state) {
    return switch (state) {
      MacroSignalState.verySupportive ||
      MacroSignalState.supportive ||
      MacroSignalState.stable => '지금은 시장에 비교적 우호적인 쪽으로 읽습니다.',
      MacroSignalState.neutral => '아직 한쪽으로 강하게 기울지 않은 중립 구간입니다.',
      MacroSignalState.caution => '주의가 필요한 구간이라 새 진입은 한 번 더 확인합니다.',
      MacroSignalState.risk ||
      MacroSignalState.stress => '위험 신호가 강해 방어와 현금 비중을 먼저 생각할 구간입니다.',
    };
  }
}

/// [기술설명] 계층 — 정의·산식·출처·한계·신뢰도.
final class MacroTechnicalGuide {
  const MacroTechnicalGuide({
    required this.definition,
    required this.formula,
    required this.sourceDetail,
    required this.limitations,
    required this.reliabilityNote,
  });

  /// 지표 정의.
  final String definition;

  /// 산식·표준화 방식 (예: NFCI 표준화 z-score, CFNAI 3개월 이동평균).
  final String formula;

  /// 시리즈 출처·필드 정의.
  final String sourceDetail;

  /// 한계·왜곡 조건·개정(revision) 주의.
  final List<String> limitations;

  /// 신뢰도 근거.
  final String reliabilityNote;
}

/// 거시 지표 전종(MacroIndicatorId 전체) 설명 레지스트리. 모달·완전성 테스트의 단일 진실원.
const Map<MacroIndicatorId, MacroGuide> macroGuideRegistry = {
  MacroIndicatorId.financialConditions: MacroGuide(
    plainTitle: '금융환경',
    summaryLine: '시중 돈줄이 빡빡한지 느슨한지 보는 시장 체온계',
    data: MacroDataGuide(
      source: 'FRED NFCI (Chicago Fed National Financial Conditions Index)',
      updateCadence: '주간',
      thresholds: [
        MacroThresholdBand(
          range: 'NFCI ≤ -0.7',
          meaning: '자금 조달이 매우 원활',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '-0.7 ~ -0.3',
          meaning: '완화적',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '-0.3 ~ 0.0',
          meaning: '평균보다 느슨',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '0.0 ~ 0.3',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '0.3 ~ 0.7',
          meaning: '긴축 쪽으로 기움',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '0.7 ~ 1.2',
          meaning: '자금 조달 압박 확대',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: 'NFCI > 1.2',
          meaning: '금융 스트레스 심화',
          state: MacroSignalState.stress,
        ),
      ],
      history: '0을 장기 평균으로 맞춘 지수라 음수면 평균보다 완화적, 양수면 긴축적입니다. 위기 국면에서 크게 양수로 튑니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '금리, 신용, 레버리지 같은 자금시장 압박을 한 번에 읽는 지표입니다.',
      howToRead: '값이 낮을수록 돈 빌리기와 자금 조달이 쉽고, 높아질수록 위험자산에 부담이 커집니다.',
      caution: '돈줄이 빡빡해지면 좋은 주식도 같이 흔들릴 수 있으니 시장 전체의 배경으로 봅니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '미국 금융시스템의 위험·신용·레버리지 105개 변수를 하나로 묶은 시카고 연준의 종합 금융환경 지수입니다.',
      formula: '이미 표준화된 z-score 지수라 원값을 그대로 판정에 씁니다. 30일·90일 변화, 365일 범위 위치, 0.3/0.7/1.2 초과 지속일을 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 NFCI. 매주 수요일 기준으로 발표됩니다.',
      limitations: [
        '주간 시리즈라 일간 시장 급변은 며칠 늦게 반영됩니다.',
        '365일 안에 유효 관측치가 12개 미만이면 품질 점수를 낮춥니다.',
      ],
      reliabilityNote: '연준 공식 시리즈를 원값 그대로 사용하며, 관측치 밀도와 30/90일 비교 가능 여부로 품질 점수를 산출합니다.',
    ),
  ),
  MacroIndicatorId.creditRisk: MacroGuide(
    plainTitle: '신용위험',
    summaryLine: '회사채 시장이 얼마나 불안해하는지 보는 스프레드',
    data: MacroDataGuide(
      source: 'FRED BAMLH0A0HYM2 (ICE BofA 하이일드 OAS)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: '< 3.0%',
          meaning: '신용시장 매우 안정',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '3.0 ~ 3.8%',
          meaning: '안정',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '3.8 ~ 4.6%',
          meaning: '평상 구간',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '4.6 ~ 5.5%',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '5.5 ~ 7.0%',
          meaning: '스트레스 확대',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '7.0 ~ 9.0%',
          meaning: '신용 경색 위험',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '≥ 9.0%',
          meaning: '신용 위기 수준',
          state: MacroSignalState.stress,
        ),
      ],
      history: '경기 확장기에는 3~4%대에 머물고, 침체·위기 국면에서 두 자릿수까지 벌어집니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '안전한 국채보다 위험한 회사채에 시장이 얼마나 더 높은 이자를 요구하는지 봅니다.',
      howToRead: '스프레드가 좁으면 신용시장이 편안한 상태이고, 벌어질수록 기업 자금 사정에 대한 불안이 커진 것입니다.',
      caution: '스프레드가 빠르게 벌어지면 주식시장의 방어력도 함께 약해지는 경우가 많습니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '투기등급(하이일드) 회사채와 동일 만기 국채의 옵션조정 스프레드(OAS)입니다.',
      formula: '원값(%)을 그대로 판정에 씁니다. 30/90일 변화, 365일 범위, 5.5%·7.0% 초과 지속일, 30일 고점 대비 축소율을 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 BAMLH0A0HYM2. ICE BofA 지수 기준 매 거래일 발표됩니다.',
      limitations: [
        '스프레드는 금리 수준이 아니라 프리미엄이라 절대금리 방향과 다르게 움직일 수 있습니다.',
        '고점 대비 안도(relief) 신호는 30일 고점이 5.5% 이상일 때만 켜집니다.',
      ],
      reliabilityNote: 'ICE BofA 지수 공식값을 사용하며, 관측치 밀도와 비교 가능 여부로 품질 점수를 매깁니다.',
    ),
  ),
  MacroIndicatorId.yieldCurve: MacroGuide(
    plainTitle: '수익률 곡선',
    summaryLine: '장단기 금리차로 읽는 경기 침체 경계심',
    data: MacroDataGuide(
      source: 'FRED T10Y3M (10년 - 3개월 국채금리차)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: '≥ 1.2%p',
          meaning: '가파른 정상 곡선',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '0.5 ~ 1.2%p',
          meaning: '정상 곡선',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '0.0 ~ 0.5%p',
          meaning: '평탄화',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '-0.5 ~ 0.0%p',
          meaning: '얕은 역전',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '-1.2 ~ -0.5%p',
          meaning: '깊은 역전',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '< -1.2%p',
          meaning: '역대급 역전',
          state: MacroSignalState.stress,
        ),
      ],
      history: '보통 장기금리가 높아 양수(정상)입니다. 역전이 오래가면 과거 침체 국면의 선행 신호로 자주 인용됩니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '10년물과 3개월물 국채금리의 차이로 시장이 경기를 얼마나 걱정하는지 봅니다.',
      howToRead: '양수(장기>단기)면 정상이고, 뒤집혀 음수가 되면 성장 둔화 우려가 커진 것입니다.',
      caution: '역전 자체보다 얼마나 오래 이어지는지가 중요하며, 침체는 대개 시차를 두고 옵니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '10년 국채 수익률에서 3개월 국채 수익률을 뺀 장단기 금리차(%p)입니다.',
      formula: '원값(%p)을 판정에 쓰고, 0 미만 연속 역전일과 90일 저점·회복폭을 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 T10Y3M. 매 거래일 발표됩니다.',
      limitations: [
        '역전 후 실제 경기 반응까지의 시차가 길고 일정하지 않습니다.',
        '침체 경계(recessionWatch) 플래그는 값이 음수이고 역전이 30일 이상이거나 -0.5%p 이하일 때만 켜집니다.',
      ],
      reliabilityNote: '연준 공식 금리차 시리즈를 사용하며 원값 그대로 판정합니다.',
    ),
  ),
  MacroIndicatorId.realYield: MacroGuide(
    plainTitle: '실질금리',
    summaryLine: '물가를 뺀 진짜 금리가 주가 밸류에이션에 주는 부담',
    data: MacroDataGuide(
      source: 'FRED DFII10 (10년 물가연동국채 실질금리)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: '< 0.5%',
          meaning: '할인율 부담 매우 낮음',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '0.5 ~ 1.0%',
          meaning: '완화적',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '1.0 ~ 1.6%',
          meaning: '평상 구간',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '1.6 ~ 2.1%',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '2.1 ~ 2.6%',
          meaning: '성장주 부담 확대',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '2.6 ~ 3.1%',
          meaning: '할인율 압박 심화',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '≥ 3.1%',
          meaning: '밸류에이션 강한 역풍',
          state: MacroSignalState.stress,
        ),
      ],
      history: '2010년대에는 음수까지 내려갔다가 긴축 국면에서 2%대로 올라섰습니다. 성장주 밸류에이션과 반대로 움직이는 경향이 있습니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '명목금리에서 기대물가를 뺀 실질금리가 주식 가치평가에 부담을 주는지 봅니다.',
      howToRead: '실질금리가 높아지면 미래 이익의 현재 가치가 깎여 성장주에 부담이 되고, 내려가면 숨통이 트입니다.',
      caution: '특히 SOXL 같은 성장·기술주는 실질금리 상승에 민감하게 반응합니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '10년 만기 물가연동국채(TIPS)의 시장 실질수익률입니다.',
      formula: '원값(%)을 판정에 쓰고, 30/90일 변화·365일 범위·90일 고점 대비 하락률을 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 DFII10. 매 거래일 발표됩니다.',
      limitations: [
        'TIPS 시장 유동성·수급 왜곡이 실질금리 값에 섞일 수 있습니다.',
      ],
      reliabilityNote: '연준 공식 TIPS 수익률을 원값 그대로 사용합니다.',
    ),
  ),
  MacroIndicatorId.inflationExpectations: MacroGuide(
    plainTitle: '기대물가',
    summaryLine: '시장이 앞으로의 물가 재가속을 걱정하는지 보는 손익분기물가',
    data: MacroDataGuide(
      source: 'FRED T10YIE (10년 Breakeven) · 보조 T5YIE (5년)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: '< 1.2%',
          meaning: '디플레이션 우려',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '1.2 ~ 1.7%',
          meaning: '목표 하단',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '1.7 ~ 2.4%',
          meaning: '잘 고정된 구간',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '2.4 ~ 2.7%',
          meaning: '상단 근접',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '2.7 ~ 3.0%',
          meaning: '재가속 경계',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '> 3.0%',
          meaning: '기대 이탈 위험',
          state: MacroSignalState.risk,
        ),
      ],
      history: '연준 목표(2%) 부근인 1.7~2.4%가 가장 편안한 구간입니다. 너무 낮으면 디플레이션, 너무 높으면 긴축 장기화 우려로 읽습니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '채권시장이 향후 10년 평균 물가를 얼마로 보는지(손익분기물가)를 봅니다.',
      howToRead: '2% 안팎에서 안정적이면 금리 부담이 줄고, 다시 뜨거워지면 중앙은행이 긴축을 유지할 우려가 커집니다.',
      caution: '너무 낮아도(디플레이션) 좋지 않아, 이 지표는 높고 낮음이 아니라 안정 여부로 봅니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '명목 10년 국채와 10년 TIPS의 수익률 차이인 손익분기 기대물가(breakeven)입니다.',
      formula: '10년 breakeven 원값(%)을 판정에 씁니다. 5년 breakeven과의 차이(전단 프리미엄), 1.7~2.4% 고정일, 2.7% 초과·1.2% 미만 지속일을 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 T10YIE(주) + T5YIE(보조). 매 거래일 발표됩니다.',
      limitations: [
        '손익분기물가에는 인플레이션 위험프리미엄과 유동성 프리미엄이 섞여 순수 기대치와 다를 수 있습니다.',
      ],
      reliabilityNote: '연준 공식 breakeven 시리즈를 사용하며, 목표 밴드 대비 위치로 상태를 판정합니다.',
    ),
  ),
  MacroIndicatorId.volatility: MacroGuide(
    plainTitle: '변동성',
    summaryLine: '시장이 얼마나 겁먹고 있는지 보는 공포 온도계',
    data: MacroDataGuide(
      source: 'FRED VIXCLS (CBOE VIX 지수)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: '< 13',
          meaning: '매우 안정(방심 경계)',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '13 ~ 17',
          meaning: '안정',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '17 ~ 21',
          meaning: '정상 변동성',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '21 ~ 26',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '26 ~ 32',
          meaning: '불안 확대',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '32 ~ 40',
          meaning: '공포',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '≥ 40',
          meaning: '패닉',
          state: MacroSignalState.stress,
        ),
      ],
      history: '평상시 12~20 사이에 머물고, 급락·위기 국면에서 30~80까지 튀어 오릅니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '옵션시장이 앞으로 30일간 예상하는 시장 흔들림의 크기를 봅니다.',
      howToRead: '낮고 안정적이면 투자자들이 위험을 받아들이는 분위기이고, 급등하면 공포가 커진 것입니다.',
      caution: '지나치게 낮은 값은 방심의 신호일 수 있어, 극단적으로 낮을 때도 경계합니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: 'S&P500 옵션 가격에서 도출한 향후 30일 기대 변동성(CBOE VIX)입니다.',
      formula: 'VIX 레벨을 판정에 씁니다. 5/30/90일 변화, 365일 평균·표준편차 기반 z-score와 백분위(체제 압력 보조), 구간별 지속일을 계산합니다.',
      sourceDetail: 'FRED 시리즈 VIXCLS. CBOE 산출값을 매 거래일 발표합니다.',
      limitations: [
        '옵션 수급·이벤트 헤지 수요로 실제 실현변동성과 벌어질 수 있습니다.',
      ],
      reliabilityNote: 'CBOE 공식 지수를 사용하며 원값 그대로 판정합니다.',
    ),
  ),
  MacroIndicatorId.fedLiquidity: MacroGuide(
    plainTitle: '연준 유동성',
    summaryLine: '연준 자산 흐름으로 읽는 시장 유동성 방향',
    data: MacroDataGuide(
      source: 'FRED WALCL(연준 총자산) · 보조 RRPONTSYD(역레포)',
      updateCadence: '주간',
      thresholds: [
        MacroThresholdBand(
          range: '90일 +2.0% 이상',
          meaning: '유동성 확장(순풍)',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '-0.5 ~ +2.0%',
          meaning: '완만한 흐름',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '-2.0 ~ -0.5%',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '-4.0 ~ -2.0%',
          meaning: '유동성 축소 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '< -4.0%',
          meaning: '빠른 긴축(역풍)',
          state: MacroSignalState.risk,
        ),
      ],
      history: '판정은 자산 레벨이 아니라 90일 변화율로 합니다. 양적완화기에는 확장, 양적긴축(QT) 국면에서는 축소로 나타납니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '연준 대차대조표(자산)와 역레포 흐름으로 금융시스템 안 달러 유동성의 방향을 봅니다.',
      howToRead: '순유동성이 늘면 위험자산에 우호적이고, 줄면 주식시장 체력이 약해질 수 있습니다.',
      caution: '레벨의 절대값보다 최근 방향(늘고 있는지 줄고 있는지)이 중요합니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '연준 총자산(WALCL)에서 역레포(RRP) 흡수분을 함께 본 유동성 방향 지표입니다.',
      formula: '판정 기준값은 WALCL의 90일 % 변화율입니다. 순유동성 = WALCL − RRP, 역레포 흡수비율, 90일 변화율 기준 확장/축소 지속일을 계산합니다.',
      sourceDetail: 'FRED 시리즈 WALCL(주간) + RRPONTSYD(일간, WALCL 기준일에 맞춤).',
      limitations: [
        'WALCL은 주간 시리즈라 반영이 며칠 늦습니다.',
        '재무부 일반계정(TGA) 변동은 이 계산에 포함하지 않아 순유동성 해석에 한계가 있습니다.',
      ],
      reliabilityNote: '연준 공식 대차대조표 시리즈를 사용하며 90일 변화율로 방향을 판정합니다.',
    ),
  ),
  MacroIndicatorId.growthCycle: MacroGuide(
    plainTitle: '경기 사이클',
    summaryLine: '경제가 확장 쪽인지 둔화 쪽인지 보는 종합 활동지수',
    data: MacroDataGuide(
      source: 'FRED CFNAIMA3 (CFNAI 3개월 이동평균)',
      updateCadence: '월간',
      thresholds: [
        MacroThresholdBand(
          range: '> 0.70',
          meaning: '과열·경기 후반 경계',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '0.30 ~ 0.70',
          meaning: '강한 확장',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '0.10 ~ 0.30',
          meaning: '확장',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '0.0 ~ 0.10',
          meaning: '추세 성장',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '-0.35 ~ 0.0',
          meaning: '둔화',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '-0.70 ~ -0.35',
          meaning: '위축',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '< -0.70',
          meaning: '침체 위험',
          state: MacroSignalState.stress,
        ),
      ],
      history: '0이 추세 성장입니다. -0.70 아래로 내려가면 과거 침체와 겹친 경우가 많고, +0.70 위는 과열 신호로 봅니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '생산, 고용, 소비, 판매 85개 지표를 묶어 경제 활동이 추세보다 강한지 약한지 봅니다.',
      howToRead: '0보다 높으면 추세 이상 확장, 낮으면 둔화 쪽입니다. 다만 너무 높으면 경기 후반 과열로도 읽습니다.',
      caution: '월간 지표라 반응이 느리고, 발표 시 과거치가 개정되는 점을 감안합니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '시카고 연준의 전미활동지수(CFNAI)를 3개월 이동평균으로 다듬은 값입니다.',
      formula: 'CFNAIMA3 원값을 판정에 씁니다. 시리즈가 없으면 CFNAI 월값의 최근 3개 평균으로 대체 산출합니다. 확장/위축/침체위험 지속 개월수를 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 CFNAIMA3(주) + CFNAI(대체 산출용). 매월 발표됩니다.',
      limitations: [
        '월간 저빈도 지표라 전환점을 늦게 반영합니다.',
        '발표 때 과거 값이 자주 개정(revision)되므로 최근 1~2개월치는 잠정치입니다.',
      ],
      reliabilityNote: '연준 공식 3개월 이동평균 시리즈를 우선 사용하고, 결측 시에만 동일 정의로 대체 산출합니다.',
    ),
  ),
  MacroIndicatorId.dollarPressure: MacroGuide(
    plainTitle: '달러 압력',
    summaryLine: '달러 강세 속도가 글로벌 위험자산을 누르는지 보는 지표',
    data: MacroDataGuide(
      source: 'FRED DTWEXBGS (광범위 무역가중 달러지수)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: '60일 -3% 이하',
          meaning: '달러 약세(우호)',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '-3 ~ -1%',
          meaning: '완만한 약세',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '-1 ~ +1.5%',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '+1.5 ~ +4%',
          meaning: '강세 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '+4% 초과',
          meaning: '급격한 강세(역풍)',
          state: MacroSignalState.risk,
        ),
      ],
      history: '판정은 지수 레벨이 아니라 60일 변화율로 합니다. 위험회피 국면에서 달러가 빠르게 강해지며 신흥국·원자재에 부담을 줍니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '주요 교역 상대 통화 대비 달러의 최근 강세 속도를 봅니다.',
      howToRead: '달러가 빠르게 강해지면 해외 자금·원자재·미국 기업 실적에 부담이 되고, 약해지면 위험자산에 우호적입니다.',
      caution: '방향보다 속도가 중요하며, 완만한 강세는 시장이 소화하는 경우가 많습니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '재화·서비스 교역량으로 가중한 미국 달러의 광범위 지수(Broad Dollar Index)입니다.',
      formula: '판정 기준값은 60일 % 변화율입니다. 30/90일 변화, 365일 고점 대비 하락률, 60일 변화율 기준 강세/위험/안도 지속일을 계산합니다.',
      sourceDetail: 'FRED 시리즈 DTWEXBGS. 매 거래일 발표됩니다.',
      limitations: [
        '교역가중 지수라 특정 통화쌍(달러/원 등) 움직임과 다를 수 있습니다.',
      ],
      reliabilityNote: '연준 공식 교역가중 지수를 사용하며 60일 변화율로 압력을 판정합니다.',
    ),
  ),
  MacroIndicatorId.marketBreadth: MacroGuide(
    plainTitle: '시장 내부건강',
    summaryLine: '지수만 오르는지, 여러 자산이 같이 건강한지 보는 폭 지표',
    data: MacroDataGuide(
      source: 'KIS ETF 일봉 (SPY·QQQ·IWM·HYG)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: '4/4 (100%)',
          meaning: '전면 참여',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '3/4 (75%)',
          meaning: '폭 양호',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '2/4 (50%)',
          meaning: '절반 참여',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '1/4 (25%)',
          meaning: '폭 좁음 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '0/4 (0%)',
          meaning: '광범위 약세',
          state: MacroSignalState.risk,
        ),
      ],
      history: '상승이 대형주 몇 개에만 몰리면 비율이 낮아지고, 지수 상승의 신뢰가 떨어집니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '대형주(SPY)·기술주(QQQ)·중소형주(IWM)·하이일드채(HYG)가 각자 50일선 위에 있는 비율을 봅니다.',
      howToRead: '많은 자산이 함께 50일선 위면 상승 폭이 넓고 건강한 것이고, 소수만 오르면 폭이 좁은 것입니다.',
      caution: '지수만 신고가인데 폭이 좁아지면 상승의 신뢰가 낮다는 경고로 봅니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '대표 ETF 4종이 각자 50일 이동평균 위에 있는지로 시장 참여의 폭을 측정합니다.',
      formula: '비율 = (50일선 위 종목 수) / (관측 가능 종목 수). 200일선 위 비율, 20일 모멘텀 비율, 위험선호 비율(SPY/QQQ/IWM)을 보조로 계산합니다.',
      sourceDetail: 'KIS 일봉 (SPY·QQQ·IWM·HYG). 종목당 최소 50봉, 최신일 대비 7일 이내 신선도를 요구합니다.',
      limitations: [
        '4종 바스켓이라 전체 시장 폭의 근사치이며, 개별 종목 등락선(A/D)만큼 세밀하지 않습니다.',
        'KIS 데이터 지연·결측 시 관측 가능 종목 수가 줄어 비율이 흔들릴 수 있습니다.',
      ],
      reliabilityNote: '실거래 ETF 종가와 이동평균으로 산출하며, 바스켓 신선도·최소 봉수를 게이트로 둡니다.',
    ),
  ),
  MacroIndicatorId.economicCalendarRisk: MacroGuide(
    plainTitle: '경제 캘린더 위험',
    summaryLine: '이번 주 시장을 흔들 주요 발표가 임박했는지 보는 지표',
    data: MacroDataGuide(
      source: 'FRED 릴리스 캘린더 (14일 선행 창)',
      updateCadence: '이벤트',
      thresholds: [
        MacroThresholdBand(
          range: '위험점수 < 30',
          meaning: '임박 이벤트 없음',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '30 ~ 55',
          meaning: '이벤트 접근',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '55 ~ 80',
          meaning: '중요 이벤트 근접',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '≥ 80',
          meaning: '당일·핵심 발표',
          state: MacroSignalState.risk,
        ),
      ],
      history: '위험점수는 가장 가까운 예정 이벤트의 근접도와 중요도를 합쳐 0~100으로 만듭니다. FOMC·CPI·고용보고서가 가까울수록 높아집니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: 'FOMC, CPI, 고용보고서 같은 시장을 흔들 수 있는 발표가 얼마나 가까운지 봅니다.',
      howToRead: '중요 발표가 임박할수록 위험점수가 올라갑니다. 발표 전후로 변동성이 커질 수 있습니다.',
      caution: '이벤트가 가까우면 포지션 크기와 손절 계획을 평소보다 보수적으로 봅니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '예정된 주요 경제 발표까지의 거리와 중요도를 합친 캘린더 위험 점수입니다.',
      formula: '위험점수 = 근접도 × 75 + 중요도가중 × 25. 근접도는 당일 1.0, 1일 이내 0.9, 3일 0.65, 7일 0.35, 그 외 0.15입니다.',
      sourceDetail: 'FRED 릴리스 캘린더에서 향후 14일 이벤트를 조회합니다.',
      limitations: [
        '이벤트별 중요도는 단순화된 가중치라 실제 시장 반응 크기와 다를 수 있습니다.',
        '데이터 완전성과 무관하게 품질 점수를 75로 고정합니다.',
      ],
      reliabilityNote: 'FRED 공식 릴리스 일정을 실조회하며, 과거 이벤트를 현재 위험처럼 재사용하지 않습니다.',
    ),
  ),
  MacroIndicatorId.putCallRatio: MacroGuide(
    plainTitle: '옵션 방어비율',
    summaryLine: '옵션 투자자들이 하락 보험을 얼마나 사는지 보는 심리 지표',
    data: MacroDataGuide(
      source: 'CBOE 일간 시장통계 (total put/call)',
      updateCadence: '일간(거래일)',
      thresholds: [
        MacroThresholdBand(
          range: '≤ 0.55',
          meaning: '지나친 낙관(방심)',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '0.55 ~ 0.70',
          meaning: '낙관 우위',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '0.70 ~ 1.05',
          meaning: '균형',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '1.05 ~ 1.20',
          meaning: '방어 심리 확대',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '1.20 ~ 1.40',
          meaning: '공포',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '≥ 1.40',
          meaning: '극단적 공포',
          state: MacroSignalState.stress,
        ),
      ],
      history: '양극단은 역발상 신호로도 읽습니다. 너무 낮으면 방심, 너무 높으면 과도한 공포로 봅니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '풋옵션(하락 보험)과 콜옵션(상승 베팅)의 거래 비율을 봅니다.',
      howToRead: '비율이 높으면 하락 대비 심리가 강하고, 낮으면 낙관적입니다. 양쪽 극단은 반대로 뒤집힐 신호일 수 있습니다.',
      caution: '심리 지표라 방향 예측이 아니라 시장 분위기의 참고로 씁니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: 'CBOE 전체 옵션의 풋/콜 거래량 비율(심리 지표)입니다.',
      formula: '당일 비율을 판정에 씁니다. 위험점수는 1.0 이상이면 (비율-1.0)/0.5 기준 0~100, 0.7 미만(과열)이면 (0.7-비율)/0.2 기준 0~55로 환산합니다 — 과열 쪽 위험은 방어 쪽보다 낮게 봅니다.',
      sourceDetail: 'CBOE 일간 시장통계의 total put/call ratio. 거래일마다 갱신됩니다.',
      limitations: [
        '집계 범위(total/equity/index)에 따라 절대 수준이 달라 해석 기준이 바뀔 수 있습니다.',
        '데이터 완전성과 무관하게 품질 점수를 80으로 고정합니다.',
      ],
      reliabilityNote: 'CBOE 공식 일간 통계를 사용하며, 소스 미연결 시 계획 카드(데이터 없음)로만 노출합니다.',
    ),
  ),
  MacroIndicatorId.consumerExpectationStress: MacroGuide(
    plainTitle: '소비자 기대 스트레스',
    summaryLine: '소비자가 앞으로의 경제를 얼마나 걱정하는지 보는 심리',
    data: MacroDataGuide(
      source: 'FRED UMCSENT (미시간대 소비자심리지수)',
      updateCadence: '월간',
      thresholds: [
        MacroThresholdBand(
          range: '≥ 90',
          meaning: '소비 심리 견조',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '70 ~ 90',
          meaning: '평상 구간',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '60 ~ 70',
          meaning: '심리 위축 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '50 ~ 60',
          meaning: '심리 약세',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '≤ 50',
          meaning: '심리 침체 수준',
          state: MacroSignalState.stress,
        ),
      ],
      history: '지수가 높을수록 소비자가 경제를 낙관하는 것입니다. 침체 국면에서 50~60까지 내려가곤 합니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '가계가 현재와 앞으로의 경제 상황을 얼마나 밝게 또는 어둡게 보는지 봅니다.',
      howToRead: '심리가 약해지면 지출 둔화와 경기 부담으로, 회복되면 경기 민감 소비에 숨통이 트입니다.',
      caution: '월간 지표라 반응이 느리고, 정치·물가 뉴스에 심리가 크게 출렁일 수 있습니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '미시간대가 조사하는 소비자심리지수(현재+기대)입니다.',
      formula: '지수 레벨을 판정에 씁니다. 90일 변화, 365일 범위 위치를 합쳐 스트레스 점수를 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 UMCSENT. 매월(예비·확정) 발표됩니다.',
      limitations: [
        '설문 기반 심리라 실제 소비 지출과 시차·괴리가 있을 수 있습니다.',
        '월간 저빈도라 최신 시장 상황을 즉시 반영하지 못합니다.',
      ],
      reliabilityNote: '미시간대 공식 지수를 사용하며, 소스 미연결 시 계획 카드(데이터 없음)로만 노출합니다.',
    ),
  ),
  MacroIndicatorId.sectorRelativeStrength: MacroGuide(
    plainTitle: '섹터 상대강도',
    summaryLine: '돈이 어느 섹터로 몰리고 빠지는지 보는 로테이션 지표',
    data: MacroDataGuide(
      source: 'KIS 섹터 ETF 일봉 (XLK·XLY·XLF 등 11종 vs SPY)',
      updateCadence: '일간',
      thresholds: [
        MacroThresholdBand(
          range: 'SPY 상회 ≥ 75%',
          meaning: '광범위 리더십',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '50 ~ 75%',
          meaning: '리더십 양호',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '25 ~ 50%',
          meaning: '리더십 좁음 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '< 25%',
          meaning: '리더십 편중',
          state: MacroSignalState.risk,
        ),
      ],
      history: 'SPY보다 20일 성과가 앞선 섹터의 비율입니다. 리더십이 소수 섹터로 좁아지면 시장 질이 약해진 신호로 봅니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '11개 섹터 ETF가 지수(SPY)보다 최근 20일간 앞섰는지 뒤졌는지를 봅니다.',
      howToRead: '많은 섹터가 지수를 앞서면 상승 리더십이 넓고, 소수만 앞서면 특정 섹터에 쏠린 것입니다.',
      caution: '리더십이 성장주·방어주·경기민감주 중 어디에 있는지도 함께 봅니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '섹터 SPDR ETF 11종의 20일 성과에서 SPY 20일 성과를 뺀 상대강도입니다.',
      formula: '비율 = (SPY를 앞선 섹터 수) / (관측 가능 섹터 수). 최강 리더 섹터, 집중 위험(1-비율)을 보조로 계산합니다.',
      sourceDetail: 'KIS 일봉 (XLK·XLY·XLF·XLV·XLI·XLC·XLE·XLP·XLU·XLB·XLRE vs SPY). SPY 최소 21봉을 요구합니다.',
      limitations: [
        'GICS 11개 섹터 ETF 기준이라 하위 산업·개별 종목 로테이션은 담지 못합니다.',
        'SPY 데이터가 없으면 지표 자체를 데이터 없음으로 처리합니다.',
      ],
      reliabilityNote: '실거래 섹터 ETF 종가로 상대성과를 산출하며, 벤치마크(SPY) 유효성을 게이트로 둡니다.',
    ),
  ),
  MacroIndicatorId.laborMomentum: MacroGuide(
    plainTitle: '고용 모멘텀',
    summaryLine: '실업수당 청구로 읽는 고용시장 냉각 속도',
    data: MacroDataGuide(
      source: 'FRED ICSA (주간 신규 실업수당청구, 4주 이동평균)',
      updateCadence: '주간',
      thresholds: [
        MacroThresholdBand(
          range: '< 21.0만 건',
          meaning: '고용시장 매우 견조',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '21.0 ~ 22.5만 건',
          meaning: '견조',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '22.5 ~ 24.5만 건',
          meaning: '평상 구간',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '24.5 ~ 26.0만 건',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '26.0 ~ 28.0만 건',
          meaning: '고용 둔화 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '28.0 ~ 32.0만 건',
          meaning: '냉각 확대',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '≥ 32.0만 건',
          meaning: '고용 급랭',
          state: MacroSignalState.stress,
        ),
      ],
      history: '확장기에는 20~24만 건대에 머물고, 침체 진입기에 30만 건을 넘어섭니다. 8주 전 대비 4주 평균이 +15% 급등하면 한 단계 강등합니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '매주 새로 접수되는 실업수당 청구 건수의 4주 평균으로 고용시장이 식고 있는지 봅니다.',
      howToRead: '청구가 적고 안정적이면 고용이 탄탄한 것이고, 빠르게 늘면 해고가 번지는 초기 신호입니다.',
      caution: '주간 지표라 노이즈가 커서 4주 평균으로 다듬어 보며, 단주 급등은 특이 요인일 수 있습니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '주간 신규 실업수당청구(ICSA) 건수의 최근 4주 이동평균입니다.',
      formula: '판정값 = 최근 4주 평균 건수. 8주 급등율 = 최근 4주 평균 / 8주 전 4주 평균 − 1. 급등율 ≥ +15%면 상태를 한 단계 강등합니다.',
      sourceDetail: 'FRED 시리즈 ICSA. 매주 목요일 전주치를 발표합니다.',
      limitations: [
        '주간 시리즈라 명절·계절 요인으로 단기 급등락이 있어 4주 평균으로 완화합니다.',
        '고용은 후행 지표라 전환점을 시장보다 늦게 반영할 수 있습니다.',
      ],
      reliabilityNote: '노동부 공식 청구 건수를 4주 평균으로 사용하며, 유효 관측치 밀도로 품질 점수를 매깁니다.',
    ),
  ),
  MacroIndicatorId.sahmRule: MacroGuide(
    plainTitle: '삼의 법칙',
    summaryLine: '실업률 상승 속도로 읽는 침체 개시 신호',
    data: MacroDataGuide(
      source: 'FRED SAHMREALTIME (Sahm Rule Recession Indicator)',
      updateCadence: '월간',
      thresholds: [
        MacroThresholdBand(
          range: '< 0.10%p',
          meaning: '고용 안정',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '0.10 ~ 0.20%p',
          meaning: '양호',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '0.20 ~ 0.28%p',
          meaning: '평상 구간',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '0.28 ~ 0.33%p',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '0.33 ~ 0.50%p',
          meaning: '침체 경계',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '0.50 ~ 0.80%p',
          meaning: '침체 발동선 돌파',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '≥ 0.80%p',
          meaning: '침체 심화',
          state: MacroSignalState.stress,
        ),
      ],
      history: '0.50%p 돌파는 역사적으로 침체 개시와 겹쳤습니다. 확장기에는 0 근처에 머뭅니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '실업률 3개월 평균이 최근 12개월 최저점 대비 얼마나 올랐는지로 침체 신호를 봅니다.',
      howToRead: '값이 낮으면 고용이 안정적이고, 0.5%p에 다가갈수록 경기 침체가 시작됐을 가능성이 커집니다.',
      caution: '실시간(realtime) 버전은 발표 당시 데이터 기준이라 이후 개정으로 값이 조정될 수 있습니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '실업률 3개월 이동평균에서 직전 12개월 최저 3개월 평균을 뺀 삼의 법칙 실시간 지표입니다.',
      formula: '지표 원값(%p)을 판정에 씁니다. 0.50%p가 침체 발동 임계이며, 값이 높을수록 스트레스 강도가 커집니다.',
      sourceDetail: 'FRED 시리즈 SAHMREALTIME. 고용보고서 발표에 맞춰 매월 갱신됩니다.',
      limitations: [
        '경험칙 기반 신호라 오탐(false positive) 가능성이 있고, 침체를 사후적으로 확인하는 성격입니다.',
        '월간 저빈도라 최신 시장 상황을 즉시 반영하지 못합니다.',
      ],
      reliabilityNote: 'Sahm 박사 정의를 그대로 구현한 FRED 공식 실시간 시리즈를 원값으로 사용합니다.',
    ),
  ),
  MacroIndicatorId.moneySupply: MacroGuide(
    plainTitle: '통화량',
    summaryLine: 'M2 증가율로 읽는 시중 유동성 방향',
    data: MacroDataGuide(
      source: 'FRED M2SL (M2 통화량, 전년동월비)',
      updateCadence: '월간',
      thresholds: [
        MacroThresholdBand(
          range: 'YoY > 8%',
          meaning: '유동성 매우 풍부',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '5 ~ 8%',
          meaning: '유동성 확장',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '2 ~ 5%',
          meaning: '평상 증가',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '0 ~ 2%',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '-2 ~ 0%',
          meaning: '증가 정체 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '-4 ~ -2%',
          meaning: '통화 수축',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '< -4%',
          meaning: '급격한 수축',
          state: MacroSignalState.stress,
        ),
      ],
      history: '역사적으로 M2는 연 5~7% 늘었습니다. 2022~2023년에는 사상 처음 전년비 마이너스로 수축했습니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '시중에 도는 넓은 의미의 돈(M2)이 1년 전보다 얼마나 늘거나 줄었는지 봅니다.',
      howToRead: '통화량이 꾸준히 늘면 위험자산에 우호적이고, 줄어들면 유동성 위축으로 부담이 됩니다.',
      caution: '통화량 증가가 곧바로 주가로 이어지진 않으며, 과도한 증가는 물가 자극 요인이기도 합니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '계절조정 M2 통화량의 전년동월비(YoY) 증가율입니다.',
      formula: 'YoY(%) = 최신 M2 / 12개월 전 M2 − 1. 3개월 전 YoY와의 차이로 가속·감속을 보조로 계산합니다.',
      sourceDetail: 'FRED 시리즈 M2SL(계절조정, 월간). 매월 발표되며 과거치가 개정될 수 있습니다.',
      limitations: [
        '2020~2021년 코로나 급증의 기저효과로 이후 YoY가 왜곡될 수 있습니다.',
        '월간 저빈도라 반영이 느리고, 유동성과 주가의 관계는 시차·국면 의존적입니다.',
      ],
      reliabilityNote: '연준 공식 M2 시리즈로 전년동월비를 산출하며, 12개월 전 관측치 존재를 게이트로 둡니다.',
    ),
  ),
  MacroIndicatorId.semiconductorCycle: MacroGuide(
    plainTitle: '반도체 사이클',
    summaryLine: '반도체 산업생산으로 읽는 SOXL 직결 업황',
    data: MacroDataGuide(
      source: 'FRED IPG3344S (반도체·부품 산업생산, 전년동월비)',
      updateCadence: '월간',
      thresholds: [
        MacroThresholdBand(
          range: 'YoY > 12%',
          meaning: '강한 업사이클',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '6 ~ 12%',
          meaning: '업사이클',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '2 ~ 6%',
          meaning: '완만한 확장',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '-2 ~ 2%',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '-6 ~ -2%',
          meaning: '둔화 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '-12 ~ -6%',
          meaning: '다운사이클',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '< -12%',
          meaning: '깊은 다운사이클',
          state: MacroSignalState.stress,
        ),
      ],
      history: '반도체 생산은 변동이 큰 순환 업종입니다. 위 구간은 기본 사다리이며, 3개월 모멘텀 부호로 한 단계 보정합니다(확장 중이면 개선, 위축 중이면 강등).',
    ),
    plain: MacroPlainGuide(
      whatItSees: '미국 반도체·부품 공장의 생산량이 1년 전보다 얼마나 늘거나 줄었는지 봅니다.',
      howToRead: '생산이 전년비 증가하며 최근 3개월도 오르면 업사이클, 감소하며 꺾이면 다운사이클로 봅니다.',
      caution: 'SOXL과 가장 직결된 실물 지표지만 월간·후행이라 주가가 먼저 움직인 뒤 확인되는 경우가 많습니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '반도체 및 관련 부품 제조업(NAICS 3344)의 산업생산지수(IPG3344S) 전년동월비입니다.',
      formula: 'YoY(%) = 최신 / 12개월 전 − 1. 3개월 모멘텀(%) = 최신 / 3개월 전 − 1. 모멘텀이 +1%p 이상이면 한 단계 개선, −1%p 이하면 한 단계 강등합니다.',
      sourceDetail: 'FRED 시리즈 IPG3344S(계절조정, 월간). 산업생산 보고서로 매월 발표됩니다.',
      limitations: [
        '미국 국내 생산 기준이라 글로벌 반도체 수요·재고 사이클과 시차가 있을 수 있습니다.',
        '월간·후행 지표이며 발표 시 과거치가 개정됩니다.',
      ],
      reliabilityNote: '연준 산업생산 공식 시리즈로 전년동월비와 모멘텀을 산출하며, 12개월 전 관측치를 게이트로 둡니다.',
    ),
  ),
  MacroIndicatorId.capexCycle: MacroGuide(
    plainTitle: '설비투자 사이클',
    summaryLine: '핵심 자본재 신규주문으로 읽는 기업 투자 방향',
    data: MacroDataGuide(
      source: 'FRED NEWORDER (비국방 자본재 신규주문, 항공 제외, 전년동월비)',
      updateCadence: '월간',
      thresholds: [
        MacroThresholdBand(
          range: 'YoY > 10%',
          meaning: '설비투자 강한 확장',
          state: MacroSignalState.verySupportive,
        ),
        MacroThresholdBand(
          range: '5 ~ 10%',
          meaning: '확장',
          state: MacroSignalState.supportive,
        ),
        MacroThresholdBand(
          range: '2 ~ 5%',
          meaning: '완만한 확장',
          state: MacroSignalState.stable,
        ),
        MacroThresholdBand(
          range: '-1 ~ 2%',
          meaning: '중립',
          state: MacroSignalState.neutral,
        ),
        MacroThresholdBand(
          range: '-4 ~ -1%',
          meaning: '투자 둔화 주의',
          state: MacroSignalState.caution,
        ),
        MacroThresholdBand(
          range: '-8 ~ -4%',
          meaning: '투자 위축',
          state: MacroSignalState.risk,
        ),
        MacroThresholdBand(
          range: '< -8%',
          meaning: '투자 급랭',
          state: MacroSignalState.stress,
        ),
      ],
      history: '핵심 자본재 주문은 기업 설비투자의 선행 신호입니다. 위 구간은 기본 사다리이며, 2개월 연속 전월비 감소 시 한 단계 강등합니다.',
    ),
    plain: MacroPlainGuide(
      whatItSees: '기업이 공장·장비에 쓰려고 주문한 핵심 자본재(항공·국방 제외)가 1년 전보다 얼마나 늘었는지 봅니다.',
      howToRead: '주문이 전년비 늘면 기업이 미래에 투자하는 것이고, 줄면 투자 심리가 위축된 신호입니다.',
      caution: '설비투자는 반도체 전방 수요와 연결되지만, 월간·변동성이 커 2개월 연속 흐름으로 봅니다.',
    ),
    technical: MacroTechnicalGuide(
      definition: '비국방 자본재(항공기 제외) 신규주문(NEWORDER)의 전년동월비입니다. 미래 기업 투자의 선행 지표로 쓰입니다.',
      formula: 'YoY(%) = 최신 / 12개월 전 − 1. 최근 2개월 전월비가 모두 감소하면 상태를 한 단계 강등합니다.',
      sourceDetail: 'FRED 시리즈 NEWORDER(계절조정, 월간). 내구재 주문 보고서로 매월 발표됩니다.',
      limitations: [
        '월간 변동성이 크고 발표 시 과거치가 개정됩니다.',
        '명목 달러 기준이라 물가 상승기에는 실질 투자 증가를 과대평가할 수 있습니다.',
      ],
      reliabilityNote: '센서스국 공식 신규주문 시리즈로 전년동월비를 산출하며, 12개월 전 관측치를 게이트로 둡니다.',
    ),
  ),
};
