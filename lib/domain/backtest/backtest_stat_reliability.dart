import 'backtest_stats.dart';

enum SampleStatus { insufficient, preliminary, analyzable }

class BacktestStatReliability {
  const BacktestStatReliability({
    required this.overall,
    required this.sqnUsable,
    required this.pValueUsable,
    required this.kellyUsable,
    required this.generalRankingEligible,
    required this.sqnRankingEligible,
    required this.reasons,
  });

  final SampleStatus overall;
  final bool sqnUsable;
  final bool pValueUsable;
  final bool kellyUsable;
  final bool generalRankingEligible;
  final bool sqnRankingEligible;
  final List<String> reasons;
}

BacktestStatReliability backtestStatReliability(BacktestStats stats) {
  final count = stats.tradeCount;
  final reasons = <String>[];
  final overall = count < 10
      ? SampleStatus.insufficient
      : (count < 30 ? SampleStatus.preliminary : SampleStatus.analyzable);
  if (count < 10) {
    reasons.add('청산 거래 $count건: 랭킹 최소 10건 미달');
  }
  if (count < 30) {
    reasons.add('청산 거래 $count건: SQN/p-value 최소 30건 미달');
  }
  if (stats.winCount < 5) {
    reasons.add('승리 거래 ${stats.winCount}건: Kelly 최소 5건 미달');
  }
  if (stats.lossCount < 5) {
    reasons.add('패배 거래 ${stats.lossCount}건: Kelly 최소 5건 미달');
  }
  return BacktestStatReliability(
    overall: overall,
    sqnUsable: count >= 30,
    pValueUsable: count >= 30,
    kellyUsable: count >= 30 && stats.winCount >= 5 && stats.lossCount >= 5,
    generalRankingEligible: count >= 10,
    sqnRankingEligible: count >= 30,
    reasons: reasons,
  );
}
