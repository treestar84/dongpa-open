// 포트폴리오 헤더의 배분 제안과 승인 단계를 검증한다.
// (1) 승인 없이는 StrategyAllocation·자본 조정이 절대 바뀌지 않는다.
// (2) AI추천 → 다이얼 → 플랜 UI는 이 순서로 배치되고 원본 로직 그대로 동작한다.
// DrawdownGate 배지는 Zone 1(오늘의 스냅샷, test/today_snapshot_card_test.dart)로,
// 리스크 예산 패널은 Zone 4(operations_tab.dart, test/risk_budget_panel_test.dart)로
// 이동해 이 카드에서는 더 이상 마운트하지 않는다.
//
// 위젯 테스트(testWidgets)는 이 환경에서 실제 dart:io 파일 I/O가 완료되지
// 않는다(플러터 테스트 셸 하위 프로세스 제약) — 그래서 아래 테스트들은 전부
// BigLoopStore/StrategySettingsStore를 인메모리 페이크로 오버라이드한다
// (test/today_tab_test.dart의 _FakeStrategySettingsStore와 동일 패턴).
import 'dart:convert';
import 'dart:io';
import 'package:trade_bot/domain/bigloop/market_evidence.dart';

import 'package:dio/dio.dart';
import 'package:trade_bot/data/market/market_model_client.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/providers/market_allocation_provider.dart';
import 'package:trade_bot/presentation/operations/market_allocation_screen.dart';
import 'support/market_review_fixture.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/domain/bigloop/plan_apply.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/bigloop/advisory_scorecard.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/providers/order_coordinator_provider.dart';
import 'package:trade_bot/domain/dongpa/dongpa_capital_adjustment.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/presentation/design_system/ds_components.dart';
import 'package:trade_bot/presentation/operations/portfolio_header_card.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _TestHalt extends HaltSwitch {
  _TestHalt(this.halted);
  final bool halted;
  @override
  Future<bool> isTripped() async => halted;
}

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
  bool throwOnAppendCapitalAdjustment = false;

  _FakeStrategySettingsStore? strategyStore;
  Future<void> Function()? beforeCommit;
  @override
  Future<AllocationPlan> commitDecision({
    required AllocationPlan plan,
    required AllocationVerdict verdict,
    required DateTime now,
    required List<StrategyAllocation> expectedAllocations,
    required Future<void> Function() validateContext,
  }) async {
    await beforeCommit?.call();
    await validateContext();
    if (throwOnAppendCapitalAdjustment) throw StateError('commit failed');
    final decided = plan.copyWith(verdict: verdict, decidedAt: now);
    if (verdict == AllocationVerdict.approved) {
      await strategyStore!.saveAllocations(
        applyPlanToAllocations(decided, expectedAllocations),
      );
      currentPlan = decided;
      for (final a in decided.allocations) {
        if (dongpaFamilyStrategyIds.contains(a.strategyId) &&
            a.targetNotional > 0) {
          capitalAdjustments.add(
            DongpaCapitalAdjustment(
              id: '${plan.planId}-${a.strategyId}',
              effectiveFrom: now,
              targetCapital: a.targetNotional,
              strategyId: a.strategyId,
            ),
          );
        }
      }
    }
    planHistory = [...planHistory, decided];
    return decided;
  }

  @override
  Future<AggressivenessDial?> loadDial() async => dial;

  @override
  Future<void> saveDial(AggressivenessDial value) async {
    dial = AggressivenessDial(
      value: value.value.clamp(0, 100),
      updatedAt: value.updatedAt,
      updatedBy: 'user',
    );
  }

  @override
  Future<bool> loadEnabled() async => enabled;

  @override
  Future<void> saveEnabled(bool value) async {
    enabled = value;
  }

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
  Future<void> saveCurrentPlan(AllocationPlan? plan) async {
    currentPlan = plan;
  }

  @override
  Future<void> appendPlanHistory(AllocationPlan plan) async {
    planHistory = [...planHistory, plan];
  }

  @override
  Future<List<AllocationPlan>> loadPlanHistory() async => List.of(planHistory);

  List<DialChangeRecord> dialHistory = [];

  @override
  Future<void> appendDialHistory(DialChangeRecord record) async {
    dialHistory = [...dialHistory, record];
  }

  @override
  Future<List<DialChangeRecord>> loadDialHistory() async =>
      List.of(dialHistory);

  @override
  Future<void> appendCapitalAdjustment(DongpaCapitalAdjustment adj) async {
    if (throwOnAppendCapitalAdjustment) {
      throw StateError('디스크 쓰기 실패(테스트 시뮬레이션)');
    }
    if (capitalAdjustments.any((a) => a.id == adj.id)) return;
    capitalAdjustments = [...capitalAdjustments, adj];
  }

  @override
  Future<List<DongpaCapitalAdjustment>> loadCapitalAdjustments() async =>
      List.of(capitalAdjustments);

  @override
  Future<DrawdownGateState?> loadDrawdownState() async => drawdownState;

  @override
  Future<void> saveDrawdownState(DrawdownGateState state) async {
    drawdownState = state;
  }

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
  Future<Map<String, StrategyPerformanceStats>> loadPerfStats() async =>
      Map.of(perfStats);

  @override
  Future<void> savePerfStats(
    Map<String, StrategyPerformanceStats> stats,
  ) async {
    perfStats = Map.of(stats);
  }
}

