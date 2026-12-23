import 'indicator_models.dart';
import '../macro/macro_models.dart';

/// Reading aids only. Groups, examples and cross-checks never change a signal,
/// portfolio allocation, order permission or strategy formula.
class IndicatorUsage {
  const IndicatorUsage(
    this.name,
    this.group,
    this.question,
    this.nextCheck,
    this.pitfall,
  );
  final String name;
  final String group;
  final String question;
  final String nextCheck;
  final String pitfall;
}

const starterIndicators = {
  IndicatorFamily.trendTemplate,
  IndicatorFamily.relativeStrength,
  IndicatorFamily.macd,
  IndicatorFamily.rsiStochRsi,
  IndicatorFamily.bollingerBands,
  IndicatorFamily.onBalanceVolume,
};

const starterMacroIndicators = {
  MacroIndicatorId.financialConditions,
  MacroIndicatorId.creditRisk,
  MacroIndicatorId.volatility,
  MacroIndicatorId.growthCycle,
  MacroIndicatorId.yieldCurve,
  MacroIndicatorId.economicCalendarRisk,
};

String indicatorReadingLabel(IndicatorStatus status) {
  if (status.availability == IndicatorAvailability.unavailable ||
      status.state == null) {
    return '확인 불가';
  }
  return switch (status.state!) {
    IndicatorSignalState.strongBuy => '매우 우호',
    IndicatorSignalState.buy => '우호',
    IndicatorSignalState.healthy => '양호',
    IndicatorSignalState.neutral => '중립',
    IndicatorSignalState.caution => '주의',
    IndicatorSignalState.danger => '위험',
    IndicatorSignalState.avoid => '매우 위험',
  };
}

