import 'indicator_models.dart';

/// 지표를 차트에 어떻게 그리는지 구분합니다.
///
/// - [overlay]: 가격 차트 위에 선·밴드·점으로 겹쳐 그립니다.
/// - [panel]: 가격 차트 아래 별도 패널에 값을 그립니다.
/// - [none]: 차트에 그리지 않습니다.
enum ChartGuideMode { overlay, panel, none }

extension ChartGuideModeLabel on ChartGuideMode {
  String get label => switch (this) {
    ChartGuideMode.overlay => '가격 오버레이',
    ChartGuideMode.panel => '하단 패널',
    ChartGuideMode.none => '차트 미지원',
  };
}

/// 차트에 그려지는 선·밴드·점 하나의 이름과 의미입니다.
final class ChartElement {
  const ChartElement({required this.name, required this.meaning});

  final String name;
  final String meaning;
}

/// 판단 기준이 되는 임계선(값 + 라벨)입니다.
final class ChartThreshold {
  const ChartThreshold({required this.value, required this.label});

  final String value;
  final String label;
}

/// 지표 파라미터(이름 + 값)입니다. 차트 설정표와 기술설명에서 공용으로 씁니다.
final class GuideSetting {
  const GuideSetting({required this.name, required this.value});

  final String name;
  final String value;
}

/// 차트 적용 방식 계층.
final class ChartGuide {
  const ChartGuide({
    required this.mode,
    required this.summary,
    this.elements = const [],
    this.thresholds = const [],
    this.settings = const [],
  });

  /// 차트 그리기 방식.
  final ChartGuideMode mode;

  /// 모달 상단 요약 1줄.
  final String summary;

  /// 선·밴드·점의 이름과 의미.
  final List<ChartElement> elements;

  /// 판단 기준 임계선.
  final List<ChartThreshold> thresholds;

  /// 표시에 쓰는 기본 설정값(TradingView 기본 파라미터).
  final List<GuideSetting> settings;
}

/// 일반 이용자용 상세설명 계층.
final class PlainGuide {
  const PlainGuide({
    required this.whatItSees,
    required this.howToRead,
    required this.caution,
    this.postureFor = standardIndicatorPosture,
  });

  /// 무엇을 보는 지표인가.
  final String whatItSees;

  /// 어떻게 읽나(판단 기준).
  final String howToRead;

  /// 주의할 점.
  final String caution;

  /// 현재 판정 상태에 대입해 보여주는 한 문장.
  final String Function(IndicatorSignalState state) postureFor;
}

/// 기술설명 계층.
final class TechnicalGuide {
  const TechnicalGuide({
    required this.formula,
    required this.params,
    required this.source,
    required this.limitations,
    required this.reliabilityNote,
  });

  /// 원 정의 수식.
  final String formula;

  /// 파라미터 표.
  final List<GuideSetting> params;

  /// 계산 출처.
  final String source;

  /// 한계·왜곡 조건.
  final List<String> limitations;

  /// 신뢰도 근거.
  final String reliabilityNote;
}

/// 지표 한 종의 3계층 설명 묶음.
final class IndicatorGuide {
  const IndicatorGuide({
    required this.chartGuide,
    required this.plainGuide,
    required this.technicalGuide,
  });

  final ChartGuide chartGuide;
  final PlainGuide plainGuide;
  final TechnicalGuide technicalGuide;
}

/// 신호 상태별 공통 posture 문장.
///
/// 지표별로 다른 문장을 쓰지 않고 신호 등급만으로 일관되게 안내합니다.
String standardIndicatorPosture(IndicatorSignalState state) {
  return switch (state) {
    IndicatorSignalState.strongBuy ||
    IndicatorSignalState.buy =>
      '좋은 신호가 우세합니다. 그래도 가격 위치와 위험 신호를 한 번 더 확인하세요.',
    IndicatorSignalState.healthy => '대체로 양호한 구간입니다. 추격보다 신호가 유지되는지 확인하세요.',
    IndicatorSignalState.neutral => '아직 한쪽으로 뚜렷하게 기울지 않은 관망 구간입니다.',
    IndicatorSignalState.caution => '주의가 필요한 구간입니다. 새 진입은 더 강한 확인을 기다리세요.',
    IndicatorSignalState.danger ||
    IndicatorSignalState.avoid =>
      '위험 신호가 큽니다. 방어와 손실 제한을 먼저 생각할 구간입니다.',
  };
}

/// 종목 지표 전종(IndicatorFamily 전체)의 3계층 설명 레지스트리.
///
/// 콘텐츠 규칙: 존댓말, 3문단 이내, 전문용어는 괄호 병기, 방어적 문구 금지.
/// 차트 모드는 시세 탭 페인터(market_tab.dart)의 현행 분류를 따릅니다.
final Map<IndicatorFamily, IndicatorGuide> indicatorGuideRegistry = {
  IndicatorFamily.relativeStrength: _relativeStrengthGuide,
  IndicatorFamily.mansfieldRelativeStrength: _mansfieldGuide,
  IndicatorFamily.trendTemplate: _trendTemplateGuide,
  IndicatorFamily.squeezeMomentum: _squeezeGuide,
  IndicatorFamily.macd: _macdGuide,
  IndicatorFamily.rsiStochRsi: _rsiStochRsiGuide,
  IndicatorFamily.bollingerBands: _bollingerGuide,
  IndicatorFamily.ichimokuCloud: _ichimokuGuide,
  IndicatorFamily.smartMoneyConcept: _smcGuide,
  IndicatorFamily.overlays: _overlaysGuide,
  IndicatorFamily.anchoredVwap: _anchoredVwapGuide,
  IndicatorFamily.adxDmi: _adxDmiGuide,
  IndicatorFamily.onBalanceVolume: _obvGuide,
  IndicatorFamily.volumeProfile: _volumeProfileGuide,
  IndicatorFamily.superTrend: _superTrendGuide,
  IndicatorFamily.trendlineBreaks: _trendlineBreaksGuide,
  IndicatorFamily.waveTrend: _waveTrendGuide,
  IndicatorFamily.moneyFlowIndex: _moneyFlowIndexGuide,
  IndicatorFamily.keltnerChannels: _keltnerChannelsGuide,
  IndicatorFamily.parabolicSar: _parabolicSarGuide,
  IndicatorFamily.hullMovingAverage: _hullMovingAverageGuide,
  IndicatorFamily.intrabarStrength: _intrabarStrengthGuide,
  IndicatorFamily.barPositionReversal9: _barPositionReversalGuide,
  IndicatorFamily.barPositionDelta1: _barPositionDeltaGuide,
  IndicatorFamily.high52wRatio: _high52wRatioGuide,
  IndicatorFamily.carhartMomentum: _carhartMomentumGuide,
  IndicatorFamily.returnSkew60: _returnSkewGuide,
  IndicatorFamily.rollingBeta252: _rollingBetaGuide,
};

/// 레지스트리에서 지표 가이드를 가져옵니다. 누락 시 예외로 완전성을 강제합니다.
IndicatorGuide indicatorGuideFor(IndicatorFamily family) {
  final guide = indicatorGuideRegistry[family];
  if (guide == null) {
    throw StateError('indicatorGuideRegistry에 ${family.name} 항목이 없습니다.');
  }
  return guide;
}

