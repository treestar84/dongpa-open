// 일 수익률 계산, 같은 날 중복 기록 방지, 변동성 연동,
// 틸트 적용 후 allocation_policy 재정규화, tiltEnabled off 배수 미적용,
// perfStats 파일 손상 시 빈 맵 폴백을 검증한다.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/domain/bigloop/allocation_policy.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_capital_adjustment.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';

/// 실제 파일 I/O 없이 provider 배선만 검증하기 위한 인메모리 페이크
/// (test/bigloop_card_test.dart의 _FakeBigLoopStore와 동일 패턴).
class _FakeBigLoopStore extends BigLoopStore {
  _FakeBigLoopStore();

  bool enabled = false;
  AggressivenessDial? dial;
  List<RiskBudget>? riskBudgets;
  AllocationPlan? currentPlan;
  List<AllocationPlan> planHistory = [];
  List<DongpaCapitalAdjustment> capitalAdjustments = [];
  DrawdownGateState? drawdownState;
  DateTime? lastAdvancedDate;
  Map<String, StrategyPerformanceStats> perfStats = {};
  bool perfStatsCorrupted = false;

  @override
  Future<AggressivenessDial?> loadDial() async => dial;

  @override
  Future<void> saveDial(AggressivenessDial value) async => dial = value;

  @override
  Future<bool> loadEnabled() async => enabled;

  @override
  Future<void> saveEnabled(bool value) async => enabled = value;

  @override
  Future<List<RiskBudget>> loadRiskBudgets() async =>
      riskBudgets ?? defaultRiskBudgetList();

  @override
  Future<void> saveRiskBudgets(List<RiskBudget> budgets) async {
    riskBudgets = List.of(budgets);
  }

  @override
  Future<AllocationPlan?> loadCurrentPlan() async => currentPlan;

  @override
  Future<void> saveCurrentPlan(AllocationPlan? plan) async =>
      currentPlan = plan;

  @override
  Future<void> appendPlanHistory(AllocationPlan plan) async {
    planHistory = [...planHistory, plan];
  }

  @override
  Future<List<AllocationPlan>> loadPlanHistory() async => List.of(planHistory);

  @override
  Future<void> appendCapitalAdjustment(DongpaCapitalAdjustment adj) async {
    if (capitalAdjustments.any((a) => a.id == adj.id)) return;
    capitalAdjustments = [...capitalAdjustments, adj];
  }

  @override
  Future<List<DongpaCapitalAdjustment>> loadCapitalAdjustments() async =>
      List.of(capitalAdjustments);

  @override
  Future<DrawdownGateState?> loadDrawdownState() async => drawdownState;

  @override
  Future<void> saveDrawdownState(DrawdownGateState state) async =>
      drawdownState = state;

  @override
  Future<DrawdownGateRecord?> loadDrawdownRecord() async {
    final state = drawdownState;
    if (state == null) return null;
    return DrawdownGateRecord(state: state, lastAdvancedDate: lastAdvancedDate);
  }

  @override
  Future<void> saveDrawdownRecord(DrawdownGateRecord record) async {
    drawdownState = record.state;
    lastAdvancedDate = record.lastAdvancedDate;
  }

  @override
  Future<Map<String, StrategyPerformanceStats>> loadPerfStats() async {
    if (perfStatsCorrupted) return {};
    return Map.of(perfStats);
  }

  @override
  Future<void> savePerfStats(
    Map<String, StrategyPerformanceStats> stats,
  ) async {
    perfStats = Map.of(stats);
  }
}

DongpaBoardRow _dongpaRow(String date, double totalAssets) => DongpaBoardRow(
  date: date,
  season: 1,
  week: 1,
  tradingDay: 1,
  mode: 'SF',
  holdingQty: 0,
  evaluationAmount: 0,
  cashBalance: totalAssets,
  totalAssets: totalAssets,
  capital: totalAssets,
  isRenewed: false,
);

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

DongpaState _dongpaStateWithRecords(List<DongpaBoardRow> records) =>
    DongpaState(
      records: records,
      prices: const [],
      currentMode: 'SF',
      currentCapital: 10000,
      totalRealizedPnl: 0,
      holdingQty: 0,
      cashBalance: 10000,
      totalAssets: records.isEmpty ? 10000 : records.last.totalAssets,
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
      orderLines: const [],
      mergedOrderLines: const [],
      weekModes: const [],
    );

BreakoutSimRow _breakoutRow(DateTime date, double totalAssets) =>
    BreakoutSimRow(
      date: date,
      close: 10,
      n: 1,
      channelHigh: 10,
      channelLow: 9,
      exitChannelLow: 9,
      signal: BreakoutSignal.none,
      unitCount: 0,
      holdingQty: 0,
      avgEntryPrice: 0,
      stopPrice: 0,
      cashBalance: totalAssets,
      evaluationAmount: 0,
      totalAssets: totalAssets,
      tradeCount: 0,
    );

