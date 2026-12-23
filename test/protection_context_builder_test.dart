import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/mock_submit_history_store.dart';
import 'package:trade_bot/data/protections/protection_context_builder.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

DongpaBoardRow _row({
  required String date,
  required double totalAssets,
  String? sellDate,
  double? realizedPnl,
  String? stopLossDate,
}) {
  return DongpaBoardRow(
    date: date,
    season: 1,
    week: 1,
    tradingDay: 1,
    mode: 'safe',
    sellDate: sellDate,
    realizedPnl: realizedPnl,
    stopLossDate: stopLossDate,
    holdingQty: 0,
    evaluationAmount: 0,
    cashBalance: 0,
    totalAssets: totalAssets,
    capital: totalAssets,
    isRenewed: false,
  );
}

DongpaState _stateWith(List<DongpaBoardRow> rows, {
  required double totalAssets,
  required double cashBalance,
}) {
  return DongpaState(
    records: rows,
    prices: const [],
    currentMode: 'safe',
    currentCapital: totalAssets,
    totalRealizedPnl: 0,
    holdingQty: 0,
    cashBalance: cashBalance,
    totalAssets: totalAssets,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0,
      openPositionCount: 0,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 0,
      totalBuyAmount: 0,
    ),
    mobileSummary: const DongpaMobileSummary(
      season: 1,
      buyCount: 0,
      stopLossCount: 0,
      seasonRealizedPnl: 0,
      seasonRealizedBuyPnlRate: 0,
      seasonRealizedCapitalPnlRate: 0,
      unrealizedPnl: 0,
      unrealizedBuyPnlRate: 0,
      unrealizedCapitalPnlRate: 0,
    ),
    mobileView: const DongpaMobileView(
      asOfDate: '2026-06-10',
      previousTradingDate: '2026-06-09',
      season: 1,
      tradingDay: 1,
      holdingQty: 0,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: DongpaMobileSummary(
        season: 1,
        buyCount: 0,
        stopLossCount: 0,
        seasonRealizedPnl: 0,
        seasonRealizedBuyPnlRate: 0,
        seasonRealizedCapitalPnlRate: 0,
        unrealizedPnl: 0,
        unrealizedBuyPnlRate: 0,
        unrealizedCapitalPnlRate: 0,
      ),
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 0,
        totalAssets: 0,
        assetPnlRate: 0,
      ),
    ),
    orderLines: const [],
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

void main() {
  test('closed trades map from rows with a sell date, stop-loss detected', () {
    final state = _stateWith(
      [
        _row(date: '2026-06-01', totalAssets: 10000),
        // 손절 청산: stopLossDate 지정.
        _row(
          date: '2026-06-02',
          totalAssets: 9500,
          sellDate: '2026-06-05',
          realizedPnl: -500,
          stopLossDate: '2026-06-05',
        ),
        // 정상 청산: stopLossDate 없음.
        _row(
          date: '2026-06-03',
          totalAssets: 9800,
          sellDate: '2026-06-06',
          realizedPnl: 300,
        ),
        // 목표가 청산인데 stopLossDate가 기록돼 있는 경우(sellDate <
        // stopLossDate): 매수 시 채워진 강제청산 예정일이 남아 있을 뿐 실제로는
        // 목표가로 팔린 것이므로 손절이 아니다. (예전 `stopLossDate != null`
        // 판정은 이 케이스를 손절로 오분류했다.)
        _row(
          date: '2026-06-04',
          totalAssets: 10100,
          sellDate: '2026-06-07',
          realizedPnl: 400,
          stopLossDate: '2026-06-09',
        ),
      ],
      totalAssets: 10000,
      cashBalance: 4000,
    );

    final ctx = buildProtectionContext(
      state: state,
      submitHistory: const [],
      asOf: DateTime(2026, 6, 10),
    );

    expect(ctx.recentClosedTrades.length, 3);
    // 손절은 sellDate == stopLossDate인 단 한 건뿐이어야 한다.
    final stopLosses = ctx.recentClosedTrades.where((t) => t.wasStopLoss);
    expect(stopLosses.length, 1);
    final stopLoss = stopLosses.single;
    expect(stopLoss.realizedPnl, -500);
    expect(stopLoss.date, DateTime(2026, 6, 5));
    // 목표가 청산 2건(stopLossDate 없음 / sellDate < stopLossDate)은 손절 아님.
    expect(ctx.recentClosedTrades.where((t) => !t.wasStopLoss).length, 2);
  });

  test('equity curve and exposure derive from records and cash', () {
    final state = _stateWith(
      [
        _row(date: '2026-06-01', totalAssets: 10000),
        _row(date: '2026-06-02', totalAssets: 10500),
      ],
      totalAssets: 10500,
      cashBalance: 6000,
    );

    final ctx = buildProtectionContext(
      state: state,
      submitHistory: const [],
      asOf: DateTime(2026, 6, 10),
      proposedOrderNotional: 1250,
    );

    expect(ctx.equityCurve.length, 2);
    expect(ctx.equityCurve.last.totalAssets, 10500);
    // 노출 = 총자산 − 현금.
    expect(ctx.currentExposure, 4500);
    expect(ctx.totalAssets, 10500);
    expect(ctx.proposedOrderNotional, 1250);
  });

  test('submit history maps to successful attempts (no false stagnation)', () {
    final state = _stateWith(
      [_row(date: '2026-06-01', totalAssets: 10000)],
      totalAssets: 10000,
      cashBalance: 10000,
    );
    final ctx = buildProtectionContext(
      state: state,
      submitHistory: [
        KisMockSubmitHistoryEntry(
          orderNo: 'A1',
          sourceDate: '2026-06-01',
          summary: 'buy',
          trId: 'TR',
          environment: 'mock',
          createdAt: DateTime(2026, 6, 1, 9),
        ),
      ],
      asOf: DateTime(2026, 6, 10),
    );

    expect(ctx.recentSubmitAttempts.length, 1);
    expect(ctx.recentSubmitAttempts.single.succeeded, isTrue);
  });
}
