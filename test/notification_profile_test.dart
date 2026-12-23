import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/notifications/notification_profile.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

DongpaState _state({int holdingQty = 10, double totalAssets = 10010}) {
  const mobileSummary = DongpaMobileSummary(
    season: 1,
    buyCount: 1,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 10,
    unrealizedBuyPnlRate: 2,
    unrealizedCapitalPnlRate: 0.1,
  );
  return DongpaState(
    records: const [],
    prices: const [],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: holdingQty,
    cashBalance: 9580,
    totalAssets: totalAssets,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0.1,
      openPositionCount: 1,
      pendingPositionCount: 1,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 420,
    ),
    mobileSummary: mobileSummary,
    mobileView: DongpaMobileView(
      asOfDate: '2026-05-15',
      previousTradingDate: '2026-05-14',
      season: 1,
      tradingDay: 1,
      holdingQty: holdingQty,
      orderCards: const [],
      pendingPositions: const [],
      yesterdayFills: const [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 10,
        totalAssets: totalAssets,
        assetPnlRate: 0.1,
      ),
    ),
    orderLines: const [
      DongpaOrderLine(
        orderType: 'SELL_LOC',
        price: 45,
        qty: 10,
        sourceDate: '2026-05-15',
        reservationDate: '2026-06-14',
        stopLossDate: '2026-06-15',
      ),
    ],
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

AccountSnapshot _snapshot({
  String soxlQty = '10',
  double totalEvalUsd = 430,
  double cashUsd = 9580,
  List<PendingOrder> pendingOrders = const [
    PendingOrder(
      orderNo: 'P1',
      symbol: 'SOXL',
      exchange: 'NASD',
      side: 'sell',
      qty: '10',
      remainingQty: '10',
      price: 45,
      orderTime: '090000',
    ),
  ],
}) {
  return AccountSnapshot(
    environment: 'mock',
    fetchedAt: DateTime(2026, 5, 18),
    balance: AccountBalance(
      cashUsd: cashUsd,
      totalEvalUsd: totalEvalUsd,
      unrealizedPnlUsd: 10,
      positions: [
        Position(
          symbol: 'SOXL',
          exchange: 'NASD',
          qty: soxlQty,
          avgPrice: 42,
          evalUsd: totalEvalUsd,
          pnlUsd: 10,
        ),
      ],
    ),
    pendingOrders: pendingOrders,
    filledOrders: const [],
  );
}

void main() {
  test(
    'simulated holdings and unsent plans never create an account mismatch reminder',
    () {
      expect(
        profileFromDongpaState(
          _state(holdingQty: 38),
          accountSnapshot: _snapshot(soxlQty: '0', pendingOrders: []),
        ).accountReconciliationActive,
        isFalse,
      );
    },
  );
  test(
    'account-aware notification profile suppresses matched reconciliation',
    () {
      final profile = profileFromDongpaState(
        _state(),
        accountSnapshot: _snapshot(),
      );

      expect(profile.dailyOrderActive, isTrue);
      expect(profile.brokerChecklistActive, isTrue);
      expect(profile.accountReconciliationActive, isFalse);
    },
  );

  test('notification profile only enables a confirmed operating mismatch', () {
    final profile = profileFromDongpaState(
      _state(),
      accountSnapshot: _snapshot(soxlQty: '9'),
      reconciliation: const DongpaAccountReconciliation(
        localHoldingQty: 10,
        accountHoldingQty: 9,
        holdingQtyDiff: -1,
        localOrderCount: 0,
        accountPendingOrderCount: 0,
        matchedOrderCount: 0,
        pendingOrderDiff: 0,
        assetDiff: 0,
        assetsCompared: false,
      ),
    );

    expect(profile.accountReconciliationActive, isTrue);
  });
}
