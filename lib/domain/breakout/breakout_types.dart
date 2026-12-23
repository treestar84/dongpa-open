/// 돌파매매 엔진의 신호 종류.
///
/// 한 거래일에는 최대 한 종류만 발생한다. [BreakoutSimRow.signal]은 "오늘 종가로
/// 확정된 신호"로, 체결은 다음 거래일 MOC에서 이뤄진다(룩어헤드 금지).
enum BreakoutSignal {
  /// 신호 없음(관망 또는 워밍업 구간).
  none,

  /// 진입: 오늘 종가가 진입 채널 상단을 edge-trigger로 돌파.
  entry,

  /// 피라미딩: 보유 중 마지막 진입가 대비 0.5N 상승 → 유닛 추가.
  pyramid,

  /// 반대 채널 청산: 오늘 종가가 청산 채널 하단 미만.
  exitChannel,

  /// 2N 손절: 오늘 종가가 스톱가 이하.
  stopLoss,
}

/// 하루 리플레이 결과 한 행. [DongpaBoardRow]/[SimRow]와 대칭 구조.
///
/// - [signal]은 오늘 종가로 확정된 다음-거래일 주문 신호.
/// - [fillReason]/[fillQty]/[fillPrice]는 오늘 실제 체결된 내역(어제 신호의 결과).
///   따라서 signal 행과 체결 행은 하루 차이가 난다(next-bar 정합).
/// - 보유/현금/평가/자산 등은 오늘 체결 반영 후의 마감 상태.
class BreakoutSimRow {
  const BreakoutSimRow({
    required this.date,
    required this.close,
    required this.n,
    required this.channelHigh,
    required this.channelLow,
    required this.exitChannelLow,
    required this.signal,
    required this.unitCount,
    required this.holdingQty,
    required this.avgEntryPrice,
    required this.stopPrice,
    required this.cashBalance,
    required this.evaluationAmount,
    required this.totalAssets,
    required this.tradeCount,
    this.positionN = 0,
    this.realizedPnl,
    this.fillPrice,
    this.fillQty,
    this.fillReason,
  });

  final DateTime date;
  final double close;

  /// N = 종가 기준 Wilder ATR(변동성 유닛).
  final double n;

  /// 직전 entryChannelDays일 종가 최고(진입 채널 상단).
  final double channelHigh;

  /// 직전 entryChannelDays일 종가 최저(진입 채널 하단 — 롱 온리라 진입에는
  /// 미사용, 대칭·표시용).
  final double channelLow;

  /// 직전 exitChannelDays일 종가 최저(청산 채널 하단).
  final double exitChannelLow;

  /// 오늘 종가로 확정된 다음-거래일 주문 신호.
  final BreakoutSignal signal;

  /// 현재 포지션의 유닛 수(0 = 무포지션).
  final int unitCount;
  final int holdingQty;

  /// 보유 평균 매입가(무포지션이면 0).
  final double avgEntryPrice;

  /// 2N 손절가(무포지션이면 0). 마지막 유닛 체결가 기준으로 일괄 갱신.
  final double stopPrice;

  final double cashBalance;
  final double evaluationAmount;
  final double totalAssets;

  /// 청산이 완료된 누적 라운드트립 수.
  final int tradeCount;

  /// 현재 포지션의 고정 N(진입봉 ATR). 무포지션이면 0. 사이징·간격·스톱이
  /// 모두 이 값으로 고정되므로, 다음-거래일 예정 주문의 수량 프리뷰도 이
  /// 값을 써야 실체결과 일치한다(피라미딩 프리뷰 정합).
  final double positionN;

  /// 오늘 청산이 체결된 경우의 실현손익(그 외 null).
  final double? realizedPnl;

  /// 오늘 체결가(= 오늘 종가, MOC). 체결이 없으면 null.
  final double? fillPrice;

  /// 오늘 체결 수량(매수 +, 매도 −). 체결이 없으면 null.
  final int? fillQty;

  /// 오늘 체결을 유발한 신호 종류(어제 확정분). 체결이 없으면 null.
  final BreakoutSignal? fillReason;
}

/// 미체결 예정 주문 한 건(다음 거래일 MOC). [DongpaOrderLine] 대칭.
///
/// MOC는 지정가가 없으므로 [price]는 참고용(신호일 종가)이다.
class BreakoutOrderLine {
  const BreakoutOrderLine({
    required this.orderType,
    required this.price,
    required this.qty,
    required this.reason,
    required this.sourceDate,
  });

  /// 동파 관례를 따른 주문 유형 라벨. 'MOC 매수' / 'MOC 매도'.
  final String orderType;
  final double price;
  final int qty;

  /// 사람이 읽는 근거 문구(신호 종류 설명).
  final String reason;

  /// 신호가 확정된 거래일(YYYY-MM-DD).
  final String sourceDate;
}

/// 돌파 엔진 상태. [DongpaState] 대칭 요약 구조.
class BreakoutState {
  const BreakoutState({
    required this.rows,
    required this.orderLines,
    required this.holdingQty,
    required this.unitCount,
    required this.avgEntryPrice,
    required this.stopPrice,
    required this.cashBalance,
    required this.evaluationAmount,
    required this.totalAssets,
    required this.totalRealizedPnl,
    required this.tradeCount,
    required this.stopLossCount,
    this.lastPriceDate,
    this.lastClose,
    this.lastN,
  });

  final List<BreakoutSimRow> rows;

  /// 다음 거래일에 낼 미체결 예정 주문(0~1건, 롱 온리·단일 신호).
  final List<BreakoutOrderLine> orderLines;

  final int holdingQty;
  final int unitCount;
  final double avgEntryPrice;
  final double stopPrice;
  final double cashBalance;
  final double evaluationAmount;
  final double totalAssets;
  final double totalRealizedPnl;
  final int tradeCount;
  final int stopLossCount;
  final String? lastPriceDate;
  final double? lastClose;
  final double? lastN;
}
