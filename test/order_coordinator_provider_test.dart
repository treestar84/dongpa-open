// 세 전략이 올바른 CoordinatorLine을 만드는지, 한 전략의
// provider가 throw해도 나머지는 계산되는지, 계좌 스냅샷 없음/손상 시 null
// cash가 전달되는지, 게이팅 헬퍼가 fail-open으로 동작하는지를 검증한다.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/bondief_provider.dart';
import 'package:trade_bot/providers/gold_gld_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_config.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/order_coordinator_provider.dart';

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

DongpaState _dongpaStateWithOrders(List<DongpaOrderLine> orderLines) =>
    DongpaState(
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
        asOfDate: '2026-07-24',
        previousTradingDate: '2026-07-23',
        season: 1,
        tradingDay: 1,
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

BreakoutState _breakoutStateWithOrders(List<BreakoutOrderLine> orderLines) =>
    BreakoutState(
      rows: const [],
      orderLines: orderLines,
      holdingQty: 0,
      unitCount: 0,
      avgEntryPrice: 0,
      stopPrice: 0,
      cashBalance: 10000,
      evaluationAmount: 0,
      totalAssets: 10000,
      totalRealizedPnl: 0,
      tradeCount: 0,
      stopLossCount: 0,
    );

BondSgovState _bondSgovStateWithOrders(List<BondSgovOrderLine> orderLines) =>
    BondSgovState(
      holdingQty: 0,
      avgCost: 0,
      evaluationAmount: 0,
      totalDividends: 0,
      orderLines: orderLines,
    );

AccountSnapshot _snapshot(
  double cashUsd, {
  List<String> errors = const [],
  bool cashVerified = true,
  Duration age = Duration.zero,
  Set<AccountQueryPart>? parts,
}) => AccountSnapshot(
  environment: 'mock',
  fetchedAt: DateTime(2026, 7, 24).subtract(age),
  verifiedParts: parts,
  balance: AccountBalance(
    cashUsd: cashUsd,
    cashUsdVerified: cashVerified,
    totalEvalUsd: 0,
    unrealizedPnlUsd: 0,
    positions: const [],
  ),
  pendingOrders: const [],
  filledOrders: const [],
  errors: errors,
);

void main() {
  test('실전 매수는 조정 전 원본이 한 건이고 조건이 같을 때만 검토한다', () {
    DongpaOrderLine buy({
      double price = 20,
      int qty = 5,
      String type = 'BUY_LOC',
    }) => DongpaOrderLine(
      orderType: type,
      price: price,
      qty: qty,
      sourceDate: '2026-07-20',
    );
    final input = dongpaLinesToCoordinator([buy()]).single;
    final result = coordinateOrderLines(lines: [input], availableCashUsd: 70);
    expect(result.cashAdjustments.single.adjustedQty, 3);
    expect(liveBuyCoordinationIssue(result, buy()), isNull);
    for (final changed in [
      buy(price: 20.01),
      buy(qty: 3),
      buy(type: 'BUY_MOC'),
    ]) {
      expect(liveBuyCoordinationIssue(result, changed), isNotNull);
    }
    for (final inputs in [
      <CoordinatorLine>[],
      [input, input],
    ]) {
      final missing = coordinateOrderLines(
        lines: inputs,
        availableCashUsd: 300,
      );
      expect(liveBuyCoordinationIssue(missing, buy()), isNotNull);
      expect(liveBuyCoordinationIssue(missing, buy(type: 'SELL_LOC')), isNull);
    }
  });

  group('bigloopCoordinationProvider — 어댑터', () {
    test('세 loop의 주문 라인을 CoordinatorLine으로 변환해 합산한다', () async {
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(() => DateTime(2026, 7, 24)),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithOrders(const [
              DongpaOrderLine(
                orderType: 'BUY_LOC',
                price: 20,
                qty: 5,
                sourceDate: '2026-07-20',
              ),
            ]),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithOrders(const [
              BreakoutOrderLine(
                orderType: 'MOC 매도',
                price: 21,
                qty: 3,
                reason: '채널 이탈',
                sourceDate: '2026-07-20',
              ),
            ]),
          ),
          bondSgovConfigProvider.overrideWith(
            (ref) async => const BondSgovConfig(symbol: 'SGOV'),
          ),
          bondSgovStateProvider.overrideWith(
            (ref) async => _bondSgovStateWithOrders(const [
              BondSgovOrderLine(
                orderType: 'LOC 매수',
                price: 100,
                qty: 10,
                reason: '리밸런싱',
                sourceDate: '2026-07-20',
              ),
            ]),
          ),
          accountSnapshotProvider.overrideWith((ref) async => _snapshot(5000)),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(bigloopCoordinationProvider.future);

      expect(result, isNotNull);
      // dongpa(SOXL 매수)·bond_sgov(SGOV 매수)는 서로 다른 심볼이라 충돌하지
      // 않고, breakout(SOXL 매도)와 dongpa(SOXL 매수)만 자전거래 충돌한다.
      final soxlSuppressed = result!.suppressedLines.where(
        (s) => s.line.symbol == 'SOXL',
      );
      expect(soxlSuppressed, isNotEmpty);
      expect(
        soxlSuppressed.first.line.strategyIds,
        contains(dongpaSoxlStrategyId),
      );
      final sgovLines = result.submitLines.where((l) => l.symbol == 'SGOV');
      expect(sgovLines, isNotEmpty);
    });

    test('한 loop provider가 throw해도 나머지 loop는 계산된다', () async {
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(() => DateTime(2026, 7, 24)),
          dongpaStateProvider.overrideWith(
            (ref) async => throw StateError('dongpa 계산 실패'),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithOrders(const [
              BreakoutOrderLine(
                orderType: 'MOC 매수',
                price: 21,
                qty: 3,
                reason: '채널 돌파',
                sourceDate: '2026-07-20',
              ),
            ]),
          ),
          bondSgovConfigProvider.overrideWith(
            (ref) async => const BondSgovConfig(symbol: 'SGOV'),
          ),
          bondSgovStateProvider.overrideWith(
            (ref) async => _bondSgovStateWithOrders(const []),
          ),
          accountSnapshotProvider.overrideWith((ref) async => _snapshot(5000)),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(bigloopCoordinationProvider.future);

      expect(result, isNotNull);
      expect(result!.submitLines, hasLength(1));
      expect(result.submitLines.first.strategyIds, [breakoutSoxlStrategyId]);
      expect(result.unavailableStrategies, contains(dongpaSoxlStrategyId));
      expect(
        result.unavailableStrategies,
        isNot(contains(breakoutSoxlStrategyId)),
      );
      expect(result.inputs.single.strategyId, breakoutSoxlStrategyId);
    });

    test('계좌 스냅샷이 null이면 예수금 경합 판정을 보류한다(null cash)', () async {
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(() => DateTime(2026, 7, 24)),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithOrders(const [
              DongpaOrderLine(
                orderType: 'BUY_LOC',
                price: 20,
                qty: 100000,
                sourceDate: '2026-07-20',
              ),
            ]),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithOrders(const []),
          ),
          bondSgovConfigProvider.overrideWith(
            (ref) async => const BondSgovConfig(symbol: 'SGOV'),
          ),
          bondSgovStateProvider.overrideWith(
            (ref) async => _bondSgovStateWithOrders(const []),
          ),
          accountSnapshotProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(bigloopCoordinationProvider.future);

      expect(result, isNotNull);
      expect(result!.cashJudgmentDeferred, isTrue);
      expect(result.cashAdjustments, isEmpty);
      // 판정 보류 시 매수 라인은 축소되지 않고 그대로 제출된다.
      expect(result.submitLines.single.qty, 100000);
    });

    test('계좌 스냅샷에 errors가 있으면(손상) null cash로 처리한다', () async {
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(() => DateTime(2026, 7, 24)),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithOrders(const [
              DongpaOrderLine(
                orderType: 'BUY_LOC',
                price: 20,
                qty: 5,
                sourceDate: '2026-07-20',
              ),
            ]),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithOrders(const []),
          ),
          bondSgovConfigProvider.overrideWith(
            (ref) async => const BondSgovConfig(symbol: 'SGOV'),
          ),
          bondSgovStateProvider.overrideWith(
            (ref) async => _bondSgovStateWithOrders(const []),
          ),
          accountSnapshotProvider.overrideWith(
            (ref) async => _snapshot(0, errors: const ['조회 실패']),
          ),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(bigloopCoordinationProvider.future);

      expect(result!.cashJudgmentDeferred, isTrue);
    });
  });

  group('예수금 보류 이유와 정상 0 구분', () {
    Future<CoordinationResult> check(
      Future<AccountSnapshot?> Function() snapshot,
    ) async {
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(() => DateTime(2026, 7, 24)),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithOrders(const [
              DongpaOrderLine(
                orderType: 'BUY_LOC',
                price: 20,
                qty: 5,
                sourceDate: '2026-07-20',
              ),
            ]),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithOrders(const []),
          ),
          bondSgovConfigProvider.overrideWith(
            (ref) async => const BondSgovConfig(symbol: 'SGOV'),
          ),
          bondSgovStateProvider.overrideWith(
            (ref) async => _bondSgovStateWithOrders(const []),
          ),
          dongpaTqqqStateProvider.overrideWith(
            (ref) async => _dongpaStateWithOrders(const []),
          ),
          bondIefStateProvider.overrideWith(
            (ref) async => throw StateError('fixture: unused IEF'),
          ),
          goldGldStateProvider.overrideWith(
            (ref) async => throw StateError('fixture: unused GLD'),
          ),
          accountSnapshotProvider.overrideWith((ref) => snapshot()),
        ],
      );
      try {
        final result = await container.read(bigloopCoordinationProvider.future);
        return result!;
      } finally {
        container.dispose();
      }
    }

    test('미연결·조회 일부 실패·USD 미확인을 각각 안내한다', () async {
      for (final sample in [
        (null, CashDeferralReason.accountUnavailable, '계좌의 조회 결과가 없습니다'),
        (
          _snapshot(5000, errors: ['미체결 조회 실패']),
          CashDeferralReason.snapshotIncomplete,
          '잔고·미체결·체결내역',
        ),
        (
          _snapshot(0, cashVerified: false),
          CashDeferralReason.usdCashUnverified,
          '통화별 USD 예수금이 미확인',
        ),
      ]) {
        final result = await check(() async => sample.$1);
        expect(result.cashJudgmentDeferred, isTrue);
        expect(result.cashDeferralReason, sample.$2);
        expect(result.cashDeferralMessage, contains(sample.$3));
        expect(result.cashDeferralMessage, isNot(contains('환율 조회 손상')));
        expect(
          result.submitLines.single.qty,
          5,
        ); // candidates only, no change to financial rules
      }
    });
    test('만료·미래 시각과 일부만 조회한 결과에는 축소 수량을 제시하지 않는다', () async {
      for (final age in [
        const Duration(minutes: 2),
        const Duration(seconds: -1),
      ]) {
        final result = await check(() async => _snapshot(10, age: age));
        expect(result.cashDeferralReason, CashDeferralReason.snapshotExpired);
        expect(result.cashAdjustments, isEmpty);
      }
      final partial = await check(
        () async => _snapshot(10, parts: {AccountQueryPart.balance}),
      );
      expect(partial.cashDeferralReason, CashDeferralReason.snapshotIncomplete);
    });

    test('정상 0달러는 손상/미확인이 아니라 예수금 부족으로 판정한다', () async {
      final result = await check(() async => _snapshot(0));
      expect(result.cashJudgmentDeferred, isFalse);
      expect(result.cashDeferralReason, isNull);
      expect(result.submitLines, isEmpty);
      expect(result.cashAdjustments.single.adjustedQty, 0);
    });
    test('통신·인증·파싱 오류는 원시 응답 없이 이유를 안내한다', () async {
      for (final sample in [
        (const NetworkError('private response'), CashDeferralReason.network),
        (
          const KisAuthError('private response'),
          CashDeferralReason.authentication,
        ),
        (
          const KiwoomAuthError('private response'),
          CashDeferralReason.authentication,
        ),
        (const ParseError('private response'), CashDeferralReason.invalidCash),
      ]) {
        final result = await check(() async => throw sample.$1);
        expect(result.cashJudgmentDeferred, isTrue);
        expect(result.cashDeferralReason, sample.$2);
        expect(result.cashDeferralMessage, isNot(contains('private response')));
      }
    });
  });

  group('evaluateCoordinationGate — 게이팅 fail-open', () {
    test('coordination이 null이면 항상 허용한다(fail-open)', () {
      final gate = evaluateCoordinationGate(
        isBuy: true,
        requestedQty: 10,
        coordination: null,
        strategyId: dongpaSoxlStrategyId,
        sourceRef: '2026-07-20',
      );
      expect(gate.blocked, isFalse);
      expect(gate.adjustedQty, isNull);
    });

    test('같은 날 매도 수량을 건드리지 않고 병합된 전략과 날짜를 쌍으로 대조한다', () {
      final result = coordinateOrderLines(
        lines: [
          for (final id in ['A', 'B'])
            CoordinatorLine(
              strategyId: id,
              symbol: 'SOXL',
              side: CoordinatorSide.buy,
              price: 20,
              qty: 10,
              method: 'LOC',
              sourceRef: 'day-$id',
            ),
          const CoordinatorLine(
            strategyId: 'A',
            symbol: 'SOXL',
            side: CoordinatorSide.sell,
            price: 22,
            qty: 10,
            method: 'LOC',
            sourceRef: 'day-A',
          ),
        ],
        availableCashUsd: 20,
      );
      CoordinationGate gate(String day, {bool isBuy = true}) =>
          evaluateCoordinationGate(
            coordination: result,
            strategyId: 'A',
            sourceRef: day,
            isBuy: isBuy,
            requestedQty: 10,
          );
      expect(gate('day-A').blocked, isTrue);
      expect(gate('day-A', isBuy: false).blocked, isFalse);
      expect(gate('day-B').blocked, isFalse);
    });

    test('조정 수량은 정확히 일치하는 매수만 축소한다', () {
      const line = CoordinatorLine(
        strategyId: 'A',
        symbol: 'SOXL',
        side: CoordinatorSide.buy,
        price: 20,
        qty: 10,
        method: 'LOC',
        sourceRef: 'day-A',
      );
      CoordinationGate gate({
        bool isBuy = true,
        int qty = 10,
        bool duplicate = false,
      }) => evaluateCoordinationGate(
        coordination: coordinateOrderLines(
          lines: [line, if (duplicate) line],
          availableCashUsd: 80,
        ),
        strategyId: 'A',
        sourceRef: 'day-A',
        isBuy: isBuy,
        requestedQty: qty,
      );
      expect(gate().adjustedQty, 4);
      expect(gate(isBuy: false).adjustedQty, isNull);
      expect(gate(qty: 2).blocked, isTrue);
      expect(gate(duplicate: true).blocked, isTrue);
    });

    test('억제 대상으로 식별되면 차단하고 사유를 반환한다', () {
      const result = CoordinationResult(
        submitLines: [],
        suppressedLines: [
          SuppressedLine(
            line: MergedLine(
              symbol: 'SOXL',
              side: CoordinatorSide.buy,
              price: 20,
              qty: 5,
              method: 'LOC',
              sourceRefs: ['2026-07-20'],
              strategyIds: ['dongpa_soxl'],
            ),
            reason: '자전거래 방지 — 테스트',
          ),
        ],
        cashAdjustments: [],
        cashJudgmentDeferred: false,
        rationale: [],
      );

      final gate = evaluateCoordinationGate(
        isBuy: true,
        requestedQty: 10,
        coordination: result,
        strategyId: dongpaSoxlStrategyId,
        sourceRef: '2026-07-20',
      );
      expect(gate.blocked, isTrue);
      expect(gate.blockReason, '자전거래 방지 — 테스트');
    });

    test('예수금 축소 조정이 있으면 조정된 수량을 반환한다(차단 아님)', () {
      const result = CoordinationResult(
        submitLines: [],
        suppressedLines: [],
        cashAdjustments: [
          CashAdjustment(
            originalQty: 10,
            adjustedQty: 4,
            strategyId: 'dongpa_soxl',
            sourceRef: '2026-07-20',
          ),
        ],
        cashJudgmentDeferred: false,
        rationale: [],
      );

      final gate = evaluateCoordinationGate(
        isBuy: true,
        requestedQty: 10,
        coordination: result,
        strategyId: dongpaSoxlStrategyId,
        sourceRef: '2026-07-20',
      );
      expect(gate.blocked, isFalse);
      expect(gate.adjustedQty, 4);
    });

    test('축소 조정 수량이 0이면 차단한다', () {
      const result = CoordinationResult(
        submitLines: [],
        suppressedLines: [],
        cashAdjustments: [
          CashAdjustment(
            originalQty: 10,
            adjustedQty: 0,
            strategyId: 'dongpa_soxl',
            sourceRef: '2026-07-20',
          ),
        ],
        cashJudgmentDeferred: false,
        rationale: [],
      );

      final gate = evaluateCoordinationGate(
        isBuy: true,
        requestedQty: 10,
        coordination: result,
        strategyId: dongpaSoxlStrategyId,
        sourceRef: '2026-07-20',
      );
      expect(gate.blocked, isTrue);
    });

    test('매칭되는 sourceRef/strategyId가 없으면 fail-open으로 허용한다', () {
      const result = CoordinationResult(
        submitLines: [],
        suppressedLines: [
          SuppressedLine(
            line: MergedLine(
              symbol: 'SOXL',
              side: CoordinatorSide.buy,
              price: 20,
              qty: 5,
              method: 'LOC',
              sourceRefs: ['2026-07-19'],
              strategyIds: ['dongpa_soxl'],
            ),
            reason: '다른 날짜',
          ),
        ],
        cashAdjustments: [],
        cashJudgmentDeferred: false,
        rationale: [],
      );

      final gate = evaluateCoordinationGate(
        isBuy: true,
        requestedQty: 10,
        coordination: result,
        strategyId: dongpaSoxlStrategyId,
        sourceRef: '2026-07-20',
      );
      expect(gate.blocked, isFalse);
    });
  });
}
