import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/portfolio_snapshot.dart';

void main() {
  group('buildPortfolioSnapshot', () {
    test('계좌 스냅샷 손익이 있으면 그것을 우선 사용한다', () {
      final snapshot = buildPortfolioSnapshot(
        totalCapital: 13000,
        accountUnrealizedPnlUsd: 250.5,
        accountUnrealizedPnlPct: 1.9,
        dongpaEvalPnl: 999, // 계좌값이 있으면 무시되어야 함
        pendingApprovalCount: 0,
        plannedOrderCount: 0,
        suppressedCount: 0,
        dividendReminderCount: 0,
      );

      expect(snapshot.pnlSource, PortfolioPnlSource.account);
      expect(snapshot.evalPnl, 250.5);
      expect(snapshot.evalPnlPct, 1.9);
    });

    test('실제 계좌 손익이 없으면 전략별 손익으로 대체하지 않는다', () {
      final snapshot = buildPortfolioSnapshot(
        totalCapital: 10000,
        dongpaEvalPnl: 100,
        breakoutRealizedPnl: 50,
        bondSgovUnrealizedPnl: 10,
        pendingApprovalCount: 0,
        plannedOrderCount: 0,
        suppressedCount: 0,
        dividendReminderCount: 0,
      );

      expect(snapshot.pnlSource, PortfolioPnlSource.unavailable);
      expect(snapshot.evalPnl, isNull);
      expect(snapshot.evalPnlPct, isNull);
    });

    test('일부 전략만 있어도 실제 성과를 추정하지 않는다', () {
      final snapshot = buildPortfolioSnapshot(
        totalCapital: 10000,
        dongpaEvalPnl: -300,
        breakoutRealizedPnl: -50,
        pendingApprovalCount: 0,
        plannedOrderCount: 0,
        suppressedCount: 0,
        dividendReminderCount: 0,
      );

      expect(snapshot.pnlSource, PortfolioPnlSource.unavailable);
      expect(snapshot.evalPnl, isNull);
      expect(snapshot.evalPnlPct, isNull);
    });

    test('둘 다 없으면 0으로 위장하지 않고 unavailable을 반환한다', () {
      final snapshot = buildPortfolioSnapshot(
        totalCapital: 10000,
        pendingApprovalCount: 0,
        plannedOrderCount: 0,
        suppressedCount: 0,
        dividendReminderCount: 0,
      );

      expect(snapshot.pnlSource, PortfolioPnlSource.unavailable);
      expect(snapshot.evalPnl, isNull);
      expect(snapshot.evalPnlPct, isNull);
    });

    test('총자본이 없으면 실제 손익도 확인 불가', () {
      final snapshot = buildPortfolioSnapshot(
        totalCapital: null,
        dongpaEvalPnl: 100,
        pendingApprovalCount: 0,
        plannedOrderCount: 0,
        suppressedCount: 0,
        dividendReminderCount: 0,
      );

      expect(snapshot.evalPnl, isNull);
      expect(snapshot.evalPnlPct, isNull);
    });

    test('액션 아이템 카운트를 그대로 전달한다', () {
      final snapshot = buildPortfolioSnapshot(
        totalCapital: 10000,
        pendingApprovalCount: 1,
        plannedOrderCount: 3,
        suppressedCount: 2,
        dividendReminderCount: 1,
      );

      expect(snapshot.pendingApprovalCount, 1);
      expect(snapshot.plannedOrderCount, 3);
      expect(snapshot.suppressedCount, 2);
      expect(snapshot.dividendReminderCount, 1);
    });
  });
}