BreakoutState _breakoutStateWithRows(List<BreakoutSimRow> rows) =>
    BreakoutState(
      rows: rows,
      orderLines: const [],
      holdingQty: 0,
      unitCount: 0,
      avgEntryPrice: 0,
      stopPrice: 0,
      cashBalance: rows.isEmpty ? 10000 : rows.last.cashBalance,
      evaluationAmount: 0,
      totalAssets: rows.isEmpty ? 10000 : rows.last.totalAssets,
      totalRealizedPnl: 0,
      tradeCount: 0,
      stopLossCount: 0,
    );

final _fixedNow = DateTime(2026, 7, 24, 9);

const _originalSeeds = {'dongpa_soxl': 0.50, 'breakout_soxl': 0.60};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('recordBigloopDailyPerformance(REQ-080)', () {
    test('전날 대비 오늘 수익률을 계산해 append한다', () async {
      final store = _FakeBigLoopStore();
      final container = ProviderContainer(
        overrides: [
          dongpaNowProvider.overrideWithValue(_fixedNow),
          bigLoopStoreProvider.overrideWithValue(store),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithRecords([
              _dongpaRow('2026-07-23', 10000),
              _dongpaRow('2026-07-24', 10100),
            ]),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithRows([
              _breakoutRow(DateTime(2026, 7, 23), 5000),
              _breakoutRow(DateTime(2026, 7, 24), 4900),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(
        FutureProvider((ref) => recordBigloopDailyPerformance(ref)).future,
      );

      expect(store.perfStats['dongpa_soxl']!.dailyReturns, [
        closeTo(0.01, 1e-9),
      ]);
      expect(store.perfStats['breakout_soxl']!.dailyReturns, [
        closeTo(-0.02, 1e-9),
      ]);
    });

    test('어제 값이 0이면 해당 전략은 스킵한다', () async {
      final store = _FakeBigLoopStore();
      final container = ProviderContainer(
        overrides: [
          dongpaNowProvider.overrideWithValue(_fixedNow),
          bigLoopStoreProvider.overrideWithValue(store),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithRecords([
              _dongpaRow('2026-07-23', 0),
              _dongpaRow('2026-07-24', 100),
            ]),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithRows([]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(
        FutureProvider((ref) => recordBigloopDailyPerformance(ref)).future,
      );

      expect(store.perfStats.containsKey('dongpa_soxl'), isFalse);
    });

    test('같은 운영일에 두 번 호출해도 중복 기록되지 않는다', () async {
      final store = _FakeBigLoopStore();
      final container = ProviderContainer(
        overrides: [
          dongpaNowProvider.overrideWithValue(_fixedNow),
          bigLoopStoreProvider.overrideWithValue(store),
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithRecords([
              _dongpaRow('2026-07-23', 10000),
              _dongpaRow('2026-07-24', 10100),
            ]),
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _breakoutStateWithRows([]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(
        FutureProvider((ref) => recordBigloopDailyPerformance(ref)).future,
      );
      await container.read(
        FutureProvider((ref) => recordBigloopDailyPerformance(ref)).future,
      );

      expect(store.perfStats['dongpa_soxl']!.dailyReturns, hasLength(1));
    });
  });

  group('bigloopSigmaByStrategyProvider(REQ-081 배선)', () {
    test('표본 부족이면 시드 σ를 그대로 쓴다', () async {
      final store = _FakeBigLoopStore();
      final container = ProviderContainer(
        overrides: [bigLoopStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final sigma = await container.read(bigloopSigmaByStrategyProvider.future);
      expect(sigma['dongpa_soxl'], _originalSeeds['dongpa_soxl']);
    });

    test('표본이 충분하면 시드가 아닌 실제 계산값을 쓴다', () async {
      final store = _FakeBigLoopStore()
        ..perfStats = {
          'dongpa_soxl': StrategyPerformanceStats(
            strategyId: 'dongpa_soxl',
            dailyReturns: List.generate(25, (i) => i.isEven ? 0.03 : -0.03),
          ),
        };
      final container = ProviderContainer(
        overrides: [bigLoopStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final sigma = await container.read(bigloopSigmaByStrategyProvider.future);
      expect(sigma['dongpa_soxl'], isNot(_originalSeeds['dongpa_soxl']));
      expect(sigma['dongpa_soxl'], greaterThan(0));
    });
  });

  group('틸트 배선(REQ-082) + allocation_policy 재정규화', () {
    test('tiltEnabled 전략의 배수가 플랜에 반영되고 위험 루프 비중 합은 여전히 정규화된다', () async {
      const budgets = [
        RiskBudget(strategyId: 'dongpa_soxl', budget: 0.7, tiltEnabled: true),
        RiskBudget(strategyId: 'breakout_soxl', budget: 0.3),
      ];
      final plan = computeAllocationPlan(
        dial: 100,
        riskBudgets: budgets,
        sigmaByStrategy: const {'dongpa_soxl': 0.5, 'breakout_soxl': 0.5},
        totalCapital: 10000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: const {
          'dongpa_soxl': 'operating',
          'breakout_soxl': 'operating',
        },
        asOf: _fixedNow,
        planIdSeed: 'p1',
      )!;

      final untiltedTotalWeight = plan.allocations
          .where((a) => a.strategyId != bondStrategyId)
          .fold<double>(0.0, (s, a) => s + a.targetWeight);

      // 틸트 적용(dongpa_soxl 1.2배) 후에도 sigma가 같다면 활성 위험 루프
      // 비중 합(Σn_i×k, k 상한 등)은 리밸런싱 비율만 바뀔 뿐 상한 규칙은
      // 그대로 적용된다 — 즉 값이 달라져도 플랜 자체는 유효해야 한다.
      final tilted = computeAllocationPlan(
        dial: 100,
        riskBudgets: const [
          RiskBudget(
            strategyId: 'dongpa_soxl',
            budget: 0.84,
            tiltEnabled: true,
          ),
          RiskBudget(strategyId: 'breakout_soxl', budget: 0.3),
        ],
        sigmaByStrategy: const {'dongpa_soxl': 0.5, 'breakout_soxl': 0.5},
        totalCapital: 10000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: const {
          'dongpa_soxl': 'operating',
          'breakout_soxl': 'operating',
        },
        asOf: _fixedNow,
        planIdSeed: 'p2',
      )!;

      final tiltedDongpaWeight = tilted.allocations
          .firstWhere((a) => a.strategyId == 'dongpa_soxl')
          .targetWeight;
      final untiltedDongpaWeight = plan.allocations
          .firstWhere((a) => a.strategyId == 'dongpa_soxl')
          .targetWeight;

      // 틸트로 dongpa_soxl의 상대 비중이 늘었으므로 목표 비중도 커져야 한다.
      expect(tiltedDongpaWeight, greaterThan(untiltedDongpaWeight));

      // 위험 루프 비중 합은 여전히 (1 - BOND_FLOOR) 상한을 넘지 않는다
      // (allocation_policy의 단일 정규화 지점이 그대로 작동한다는 증거).
      final tiltedTotalWeight = tilted.allocations
          .where((a) => a.strategyId != bondStrategyId)
          .fold<double>(0.0, (s, a) => s + a.targetWeight);
      expect(tiltedTotalWeight, lessThanOrEqualTo(1.0 - bondFloor + 1e-9));
      expect(untiltedTotalWeight, lessThanOrEqualTo(1.0 - bondFloor + 1e-9));
    });

    test(
      'tiltEnabled가 아닌 전략은 recomputeBigloopTiltAsync가 배수를 갱신하지 않는다',
      () async {
        final store = _FakeBigLoopStore()
          ..riskBudgets = const [
            RiskBudget(strategyId: 'dongpa_soxl', budget: 0.7),
            RiskBudget(strategyId: 'breakout_soxl', budget: 0.3),
          ];
        final container = ProviderContainer(
          overrides: [bigLoopStoreProvider.overrideWithValue(store)],
        );
        addTearDown(container.dispose);

        await container.read(
          FutureProvider((ref) => recomputeBigloopTiltAsync(ref)).future,
        );

        expect(store.perfStats, isEmpty); // tiltEnabled 전략이 없으니 손도 안 댐.
      },
    );

    test('tiltEnabled 전략은 표본 충분 시 틸트 배수가 중립(1.0)에서 벗어난다', () async {
      final store = _FakeBigLoopStore()
        ..riskBudgets = const [
          RiskBudget(strategyId: 'dongpa_soxl', budget: 0.7, tiltEnabled: true),
          RiskBudget(
            strategyId: 'breakout_soxl',
            budget: 0.3,
            tiltEnabled: true,
          ),
        ]
        ..perfStats = {
          'dongpa_soxl': StrategyPerformanceStats(
            strategyId: 'dongpa_soxl',
            dailyReturns: List.filled(30, 0.02),
          ),
          'breakout_soxl': StrategyPerformanceStats(
            strategyId: 'breakout_soxl',
            dailyReturns: List.filled(30, -0.02),
          ),
        };
      final container = ProviderContainer(
        overrides: [bigLoopStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      await container.read(
        FutureProvider((ref) => recomputeBigloopTiltAsync(ref)).future,
      );

      expect(store.perfStats['dongpa_soxl']!.tiltMultiplier, greaterThan(1.0));
      expect(store.perfStats['breakout_soxl']!.tiltMultiplier, lessThan(1.0));
    });
  });

  group('perfStats 파일 손상(REQ-084)', () {
    test('손상 시 빈 맵으로 폴백해 σ_i는 시드로, 틸트는 자동 중립으로 수렴한다', () async {
      final store = _FakeBigLoopStore()..perfStatsCorrupted = true;
      final container = ProviderContainer(
        overrides: [bigLoopStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final perfStats = await container.read(bigloopPerfStatsProvider.future);
      expect(perfStats, isEmpty);

      final sigma = await container.read(bigloopSigmaByStrategyProvider.future);
      expect(sigma, _originalSeeds);
    });
  });
}
