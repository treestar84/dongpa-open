/// 운용 탭 Zone 1 "오늘의 스냅샷" 순수 조립 로직. 다른 앱 코드를 import하지
/// 않는 self-contained 값 객체 + 순수 함수만 둔다 — provider 조합은
/// lib/providers/portfolio_snapshot_provider.dart가 담당한다.
library;

/// 평가손익을 어디서 얻었는지. UI가 출처를 구분해 표시할 수 있게 노출한다.
enum PortfolioPnlSource {
  /// 계좌 스냅샷(권위 소스) 기준.
  account,

  /// 계좌 스냅샷이 없어 전략별 손익을 합산한 폴백.
  strategySum,

  /// 둘 다 없음 — 0으로 위장하지 않고 표시 자체를 생략한다.
  unavailable,
}

class PortfolioSnapshot {
  const PortfolioSnapshot({
    required this.totalCapital,
    required this.evalPnl,
    required this.evalPnlPct,
    required this.pnlSource,
    required this.pendingApprovalCount,
    required this.plannedOrderCount,
    required this.suppressedCount,
    required this.dividendReminderCount,
  });

  final double? totalCapital;
  final double? evalPnl;
  final double? evalPnlPct;
  final PortfolioPnlSource pnlSource;

  /// 승인 대기 중인 큰루프 플랜 수(0 또는 1 — 현재 설계상 동시에 1개뿐).
  final int pendingApprovalCount;

  /// 동파·돌파·bond_sgov 미체결 예정 주문 합계.
  final int plannedOrderCount;

  /// 주문 조정(Coordinator)이 억제한 라인 수.
  final int suppressedCount;

  /// 이번 달 SGOV 배당 확인이 아직 안 된 경우 1, 아니면 0.
  final int dividendReminderCount;
}

/// Actual account unrealized P&L only. Mixed simulated/realized strategy values
/// are not comparable and must never replace a missing account measurement.
/// Legacy strategy arguments remain accepted for source compatibility.
PortfolioSnapshot buildPortfolioSnapshot({
  required double? totalCapital,
  double? accountUnrealizedPnlUsd,
  double? accountUnrealizedPnlPct,
  double? dongpaEvalPnl,
  double? breakoutRealizedPnl,
  double? bondSgovUnrealizedPnl,
  required int pendingApprovalCount,
  required int plannedOrderCount,
  required int suppressedCount,
  required int dividendReminderCount,
}) {
  double? evalPnl;
  double? evalPnlPct;
  PortfolioPnlSource source;

  if (accountUnrealizedPnlUsd != null && accountUnrealizedPnlUsd.isFinite) {
    evalPnl = accountUnrealizedPnlUsd;
    evalPnlPct = accountUnrealizedPnlPct?.isFinite == true
        ? accountUnrealizedPnlPct
        : null;
    source = PortfolioPnlSource.account;
  } else {
    source = PortfolioPnlSource.unavailable;
  }

  return PortfolioSnapshot(
    totalCapital: totalCapital,
    evalPnl: evalPnl,
    evalPnlPct: evalPnlPct,
    pnlSource: source,
    pendingApprovalCount: pendingApprovalCount,
    plannedOrderCount: plannedOrderCount,
    suppressedCount: suppressedCount,
    dividendReminderCount: dividendReminderCount,
  );
}
