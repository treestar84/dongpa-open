// 동일 구간 단순 매수후보유(Buy & Hold) 기준선. 백테스트 결과와 비교하는
// report-only 벤치마크.
import 'dart:math' as math;

import '../../core/trading_date.dart';

/// 매수후보유 구간 요약 통계.
class BenchmarkStats {
  const BenchmarkStats({
    required this.totalReturnRate,
    required this.cagr,
    required this.maxDrawdownRate,
    this.spanDays = 0,
    this.isAnnualized = false,
  });

  /// 구간 전체 수익률 = (마지막 종가 - 첫 종가) / 첫 종가.
  final double totalReturnRate;

  /// 연복리수익률. 구간이 1년 미만이거나 가격이 비양수이면 [totalReturnRate]로
  /// 폴백한다(backtest_stats.dart의 cagr 규칙과 동일).
  final double cagr;

  /// 종가 곡선의 peak-to-trough 최대낙폭률(0~1).
  final double maxDrawdownRate;

  /// 첫 기준점부터 마지막 가격 봉까지의 캘린더 일수.
  final int spanDays;

  /// [cagr]가 실제 연율화 값인지 여부. false이면 기간수익률이다.
  final bool isAnnualized;
}

/// [prices](날짜 오름차순, (날짜, 종가))에서 첫 종가에 매수해 그대로 보유했을
/// 때의 벤치마크 통계를 계산한다. 비어 있거나 1개면 전부 0.
BenchmarkStats computeBuyHold(
  List<(DateTime, double)> prices, {
  DateTime? baselineDate,
}) {
  if (prices.length < 2) {
    return const BenchmarkStats(
      totalReturnRate: 0,
      cagr: 0,
      maxDrawdownRate: 0,
    );
  }

  final startPrice = prices.first.$2;
  final endPrice = prices.last.$2;
  final totalReturnRate = startPrice == 0
      ? 0.0
      : (endPrice - startPrice) / startPrice;

  final statsStart = baselineDate ?? prices.first.$1;
  if (statsStart.isAfter(prices.first.$1)) {
    throw ArgumentError.value(
      baselineDate,
      'baselineDate',
      '기준점은 첫 가격 봉과 같거나 앞서야 합니다',
    );
  }
  final spanDays = calendarDayDifference(prices.last.$1, statsStart);
  final years = spanDays / 365.0;
  final isAnnualized = spanDays >= 365 && startPrice > 0 && endPrice > 0;
  final cagr = isAnnualized
      ? math.pow(endPrice / startPrice, 1 / years).toDouble() - 1.0
      : totalReturnRate;

  var peak = prices.first.$2;
  var maxDrawdownRate = 0.0;
  for (final (_, close) in prices) {
    if (close >= peak) {
      peak = close;
    } else {
      final dd = peak == 0 ? 0.0 : (peak - close) / peak;
      if (dd > maxDrawdownRate) maxDrawdownRate = dd;
    }
  }

  return BenchmarkStats(
    totalReturnRate: totalReturnRate,
    cagr: cagr,
    maxDrawdownRate: maxDrawdownRate,
    spanDays: spanDays,
    isAnnualized: isAnnualized,
  );
}