/// Exhaustive switches force every new indicator to have a usable explanation.
IndicatorUsage indicatorUsage(IndicatorFamily family) => switch (family) {
  IndicatorFamily.relativeStrength => const IndicatorUsage(
    '시장 대비 강도',
    '비교·위험',
    '비교 종목보다 잘 버티고 있나요?',
    '비교 종목과 같은 날짜인지 확인하고 추세 조건을 함께 보세요.',
    '상대적으로 강해도 주가 자체는 하락할 수 있습니다.',
  ),
  IndicatorFamily.mansfieldRelativeStrength => const IndicatorUsage(
    '장기 주도력',
    '비교·위험',
    '장기적으로 시장을 앞서고 있나요?',
    'RS와 장기 추세가 같은 방향인지 확인하세요.',
    '0 위라는 사실만으로 단기 상승을 보장하지 않습니다.',
  ),
  IndicatorFamily.trendTemplate => const IndicatorUsage(
    '상승 추세 조건',
    '추세',
    '장기 상승의 기본 조건을 갖췄나요?',
    '시장 대비 강도와 현재 가격의 과열 여부를 함께 보세요.',
    '조건 충족은 매수 시점이나 체결 승인이 아닙니다.',
  ),
  IndicatorFamily.squeezeMomentum => const IndicatorUsage(
    '압축 뒤 움직임',
    '변동성',
    '조용한 구간 뒤 움직임이 커지나요?',
    '압축 해제 뒤 방향과 거래량이 유지되는지 확인하세요.',
    '압축만으로 돌파 방향을 미리 알 수 없습니다.',
  ),
  IndicatorFamily.macd => const IndicatorUsage(
    '추세의 힘',
    '힘·과열',
    '상승·하락의 힘이 바뀌고 있나요?',
    '장기 추세와 거래량이 같은 방향인지 함께 보세요.',
    '횡보장에서는 교차가 자주 뒤집힐 수 있습니다.',
  ),
  IndicatorFamily.rsiStochRsi => const IndicatorUsage(
    '과열과 되돌림',
    '힘·과열',
    '최근 움직임이 한쪽으로 쏠렸나요?',
    '추세가 이어지는지 MACD와 가격 위치로 확인하세요.',
    '과매수는 즉시 매도, 과매도는 즉시 매수라는 뜻이 아닙니다.',
  ),
  IndicatorFamily.bollingerBands => const IndicatorUsage(
    '평소 대비 가격 위치',
    '변동성',
    '가격이 평소 범위의 어디에 있나요?',
    '밴드 폭 변화와 추세가 함께 움직이는지 보세요.',
    '밴드 바깥에서도 강한 추세가 이어질 수 있습니다.',
  ),
  IndicatorFamily.ichimokuCloud => const IndicatorUsage(
    '구름대와 추세',
    '추세',
    '가격이 지지·저항 구간 위에 있나요?',
    '구름 위·아래 위치와 장기 추세를 함께 보세요.',
    '미래 쪽에 그린 구름도 미래 가격 예측은 아닙니다.',
  ),
  IndicatorFamily.smartMoneyConcept => const IndicatorUsage(
    '고점·저점 구조',
    '추세',
    '고점과 저점의 구조가 바뀌었나요?',
    '구조 돌파 후 가격 유지와 거래량을 확인하세요.',
    '봉 기반 추정이며 기관 주문을 직접 관측한 것이 아닙니다.',
  ),
  IndicatorFamily.overlays => const IndicatorUsage(
    '가격 통로와 중심',
    '추세',
    '최근 고가·저가 범위의 어디인가요?',
    '범위 돌파가 유지되는지와 변동성을 함께 보세요.',
    '과거 범위의 중심선이 공정가치나 보장된 지지는 아닙니다.',
  ),
  IndicatorFamily.anchoredVwap => const IndicatorUsage(
    '거래량 가중 평균가격',
    '거래량',
    '기준점 이후 평균 거래가격 위인가요?',
    '어느 시점을 기준으로 누적했는지 먼저 확인하세요.',
    '기준점이 바뀌면 같은 가격도 해석이 달라집니다.',
  ),
  IndicatorFamily.adxDmi => const IndicatorUsage(
    '추세의 세기',
    '추세',
    '뚜렷한 추세가 있고 어느 쪽인가요?',
    'ADX의 세기와 +DI/-DI의 방향을 나눠 보세요.',
    'ADX가 높다는 것만으로 상승 추세라는 뜻은 아닙니다.',
  ),
  IndicatorFamily.onBalanceVolume => const IndicatorUsage(
    '가격을 받치는 거래량',
    '거래량',
    '가격 움직임에 거래량이 동반되나요?',
    '가격과 OBV가 반대로 가는지 함께 확인하세요.',
    '실제 매수·매도 주체의 자금 흐름을 직접 집계한 값은 아닙니다.',
  ),
  IndicatorFamily.volumeProfile => const IndicatorUsage(
    '거래가 모인 가격대',
    '거래량',
    '어느 가격대에 거래가 집중됐나요?',
    '분석 기간과 근사 방식부터 확인하세요.',
    '일봉으로 추정한 분포는 실제 가격별 체결 분포와 다릅니다.',
  ),
  IndicatorFamily.superTrend => const IndicatorUsage(
    '변동성 기반 추세선',
    '추세',
    '가격이 추세선 위에 유지되나요?',
    '선 전환 후 유지 여부와 변동성을 확인하세요.',
    '횡보장에서는 방향 전환이 잦을 수 있습니다.',
  ),
  IndicatorFamily.trendlineBreaks => const IndicatorUsage(
    '추세선 돌파',
    '추세',
    '기존 추세 경계를 벗어났나요?',
    '돌파 후 종가 유지와 거래량을 확인하세요.',
    '잠깐 선을 넘는 것과 추세 전환은 다릅니다.',
  ),
  IndicatorFamily.waveTrend => const IndicatorUsage(
    '가격 파동의 힘',
    '힘·과열',
    '단기 파동이 둔화되거나 돌아서나요?',
    '장기 추세와 신호가 충돌하는지 확인하세요.',
    '단기 교차는 여러 번 실패할 수 있습니다.',
  ),
  IndicatorFamily.moneyFlowIndex => const IndicatorUsage(
    '거래량을 반영한 과열',
    '거래량',
    '가격과 거래량이 함께 쏠렸나요?',
    'RSI와 거래량이 같은 해석을 뒷받침하는지 보세요.',
    'RSI와 비슷한 정보를 중복 확신으로 세지 마세요.',
  ),
  IndicatorFamily.keltnerChannels => const IndicatorUsage(
    '변동성 통로',
    '변동성',
    '평균 움직임 범위를 벗어났나요?',
    '볼린저 밴드의 압축·확장과 함께 보세요.',
    '통로 이탈만으로 반전이나 돌파를 단정하지 마세요.',
  ),
  IndicatorFamily.parabolicSar => const IndicatorUsage(
    '추세 전환 추적',
    '추세',
    '추적선과 가격의 위치가 바뀌었나요?',
    'ADX로 추세가 있는 장인지 먼저 확인하세요.',
    '표시된 선은 실제 주문의 손절가가 아닙니다.',
  ),
  IndicatorFamily.hullMovingAverage => const IndicatorUsage(
    '빠른 추세 변화',
    '추세',
    '최근 평균가격의 기울기가 바뀌나요?',
    '빠른 선과 긴 선의 방향이 일치하는지 보세요.',
    '빠른 반응만큼 작은 등락에도 방향이 바뀝니다.',
  ),
  IndicatorFamily.intrabarStrength => const IndicatorUsage(
    '하루 안의 가격 강도',
    '힘·과열',
    '종가가 당일 고가 쪽에 있나요?',
    '하루 봉보다 여러 날의 추세를 함께 보세요.',
    '하루 봉의 강도만으로 다음 날 방향을 알 수 없습니다.',
  ),
  IndicatorFamily.barPositionReversal9 => const IndicatorUsage(
    '최근 범위의 되돌림',
    '힘·과열',
    '최근 9개 봉에서 되돌림 조건인가요?',
    '기간과 종가 위치를 원본 값으로 확인하세요.',
    '통계적 반전 참고값이며 반등 확정 신호는 아닙니다.',
  ),
  IndicatorFamily.barPositionDelta1 => const IndicatorUsage(
    '봉 위치의 변화',
    '힘·과열',
    '전일보다 가격 위치가 좋아졌나요?',
    '하루 변화가 추세로 이어지는지 확인하세요.',
    '하루 차이는 변동성이나 가격 갭의 영향을 받습니다.',
  ),
  IndicatorFamily.high52wRatio => const IndicatorUsage(
    '1년 고점과의 거리',
    '비교·위험',
    '52주 고점에 얼마나 가까운가요?',
    '고점 근접 여부와 거래량·상대강도를 함께 보세요.',
    '고점 근처라는 이유만으로 싸거나 비싸다고 판단할 수 없습니다.',
  ),
  IndicatorFamily.carhartMomentum => const IndicatorUsage(
    '중장기 가격 탄력',
    '비교·위험',
    '최근 한 달을 뺀 장기 수익률은 어떤가요?',
    '계산 기간과 최근 추세가 반전됐는지 확인하세요.',
    '과거 성과이며 다음 기간의 수익률 예측이 아닙니다.',
  ),
  IndicatorFamily.returnSkew60 => const IndicatorUsage(
    '수익률 쏠림',
    '비교·위험',
    '큰 상승·하락 중 어느 쪽 꼬리가 긴가요?',
    '변동성·최대 손실과 함께 위험 특성을 보세요.',
    '분포 모양이며 상승 확률이나 예상 수익률이 아닙니다.',
  ),
  IndicatorFamily.rollingBeta252 => const IndicatorUsage(
    '시장 움직임에 대한 민감도',
    '비교·위험',
    '시장 변동에 얼마나 크게 반응했나요?',
    '비교 지수와 데이터 기간을 먼저 확인하세요.',
    '과거 민감도는 앞으로 고정되는 배수가 아닙니다.',
  ),
};