class _FakeStrategySettingsStore extends StrategySettingsStore {
  _FakeStrategySettingsStore({
    List<StrategyRunState>? runStates,
    List<StrategyAllocation>? allocations,
  }) : runStates = runStates ?? defaultRunStates(),
       allocations = allocations ?? defaultAllocations(13000);

  List<StrategyRunState> runStates;
  List<StrategyAllocation> allocations;
  List<StrategyAllocation>? savedAllocations;

  @override
  Future<List<StrategyRunState>> loadRunStates() async => List.of(runStates);

  @override
  Future<List<StrategyAllocation>> loadAllocations({
    required double totalCapital,
  }) async => List.of(allocations);

  @override
  Future<void> saveAllocations(List<StrategyAllocation> next) async {
    savedAllocations = List.of(next);
    allocations = List.of(next);
  }
}

AccountSnapshot _snapshotWithTotal(double total) => AccountSnapshot(
  environment: 'mock',
  fetchedAt: _fixedNow,
  balance: AccountBalance(
    cashUsd: total,
    totalEvalUsd: 0,
    unrealizedPnlUsd: 0,
    positions: const [],
  ),
  pendingOrders: const [],
  filledOrders: const [],
);

final _fixedNow = DateTime(2026, 7, 25, 9);

void main() {
  late MarketPolicy policy;
  setUpAll(() {
    tz.initializeTimeZones();
    policy = MarketPolicy.fromJson(
      jsonDecode(
        File('assets/policy/macro-allocation.json').readAsStringSync(),
      ),
    );
  });
  Future<void> pumpCard(
    WidgetTester tester, {
    required _FakeBigLoopStore bigLoopStore,
    required _FakeStrategySettingsStore strategyStore,
    bool halted = false,
    List<Override> marketOverrides = const [],
    DateTime Function()? clock,
    AdvisoryOpinion? advisoryOpinion,
    CoordinationResult? coordination,
    OperationsMode operationsMode = OperationsMode.simple,
  }) async {
    bigLoopStore.strategyStore = strategyStore;
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          marketPolicyProvider.overrideWith((ref) async => policy),
          ...marketOverrides,
          dongpaNowProvider.overrideWithValue(_fixedNow),
          orderClockProvider.overrideWithValue(clock ?? () => _fixedNow),
          haltSwitchProvider.overrideWithValue(_TestHalt(halted)),
          accountSnapshotProvider.overrideWith(
            (ref) async => _snapshotWithTotal(13000),
          ),
          dongpaConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          haltTrippedProvider.overrideWith((ref) async => halted),
          // computeAllocationPlan이 이제 국면 방어분배를 위해
          // regimeDecisionProvider를 조회한다. 실제
          // 체인(파일 I/O 포함)을 그대로 두면 위젯 테스트 셸에서 완결되지
          // 않아 pumpAndSettle이 타임아웃한다(파일 상단 주석과 동일한 이유).
          regimeDecisionProvider.overrideWith(
            (ref) async => RegimeDecision(
              level: RegimeLevel.neutral,
              bullScore: 0,
              bearScore: 0,
              topBull: const [],
              topBear: const [],
              asOf: _fixedNow,
              dataAsOf: _fixedNow,
            ),
          ),
          bigLoopStoreProvider.overrideWithValue(bigLoopStore),
          strategySettingsStoreProvider.overrideWithValue(strategyStore),
          operationsModeProvider.overrideWith((ref) => operationsMode),
          if (coordination != null)
            bigloopCoordinationProvider.overrideWith(
              (ref) async => coordination,
            ),
          if (advisoryOpinion != null)
            bigloopAdvisoryProvider.overrideWith(
              (ref) async => advisoryOpinion,
            ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  if (marketOverrides.isNotEmpty)
                    const MarketAllocationButton(),
                  const PortfolioHeaderCard(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final change in ['approve', 'scope', 'evidence', 'expiry']) {
    testWidgets('시장 해석 → 배분 제안 → 승인 직전 검증 · $change', (tester) async {
      var now = _fixedNow;
      final captured = now.subtract(const Duration(minutes: 59));
      final market = StateProvider((_) => evidenceFixture(captured));
      const scope = OrderAccountScope(
        broker: BrokerId.kis,
        accountId: 'opaque-fixture',
        environment: 'mock',
      );
      final store = _FakeBigLoopStore()..enabled = true;
      final strategies = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
          StrategyRunState(
            strategyId: 'breakout_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );
      var modelRequests = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              modelRequests++;
              final inputs = jsonDecode(o.data['messages'][1]['content']);
              expect(inputs.containsKey('account'), isFalse);
              h.resolve(
                Response<String>(
                  requestOptions: o,
                  statusCode: 200,
                  data: jsonEncode({
                    'model': 'recorded-version',
                    'choices': [
                      {
                        'finish_reason': 'stop',
                        'message': {
                          'content': jsonEncode({
                            ...modelResponse(evidenceFixture(captured)),
                            'scores': {'dongpa_soxl': 0, 'breakout_soxl': 1},
                          }),
                        },
                      },
                    ],
                  }),
                ),
              );
            },
          ),
        );
      await pumpCard(
        tester,
        bigLoopStore: store,
        strategyStore: strategies,
        clock: () => now,
        marketOverrides: [
          orderAccountScopeProvider.overrideWith((ref) async => scope),
          marketEvidenceProvider.overrideWith((ref) async => ref.watch(market)),
          marketModelConnectionProvider.overrideWith(
            (ref) async => modelFixture,
          ),
          marketModelClientProvider.overrideWithValue(MarketModelClient(dio)),
        ],
      );
      final c = ProviderScope.containerOf(
        tester.element(find.byType(PortfolioHeaderCard)),
      );
      expect(modelRequests, 0);
      await tester.tap(find.text('AI 시황 배분'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('시황 분석하기'));
      await tester.pumpAndSettle();
      expect(find.textContaining('50.0% 사용 제안'), findsOneWidget);
      expect(store.currentPlan, isNull);
      await tester.ensureVisible(find.text('배분 제안에 담기'));
      await tester.tap(find.text('배분 제안에 담기'));
      await tester.pumpAndSettle();
      expect(modelRequests, 1);
      expect(strategies.savedAllocations, isNull);
      expect(find.textContaining('종목 합산 목표 SOXL'), findsWidgets);
      store.beforeCommit = () async {
        switch (change) {
          case 'scope':
            c.invalidate(orderAccountScopeProvider);
          case 'evidence':
            c.read(market.notifier).state = evidenceFixture(captured, vix: 55);
          case 'expiry':
            now = now.add(const Duration(seconds: 61));
        }
      };
      final approve = find.byKey(const ValueKey('bigloop-approve'));
      await tester.ensureVisible(approve);
      await tester.tap(approve);
      await tester.pumpAndSettle();
      if (change == 'approve') {
        expect(
          store.planHistory.single.rationale.any(
            (s) => s.contains('recorded-version'),
          ),
          isTrue,
        );
        expect(
          strategies.savedAllocations!
              .singleWhere((s) => s.strategyId == 'dongpa_soxl')
              .maxNotional,
          0,
        );
        expect(
          strategies.savedAllocations!
              .singleWhere((s) => s.strategyId == 'breakout_soxl')
              .maxNotional,
          greaterThan(0),
        );
        expect(c.read(stagedMarketReviewProvider), isNull);
      } else {
        expect(store.currentPlan, isNull);
        expect(store.planHistory, isEmpty);
        expect(strategies.savedAllocations, isNull);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('비활성 상태면 토글만 보이고 다이얼·플랜 카드는 숨는다', (tester) async {
    await pumpCard(
      tester,
      bigLoopStore: _FakeBigLoopStore(),
      strategyStore: _FakeStrategySettingsStore(),
    );

    expect(
      find.byKey(const ValueKey('bigloop-enabled-toggle')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('bigloop-dial')), findsNothing);
    expect(find.byKey(const ValueKey('bigloop-plan-card')), findsNothing);
    expect(find.textContaining('비활성'), findsOneWidget);
  });

  testWidgets('활성화 + 위험 루프 operating이면 다이얼과 플랜 카드가 나타난다', (tester) async {
    final bigLoopStore = _FakeBigLoopStore()..enabled = true;
    final strategyStore = _FakeStrategySettingsStore(
      runStates: const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
        StrategyRunState(
          strategyId: 'breakout_soxl',
          mode: 'preview_only',
          notes: [],
        ),
      ],
    );

    await pumpCard(
      tester,
      bigLoopStore: bigLoopStore,
      strategyStore: strategyStore,
    );

    expect(find.byKey(const ValueKey('bigloop-dial')), findsOneWidget);
    expect(find.byKey(const ValueKey('bigloop-plan-card')), findsOneWidget);
    expect(find.textContaining('동파법 SOXL'), findsWidgets);
  });

  testWidgets('예수금 보류는 USD 미확인 이유와 다음 행동을 표시한다', (tester) async {
    await pumpCard(
      tester,
      bigLoopStore: _FakeBigLoopStore()..enabled = true,
      strategyStore: _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      ),
      coordination: const CoordinationResult(
        submitLines: [],
        suppressedLines: [],
        cashAdjustments: [],
        cashJudgmentDeferred: true,
        cashDeferralReason: CashDeferralReason.usdCashUnverified,
        rationale: [],
      ),
    );
    expect(
      find.byKey(const ValueKey('bigloop-plan-coordination-note')),
      findsOneWidget,
    );
    expect(find.textContaining('통화별 USD 예수금이 미확인'), findsOneWidget);
    expect(find.textContaining('예수금 검증 전 후보'), findsOneWidget);
    expect(find.textContaining('예수금/환율 조회 손상'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('P1 게이트: 다이얼 조정·플랜 제안만으로는 StrategyAllocation·자본 조정이 전혀 바뀌지 않는다', (
    tester,
  ) async {
    final bigLoopStore = _FakeBigLoopStore()..enabled = true;
    final strategyStore = _FakeStrategySettingsStore(
      runStates: const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ],
    );

    await pumpCard(
      tester,
      bigLoopStore: bigLoopStore,
      strategyStore: strategyStore,
    );

    expect(find.byKey(const ValueKey('bigloop-plan-card')), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('bigloop-dial')),
      const Offset(120, 0),
    );
    await tester.pumpAndSettle();

    expect(strategyStore.savedAllocations, isNull);
    expect(bigLoopStore.capitalAdjustments, isEmpty);
    expect(bigLoopStore.currentPlan, isNull);
  });

  testWidgets('승인하면 StrategyAllocation·자본 조정이 반영되고 플랜이 approved로 기록된다', (
    tester,
  ) async {
    final bigLoopStore = _FakeBigLoopStore()..enabled = true;
    final strategyStore = _FakeStrategySettingsStore(
      runStates: const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ],
    );

    await pumpCard(
      tester,
      bigLoopStore: bigLoopStore,
      strategyStore: strategyStore,
    );

    expect(find.byKey(const ValueKey('bigloop-approve')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bigloop-approve')));
    await tester.pumpAndSettle();

    expect(strategyStore.savedAllocations, isNotNull);
    final dongpaAllocation = strategyStore.savedAllocations!.firstWhere(
      (a) => a.strategyId == 'dongpa_soxl',
    );
    expect(dongpaAllocation.maxNotional, greaterThan(0));

    expect(bigLoopStore.capitalAdjustments, hasLength(1));
    expect(
      bigLoopStore.capitalAdjustments.single.targetCapital,
      dongpaAllocation.maxNotional,
    );

    expect(bigLoopStore.planHistory, hasLength(1));
    expect(bigLoopStore.planHistory.single.verdict, AllocationVerdict.approved);
    expect(bigLoopStore.currentPlan?.verdict, AllocationVerdict.approved);
  });

  testWidgets('승인 저장 중 예외가 나도 busy가 풀리고 오류 메시지가 뜬다(영구 잠금 방지)', (tester) async {
    final bigLoopStore = _FakeBigLoopStore()
      ..enabled = true
      ..throwOnAppendCapitalAdjustment = true;
    final strategyStore = _FakeStrategySettingsStore(
      runStates: const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ],
    );

    await pumpCard(
      tester,
      bigLoopStore: bigLoopStore,
      strategyStore: strategyStore,
    );

    await tester.tap(find.byKey(const ValueKey('bigloop-approve')));
    await tester.pumpAndSettle();

    expect(find.textContaining('승인 처리 중 오류'), findsOneWidget);
    expect(bigLoopStore.currentPlan, isNull);
    expect(bigLoopStore.planHistory, isEmpty);
    expect(bigLoopStore.capitalAdjustments, isEmpty);
    expect(strategyStore.savedAllocations, isNull);
    // busy가 풀려 승인 버튼이 다시 눌릴 수 있어야 한다(denyReason이 없는 한).
    final approveButton = tester.widget<DsButton>(
      find.byKey(const ValueKey('bigloop-approve')),
    );
    expect(approveButton.onPressed, isNotNull);
  });

  for (final label in ['승인', '거부']) {
    testWidgets('새 제안이 표시된 뒤 이전 제안의 $label 입력은 기록하지 않는다', (t) async {
      final store = _FakeBigLoopStore()..enabled = true;
      final settings = _FakeStrategySettingsStore(
        allocations: const [],
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );
      await pumpCard(t, bigLoopStore: store, strategyStore: settings);
      final buttons = label == '승인'
          ? find.byKey(const ValueKey('bigloop-approve'))
          : find.widgetWithText(DsButton, '거부');
      final oldTap = t.widget<DsButton>(buttons).onPressed!;
      final container = ProviderScope.containerOf(
        t.element(buttons),
        listen: false,
      );
      final first = container
          .read(bigloopProposedPlanProvider)
          .requireValue!
          .planId;
      container.invalidate(bigloopProposedPlanProvider);
      await t.pumpAndSettle();
      expect(
        container.read(bigloopProposedPlanProvider).requireValue!.planId,
        isNot(first),
      );
      oldTap();
      await t.pumpAndSettle();
      expect(store.planHistory, isEmpty);
      expect(store.capitalAdjustments, isEmpty);
      expect(settings.savedAllocations, isNull);
    });
  }

  for (final change in [
    'disable-bigloop',
    'replace-account-snapshot',
    'expire-clock',
  ]) {
    testWidgets('pending approval is revoked on $change', (tester) async {
      final store = _FakeBigLoopStore()..enabled = true;
      final strategies = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );
      var clockNow = _fixedNow;
      await pumpCard(
        tester,
        bigLoopStore: store,
        strategyStore: strategies,
        clock: () => clockNow,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PortfolioHeaderCard)),
      );
      store.beforeCommit = () async {
        if (change == 'disable-bigloop') {
          store.enabled = false;
          container.invalidate(bigloopEnabledProvider);
        } else if (change == 'expire-clock') {
          clockNow = clockNow.add(const Duration(minutes: 3));
        } else {
          container.invalidate(accountSnapshotProvider);
        }
      };
      await tester.tap(find.byKey(const ValueKey('bigloop-approve')));
      await tester.pumpAndSettle();
      expect(store.currentPlan, isNull);
      expect(store.planHistory, isEmpty);
      expect(store.capitalAdjustments, isEmpty);
      expect(strategies.savedAllocations, isNull);
    });
  }

  testWidgets(
    '거부하면 StrategyAllocation·자본 조정은 그대로이고 current는 직전 approved로 복원된다',
    (tester) async {
      final bigLoopStore = _FakeBigLoopStore()..enabled = true;
      final strategyStore = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );

      await pumpCard(
        tester,
        bigLoopStore: bigLoopStore,
        strategyStore: strategyStore,
      );
      await tester.tap(find.byKey(const ValueKey('bigloop-approve')));
      await tester.pumpAndSettle();

      final approved = bigLoopStore.currentPlan;
      expect(approved?.verdict, AllocationVerdict.approved);
      final savedAfterApprove = strategyStore.savedAllocations;
      final adjustmentsAfterApprove = List.of(bigLoopStore.capitalAdjustments);

      await tester.drag(
        find.byKey(const ValueKey('bigloop-dial')),
        const Offset(-80, 0),
      );
      await tester.pumpAndSettle();

      final rejectButton = find.widgetWithText(DsButton, '거부');
      expect(rejectButton, findsOneWidget);
      await tester.tap(rejectButton);
      await tester.pumpAndSettle();

      expect(strategyStore.savedAllocations, same(savedAfterApprove));
      expect(bigLoopStore.capitalAdjustments, adjustmentsAfterApprove);

      expect(bigLoopStore.currentPlan?.planId, approved?.planId);
      expect(bigLoopStore.currentPlan?.verdict, AllocationVerdict.approved);
      expect(
        bigLoopStore.planHistory.where(
          (p) => p.verdict == AllocationVerdict.rejected,
        ),
        hasLength(1),
      );
    },
  );

  testWidgets('HALT 발동 중에는 승인 버튼이 비활성화된다', (tester) async {
    final bigLoopStore = _FakeBigLoopStore()..enabled = true;
    final strategyStore = _FakeStrategySettingsStore(
      runStates: const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ],
    );

    await pumpCard(
      tester,
      bigLoopStore: bigLoopStore,
      strategyStore: strategyStore,
      halted: true,
    );

    final approveButton = tester.widget<DsButton>(
      find.byKey(const ValueKey('bigloop-approve')),
    );
    expect(approveButton.onPressed, isNull);
    expect(find.textContaining('HALT'), findsOneWidget);
  });

  group('어드바이저리 추천 UI(§7.4, REQ-046)', () {
    final normalOpinion = AdvisoryOpinion(
      asOf: _fixedNow,
      recommendedDial: 38,
      confidenceBand: 'medium',
      regimeLevel: 'neutral',
      topEvidence: const [
        AdvisoryEvidence(
          sourceId: 'indicator.trendTemplate',
          category: AdvisoryCategory.trend,
          stance: 1,
        ),
        AdvisoryEvidence(
          sourceId: 'macro.growthCycle',
          category: AdvisoryCategory.macro,
          stance: -1,
        ),
      ],
      caveats: const ['결측/stale 지표 1개 제외: indicator.macd'],
      compositeScore: 0.1,
      categoryScores: const {AdvisoryCategory.trend: 0.5},
    );

    final onHoldOpinion = AdvisoryOpinion(
      asOf: _fixedNow,
      recommendedDial: null,
      confidenceBand: 'low',
      regimeLevel: 'neutral',
      topEvidence: const [],
      caveats: const ['전체 지표 유효율 40% — 판단 보류'],
      compositeScore: 0.0,
      categoryScores: const {},
    );

    testWidgets('정상: "규칙 참고 {n} · {band}" 칩이 표시된다', (tester) async {
      final bigLoopStore = _FakeBigLoopStore()..enabled = true;
      final strategyStore = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );

      await pumpCard(
        tester,
        bigLoopStore: bigLoopStore,
        strategyStore: strategyStore,
        advisoryOpinion: normalOpinion,
      );

      expect(find.textContaining('규칙 참고 38 · 데이터 일부 충족'), findsOneWidget);
    });

    testWidgets('판단 보류: 회색 "판단 보류" 칩이 표시된다', (tester) async {
      final bigLoopStore = _FakeBigLoopStore()..enabled = true;
      final strategyStore = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );

      await pumpCard(
        tester,
        bigLoopStore: bigLoopStore,
        strategyStore: strategyStore,
        advisoryOpinion: onHoldOpinion,
      );

      expect(find.textContaining('판단 보류'), findsOneWidget);
      expect(find.textContaining('규칙 참고'), findsNothing);
    });

    testWidgets('"왜?" 탭하면 evidence·caveats·레짐이 펼쳐진다', (tester) async {
      final bigLoopStore = _FakeBigLoopStore()..enabled = true;
      final strategyStore = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );

      await pumpCard(
        tester,
        bigLoopStore: bigLoopStore,
        strategyStore: strategyStore,
        advisoryOpinion: normalOpinion,
      );

      expect(find.textContaining('indicator.trendTemplate'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('bigloop-advisory-why')));
      await tester.pumpAndSettle();

      expect(find.textContaining('indicator.trendTemplate'), findsOneWidget);
      expect(find.textContaining('macro.growthCycle'), findsOneWidget);
      expect(find.textContaining('시장 국면: 중립'), findsOneWidget);
      expect(find.textContaining('결측/stale 지표 1개 제외'), findsOneWidget);
    });

    testWidgets('"규칙 참고값으로 맞추기"를 탭하면 다이얼만 그 값으로 옮기고 승인은 하지 않는다', (
      tester,
    ) async {
      final bigLoopStore = _FakeBigLoopStore()..enabled = true;
      final strategyStore = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );

      await pumpCard(
        tester,
        bigLoopStore: bigLoopStore,
        strategyStore: strategyStore,
        advisoryOpinion: normalOpinion, // recommendedDial: 38
      );

      final quickApply = find.byKey(
        const ValueKey('bigloop-dial-apply-advisory'),
      );
      expect(quickApply, findsOneWidget);

      await tester.tap(quickApply);
      await tester.pumpAndSettle();

      expect(bigLoopStore.dial?.value, 38);
      expect(bigLoopStore.currentPlan, isNull);
      expect(strategyStore.savedAllocations, isNull);
      // 이미 추천값과 같아지면 버튼이 더는 보이지 않는다.
      expect(quickApply, findsNothing);
    });

    testWidgets('추천 칩·"왜?" 탭은 다이얼 값을 바꾸지 않는다', (tester) async {
      final bigLoopStore = _FakeBigLoopStore()..enabled = true;
      final strategyStore = _FakeStrategySettingsStore(
        runStates: const [
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'operating',
            notes: [],
          ),
        ],
      );

      await pumpCard(
        tester,
        bigLoopStore: bigLoopStore,
        strategyStore: strategyStore,
        advisoryOpinion: normalOpinion,
      );

      final sliderBefore = tester.widget<Slider>(
        find.byKey(const ValueKey('bigloop-dial')),
      );

      await tester.tap(find.byKey(const ValueKey('bigloop-advisory-why')));
      await tester.pumpAndSettle();

      final sliderAfter = tester.widget<Slider>(
        find.byKey(const ValueKey('bigloop-dial')),
      );
      expect(sliderAfter.value, sliderBefore.value);
      expect(bigLoopStore.dial, isNull);
    });
  });
}
