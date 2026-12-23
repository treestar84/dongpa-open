// 운용 탭 Zone 1 "오늘의 스냅샷" 위젯 테스트(2026-07-26 고도화). 손익 표시(계좌
// 스냅샷 우선/전략합산 폴백/확인불가), "오늘 할 일" 칩 카운트, 칩 탭 콜백을
// 검증한다. 레짐·Drawdown 배지는 기존 위젯 재사용이라 각자의 테스트에서 이미
// 검증됐으므로 여기서는 렌더 여부만 가볍게 확인한다.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/presentation/operations/today_snapshot_card.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/order_coordinator_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _FakeHaltSwitch extends HaltSwitch {
  _FakeHaltSwitch({this.tripped = false, this.reasonText});

  bool tripped;
  String? reasonText;

  @override
  Future<bool> isTripped() async => tripped;

  @override
  Future<String?> reason() async => reasonText;

  @override
  Future<void> trip(String reason) async {
    if (tripped) return;
    tripped = true;
    reasonText = reason;
  }

  @override
  Future<void> clear() async {
    tripped = false;
    reasonText = null;
  }
}

const _mobileSummary = DongpaMobileSummary(
  season: 1,
  buyCount: 0,
  stopLossCount: 0,
  seasonRealizedPnl: 0,
  seasonRealizedBuyPnlRate: 0,
  seasonRealizedCapitalPnlRate: 0,
  unrealizedPnl: 0,
  unrealizedBuyPnlRate: 0,
  unrealizedCapitalPnlRate: 0,
);

DongpaState _fakeDongpaState({List<DongpaOrderLine> orderLines = const []}) {
  return DongpaState(
    records: const [],
    prices: const [],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 0,
    cashBalance: 10000,
    totalAssets: 10000,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0,
      openPositionCount: 0,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 0,
      totalBuyAmount: 0,
    ),
    mobileSummary: _mobileSummary,
    mobileView: const DongpaMobileView(
      asOfDate: '',
      previousTradingDate: '',
      season: 1,
      tradingDay: 0,
      holdingQty: 0,
      orderCards: [],
      pendingPositions: [],
      yesterdayFills: [],
      seasonSummary: _mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 0,
        unrealizedPnl: 0,
        totalAssets: 10000,
        assetPnlRate: 0,
      ),
    ),
    orderLines: orderLines,
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

BreakoutState _fakeBreakoutState({
  List<BreakoutOrderLine> orderLines = const [],
}) {
  return BreakoutState(
    rows: const [],
    orderLines: orderLines,
    holdingQty: 0,
    unitCount: 0,
    avgEntryPrice: 0,
    stopPrice: 0,
    cashBalance: 13000,
    evaluationAmount: 0,
    totalAssets: 13000,
    totalRealizedPnl: 0,
    tradeCount: 0,
    stopLossCount: 0,
  );
}

BondSgovState _fakeBondSgovState({
  List<BondSgovOrderLine> orderLines = const [],
  bool pendingDividendReminder = false,
}) {
  return BondSgovState(
    holdingQty: 20,
    avgCost: 100.5,
    evaluationAmount: 2010.0,
    totalDividends: 12.34,
    orderLines: orderLines,
    pendingDividendReminder: pendingDividendReminder,
  );
}

RegimeConfirmation _fakeRegimeConfirmation({bool confirmed = true}) {
  return RegimeConfirmation(
    rawLevel: RegimeLevel.neutral,
    resolvedLevel: RegimeLevel.neutral,
    isConfirmed: confirmed,
    confirmDays: 3,
    progressDays: confirmed ? 3 : 1,
  );
}