IndicatorUsage macroUsage(MacroIndicatorId id) => switch (id) {
  MacroIndicatorId.financialConditions => const IndicatorUsage(
    '자금 조달 여건',
    '금리·자금',
    '돈을 빌리기 쉬운 환경인가요?',
    '신용 위험과 함께 자금 여건의 방향을 보세요.',
    '여건이 좋아도 개별 종목 가격은 하락할 수 있습니다.',
  ),
  MacroIndicatorId.creditRisk => const IndicatorUsage(
    '기업 신용 불안',
    '금리·자금',
    '위험한 기업에 요구하는 금리가 커졌나요?',
    '금융 여건과 변동성도 함께 나빠지는지 보세요.',
    '신용 스프레드 확대가 주가 하락 시점을 알려주지는 않습니다.',
  ),
  MacroIndicatorId.yieldCurve => const IndicatorUsage(
    '장단기 금리차',
    '금리·자금',
    '단기 금리가 장기 금리보다 높나요?',
    '고용·경기 흐름과 함께 중기 맥락으로 보세요.',
    '금리 역전만으로 침체 시점이나 매도 시점을 확정할 수 없습니다.',
  ),
  MacroIndicatorId.realYield => const IndicatorUsage(
    '물가를 뺀 금리',
    '금리·자금',
    '물가를 고려한 자금 비용이 높아졌나요?',
    '달러·인플레이션 기대와 함께 확인하세요.',
    '실질금리 한 개로 주식·채권 방향이 결정되지는 않습니다.',
  ),
  MacroIndicatorId.inflationExpectations => const IndicatorUsage(
    '시장이 보는 물가',
    '금리·자금',
    '시장이 예상하는 물가 압력은 어떤가요?',
    '실제 물가 발표와 실질금리를 함께 보세요.',
    '시장 가격에서 추정한 값이며 확정 물가 전망이 아닙니다.',
  ),
  MacroIndicatorId.volatility => const IndicatorUsage(
    '시장의 예상 흔들림',
    '심리·이벤트',
    '앞으로 가격이 크게 흔들릴까 걱정하나요?',
    '추세 방향은 별도로, 예상 흔들림은 위험 크기로 보세요.',
    'VIX는 변동성 기대이며 상승·하락 방향 예측이 아닙니다.',
  ),
  MacroIndicatorId.fedLiquidity => const IndicatorUsage(
    '연준 관련 자금 흐름',
    '금리·자금',
    '시중 자금 여건에 어떤 변화가 있나요?',
    '금융 여건과 실제 시장 반응을 함께 확인하세요.',
    '단순 유동성 계산과 주가 사이에 고정된 인과관계는 없습니다.',
  ),
  MacroIndicatorId.growthCycle => const IndicatorUsage(
    '평소 대비 경기 활동',
    '경기·고용',
    '경기가 장기 평균보다 활발한가요?',
    '월별 발표의 기준월과 고용 흐름을 함께 보세요.',
    '0은 성장률 0%가 아니라 역사적 평균 수준입니다.',
  ),
  MacroIndicatorId.dollarPressure => const IndicatorUsage(
    '달러 강세 압력',
    '금리·자금',
    '달러 움직임이 자산 가격에 부담인가요?',
    '금리·유동성과 보유 자산의 통화를 함께 보세요.',
    '달러와 모든 자산이 항상 반대로 움직이지는 않습니다.',
  ),
  MacroIndicatorId.marketBreadth => const IndicatorUsage(
    '상승 참여의 폭',
    '시장 내부',
    '일부 종목만 오르나요, 폭넓게 오르나요?',
    '대형주·중소형주와 업종의 상대강도를 비교하세요.',
    'ETF 비교를 이용한 대리지표이며 전 종목 상승·하락 집계는 아닙니다.',
  ),
  MacroIndicatorId.economicCalendarRisk => const IndicatorUsage(
    '다가오는 주요 발표',
    '심리·이벤트',
    '가까운 시일에 큰 발표가 있나요?',
    '발표 시각과 주문·운용 일정을 대조하세요.',
    '일정 조회 실패는 발표가 없다는 뜻이 아닙니다.',
  ),
  MacroIndicatorId.putCallRatio => const IndicatorUsage(
    '옵션 시장의 경계심',
    '심리·이벤트',
    '하락 대비 옵션 수요가 늘었나요?',
    '평소 수준과 VIX를 함께 비교하세요.',
    '헤지 거래도 포함하므로 단순한 상승·하락 투표가 아닙니다.',
  ),
  MacroIndicatorId.consumerExpectationStress => const IndicatorUsage(
    '소비자의 경기 우려',
    '경기·고용',
    '소비자가 미래를 더 걱정하나요?',
    '기준월·고용·소비 흐름을 함께 확인하세요.',
    '설문 기대와 실제 소비 지출은 다를 수 있습니다.',
  ),
  MacroIndicatorId.sectorRelativeStrength => const IndicatorUsage(
    '강한 업종의 변화',
    '시장 내부',
    '공격적 업종과 방어적 업종 중 어디가 강한가요?',
    '시장 전체 추세와 업종 간 격차를 확인하세요.',
    '일부 ETF 비교이며 모든 업종의 자금 유입 집계가 아닙니다.',
  ),
  MacroIndicatorId.laborMomentum => const IndicatorUsage(
    '고용의 변화',
    '경기·고용',
    '고용이 좋아지는 속도가 둔화되나요?',
    '최근 발표와 이전 수치의 수정 여부를 확인하세요.',
    '월별 수치는 수정될 수 있고 주가보다 늦을 수 있습니다.',
  ),
  MacroIndicatorId.sahmRule => const IndicatorUsage(
    '실업률의 침체 경보',
    '경기·고용',
    '실업률 상승이 경보 기준에 닿았나요?',
    '고용 흐름과 기준월을 함께 확인하세요.',
    '과거 경험적 경보이며 모든 침체를 확정하거나 예고하지 않습니다.',
  ),
  MacroIndicatorId.moneySupply => const IndicatorUsage(
    '통화량의 변화',
    '금리·자금',
    '경제 안의 통화량이 늘고 있나요?',
    '물가·금리와 함께 변화 속도를 비교하세요.',
    '통화량 증가가 곧바로 주가 상승을 뜻하지 않습니다.',
  ),
  MacroIndicatorId.semiconductorCycle => const IndicatorUsage(
    '반도체 경기 흐름',
    '시장 내부',
    '반도체 업황과 시장 신호가 함께 움직이나요?',
    '사용한 대리 지표와 종목 추세를 대조하세요.',
    '개별 반도체 기업의 실적 전망은 아닙니다.',
  ),
  MacroIndicatorId.capexCycle => const IndicatorUsage(
    '설비투자 흐름',
    '경기·고용',
    '기업의 투자 활동이 강해지고 있나요?',
    '발표 주기와 경기·업종 흐름을 함께 보세요.',
    '거시 투자 통계가 개별 기업의 수주를 보장하지 않습니다.',
  ),
};