// ---------------------------------------------------------------------------
// 상대강도 (RS)
// ---------------------------------------------------------------------------
const _relativeStrengthGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 종목 자체 종가를 정규화해 그린 흐름선입니다(벤치마크 미적용 근사).',
    elements: [
      ChartElement(name: 'RS 라인', meaning: '종목 종가를 첫 봉 기준으로 정규화한 자기 기준 흐름선입니다. 아래 지표 카드의 RS 값(벤치마크 대비)과는 별개입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '1.00x', label: '기준 종목과 같은 성과'),
      ChartThreshold(value: '1.10x 이상', label: '시장 대비 우위'),
    ],
    settings: [
      GuideSetting(name: '비교 기간', value: '21 / 63 / 126 / 252거래일'),
      GuideSetting(name: '기준 종목', value: 'SPY 또는 QQQ'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '내가 고른 종목이 기준이 되는 시장(벤치마크)보다 더 강한지 봅니다. 시장이 흔들릴 때 덜 빠지거나, 시장이 오를 때 더 잘 오르면 좋은 힘으로 읽습니다.',
    howToRead:
        '여러 기간을 함께 봐서 한 번만 반짝 앞선 종목보다 꾸준히 시장을 이긴 종목을 더 좋게 봅니다. 1.00배는 시장과 같은 성과, 1.10배 이상이면 뚜렷한 우위입니다.',
    caution:
        '시장보다 강하다는 사실이 곧바로 매수해도 된다는 뜻은 아닙니다. 가격 추세와 위험 신호가 같이 괜찮은지 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        "RS(기간) = 종목수익률(기간) / 벤치마크수익률(기간). 21·63·126·252거래일 상대수익률을 가중 합성해 O'Neil RS v1 복합값을 만들고 20일 이동평균과 기울기를 함께 봅니다.",
    params: [
      GuideSetting(name: '비교 기간', value: '21 / 63 / 126 / 252거래일'),
      GuideSetting(name: 'RS 평균', value: '20일 이동평균'),
      GuideSetting(name: '필요 봉수', value: '최소 22거래일'),
    ],
    source: "William O'Neil 상대강도(RS Rating) 계열, 앱 내부 복합 구현",
    limitations: [
      'SOXL 같은 3배 레버리지 ETF는 기초지수보다 변동성이 커서 짧은 기간 RS가 과장될 수 있습니다.',
      '기준 종목과 거래일이 어긋나면 계산에서 제외되므로 최근 신규 상장 종목은 장기 RS가 비어 있을 수 있습니다.',
    ],
    reliabilityNote: '기준 종목과 날짜를 정렬한 뒤 동일 기간 수익률로만 비교해 룩어헤드 없이 계산합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Mansfield 상대강도
// ---------------------------------------------------------------------------
const _mansfieldGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 종목 자체 종가를 정규화해 그린 흐름선입니다(벤치마크 미적용 근사).',
    elements: [
      ChartElement(name: 'RS 흐름', meaning: '종목 종가를 첫 봉 기준으로 정규화한 자기 기준 흐름선입니다. 아래 지표 카드의 Mansfield RS 값(벤치마크 대비)과는 별개입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '0선', label: '평소(52주 평균) 수준'),
      ChartThreshold(value: '0선 위', label: '평소보다 강한 리더십'),
    ],
    settings: [
      GuideSetting(name: '기준선', value: '52주 상대강도 이동평균'),
      GuideSetting(name: '데이터', value: '주봉 환산 종가'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '내 종목의 시장 대비 힘이 평소보다 좋아졌는지 봅니다. 오늘 강한지가 아니라, 최근 흐름이 평소 수준(52주 평균)보다 위로 올라왔는지를 확인합니다.',
    howToRead:
        '기준선(0선) 위에서 버티면 리더십이 생긴 것으로 봅니다. 아래에서 맴돌면 시장을 이기는 힘이 아직 부족하다고 읽습니다.',
    caution:
        '급등 직후에는 좋아 보일 수 있습니다. 이미 너무 오른 자리인지, 쉬었다가 다시 강해지는 자리인지 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'RS Line = 종목종가 / 벤치마크종가. Mansfield RS = (RS Line / RS Line의 52주 이동평균 − 1) × 100. 0을 기준으로 위·아래를 판단합니다.',
    params: [
      GuideSetting(name: '기준 이동평균', value: '52주(주봉 환산)'),
      GuideSetting(name: '정규화 기준', value: '0선(평균 대비 %)'),
      GuideSetting(name: '필요 봉수', value: '최소 260거래일'),
    ],
    source: 'Stan Weinstein / Mansfield 상대강도',
    limitations: [
      '52주 평균을 채우려면 1년 이상의 데이터가 필요해 상장 초기 종목은 값이 비어 있습니다.',
      '레버리지 ETF는 평균 회귀가 강해 0선을 자주 넘나들 수 있습니다.',
    ],
    reliabilityNote: '일봉을 주봉으로 환산해 52주 평균을 계산하며, 확정된 주봉만 사용해 미래 참조를 막습니다.',
  ),
);

// ---------------------------------------------------------------------------
// Trend Template (미너비니)
// ---------------------------------------------------------------------------
const _trendTemplateGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 장기 이동평균선을 겹쳐 상승 구조인지 확인합니다.',
    elements: [
      ChartElement(name: 'SMA50 / 150 / 200', meaning: '50·150·200일 단순이동평균선입니다. 정배열이면 상승 구조입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '8개 조건', label: '미너비니 추세 템플릿 통과 수'),
      ChartThreshold(value: '고점 −25% 이내', label: '52주 고점 근접'),
    ],
    settings: [
      GuideSetting(name: '이동평균', value: 'SMA 50 / 150 / 200일'),
      GuideSetting(name: '기준 기간', value: '252거래일(52주)'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '강한 상승 종목들이 보통 갖추는 큰 흐름을 봅니다. 가격이 긴 추세선 위에서 움직이고, 52주 고점 근처에서 버티며, 시장보다 힘이 좋은지를 함께 확인합니다.',
    howToRead:
        '8개 조건 중 통과한 개수가 많을수록 좋은 상승 구조로 봅니다. 가격이 이동평균선 위에서 버티고 200일선이 상승하며 힘이 넓게 확인되면 더 안정적인 후보입니다.',
    caution:
        '이 지표는 좋은 후보를 거르는 필터이지 매수 버튼이 아닙니다. 실제 진입 전에는 지지선, 손절 기준, 이벤트 위험을 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '가격 > SMA150 > SMA200, 가격 > SMA50, SMA200 상승, 52주 저점 대비 +30% 이상, 52주 고점 대비 −25% 이내, 상대강도 확인 등 8개 조건의 통과 여부를 점수화합니다.',
    params: [
      GuideSetting(name: '이동평균', value: 'SMA 50 / 150 / 200일'),
      GuideSetting(name: '조건 수', value: '8개'),
      GuideSetting(name: '필요 봉수', value: '최소 252거래일'),
    ],
    source: 'Mark Minervini, Trend Template / Stage 2 분석',
    limitations: [
      '큰 흐름을 거르는 필터라 단기 매수·매도 타이밍은 알려주지 않습니다.',
      '베이스(횡보) 수축·돌파 판단은 별도의 거래량·가격폭 보조 지표로 보완합니다.',
    ],
    reliabilityNote: '252거래일 종가·고저점과 상대강도 라인을 함께 계산해 조건 통과 수와 품질 점수를 산출합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Squeeze Momentum (LazyBear)
// ---------------------------------------------------------------------------
const _squeezeGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 모멘텀 막대를 그려 압축이 풀린 방향을 봅니다.',
    elements: [
      ChartElement(name: '모멘텀 막대', meaning: '선형회귀 모멘텀입니다. 0선 위면 상승, 아래면 하락 힘입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '0선', label: '모멘텀 방향 전환 기준'),
      ChartThreshold(value: '압축(Squeeze)', label: '볼린저밴드가 켈트너채널 안에 들어온 상태'),
    ],
    settings: [
      GuideSetting(name: '볼린저밴드', value: '20기간, 2.0σ'),
      GuideSetting(name: '켈트너채널', value: '20기간, 1.5×ATR'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격 움직임이 조용히 좁아지는지(압축) 봅니다. 조용한 구간 뒤에는 위든 아래든 움직임이 커질 수 있어 어느 방향으로 힘이 붙는지가 중요합니다.',
    howToRead:
        '눌린 스프링이 풀리듯 압축이 풀린 뒤 모멘텀 막대가 0선 위로 커지면 기회로, 아래로 커지면 위험으로 봅니다.',
    caution: '조용해졌다는 사실만으로는 방향을 알 수 없습니다. 압축이 풀린 뒤 실제 가격 방향을 꼭 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '볼린저밴드(20, 2.0σ)가 켈트너채널(20, 1.5×ATR) 안에 들어오면 압축(Squeeze On)으로 봅니다. 모멘텀은 종가에서 (최근 고저 평균과 SMA의 평균)을 뺀 값의 선형회귀입니다.',
    params: [
      GuideSetting(name: '볼린저밴드', value: '20기간, 2.0 표준편차'),
      GuideSetting(name: '켈트너채널', value: '20기간, 1.5×ATR'),
      GuideSetting(name: '필요 봉수', value: '최소 39거래일'),
    ],
    source: 'LazyBear, Squeeze Momentum Indicator (TradingView)',
    limitations: [
      '압축 여부만으로는 방향을 알 수 없어 모멘텀 막대와 함께 봐야 합니다.',
      '변동성이 큰 레버리지 ETF는 압축 구간이 드물게 나타납니다.',
    ],
    reliabilityNote: '볼린저는 모표준편차(population σ), 켈트너는 ATR 기반으로 LazyBear 원 정의와 일치하게 구현했습니다.',
  ),
);

// ---------------------------------------------------------------------------
// MACD
// ---------------------------------------------------------------------------
const _macdGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 MACD 히스토그램을 그려 모멘텀 전환을 봅니다.',
    elements: [
      ChartElement(name: 'MACD 히스토그램', meaning: 'MACD선과 시그널선의 차이 막대입니다. 커지면 힘이 붙는 쪽입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '0선', label: '빠른 EMA와 느린 EMA의 교차 기준'),
      ChartThreshold(value: '시그널선 교차', label: '단기 모멘텀 전환'),
    ],
    settings: [
      GuideSetting(name: '빠른 EMA', value: '12'),
      GuideSetting(name: '느린 EMA', value: '26'),
      GuideSetting(name: '시그널', value: '9'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '최근 가격 흐름이 이전보다 빨라지는지 느려지는지 봅니다. 짧은 흐름(빠른 평균)이 긴 흐름(느린 평균)보다 강해지면 상승 힘이 붙는 신호입니다.',
    howToRead:
        '빠른 흐름이 느린 흐름을 위로 이기면(시그널선 상향 교차) 좋아지고, 아래로 밀리면 힘이 약해진 것으로 봅니다. 히스토그램 막대가 커지는지도 힘의 변화를 보여줍니다.',
    caution:
        '가격이 옆으로만 움직일 때는 신호가 자주 바뀔 수 있습니다. 선이 한 번 교차했다는 이유만으로 판단하지 마세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'MACD = EMA(종가, 12) − EMA(종가, 26). 시그널 = EMA(MACD, 9). 히스토그램 = MACD − 시그널.',
    params: [
      GuideSetting(name: '빠른 EMA', value: '12'),
      GuideSetting(name: '느린 EMA', value: '26'),
      GuideSetting(name: '시그널 EMA', value: '9'),
      GuideSetting(name: '필요 봉수', value: '최소 35거래일'),
    ],
    source: 'Gerald Appel, MACD (TradingView 기본값 12/26/9)',
    limitations: [
      '추세가 없는 횡보장에서는 교차가 잦아 속임수(whipsaw)가 늘어납니다.',
      '후행 지표라 급반전 초기에는 신호가 늦게 나옵니다.',
    ],
    reliabilityNote: 'TradingView 기본값과 동일한 지수이동평균(EMA) 계산으로 검수했습니다.',
  ),
);

// ---------------------------------------------------------------------------
// RSI / Stoch RSI
// ---------------------------------------------------------------------------
const _rsiStochRsiGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 RSI(0~100)를 그려 과열·과매도를 봅니다.',
    elements: [
      ChartElement(name: 'RSI 라인', meaning: '0~100 범위의 상승·하락 힘 비율입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '50', label: '상승·하락 힘의 중립선'),
      ChartThreshold(value: '70 / 30', label: 'RSI 과열 / 과매도'),
      ChartThreshold(value: '80 / 20', label: 'Stoch RSI 과열 / 과매도'),
    ],
    settings: [
      GuideSetting(name: 'RSI 기간', value: '14 (Wilder)'),
      GuideSetting(name: 'Stoch RSI', value: '14, K=3, D=3'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격의 힘이 너무 뜨거운지(과열), 너무 식었는지(과매도) 봅니다. 또 식은 뒤 다시 빨라지는지, 뜨거운 자리에서 식기 시작하는지도 Stoch RSI로 확인합니다.',
    howToRead:
        '중간선(50) 위에서 다시 올라오면 힘이 살아나는 쪽으로 봅니다. 70 이상 뜨거운 자리에서 꺾이면 쉬어갈 가능성을 크게 봅니다.',
    caution:
        '강한 상승장에서는 뜨거운 상태가 오래 갈 수 있고, 약한 장에서는 식은 상태가 더 이어질 수 있습니다. 가격 흐름과 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'RSI = 100 − 100 / (1 + 평균상승폭/평균하락폭). 평균은 Wilder 평활입니다. Stoch RSI = (RSI − 최근 RSI 최저) / (최근 RSI 최고 − 최저), K·D는 3기간 이동평균입니다.',
    params: [
      GuideSetting(name: 'RSI 기간', value: '14 (Wilder 평활)'),
      GuideSetting(name: 'Stoch RSI 기간', value: '14'),
      GuideSetting(name: 'K / D 평활', value: '3 / 3'),
      GuideSetting(name: '필요 봉수', value: '최소 32거래일'),
    ],
    source: 'J. Welles Wilder RSI + Tushar Chande Stochastic RSI',
    limitations: [
      '강한 추세에서는 과열·과매도 신호가 오래 지속돼 단독 반전 신호로 쓰면 위험합니다.',
      'Stoch RSI는 민감해서 신호가 자주 바뀝니다.',
    ],
    reliabilityNote: 'RSI는 단순평균이 아닌 Wilder 평활을 사용해 TradingView 기본값과 일치합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Bollinger Bands
// ---------------------------------------------------------------------------
const _bollingerGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 중심선과 상단·하단 밴드를 겹쳐 위치와 변동성을 봅니다.',
    elements: [
      ChartElement(name: '중심선(Basis)', meaning: '20일 단순이동평균선입니다.'),
      ChartElement(name: '상단 / 하단 밴드', meaning: '중심선 ± 2 표준편차입니다. 밴드 폭은 변동성을 뜻합니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '%B 0.5', label: '중심선'),
      ChartThreshold(value: '%B 1 / 0', label: '상단 밴드 / 하단 밴드'),
    ],
    settings: [
      GuideSetting(name: '기간', value: '20'),
      GuideSetting(name: '표준편차 배수', value: '2.0'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격이 평소 움직이던 범위의 위쪽인지 아래쪽인지 봅니다. 밴드 폭이 좁아지거나 넓어지는지도 시장의 긴장도(변동성)를 알려줍니다.',
    howToRead:
        '가격이 중심선 위 상단 범위에서 움직이고 밴드 폭이 넓어지면 추세 힘이 살아난 것으로 봅니다. 하단으로 밀리면 위험 신호로 봅니다.',
    caution: '상단 밴드에 닿았다고 무조건 팔아야 하는 것은 아닙니다. 강한 종목은 상단 범위에서 계속 오를 수 있습니다.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '중심선 = SMA(종가, 20). 상단/하단 = 중심선 ± 2 × σ(종가, 20). %B = (종가 − 하단) / (상단 − 하단). BandWidth = (상단 − 하단) / 중심선.',
    params: [
      GuideSetting(name: '기간', value: '20'),
      GuideSetting(name: '표준편차 배수', value: '2.0'),
      GuideSetting(name: '필요 봉수', value: '최소 21거래일'),
    ],
    source: 'John Bollinger, Bollinger Bands',
    limitations: [
      '횡보장에서는 밴드를 오가는 되돌림이 잦아 돌파 신호가 자주 실패합니다.',
      '급등·급락 직후 밴드가 크게 벌어져 위치 해석이 왜곡될 수 있습니다.',
    ],
    reliabilityNote: '표준편차는 모표준편차(population σ)로 계산해 TradingView 기본값과 일치합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Ichimoku Cloud
// ---------------------------------------------------------------------------
const _ichimokuGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 구름(Kumo)과 전환·기준선을 겹쳐 추세와 지지·저항을 봅니다.',
    elements: [
      ChartElement(name: '구름(Kumo)', meaning: 'Span A와 Span B 사이의 두꺼운 지지·저항 영역입니다.'),
      ChartElement(name: '전환선 / 기준선', meaning: 'Tenkan(9)·Kijun(26)입니다. 빠른선이 기준선 위면 상승 쪽입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '구름 위', label: '상승 추세'),
      ChartThreshold(value: '구름 안', label: '전환·혼조'),
      ChartThreshold(value: '구름 아래', label: '하락 부담'),
    ],
    settings: [
      GuideSetting(name: '전환/기준/Span B', value: '9 / 26 / 52'),
      GuideSetting(name: '선행 이동(displacement)', value: '26'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격이 구름처럼 보이는 지지·저항 영역의 위에 있는지, 안에 있는지, 아래에 있는지 봅니다. 추세, 지지·저항, 힘의 방향을 한 화면에서 정리합니다.',
    howToRead:
        '가격이 구름 위에 있으면 추세가 편하고, 구름 안은 애매하며, 구름 아래는 조심합니다. 구름이 두꺼우면 넘어야 할 벽이 두껍다고 봅니다.',
    caution: '구름은 미래를 맞히는 도구가 아니라 현재 위치를 정리해 보는 지도입니다. 구름 안에서는 판단을 서두르지 마세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '전환선 = (9일 고가+저가)/2, 기준선 = (26일 고가+저가)/2. Span A = (전환선+기준선)/2, Span B = (52일 고가+저가)/2, 둘 다 26봉 앞으로 이동합니다.',
    params: [
      GuideSetting(name: '전환선(Tenkan)', value: '9'),
      GuideSetting(name: '기준선(Kijun)', value: '26'),
      GuideSetting(name: 'Span B', value: '52'),
      GuideSetting(name: '선행 이동', value: '26'),
      GuideSetting(name: '필요 봉수', value: '최소 79거래일'),
    ],
    source: 'Goichi Hosoda, Ichimoku Kinko Hyo',
    limitations: [
      '구름이 얇거나 가격이 구름 안에 있으면 신호가 모호합니다.',
      '선행 이동 때문에 최근 구간의 미래 구름은 아직 확정되지 않은 값입니다.',
    ],
    reliabilityNote: '9/26/52 기본 설정과 26봉 선행 이동을 그대로 적용해 표준 정의와 일치합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Smart Money Concept (SMC)
// ---------------------------------------------------------------------------
const _smcGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 최근 스윙 고저점 범위를 표시해 구조 변화를 봅니다.',
    elements: [
      ChartElement(name: '스윙 고점 / 저점', meaning: '구조 판단의 기준이 되는 최근 고점·저점입니다.'),
      ChartElement(name: '주문 구역(OB) / FVG', meaning: '수급이 몰린 구역과 급하게 지나가 비어 있는 가격 구간입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: 'BOS', label: '구조 유지 돌파(Break of Structure)'),
      ChartThreshold(value: 'CHOCH', label: '구조 전환(Change of Character)'),
    ],
    settings: [
      GuideSetting(name: '스윙 길이', value: '내부/스윙 2계층'),
      GuideSetting(name: '필요 봉수', value: '최소 21거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격이 이전 고점과 저점을 어떻게 넘고 지키는지 봅니다. 시장 흐름이 매수 쪽으로 바뀌는지(BOS/CHOCH), 위험 구역(주문 구역·FVG)은 어디인지를 구조로 읽습니다.',
    howToRead:
        '중요한 고점을 넘고 다시 지키면 구조가 좋아졌다고 봅니다. 중요한 저점을 깨면 매수세가 약해진 신호입니다.',
    caution: '자동 표시는 큰 흐름을 보는 힌트입니다. 실제 차트에서 고점과 저점 위치, 구역 반응을 함께 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '확정된 스윙/내부 고저점을 기준으로 BOS(구조 유지 돌파)와 CHOCH(구조 전환)를 판정하고, 주문 구역(OB)·FVG·equal high/low·premium/discount 위치를 정렬해 신뢰도를 점수화합니다.',
    params: [
      GuideSetting(name: '구조 계층', value: '스윙 + 내부'),
      GuideSetting(name: '보조 요소', value: 'OB, FVG, EQ 유동성, Zone'),
      GuideSetting(name: '필요 봉수', value: '최소 21거래일'),
    ],
    source: 'Smart Money Concepts (LuxAlgo 계열) 구조 분석',
    limitations: [
      '스윙 확정에 지연이 있어 신호가 사후에 표시될 수 있습니다.',
      '주관적 개념을 자동화한 근사치라 실제 차트 확인이 반드시 필요합니다.',
    ],
    reliabilityNote: '확정된 피봇만 사용해 미래 참조 없이 구조 이벤트를 판정합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Overlays (Tether + Donchian)
// ---------------------------------------------------------------------------
const _overlaysGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 돈치안 범위와 중심선을 겹쳐 지지·이탈을 봅니다.',
    elements: [
      ChartElement(name: 'Donchian 채널', meaning: '최근 20일 최고·최저로 만든 가격 박스입니다.'),
      ChartElement(name: 'Tether 중심선', meaning: '박스의 중간 기준선입니다. 위에서 버티면 지지가 살아 있습니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '중심선 위', label: '지지 유지'),
      ChartThreshold(value: '박스 상단 돌파', label: '돌파 후보'),
    ],
    settings: [
      GuideSetting(name: 'Donchian 기간', value: '20'),
      GuideSetting(name: 'Tether 기간', value: '50'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격이 최근 움직임의 가운데 기준선보다 위에 있는지 아래에 있는지 봅니다. 위에서 버티면 지지가 살아 있다고 읽습니다.',
    howToRead:
        '가격이 기준선 위에 머물면 방어가 잘 되는 편이고, 아래로 밀리면 흐름이 약해진 것으로 봅니다. 박스 위로 올라서면 돌파 후보가 됩니다.',
    caution: '옆으로 흔드는 장에서는 기준선을 자주 넘나듭니다. 선 하나만 보고 추격하지 말고 실제 돌파와 거래량을 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'Donchian 상단/하단 = 최근 20일 최고/최저. Tether 중심선 = 50일 (최고+최저)/2. 현재가가 각 범위에서 어디에 있는지 위치·지지·압축으로 분해합니다.',
    params: [
      GuideSetting(name: 'Donchian 기간', value: '20'),
      GuideSetting(name: 'Tether 기간', value: '50'),
      GuideSetting(name: '필요 봉수', value: '최소 50거래일'),
    ],
    source: 'Donchian Channel + Tether Line 조합(앱 내부 구현)',
    limitations: [
      '박스 돌파는 거래량 확인 없이는 가짜돌파가 잦습니다.',
      '횡보 구간에서는 위치 신호가 자주 반전됩니다.',
    ],
    reliabilityNote: '확정된 최근 N일 고저만 사용해 미래 참조 없이 계산합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Anchored VWAP
// ---------------------------------------------------------------------------
const _anchoredVwapGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 앵커 이후 거래량 가중 평균가를 선으로 겹칩니다.',
    elements: [
      ChartElement(name: 'AVWAP 선', meaning: '앵커(의미 있는 저점) 이후 거래량 가중 평균 매입가입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: 'AVWAP 위', label: '평균 매입가보다 비싼(이익권) 상태'),
      ChartThreshold(value: 'AVWAP 아래', label: '평균 매입가보다 싼(부담) 상태'),
    ],
    settings: [
      GuideSetting(name: '앵커', value: '최근 의미 있는 저점 자동 선택'),
      GuideSetting(name: '가격원', value: 'hlc3(고+저+종/3)'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '의미 있는 출발점(앵커) 이후 투자자들이 대체로 어느 가격대에서 샀는지 봅니다. 현재 가격이 그 평균 가격보다 위인지 아래인지가 핵심입니다.',
    howToRead:
        '평균 매입가 위에서 버티면 많은 참여자가 이익권에 있어 흐름이 편합니다. 아래로 내려가면 부담이 커진 것으로 봅니다.',
    caution: '출발점을 어디로 잡느냐에 따라 기준선이 달라집니다. 선 근처에서는 다른 추세 지표와 함께 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'AVWAP = Σ(hlc3 × 거래량) / Σ(거래량), 앵커 이후 누적. 밴드는 앵커 이후 표준편차 이격으로 계산합니다.',
    params: [
      GuideSetting(name: '가격원', value: 'hlc3'),
      GuideSetting(name: '앵커', value: '최근 의미 있는 저점(자동)'),
      GuideSetting(name: '필요 봉수', value: '최소 20거래일'),
    ],
    source: 'Anchored VWAP (Brian Shannon 계열)',
    limitations: [
      '앵커 선택이 자동이라 사용자가 의도한 기준점과 다를 수 있습니다.',
      '거래량 데이터가 부정확하면 평균가가 왜곡됩니다.',
    ],
    reliabilityNote: '앵커 이후 봉만 누적해 미래 참조 없이 거래량 가중 평균을 계산합니다.',
  ),
);

// ---------------------------------------------------------------------------
// ADX / DMI
// ---------------------------------------------------------------------------
const _adxDmiGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 추세 강도 근사값을 그려 추세의 힘을 봅니다.',
    elements: [
      ChartElement(name: 'ADX', meaning: '추세의 강도입니다. 방향과 무관하게 높을수록 추세가 강합니다.'),
      ChartElement(name: '+DI / −DI', meaning: '상승 힘과 하락 힘입니다. 더 큰 쪽이 우세합니다.'),
    ],
    thresholds: [
      ChartThreshold(value: 'ADX 25', label: '추세 성립 기준'),
      ChartThreshold(value: '+DI > −DI', label: '상승 힘 우세'),
    ],
    settings: [
      GuideSetting(name: '기간', value: '14 (Wilder)'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '상승 힘(+DI)과 하락 힘(−DI) 중 어느 쪽이 더 큰지, 그리고 그 추세가 충분히 강한지(ADX) 봅니다.',
    howToRead:
        '상승 힘이 더 크고 추세 강도(ADX)도 충분하면 좋은 흐름으로 봅니다. 하락 힘이 더 크면 위험 쪽으로 읽습니다.',
    caution: '추세가 강하다는 말이 항상 상승이라는 뜻은 아닙니다. 방향(+DI/−DI)과 강도(ADX)를 나누어 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '+DM/−DM과 TR을 Wilder 방식으로 평활해 +DI = 100 × 평활(+DM)/평활(TR), −DI도 같은 방식. DX = 100 × |+DI − −DI| / (+DI + −DI), ADX = DX의 Wilder 평활.',
    params: [
      GuideSetting(name: '기간', value: '14 (Wilder 평활)'),
      GuideSetting(name: '필요 봉수', value: '최소 28거래일'),
    ],
    source: 'J. Welles Wilder, ADX / DMI',
    limitations: [
      '후행 지표라 추세 초기에는 ADX가 낮게 나옵니다.',
      '횡보장에서는 +DI/−DI가 자주 교차합니다.',
    ],
    reliabilityNote: 'Wilder 평활을 그대로 적용해 TradingView 기본 ADX와 일치합니다.',
  ),
);

// ---------------------------------------------------------------------------
// OBV
// ---------------------------------------------------------------------------
const _obvGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 OBV 누적선을 그려 거래량 흐름을 봅니다.',
    elements: [
      ChartElement(name: 'OBV 누적선', meaning: '상승일 거래량은 더하고 하락일 거래량은 빼서 누적한 흐름선입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '상승', label: '거래량 유입(가격 확인)'),
      ChartThreshold(value: '하락', label: '거래량 유출(다이버전스 주의)'),
    ],
    settings: [
      GuideSetting(name: '계산', value: '전일 대비 종가 방향 × 거래량 누적'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격이 오를 때 거래량도 함께 따라오는지 봅니다. 가격만 오르고 거래량 흐름이 약하면 상승 신뢰가 낮아질 수 있습니다.',
    howToRead: '가격과 거래량 흐름이 같은 방향이면 확인 신호로 봅니다. 가격은 오르는데 거래량 흐름이 내려가면 주의합니다.',
    caution: '거래량은 방향의 힌트이지 목표가를 알려주지 않습니다. 큰 이벤트 하루가 흐름을 왜곡할 수 있습니다.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '종가가 전일보다 오르면 OBV += 거래량, 내리면 OBV −= 거래량, 같으면 유지. 누적선의 기울기와 가격 방향의 일치·괴리를 봅니다.',
    params: [
      GuideSetting(name: '입력', value: '종가 방향 + 거래량'),
      GuideSetting(name: '필요 봉수', value: '최소 20거래일'),
    ],
    source: 'Joseph Granville, On-Balance Volume',
    limitations: [
      '누적값이라 시작점에 따라 절대 수준이 달라져 방향·기울기만 의미가 있습니다.',
      '거래량 이상치(이벤트일)에 민감합니다.',
    ],
    reliabilityNote: '표준 OBV 누적 정의를 그대로 구현했습니다.',
  ),
);

// ---------------------------------------------------------------------------
// Volume Profile
// ---------------------------------------------------------------------------
const _volumeProfileGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 거래량이 많이 쌓인 가격대(매물대)를 표시합니다.',
    elements: [
      ChartElement(name: 'POC', meaning: '거래량이 가장 많이 쌓인 가격(Point of Control)입니다.'),
      ChartElement(name: 'VAH / VAL', meaning: '가치영역의 상단·하단입니다. 주요 지지·저항 후보입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: 'POC 위', label: '매물대 위 방어 우위'),
      ChartThreshold(value: 'VAL 아래', label: '가치영역 이탈'),
    ],
    settings: [
      GuideSetting(name: '근사', value: '일봉 가격대별 거래량 분포'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '어떤 가격대에서 거래가 많이 쌓였는지 봅니다. 많이 거래된 구간은 사람들이 중요하게 보는 지지선이나 저항선처럼 작동할 수 있습니다.',
    howToRead: '거래가 많이 쌓인 구간 위에 있으면 방어가 쉬운 편이고, 그 아래로 밀리면 부담이 커진 것으로 봅니다.',
    caution: '정확한 한 줄 가격이 아니라 대략적인 구역으로 읽습니다. 실제 지지와 저항은 차트 움직임으로 다시 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '가격 범위를 여러 구간(bin)으로 나눠 각 구간의 거래량을 쌓고, 최대 거래량 구간을 POC로, 인접 구간으로 확장해 가치영역(VAH/VAL)을 정합니다.',
    params: [
      GuideSetting(name: '입력', value: '가격 범위 + 거래량'),
      GuideSetting(name: '필요 봉수', value: '최소 20거래일'),
    ],
    source: 'Market Profile / Volume Profile (일봉 근사 구현)',
    limitations: [
      '일봉 근사라 장중 틱 기반 정본 매물대와는 정밀도가 다릅니다.',
      '구간 개수에 따라 POC 위치가 달라질 수 있습니다.',
    ],
    reliabilityNote: '일봉 고저 범위 안에서 거래량을 근사 분배한 값임을 명시합니다.',
  ),
);

// ---------------------------------------------------------------------------
// SuperTrend
// ---------------------------------------------------------------------------
const _superTrendGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 ATR 기반 추세선을 겹쳐 추세 방향을 봅니다.',
    elements: [
      ChartElement(name: 'SuperTrend 선', meaning: 'ATR 밴드로 만든 추세선입니다. 가격이 위면 상승, 아래면 하락입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '선 위', label: '상승 추세(유지)'),
      ChartThreshold(value: '선 아래', label: '하락 추세(이탈)'),
    ],
    settings: [
      GuideSetting(name: 'ATR 기간', value: '10'),
      GuideSetting(name: 'Factor', value: '3.0'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격의 흔들림(변동성)을 감안한 추세선을 봅니다. 가격이 그 선 위에 있으면 상승 흐름, 아래에 있으면 방어 흐름으로 읽습니다.',
    howToRead:
        '가격이 추세선 위에서 계속 버티면 보유 흐름을 좋게 봅니다. 선 아래로 내려가면 추세가 약해졌다고 판단합니다.',
    caution: '빠른 매수 타이밍보다 보유 지속과 이탈 판단에 더 적합합니다. 전환 신호가 늦게 나올 수 있습니다.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '기본 밴드 = HL2 ± Factor × ATR(10). ATR은 RMA(Wilder) 평활. 가격이 상단 밴드를 넘으면 상승, 하단 밴드를 깨면 하락으로 전환하며 밴드는 추세 방향으로만 조입니다.',
    params: [
      GuideSetting(name: 'ATR 기간', value: '10 (RMA 평활)'),
      GuideSetting(name: 'Factor', value: '3.0'),
      GuideSetting(name: '필요 봉수', value: '최소 10거래일'),
    ],
    source: 'Olivier Seban, SuperTrend',
    limitations: [
      '횡보장에서는 전환이 잦아 휩쏘(가짜 전환)가 늘어납니다.',
      '후행 지표라 급반전 초기 전환이 늦습니다.',
    ],
    reliabilityNote: 'ATR을 RMA(Wilder)로 평활해 TradingView SuperTrend 기본 정의와 일치합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Trendline Breaks
// ---------------------------------------------------------------------------
const _trendlineBreaksGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 스윙 고저점을 잇는 추세선을 그려 돌파·이탈을 봅니다.',
    elements: [
      ChartElement(name: '상단 / 하단 추세선', meaning: '확정된 피봇 고점·저점을 이어 연장한 선입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '상단선 돌파', label: '상승 돌파'),
      ChartThreshold(value: '하단선 이탈', label: '하락 이탈'),
    ],
    settings: [
      GuideSetting(name: '피봇', value: '확정 스윙 고저점'),
      GuideSetting(name: '거리 기준', value: 'ATR 배수'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '최근 고점과 저점을 이어 만든 흐름의 선을 가격이 위로 넘는지 아래로 깨는지 봅니다. 선을 넘으면 변화가 시작될 수 있습니다.',
    howToRead:
        '위쪽 선을 넘고 다시 지키면 상승 돌파로, 아래쪽 선을 깨면 하락 이탈로 봅니다. 돌파 뒤 버티는지가 중요합니다.',
    caution: '선은 시간이 지나며 다시 그려질 수 있습니다. 돌파 하나만 보지 말고 거래량과 지지 여부를 함께 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '확정된 피봇 고점·저점을 잇는 상단/하단 추세선을 현재까지 연장하고, 종가가 선을 넘는 거리를 ATR로 정규화해 돌파 품질과 가짜돌파 위험을 점수화합니다.',
    params: [
      GuideSetting(name: '피봇', value: '확정 스윙 고저점'),
      GuideSetting(name: '정규화', value: 'ATR 거리'),
      GuideSetting(name: '필요 봉수', value: '최소 29거래일'),
    ],
    source: 'Trendline Breaks (LuxAlgo 계열) 피봇 추세선',
    limitations: [
      '새 피봇이 확정되면 추세선이 다시 그려져 과거 돌파가 재해석될 수 있습니다.',
      '거래량 확인 없이는 가짜돌파가 잦습니다.',
    ],
    reliabilityNote: '확정된 피봇만 사용하고 돌파 거리를 ATR로 정규화해 종목 간 비교가 가능합니다.',
  ),
);

// ---------------------------------------------------------------------------
// WaveTrend (LazyBear)
// ---------------------------------------------------------------------------
const _waveTrendGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 WT1·WT2 두 선을 그려 과열·과매도와 방향 전환을 봅니다.',
    elements: [
      ChartElement(name: 'WT1 선', meaning: '핵심 파동선입니다. 위로 갈수록 과열, 아래로 갈수록 과매도입니다.'),
      ChartElement(name: 'WT2 선', meaning: 'WT1을 4봉 평균한 신호선입니다. WT1이 WT2를 뚫는 방향으로 전환을 읽습니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '+60 / +53', label: '과매수 경계'),
      ChartThreshold(value: '−60 / −53', label: '과매도 경계'),
    ],
    settings: [
      GuideSetting(name: '채널 길이(n1)', value: '10'),
      GuideSetting(name: '평균 길이(n2)', value: '21'),
      GuideSetting(name: '기준 가격', value: 'hlc3 = (고+저+종)/3'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격이 평소 흐름에서 얼마나 위(과열)나 아래(과매도)로 벌어졌는지 봅니다. 파동처럼 오르내리는 두 선으로 지나치게 오른 자리인지, 바닥에서 돌아서는 자리인지 가늠합니다.',
    howToRead:
        'WT1이 −60 아래에서 WT2를 위로 뚫으면 바닥 반등 신호로 봅니다. +60 위에서 아래로 꺾이면 과열 후 조정 신호로 읽습니다.',
    caution:
        '과매도라고 바로 오르는 것은 아닙니다. 강한 하락장에서는 낮은 자리에 오래 머물 수 있으니 추세와 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'ap=hlc3, esa=EMA(ap,10), d=EMA(|ap−esa|,10), ci=(ap−esa)/(0.015·d), WT1=EMA(ci,21), WT2=SMA(WT1,4). WT1과 WT2의 교차 방향과 ±60/±53 임계로 판정합니다.',
    params: [
      GuideSetting(name: 'n1(채널)', value: '10'),
      GuideSetting(name: 'n2(평균)', value: '21'),
      GuideSetting(name: '신호선', value: 'SMA 4'),
      GuideSetting(name: '필요 봉수', value: '최소 35거래일'),
    ],
    source: 'LazyBear WaveTrend Oscillator (TradingView 공개 스크립트)',
    limitations: [
      'SOXL 같은 3배 레버리지 ETF는 진폭이 커서 ±60을 자주 넘나들 수 있습니다.',
      '추세가 강할 때는 과매수·과매도 구간에 오래 머물러 조기 반전 신호가 반복될 수 있습니다.',
    ],
    reliabilityNote: 'EMA는 첫 값 시드(alpha=2/(n+1))로 계산하며, 손계산 검증 벡터로 WT1·WT2를 확인했습니다.',
  ),
);

// ---------------------------------------------------------------------------
// Money Flow Index (MFI)
// ---------------------------------------------------------------------------
const _moneyFlowIndexGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.panel,
    summary: '하단 패널에 0~100 MFI 선을 그려 거래량을 반영한 과열·과매도를 봅니다.',
    elements: [
      ChartElement(name: 'MFI 선', meaning: '거래량을 반영한 자금 흐름 강도입니다. 80 위는 과매수, 20 아래는 과매도입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '80', label: '과매수 경계'),
      ChartThreshold(value: '20', label: '과매도 경계'),
    ],
    settings: [
      GuideSetting(name: '기간', value: '14'),
      GuideSetting(name: '기준 가격', value: 'typical = (고+저+종)/3'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        'RSI에 거래량을 더한 지표입니다. 값이 오르는 날의 거래량과 내리는 날의 거래량을 견줘, 돈이 실제로 들어오는지 나가는지를 봅니다.',
    howToRead:
        '80을 넘으면 과열, 20 아래면 과매도로 봅니다. 20 아래에서 위로 돌아서면 매수 관점, 80 위에서 꺾이면 조정 관점입니다.',
    caution:
        '거래량이 튀는 날에는 값이 크게 흔들릴 수 있습니다. 한 번의 신호보다 방향이 이어지는지 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'typical=(H+L+C)/3, RMF=typical×Vol. 14기간 동안 typical이 오른 날의 RMF 합(양)과 내린 날의 RMF 합(음)으로 MFR=양/음, MFI=100−100/(1+MFR). 음의 합이 0이면 MFI=100.',
    params: [
      GuideSetting(name: '기간', value: '14'),
      GuideSetting(name: '과매수/과매도', value: '80 / 20'),
      GuideSetting(name: '필요 봉수', value: '최소 15거래일'),
    ],
    source: 'TradingView 빌트인 Money Flow Index',
    limitations: [
      '거래량 데이터가 부정확하거나 결측이면 값이 왜곡됩니다.',
      '레버리지 ETF는 회전율이 높아 극단 구간을 오래 유지할 수 있습니다.',
    ],
    reliabilityNote: '양/음 RMF 합의 0 나눗셈을 방어하고, 손계산 벡터(전량 양·음·혼합)로 검증했습니다.',
  ),
);

// ---------------------------------------------------------------------------
// Keltner Channels
// ---------------------------------------------------------------------------
const _keltnerChannelsGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 EMA 중심선과 ATR 밴드를 겹쳐 추세·변동성 위치를 봅니다.',
    elements: [
      ChartElement(name: '중심선(EMA20)', meaning: '20일 지수이동평균 중심선입니다. 추세의 기준입니다.'),
      ChartElement(name: '상·하단 밴드', meaning: '중심선 ± 2.0×ATR(10)입니다. 밴드 폭이 변동성 크기입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '상단 돌파', label: '강한 상승 확장'),
      ChartThreshold(value: '하단 이탈', label: '하락 확장'),
    ],
    settings: [
      GuideSetting(name: '중심선', value: 'EMA 20'),
      GuideSetting(name: 'ATR', value: 'RMA(TR, 10)'),
      GuideSetting(name: '배수', value: '2.0'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '가격이 평균선을 중심으로 얼마나 벌어졌는지를 변동성(ATR) 크기로 잰 밴드입니다. 밴드가 좁아지면 에너지가 모이는 구간, 넓어지면 움직임이 큰 구간입니다.',
    howToRead:
        '종가가 상단을 넘고 중심선이 오르면 강한 상승, 하단을 벗어나면 하락으로 봅니다. 볼린저 밴드가 켈트너 안으로 들어오면 곧 큰 움직임이 나올 스퀴즈(압축)로 읽습니다.',
    caution:
        '밴드 돌파가 항상 지속되진 않습니다. 좁은 밴드에서의 잦은 이탈은 속임수일 수 있으니 거래량·추세를 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'Middle=EMA(Close,20), ATR=RMA(TrueRange,10), Upper/Lower=Middle ± 2.0×ATR. 스퀴즈는 BB(20,2)가 켈트너 밴드 안쪽에 들어왔는지로 판정합니다.',
    params: [
      GuideSetting(name: '중심선', value: 'EMA 20'),
      GuideSetting(name: 'ATR 기간', value: '10(RMA)'),
      GuideSetting(name: '배수', value: '2.0'),
      GuideSetting(name: '필요 봉수', value: '최소 20거래일'),
    ],
    source: 'TradingView 빌트인 Keltner Channels (ATR 기반)',
    limitations: [
      '3배 레버리지 ETF는 ATR이 커서 밴드가 넓게 벌어져 돌파 판정이 둔감할 수 있습니다.',
      '급변동 갭에서는 ATR 반영이 한 박자 늦어 밴드가 뒤따를 수 있습니다.',
    ],
    reliabilityNote: 'ATR은 Wilder RMA(첫 10봉 평균 시드)로 계산하며, 손계산 벡터로 밴드 값을 검증했습니다.',
  ),
);

// ---------------------------------------------------------------------------
// Parabolic SAR
// ---------------------------------------------------------------------------
const _parabolicSarGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위·아래에 SAR 점을 찍어 추세 방향과 전환 지점을 봅니다.',
    elements: [
      ChartElement(name: 'SAR 점', meaning: '추종 정지·역전(Stop and Reverse) 값입니다. 가격 아래면 상승, 위면 하락 추세입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: 'SAR 아래', label: '상승 추세(롱)'),
      ChartThreshold(value: 'SAR 위', label: '하락 추세(숏)'),
    ],
    settings: [
      GuideSetting(name: '시작 AF', value: '0.02'),
      GuideSetting(name: '증가폭', value: '0.02'),
      GuideSetting(name: '최대 AF', value: '0.2'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '추세를 따라 붙는 자동 손절선 같은 지표입니다. 점이 가격 아래에 있으면 상승, 위에 있으면 하락 흐름으로 보고, 점이 반대편으로 넘어가면 추세가 바뀐 것으로 읽습니다.',
    howToRead:
        'SAR이 가격 아래에서 위로(또는 반대로) 넘어오는 순간이 전환 신호입니다. 추세가 오래 이어질수록 점이 가격에 빠르게 붙어 청산 타이밍을 좁혀줍니다.',
    caution:
        '옆으로 횡보하는 구간에서는 점이 위아래로 자주 바뀌어 잦은 속임수 신호가 납니다. 추세장에서 더 잘 맞습니다.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'SAR = SAR_prev + AF×(EP − SAR_prev). 극점(EP) 갱신 시 AF를 0.02씩 최대 0.2까지 올리고, 가격이 SAR을 침범하면 롱/숏 반전(SAR=직전 EP, AF 초기화). SAR은 직전 두 봉 극값을 넘지 못하도록 클램프합니다.',
    params: [
      GuideSetting(name: '시작 AF', value: '0.02'),
      GuideSetting(name: '증가폭', value: '0.02'),
      GuideSetting(name: '최대 AF', value: '0.2'),
      GuideSetting(name: '필요 봉수', value: '최소 6거래일'),
    ],
    source: 'J. Welles Wilder, Parabolic SAR (TradingView 빌트인)',
    limitations: [
      '횡보장에서는 잦은 플립으로 신호가 신뢰도가 낮아집니다.',
      '경로 의존(재귀) 지표라 관측 시작점에 따라 초기 몇 봉의 값이 달라질 수 있습니다.',
    ],
    reliabilityNote: '표준 Wilder 규칙(EP·AF·플립·2봉 클램프)을 그대로 구현하고, 플립·클램프 시나리오를 손계산으로 검증했습니다.',
  ),
);

// ---------------------------------------------------------------------------
// Hull Moving Average
// ---------------------------------------------------------------------------
const _hullMovingAverageGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.overlay,
    summary: '가격 위에 반응이 빠른 HMA9 선(+장기 HMA55)을 겹쳐 추세 방향을 봅니다.',
    elements: [
      ChartElement(name: 'HMA9 선', meaning: '지연을 줄인 빠른 추세선입니다. 기울기와 가격 대비 위치로 방향을 봅니다.'),
      ChartElement(name: 'HMA55 선', meaning: '장기 보조선입니다. HMA9이 위에 있으면 정배열(상승 우위)입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '가격 > HMA9 & 상승', label: '상승 추세'),
      ChartThreshold(value: '가격 < HMA9 & 하락', label: '하락 추세'),
    ],
    settings: [
      GuideSetting(name: '기본 길이', value: '9'),
      GuideSetting(name: '장기 보조', value: '55'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '일반 이동평균의 굼뜬 반응을 줄여 추세 방향을 더 빨리 보여주는 선입니다. 가격이 이 선 위에서 오르는지, 아래에서 내리는지를 봅니다.',
    howToRead:
        '가격이 HMA9 위에 있고 선이 위로 향하면 상승, 반대면 하락으로 봅니다. HMA9이 장기선(HMA55)보다 위면 더 안정적인 상승 우위로 읽습니다.',
    caution:
        '반응이 빠른 만큼 잔파동에도 기울기가 바뀔 수 있습니다. 짧은 흔들림보다 방향이 유지되는지 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'HMA(n)=WMA(2·WMA(Close, n/2) − WMA(Close, n), round(√n)). 기본 9, 장기 보조 55. WMA는 최근 봉에 가장 큰 가중을 둡니다.',
    params: [
      GuideSetting(name: '기본 길이', value: '9'),
      GuideSetting(name: '장기 길이', value: '55'),
      GuideSetting(name: '평활 길이', value: 'round(√n)'),
      GuideSetting(name: '필요 봉수', value: '최소 11거래일'),
    ],
    source: 'Alan Hull, Hull Moving Average (TradingView 빌트인)',
    limitations: [
      '지연을 줄인 대가로 과최적화된 반전 신호가 나올 수 있습니다.',
      '레버리지 ETF의 급변동에서는 기울기 전환이 잦아질 수 있습니다.',
    ],
    reliabilityNote: 'WMA 가중 합을 손계산 벡터로 검증했고, HMA55는 데이터가 부족하면 보조 표시를 생략합니다.',
  ),
);

// ---------------------------------------------------------------------------
// 봉내부 강도 (intrabar strength) — 페이즈 4 실험 지표
// ---------------------------------------------------------------------------
const _intrabarStrengthGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.none,
    summary: '차트에는 그리지 않고 카드로만 보여주는 실험 지표입니다. 종가가 봉 안에서 어디에 마감했는지 봅니다.',
    elements: [
      ChartElement(name: '봉내부 강도', meaning: '(종가−시가)/((고−저)+0.001)을 5일 평균한 값입니다. +1에 가까울수록 종가가 봉 상단, −1이면 봉 하단입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '+0.2 이상', label: '상단 마감 우위(매수측)'),
      ChartThreshold(value: '−0.2 이하', label: '하단 마감 우위(매도측)'),
    ],
    settings: [
      GuideSetting(name: '평활', value: '5일 SMA'),
      GuideSetting(name: '필요 봉수', value: '최소 6거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '하루하루 종가가 그날 봉의 위쪽에서 마감했는지 아래쪽에서 마감했는지를 봅니다. 위쪽 마감이 이어지면 매수세가, 아래쪽 마감이 이어지면 매도세가 우위라고 읽습니다.',
    howToRead:
        '5일 평균이 0보다 크게 위에 있으면 종가가 꾸준히 봉 상단에서 마감한 것이라 힘이 좋은 쪽으로 봅니다. 0 아래로 내려가면 매도 압력이 우위입니다.',
    caution:
        '봉형태 지표는 12년 OOS에서 생존율이 높았던 축이지만 단일 신호로 매매하기엔 약합니다. 추세·거래량과 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '봉내부 강도 = (종가−시가)/((고−저)+0.001), 이를 5일 단순이동평균으로 평활합니다. 분모의 +0.001은 고=저(doji)에서의 0 나눗셈을 막습니다.',
    params: [
      GuideSetting(name: '평활 기간', value: '5일 SMA'),
      GuideSetting(name: '분모 안정화', value: '+0.001'),
      GuideSetting(name: '필요 봉수', value: '최소 6거래일'),
    ],
    source: '일중 봉내부 강도(Intraday Bar Strength) 팩터 수식, 앱 내부 Dart 구현',
    limitations: [
      '시가·종가 정의가 데이터 소스별로 달라 강도가 흔들릴 수 있습니다.',
      '보고 전용 실험 지표라 백테스트 검증 전까지 참고용입니다.',
    ],
    reliabilityNote: '5일 SMA 미충족 구간은 0으로 채우지 않고 데이터 부족으로 처리하며, 룩어헤드 없이 과거 봉만 씁니다.',
  ),
);

// ---------------------------------------------------------------------------
// 봉위치 반전 9일 — 페이즈 4 실험 지표
// ---------------------------------------------------------------------------
const _barPositionReversalGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.none,
    summary: '차트 미지원 카드 전용 실험 지표입니다. 9거래일 사이 종가의 봉내 위치가 얼마나 내려갔는지 봅니다.',
    elements: [
      ChartElement(name: '봉위치 반전', meaning: '9봉 전 위치에서 현재 위치를 뺀 값입니다. 양수면 위치가 낮아진 것(역추세 반등 후보)입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '+0.5 이상', label: '위치 하락 후 반등 여지'),
      ChartThreshold(value: '−0.5 이하', label: '위치 상승(과열 여지)'),
    ],
    settings: [
      GuideSetting(name: '지연(lag)', value: '9거래일'),
      GuideSetting(name: '필요 봉수', value: '최소 10거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '최근 9거래일 동안 종가의 봉 안 위치가 위로 갔는지 아래로 내려갔는지를 봅니다. 위치가 내려갔다면 과도하게 눌린 자리에서의 반등 여지를 봅니다(역추세).',
    howToRead:
        '값이 양수로 크면 위치가 많이 낮아진 것이라 반등 후보로, 음수로 크면 이미 위치가 높아져 과열 여지로 읽습니다.',
    caution:
        '역추세 성격이라 강한 하락장에서는 계속 눌릴 수 있습니다. 종가=저가 구간은 계산이 정의되지 않아 데이터 부족으로 표시됩니다.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '항 = ((종가−저가)−(고−종가))/(종가−저가). 지표 = −Δ₉(항) = 9봉 전 항 − 현재 항. 종가=저가면 항이 정의되지 않습니다.',
    params: [
      GuideSetting(name: '지연', value: '9거래일(Δ 시프트 9)'),
      GuideSetting(name: '필요 봉수', value: '최소 10거래일'),
    ],
    source: '종가 봉내 상대위치(CLV) 9일 차분 역추세 수식, 앱 내부 Dart 구현',
    limitations: [
      '분모(종가−저가)가 0이면 값이 없어 신호가 비는 날이 생깁니다.',
      '역추세 지표라 추세장에서는 이른 반등 신호가 잦습니다.',
    ],
    reliabilityNote: '종가=저가 구간은 0으로 숨기지 않고 데이터 부족으로 표면화하며, Δ 시프트 9로 룩어헤드가 없습니다.',
  ),
);

// ---------------------------------------------------------------------------
// 봉위치 델타 1일 — 페이즈 4 실험 지표
// ---------------------------------------------------------------------------
const _barPositionDeltaGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.none,
    summary: '차트 미지원 카드 전용 실험 지표입니다. 하루 사이 종가의 봉내 위치 변화(반전)를 5일 평균해 봅니다.',
    elements: [
      ChartElement(name: '봉위치 델타', meaning: '전일 위치에서 오늘 위치를 뺀 값(−Δ₁)을 5일 평균한 값입니다. 양수면 단기 반등 압력입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '+0.5 이상', label: '단기 반등 압력'),
      ChartThreshold(value: '−0.5 이하', label: '단기 상승 압력(과열)'),
    ],
    settings: [
      GuideSetting(name: '지연(lag)', value: '1거래일'),
      GuideSetting(name: '평활', value: '5일 SMA'),
      GuideSetting(name: '필요 봉수', value: '최소 6거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '하루 사이 종가가 봉 안에서 어디로 이동했는지의 반전을 봅니다. 위치가 낮아졌다가 되돌리는 흐름이면 단기 반등 압력으로 읽습니다.',
    howToRead:
        '5일 평균이 양수로 크면 단기 반등 압력이, 음수로 크면 단기 상승 후 과열 압력이 우세하다고 봅니다.',
    caution:
        '1일 델타라 노이즈가 커서 5일 평균으로 다듬어도 잔파동이 남습니다. 다른 추세 지표와 함께 확인하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '항 = ((종가−저가)−(고−종가))/((고−저)+0.001). 지표 = −Δ₁(항)을 5일 단순이동평균으로 평활합니다.',
    params: [
      GuideSetting(name: '지연', value: '1거래일(Δ 시프트 1)'),
      GuideSetting(name: '평활 기간', value: '5일 SMA'),
      GuideSetting(name: '필요 봉수', value: '최소 6거래일'),
    ],
    source: '종가 봉내 상대위치(CLV) 1일 변화량 5일 평활 수식, 앱 내부 Dart 구현',
    limitations: [
      '단기 반전 신호라 추세 지속 구간에서는 자주 어긋납니다.',
      '보고 전용 실험 지표로 백테스트 검증 전까지 참고용입니다.',
    ],
    reliabilityNote: '분모에 +0.001을 둬 doji에서도 0으로 정의되며, 평활 미충족 구간은 데이터 부족으로 처리합니다.',
  ),
);

// ---------------------------------------------------------------------------
// 52주 신고가 비율 — 페이즈 4 실험 지표
// ---------------------------------------------------------------------------
const _high52wRatioGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.none,
    summary: '차트 미지원 카드 전용 실험 지표입니다. 현재 종가가 최근 252일 최고 종가에 얼마나 가까운지 봅니다.',
    elements: [
      ChartElement(name: '52주 신고가 비율', meaning: '종가 / 252일 최고 종가입니다. 1.0(100%)이면 52주 신고가, 낮을수록 고점 대비 이탈입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '0.95 이상', label: '신고가 근접(강세)'),
      ChartThreshold(value: '0.70 미만', label: '고점 대비 이탈(약세)'),
    ],
    settings: [
      GuideSetting(name: '기준 기간', value: '252거래일(52주)'),
      GuideSetting(name: '필요 봉수', value: '최소 252거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '지금 가격이 지난 1년 최고가에 얼마나 가까운지를 봅니다. 신고가 근처에서 버티는 종목이 대체로 강한 종목이라는 오래된 관찰에 기반합니다.',
    howToRead:
        '비율이 0.95(95%) 이상이면 신고가에 붙어 강세로, 0.70 미만이면 고점에서 크게 밀려 약세로 봅니다. 임계값은 학술 52주 신고가 팩터의 관례를 따릅니다.',
    caution:
        '신고가 근접이 곧 추가 상승을 보장하진 않습니다. 과열 구간일 수도 있으니 다른 신호와 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '52주 신고가 비율 = 종가 / ts_max(종가, 252). 값은 (0, 1] 범위이며 1.0이 신고가입니다.',
    params: [
      GuideSetting(name: '기준 기간', value: '252거래일'),
      GuideSetting(name: '필요 봉수', value: '최소 252거래일'),
    ],
    source: 'Academic 52-week high 팩터(George & Hwang) 개념, 앱 내부 Dart 재구현',
    limitations: [
      '분할·배당 미조정 종가면 신고가 수준이 왜곡될 수 있습니다.',
      '252거래일 미만 신규 상장 종목은 값이 비어 있습니다.',
    ],
    reliabilityNote: '과거 252봉 종가 최고값만 사용해 룩어헤드가 없고, 데이터가 부족하면 데이터 부족으로 처리합니다.',
  ),
);

// ---------------------------------------------------------------------------
// Carhart 모멘텀 (12−1) — 페이즈 4 실험 지표
// ---------------------------------------------------------------------------
const _carhartMomentumGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.none,
    summary: '차트 미지원 카드 전용 실험 지표입니다. 최근 1개월을 제외한 12개월 모멘텀을 봅니다.',
    elements: [
      ChartElement(name: 'Carhart 모멘텀', meaning: 'ret(252) − ret(21)입니다. 최근 1개월 단기 반전을 뺀 중기 상대 성과입니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '+0.2 이상', label: '중기 모멘텀 우위'),
      ChartThreshold(value: '−0.2 이하', label: '중기 모멘텀 열위'),
    ],
    settings: [
      GuideSetting(name: '장기 기간', value: '252거래일'),
      GuideSetting(name: '제외 기간', value: '21거래일'),
      GuideSetting(name: '필요 봉수', value: '최소 253거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '지난 약 1년 동안의 상승세에서 가장 최근 1개월을 빼고 본 중기 힘입니다. 최근 1개월은 되돌림(단기 반전)이 잦아 제외하는 것이 모멘텀 팩터의 관례입니다.',
    howToRead:
        '값이 클수록 최근 1개월을 빼고도 꾸준히 오른 것이라 좋은 모멘텀으로, 음수면 중기 흐름이 약하다고 봅니다.',
    caution:
        '모멘텀은 꺾일 때 급격히 무너질 수 있습니다(모멘텀 크래시). 과열 구간에서는 위험 신호를 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        'Carhart 12−1 모멘텀 = ret(252) − ret(21), 여기서 ret(n) = 종가/종가[n봉 전] − 1.',
    params: [
      GuideSetting(name: '장기 수익률', value: 'ret(252)'),
      GuideSetting(name: '단기 제외', value: 'ret(21)'),
      GuideSetting(name: '필요 봉수', value: '최소 253거래일'),
    ],
    source: 'Carhart(1997) 모멘텀 팩터(12−1) 개념, 앱 내부 Dart 재구현',
    limitations: [
      '레버리지 ETF는 복리 감쇠 때문에 장기 수익률이 왜곡될 수 있습니다.',
      '모멘텀 반전 국면에서는 신호가 늦게 뒤집힙니다.',
    ],
    reliabilityNote: '과거 종가만 사용하고 기준 종가가 손상되면 데이터 부족으로 처리합니다.',
  ),
);

// ---------------------------------------------------------------------------
// 수익률 왜도 60일 — 페이즈 4 실험 지표
// ---------------------------------------------------------------------------
const _returnSkewGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.none,
    summary: '차트 미지원 카드 전용 실험 지표입니다. 최근 60일 수익률 분포의 꼬리 방향을 봅니다.',
    elements: [
      ChartElement(name: '수익률 왜도(−왜도)', meaning: '−skew(일간수익률, 60)입니다. 하방 꼬리(음의 왜도)면 양수로 나와 스트레스를 뜻합니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '+0.4 이상', label: '하방 꼬리(스트레스)'),
      ChartThreshold(value: '−0.5 이하', label: '상방 꼬리(우호적)'),
    ],
    settings: [
      GuideSetting(name: '표본 기간', value: '60거래일'),
      GuideSetting(name: '필요 봉수', value: '최소 61거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '최근 60일 일간 수익률이 위쪽으로 치우쳤는지 아래쪽으로 치우쳤는지를 봅니다. 아래쪽으로 긴 꼬리(급락 위험)가 있으면 시장 스트레스로 읽습니다.',
    howToRead:
        '지표(−왜도)가 0보다 크게 양수면 하방 꼬리가 두꺼워 스트레스 구간으로, 음수면 상방 꼬리가 두꺼워 우호적 구간으로 봅니다. 백분위 대신 고정 밴드(±0.15/±0.4/±0.5·0.8)로 판정합니다.',
    caution:
        '왜도는 표본에 민감해 급변동 하루가 값을 크게 흔들 수 있습니다. 레짐 프록시로만 참고하세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '지표 = −skew(일간수익률, 60). 왜도는 모집단 적률 g1 = m₃/m₂^1.5로 계산하며, 표준편차가 0이면 정의되지 않습니다.',
    params: [
      GuideSetting(name: '표본 기간', value: '60거래일 수익률'),
      GuideSetting(name: '판정 밴드', value: '고정 ±0.15 / ±0.4 / 0.8'),
      GuideSetting(name: '필요 봉수', value: '최소 61거래일'),
    ],
    source: 'Academic return skewness 팩터 개념, 앱 내부 Dart 재구현',
    limitations: [
      '60개 표본이라 극단 이벤트 하나에 왜도가 크게 흔들립니다.',
      '변화 없는 수익률(σ=0)에서는 정의되지 않아 값이 비어 있습니다.',
    ],
    reliabilityNote: 'σ=0 구간은 0으로 숨기지 않고 데이터 부족으로 처리하며, 과거 수익률만 사용합니다.',
  ),
);

// ---------------------------------------------------------------------------
// 롤링 베타 252일 — 페이즈 4 실험 지표
// ---------------------------------------------------------------------------
const _rollingBetaGuide = IndicatorGuide(
  chartGuide: ChartGuide(
    mode: ChartGuideMode.none,
    summary: '차트 미지원 카드 전용 실험 지표입니다. 종목이 벤치마크 변동을 252일 동안 얼마나 증폭했는지 봅니다.',
    elements: [
      ChartElement(name: '롤링 베타', meaning: 'Cov(종목, 벤치마크, 252)/Var(벤치마크, 252)입니다. 높을수록 벤치마크 대비 증폭이 큽니다.'),
    ],
    thresholds: [
      ChartThreshold(value: '2.0 이상', label: '위험선호(리스크온)'),
      ChartThreshold(value: '1.0 미만', label: '위험회피(리스크오프)'),
    ],
    settings: [
      GuideSetting(name: '기준 기간', value: '252거래일'),
      GuideSetting(name: '벤치마크', value: '상대강도와 동일 시세'),
      GuideSetting(name: '필요 봉수', value: '최소 253거래일'),
    ],
  ),
  plainGuide: PlainGuide(
    whatItSees:
        '종목(SOXL 등 3배 ETF)이 기준이 되는 시장 지수의 움직임을 얼마나 크게 따라 움직였는지를 봅니다. 이는 시장의 위험선호(리스크온/오프) 레짐을 가늠하는 프록시입니다.',
    howToRead:
        '베타가 2.0을 넘으면 시장 변동을 크게 증폭하는 위험선호 국면으로, 1.0 미만이면 위험회피 국면으로 봅니다. 베타가 높으면 상승 탄력도 크지만 하방 증폭 위험도 함께 커집니다.',
    caution:
        '베타가 높다는 것은 좋기만 한 신호가 아니라 하방 손실도 그만큼 증폭된다는 뜻입니다. 위험 점수를 반드시 함께 보세요.',
  ),
  technicalGuide: TechnicalGuide(
    formula:
        '롤링 베타 = Cov(종목 일간수익률, 벤치마크 일간수익률, 252) / Var(벤치마크 일간수익률, 252). 벤치마크는 시간 정렬 후 사용합니다.',
    params: [
      GuideSetting(name: '기준 기간', value: '252거래일 수익률'),
      GuideSetting(name: '벤치마크', value: '상대강도 계산과 동일(QQQ 등)'),
      GuideSetting(name: '필요 봉수', value: '최소 253거래일'),
    ],
    source: 'Academic betting-against-beta(BAB) 변형 개념, 앱 내부 Dart 재구현',
    limitations: [
      '벤치마크와 거래일이 어긋나면 정렬 표본이 줄어 값이 비어 있을 수 있습니다.',
      '벤치마크 분산이 0이면 베타가 정의되지 않습니다.',
    ],
    reliabilityNote: '두 종가가 모두 있는 거래일만 정렬해 과거 수익률로 계산하며, 표본 부족·분산 0은 데이터 부족으로 처리합니다.',
  ),
);
