import 'dart:math' as math;

import '../dongpa/dongpa_calc.dart';

/// 돌파매매 엔진의 순수 계산 유틸.
///
/// 수수료/체결금액/실현손익은 동파 엔진과 **동일한 반올림 규율**을 쓰기 위해
/// `dongpa_calc.dart`의 공개 함수(`calcCommission`/`calcSellCommissionSec`/
/// `calcRealizedPnl`/`calcBuyAmount`/`calcSellAmount`)를 그대로 호출한다.
/// (기존 파일은 읽기만 하며 수정하지 않는다.)

/// 동파 `_round2dp`와 동일한 반올림(2자리, half-up, 음수 대칭).
double round2dp(double v) {
  if (v < 0) return -round2dp(-v);
  return (v * 100 + 0.5).floorToDouble() / 100;
}

/// N = 종가 기준 Wilder ATR(변동성 유닛).
///
/// 종가 시계열만 가용하므로 참 범위(TR = 고저·전일종가 최대폭) 대신
/// `TR[i] = |close[i] - close[i-1]|`를 쓰는 **close-only 변형**이다.
/// 시드: index `period`에서 `TR[1..period]`의 단순평균. 이후:
/// `ATR[i] = (ATR[i-1]*(period-1) + TR[i]) / period` (Wilder 평활).
///
/// index < period 구간은 워밍업으로 0을 채운다(호출측이 워밍업 봉을 건너뜀).
List<double> wilderAtrCloseOnly(List<double> closes, int period) {
  final n = closes.length;
  final atr = List<double>.filled(n, 0.0);
  if (period <= 0 || n <= period) return atr;

  var sum = 0.0;
  for (var i = 1; i <= period; i++) {
    sum += (closes[i] - closes[i - 1]).abs();
  }
  var prev = sum / period;
  atr[period] = prev;
  for (var i = period + 1; i < n; i++) {
    final tr = (closes[i] - closes[i - 1]).abs();
    prev = (prev * (period - 1) + tr) / period;
    atr[i] = prev;
  }
  return atr;
}

/// 돈치안 채널 상단 = `closes[index-window .. index-1]`의 최고(오늘 봉 제외).
///
/// 오늘 종가와 비교해 "직전 window일 최고 초과"로 돌파를 판정하기 위해 오늘
/// 봉을 제외한다. 사용 가능한 과거 봉이 없으면 `closes[index]`를 반환한다.
double donchianHigh(List<double> closes, int index, int window) {
  final start = math.max(0, index - window);
  if (index <= 0 || start >= index) return closes[math.max(0, index)];
  var hi = closes[start];
  for (var i = start + 1; i < index; i++) {
    if (closes[i] > hi) hi = closes[i];
  }
  return hi;
}

/// 돈치안 채널 하단 = `closes[index-window .. index-1]`의 최저(오늘 봉 제외).
double donchianLow(List<double> closes, int index, int window) {
  final start = math.max(0, index - window);
  if (index <= 0 || start >= index) return closes[math.max(0, index)];
  var lo = closes[start];
  for (var i = start + 1; i < index; i++) {
    if (closes[i] < lo) lo = closes[i];
  }
  return lo;
}

/// 유닛 수량 = floor(자기자본 × 리스크비율 / (손절배수 × N)).
///
/// 터틀 사이징: 1 유닛의 달러 리스크(손절폭 = 손절배수 × N)가 자기자본의
/// 리스크비율과 같아지도록 수량을 정한다. N이 0 이하이면 0.
int calcUnitQty(
  double capital,
  double riskPerTradeRate,
  double stopLossAtrMultiple,
  double n,
) {
  final risk = stopLossAtrMultiple * n;
  if (risk <= 0 || capital <= 0) return 0;
  final raw = capital * riskPerTradeRate / risk;
  if (raw.isNaN || raw.isInfinite || raw < 0) return 0;
  return raw.floor();
}

/// 현금 한도 clamp: 수수료 포함 매입비용이 현금을 넘지 않도록 수량을 낮춘다.
///
/// 최대 가능 수량 = floor(cash / (price × (1 + commissionRate))).
int clampQtyToCash(
  int qty,
  double price,
  double commissionRate,
  double cash,
) {
  if (qty <= 0 || price <= 0 || cash <= 0) return 0;
  final maxAffordable = (cash / (price * (1 + commissionRate))).floor();
  return math.min(qty, math.max(0, maxAffordable));
}

/// 2N 손절가 = 마지막 유닛 체결가 − 손절배수 × N (2자리 반올림).
double calcStopPrice(double lastFillPrice, double stopLossAtrMultiple, double n) {
  return round2dp(lastFillPrice - stopLossAtrMultiple * n);
}

// 아래는 동파 관례 재사용을 명시적으로 노출하는 얇은 위임(래퍼가 아닌 재수출).
// 호출측이 dongpa_calc를 직접 import하지 않고 breakout_calc만 보게 한다.
double breakoutBuyAmount(double fillPrice, int qty) =>
    calcBuyAmount(fillPrice, qty);
double breakoutSellAmount(int qty, double fillPrice) =>
    calcSellAmount(qty, fillPrice);
double breakoutCommission(double amount, double commissionRate) =>
    calcCommission(amount, commissionRate);
double breakoutSellCommissionSec(
  double sellAmount,
  double commissionRate,
  double secFeeRate,
) => calcSellCommissionSec(sellAmount, commissionRate, secFeeRate);
double breakoutRealizedPnl(
  double sellAmount,
  double sellCommissionSec,
  double buyAmount,
  double buyCommission,
) => calcRealizedPnl(sellAmount, sellCommissionSec, buyAmount, buyCommission);