Future<void> _pumpCard(
  WidgetTester tester, {
  required List<Override> overrides,
  VoidCallback? onTapPending,
  VoidCallback? onTapOrders,
  VoidCallback? onTapSuppressed,
  VoidCallback? onTapDividend,
  VoidCallback? onOpenSettings,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TodaySnapshotCard(
              onTapPending: onTapPending,
              onTapOrders: onTapOrders,
              onTapSuppressed: onTapSuppressed,
              onTapDividend: onTapDividend,
              onOpenSettings: onOpenSettings,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<Override> _baseOverrides({
  double? totalCapital = 10000,
  AccountSnapshot? account,
  AllocationPlan? proposedPlan,
  List<DongpaOrderLine> dongpaOrderLines = const [],
  List<BreakoutOrderLine> breakoutOrderLines = const [],
  List<BondSgovOrderLine> bondSgovOrderLines = const [],
  bool pendingDividendReminder = false,
  CoordinationResult? coordination,
  bool strategyStatesUnavailable = false,
  HaltSwitch? haltSwitch,
}) {
  return [
    orderClockProvider.overrideWithValue(() => DateTime(2026, 7, 26)),
    bigLoopTotalCapitalProvider.overrideWith((ref) async => totalCapital),
    accountSnapshotProvider.overrideWith((ref) async => account),
    haltSwitchProvider.overrideWithValue(haltSwitch ?? _FakeHaltSwitch()),
    // 큰루프가 꺼져 있으면 "승인" 칩은 항상 0이어야 한다(별도 테스트로
    // 검증) — 여기서는 기본을 활성으로 둬 proposedPlan 파라미터가 그대로
    // pendingApprovalCount에 반영되게 한다.
    bigloopEnabledProvider.overrideWith((ref) async => true),
    bigloopProposedPlanProvider.overrideWith((ref) async => proposedPlan),
    dongpaStateProvider.overrideWith((ref) async {
      if (strategyStatesUnavailable) throw StateError('가격 데이터 없음');
      return _fakeDongpaState(orderLines: dongpaOrderLines);
    }),
    breakoutStateProvider.overrideWith((ref) async {
      if (strategyStatesUnavailable) throw StateError('가격 데이터 없음');
      return _fakeBreakoutState(orderLines: breakoutOrderLines);
    }),
    bondSgovStateProvider.overrideWith((ref) async {
      if (strategyStatesUnavailable) throw StateError('가격 데이터 없음');
      return _fakeBondSgovState(
        orderLines: bondSgovOrderLines,
        pendingDividendReminder: pendingDividendReminder,
      );
    }),
    bigloopCoordinationProvider.overrideWith((ref) async => coordination),
    regimeConfirmationProvider.overrideWith(
      (ref) async => _fakeRegimeConfirmation(),
    ),
    bigloopDrawdownStateProvider.overrideWith(
      (ref) async => DrawdownGateState.initial(10000),
    ),
  ];
}

AccountSnapshot _snapshotWithPnl(double pnl, {double? pnlPct}) {
  return AccountSnapshot(
    environment: 'mock',
    fetchedAt: DateTime(2026, 7, 26),
    balance: AccountBalance(
      cashUsd: 10000,
      totalEvalUsd: 0,
      unrealizedPnlUsd: pnl,
      unrealizedPnlPct: pnlPct,
      positions: const [],
    ),
    pendingOrders: const [],
    filledOrders: const [],
  );
}

AllocationPlan _fakePlan() => AllocationPlan(
  planId: 'p1',
  asOf: DateTime(2026, 7, 26),
  dialValue: 30,
  sigmaTarget: 0.06,
  drawdownFactor: 1.0,
  totalCapital: 10000,
  allocations: const [],
  rationale: const [],
  verdict: AllocationVerdict.proposed,
  inputsHash: 'hash-p1',
);

void main() {
  testWidgets('계좌 스냅샷 이익이면 핑크색으로 +부호와 함께 표시된다', (tester) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(account: _snapshotWithPnl(250, pnlPct: 2.5)),
    );

    expect(find.textContaining('+\$250'), findsOneWidget);
    expect(find.textContaining('+2.5%'), findsOneWidget);
  });

  testWidgets('계좌 스냅샷 손실이면 부호 없이(음수) 표시된다', (tester) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(account: _snapshotWithPnl(-120, pnlPct: -1.2)),
    );

    expect(find.textContaining('\$-120'), findsOneWidget);
    expect(find.textContaining('-1.2%'), findsOneWidget);
  });

  testWidgets('손익 소스가 전혀 없으면 0으로 위장하지 않고 "확인 불가"로 표시한다', (tester) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(account: null, strategyStatesUnavailable: true),
    );

    expect(find.text('평가손익 확인 불가'), findsOneWidget);
  });

  testWidgets('오늘 할 일 칩이 각 provider 값과 일치한다', (tester) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(
        proposedPlan: _fakePlan(),
        dongpaOrderLines: const [
          DongpaOrderLine(
            orderType: 'buy',
            price: 10,
            qty: 1,
            sourceDate: '2026-07-25',
          ),
        ],
        pendingDividendReminder: true,
        coordination: const CoordinationResult(
          submitLines: [],
          suppressedLines: [
            SuppressedLine(
              line: MergedLine(
                symbol: 'SOXL',
                side: CoordinatorSide.buy,
                price: 10,
                qty: 1,
                method: 'single',
                sourceRefs: ['dongpa_soxl'],
                strategyIds: ['dongpa_soxl'],
              ),
              reason: '당일 반대방향 억제',
            ),
          ],
          cashAdjustments: [],
          cashJudgmentDeferred: false,
          rationale: [],
        ),
      ),
    );

    expect(find.text('승인 1'), findsOneWidget);
    expect(find.text('주문예정 1'), findsOneWidget);
    expect(find.text('억제 1'), findsOneWidget);
    expect(find.text('배당 1'), findsOneWidget);
  });

  testWidgets('큰루프가 비활성이면 플랜이 있어도 "승인" 칩은 0이다(죽은 링크 방지)', (tester) async {
    await _pumpCard(
      tester,
      overrides: [
        ..._baseOverrides(proposedPlan: _fakePlan()),
        bigloopEnabledProvider.overrideWith((ref) async => false),
      ],
    );

    expect(find.text('승인 0'), findsOneWidget);
    expect(find.text('승인 1'), findsNothing);
  });

  testWidgets('불완전한 계좌는 실제 평가손익 확인 불가로 표시한다', (tester) async {
    final degradedAccount = AccountSnapshot(
      environment: 'mock',
      fetchedAt: DateTime(2026, 7, 26),
      balance: const AccountBalance(
        cashUsd: 0,
        totalEvalUsd: 0,
        unrealizedPnlUsd: 0, // 조회 실패 시 채워지는 가짜 0 (실제 kis_provider.dart 관례)
        positions: [],
      ),
      pendingOrders: const [],
      filledOrders: const [],
      errors: const ['잔고 조회 실패: timeout'],
    );

    await _pumpCard(
      tester,
      overrides: _baseOverrides(account: degradedAccount),
    );

    expect(find.text('평가손익 확인 불가'), findsOneWidget);
    expect(find.textContaining('+\$0'), findsNothing);
  });

  testWidgets('건수가 0인 칩은 탭해도 콜백이 호출되지 않는다', (tester) async {
    var tapped = false;
    await _pumpCard(
      tester,
      overrides: _baseOverrides(),
      onTapPending: () => tapped = true,
    );

    await tester.tap(find.text('승인 0'));
    await tester.pumpAndSettle();

    expect(tapped, isFalse);
  });

  testWidgets('건수가 있는 칩을 탭하면 콜백이 호출된다', (tester) async {
    var tapped = false;
    await _pumpCard(
      tester,
      overrides: _baseOverrides(proposedPlan: _fakePlan()),
      onTapPending: () => tapped = true,
    );

    await tester.tap(find.text('승인 1'));
    await tester.pumpAndSettle();

    expect(tapped, isTrue);
  });

  testWidgets('레짐·Drawdown 배지가 렌더된다', (tester) async {
    await _pumpCard(tester, overrides: _baseOverrides());

    expect(
      find.byKey(const ValueKey('bigloop-drawdown-badge')),
      findsOneWidget,
    );
    expect(find.text('중립'), findsOneWidget);
  });

  group('긴급 정지(HALT)', () {
    testWidgets('트립 안 됐으면 "긴급 정지" 버튼만 보이고 배너는 없다', (tester) async {
      await _pumpCard(tester, overrides: _baseOverrides());

      expect(
        find.byKey(const ValueKey('today-snapshot-halt-trip')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('today-snapshot-halt-banner')),
        findsNothing,
      );
    });

    testWidgets('긴급 정지 버튼 탭 → 취소하면 트립되지 않는다', (tester) async {
      final halt = _FakeHaltSwitch();
      await _pumpCard(tester, overrides: _baseOverrides(haltSwitch: halt));

      await tester.tap(find.byKey(const ValueKey('today-snapshot-halt-trip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();

      expect(halt.tripped, isFalse);
      expect(
        find.byKey(const ValueKey('today-snapshot-halt-trip')),
        findsOneWidget,
      );
    });

    testWidgets('긴급 정지 버튼 탭 → 확인하면 트립되고 배너로 바뀐다', (tester) async {
      final halt = _FakeHaltSwitch();
      await _pumpCard(tester, overrides: _baseOverrides(haltSwitch: halt));

      await tester.tap(find.byKey(const ValueKey('today-snapshot-halt-trip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('정지'));
      await tester.pumpAndSettle();

      expect(halt.tripped, isTrue);
      expect(halt.reasonText, contains('운용 탭'));
      expect(
        find.byKey(const ValueKey('today-snapshot-halt-trip')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('today-snapshot-halt-banner')),
        findsOneWidget,
      );
    });

    testWidgets('이미 트립된 상태면 배너·사유·"설정에서 해제" 버튼이 보이고 해제 버튼은 없다', (tester) async {
      var openedSettings = false;
      await _pumpCard(
        tester,
        overrides: _baseOverrides(
          haltSwitch: _FakeHaltSwitch(tripped: true, reasonText: '재시작 대사 이상'),
        ),
        onOpenSettings: () => openedSettings = true,
      );

      expect(
        find.byKey(const ValueKey('today-snapshot-halt-banner')),
        findsOneWidget,
      );
      expect(find.textContaining('재시작 대사 이상'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('today-snapshot-halt-trip')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey('today-snapshot-halt-open-settings')),
      );
      await tester.pumpAndSettle();

      expect(openedSettings, isTrue);
    });
  });
}
