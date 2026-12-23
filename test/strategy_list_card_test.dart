// 전략 목록 카드 위젯 테스트(운용 탭 재설계 실행 순서 3번). 기존 캐러셀
// (`_StrategySelectionHeader`)을 대체하는 세로 균일 목록의 렌더 순서·배분
// 비중·계산 계획 건수·사다리 배지·경고 아이콘·탭 콜백·부분 실패 내성을
// 검증한다.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/domain/bondief/bond_ief_types.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/domain/gold_gld/gold_gld_types.dart';
import 'package:trade_bot/presentation/operations/strategy_list_card.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/bondief_provider.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/gold_gld_provider.dart';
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

DongpaState _fakeDongpaState({
  List<DongpaOrderLine> orderLines = const [],
  double? evalPnl,
}) {
  return DongpaState(
    records: const [],
    prices: const [],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 0,
    holdingQty: 0,
    cashBalance: 10000,
    totalAssets: 10000,
    boardSummary: DongpaBoardSummary(
      latestPrice: 40,
      assetPnlRate: 0,
      openPositionCount: 0,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 0,
      totalBuyAmount: 0,
      totalEvalAmount: 0,
      totalEvalPnl: evalPnl,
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
  double? lastClose,
}) {
  return BondSgovState(
    holdingQty: 20,
    avgCost: 100.5,
    evaluationAmount: lastClose == null ? 0.0 : 20 * lastClose,
    totalDividends: 12.34,
    orderLines: orderLines,
    lastClose: lastClose,
  );
}

class _FakeStrategySettingsStore extends StrategySettingsStore {
  _FakeStrategySettingsStore(this.runStates);

  List<StrategyRunState> runStates;

  @override
  Future<List<StrategyRunState>> loadRunStates() async => List.of(runStates);

  @override
  Future<void> saveRunStates(List<StrategyRunState> states) async {
    runStates = List.of(states);
  }
}

List<Override> _baseOverrides({
  List<StrategyAllocation>? allocations,
  List<StrategyRunState>? runStates,
  double? totalCapital,
  List<DongpaOrderLine> dongpaOrderLines = const [],
  List<BreakoutOrderLine> breakoutOrderLines = const [],
  List<BondSgovOrderLine> bondSgovOrderLines = const [],
  CoordinationResult? coordination,
  bool dongpaStateThrows = false,
  double? dongpaEvalPnl,
  double? bondSgovLastClose,
  _FakeStrategySettingsStore? settingsStore,
}) {
  final store =
      settingsStore ??
      _FakeStrategySettingsStore(runStates ?? defaultRunStates());
  return [
    strategyAllocationsProvider.overrideWith(
      (ref) async => allocations ?? defaultAllocations(10000),
    ),
    // 스토어에서 읽도록 위임해야 _pause()가 저장한 뒤
    // ref.invalidate(strategyRunStatesProvider)로 최신 상태가 반영된다.
    strategyRunStatesProvider.overrideWith((ref) => store.loadRunStates()),
    strategySettingsStoreProvider.overrideWithValue(store),
    bigLoopTotalCapitalProvider.overrideWith((ref) async => totalCapital),
    bigloopCoordinationProvider.overrideWith((ref) async => coordination),
    dongpaStateProvider.overrideWith((ref) async {
      if (dongpaStateThrows) {
        throw StateError('가격 데이터 없음');
      }
      return _fakeDongpaState(
        orderLines: dongpaOrderLines,
        evalPnl: dongpaEvalPnl,
      );
    }),
    breakoutStateProvider.overrideWith(
      (ref) async => _fakeBreakoutState(orderLines: breakoutOrderLines),
    ),
    bondSgovStateProvider.overrideWith(
      (ref) async => _fakeBondSgovState(
        orderLines: bondSgovOrderLines,
        lastClose: bondSgovLastClose,
      ),
    ),
    // 신규 방어 슬리브. 이 테스트 파일의
    // 관심사가 아니므로 항상 빈 상태로 고정 — 실제 스토어를 그대로 두면
    // 위젯 테스트의 pumpAndSettle이 완결을 놓쳐 "계획 확인 필요"으로
    // 새어나가 dongpa 에러 케이스 검증과 모호해진다.
    bondIefStateProvider.overrideWith(
      (ref) async => const BondIefState(
        holdingQty: 0,
        avgCost: 0,
        evaluationAmount: 0,
        totalDividends: 0,
        orderLines: [],
      ),
    ),
    goldGldStateProvider.overrideWith(
      (ref) async => const GoldGldState(
        holdingQty: 0,
        avgCost: 0,
        evaluationAmount: 0,
        orderLines: [],
      ),
    ),
    // 신규 위험 슬리브(dongpa_tqqq). 이 파일의
    // 관심사가 아니므로 항상 빈 상태로 고정한다.
    dongpaTqqqStateProvider.overrideWith(
      (ref) async => _fakeDongpaState(orderLines: const []),
    ),
  ];
}

Future<void> _pumpCard(
  WidgetTester tester, {
  required List<Override> overrides,
  ValueChanged<String>? onTap,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: StrategyListCard(onTap: onTap)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    '7개 전략이 고정 순서로 렌더된다 (동파-dongpa_tqqq-돌파-bond_sgov-bond_ief-gold_gld-V2)',
    (tester) async {
      await _pumpCard(tester, overrides: _baseOverrides(totalCapital: 10000));

      final tileFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey &&
            (w.key! as ValueKey).value.toString().startsWith(
              'strategy-list-tile-',
            ),
      );
      expect(tileFinder, findsNWidgets(7));

      final keys = tester
          .widgetList(tileFinder)
          .map((w) => (w.key! as ValueKey).value as String)
          .toList();
      expect(keys, [
        'strategy-list-tile-dongpa_soxl',
        'strategy-list-tile-dongpa_tqqq',
        'strategy-list-tile-breakout_soxl',
        'strategy-list-tile-bond_sgov',
        'strategy-list-tile-bond_ief',
        'strategy-list-tile-gold_gld',
        'strategy-list-tile-$dongpaV2StrategyId',
      ]);

      expect(find.byKey(const ValueKey('strategy-list-card')), findsOneWidget);
      // legacy_accumulation는 목록에서 제외한다.
      expect(
        find.byKey(const ValueKey('strategy-list-tile-legacy_accumulation')),
        findsNothing,
      );
    },
  );

  testWidgets('배분 비중(%)과 사다리 배지가 올바르게 표시된다', (tester) async {
    final allocations = [
      const StrategyAllocation(
        strategyId: 'dongpa_soxl',
        enabled: true,
        maxNotional: 10000,
        maxSingleOrderNotional: 1000,
        notes: [],
      ),
      const StrategyAllocation(
        strategyId: 'breakout_soxl',
        enabled: true,
        maxNotional: 500,
        maxSingleOrderNotional: 100,
        notes: [],
      ),
      const StrategyAllocation(
        strategyId: 'bond_sgov',
        enabled: false,
        maxNotional: 0,
        maxSingleOrderNotional: 0,
        notes: [],
      ),
      const StrategyAllocation(
        strategyId: dongpaV2StrategyId,
        enabled: false,
        maxNotional: 0,
        maxSingleOrderNotional: 0,
        notes: [],
      ),
    ];
    final runStates = [
      const StrategyRunState(
        strategyId: 'dongpa_soxl',
        mode: 'operating',
        notes: [],
      ),
      const StrategyRunState(
        strategyId: 'breakout_soxl',
        mode: 'preview_only',
        notes: [],
      ),
      const StrategyRunState(
        strategyId: 'bond_sgov',
        mode: 'paper_enabled',
        notes: [],
      ),
    ];

    await _pumpCard(
      tester,
      overrides: _baseOverrides(
        allocations: allocations,
        runStates: runStates,
        totalCapital: 10000,
      ),
    );

    expect(find.text('100.0%'), findsOneWidget); // dongpa_soxl
    expect(find.text('5.0%'), findsOneWidget); // breakout_soxl
    expect(
      find.text('배분 없음'),
      findsNWidgets(5),
    ); // dongpa_tqqq, bond_sgov, bond_ief, gold_gld, V2

    expect(find.text('운용 중'), findsOneWidget);
    expect(
      find.text('대기'),
      findsNWidgets(5),
    ); // dongpa_tqqq, breakout, bond_ief, gold_gld, V2(강제)
    expect(find.text('계산 운용'), findsOneWidget);
  });

  testWidgets('계산 계획 건수가 각 전략 provider에서 올바르게 표시되고, V2는 항상 Shadow 문구다', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(
        totalCapital: 10000,
        dongpaOrderLines: const [
          DongpaOrderLine(
            orderType: 'BUY_LOC',
            price: 40,
            qty: 5,
            sourceDate: '2026-07-24',
          ),
          DongpaOrderLine(
            orderType: 'SELL_LOC',
            price: 45,
            qty: 3,
            sourceDate: '2026-07-24',
          ),
        ],
        breakoutOrderLines: const [],
        bondSgovOrderLines: const [
          BondSgovOrderLine(
            orderType: 'LOC 매수',
            price: 100,
            qty: 2,
            reason: '리밸런싱',
            sourceDate: '2026-07-24',
          ),
        ],
      ),
    );

    expect(find.text('계산 계획 2건'), findsOneWidget); // dongpa_soxl
    expect(
      find.text('계산 계획 0건'),
      findsNWidgets(4),
    ); // dongpa_tqqq, breakout_soxl, bond_ief, gold_gld(모두 빈 상태로 고정)
    expect(find.text('계산 계획 1건'), findsOneWidget); // bond_sgov
    expect(find.text('검증 중(Shadow)'), findsOneWidget); // V2
  });

  testWidgets('동파 provider가 에러여도 카드 전체는 깨지지 않고 다른 전략은 정상 표시된다', (tester) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(
        totalCapital: 10000,
        dongpaStateThrows: true,
        bondSgovOrderLines: const [
          BondSgovOrderLine(
            orderType: 'LOC 매수',
            price: 100,
            qty: 2,
            reason: '리밸런싱',
            sourceDate: '2026-07-24',
          ),
        ],
      ),
    );

    expect(find.byKey(const ValueKey('strategy-list-card')), findsOneWidget);
    expect(find.text('계획 확인 필요'), findsOneWidget); // dongpa_soxl (에러)
    expect(
      find.text('계산 계획 0건'),
      findsNWidgets(4),
    ); // dongpa_tqqq, breakout_soxl, bond_ief, gold_gld(모두 빈 상태로 고정)
    expect(find.text('계산 계획 1건'), findsOneWidget); // bond_sgov
  });

  testWidgets('suppressedLines에 있는 전략에만 경고 아이콘이 뜬다', (tester) async {
    const coordination = CoordinationResult(
      submitLines: [],
      suppressedLines: [
        SuppressedLine(
          line: MergedLine(
            symbol: 'SOXL',
            side: CoordinatorSide.buy,
            price: 40,
            qty: 5,
            method: 'LOC',
            sourceRefs: ['2026-07-24'],
            strategyIds: ['breakout_soxl'],
          ),
          reason: '동일 종목 반대방향 충돌로 오늘 억제됨',
        ),
      ],
      cashAdjustments: [],
      cashJudgmentDeferred: false,
      rationale: [],
    );

    await _pumpCard(
      tester,
      overrides: _baseOverrides(
        totalCapital: 10000,
        coordination: coordination,
      ),
    );

    final warningFinder = find.byKey(
      const ValueKey('strategy-list-tile-warning-icon'),
    );
    expect(warningFinder, findsOneWidget);

    final dongpaTile = find.byKey(
      const ValueKey('strategy-list-tile-dongpa_soxl'),
    );
    expect(
      find.descendant(of: dongpaTile, matching: warningFinder),
      findsNothing,
    );
    final breakoutTile = find.byKey(
      const ValueKey('strategy-list-tile-breakout_soxl'),
    );
    expect(
      find.descendant(of: breakoutTile, matching: warningFinder),
      findsOneWidget,
    );
  });

  testWidgets('탭하면 onTap 콜백에 올바른 strategyId가 전달된다', (tester) async {
    String? tapped;
    await _pumpCard(
      tester,
      overrides: _baseOverrides(totalCapital: 10000),
      onTap: (id) => tapped = id,
    );

    await tester.tap(
      find.byKey(const ValueKey('strategy-list-tile-bond_sgov')),
    );
    await tester.pumpAndSettle();

    expect(tapped, 'bond_sgov');
  });

  testWidgets('onTap이 null이면 탭해도 아무 반응이 없다', (tester) async {
    await _pumpCard(tester, overrides: _baseOverrides(totalCapital: 10000));

    await tester.tap(
      find.byKey(const ValueKey('strategy-list-tile-dongpa_soxl')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('strategy-list-card')), findsOneWidget);
  });

  testWidgets('전략 목록은 계산 손익을 실제 성과처럼 노출하지 않는다', (tester) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(totalCapital: 10000, dongpaEvalPnl: 123),
    );

    expect(find.text('+\$123'), findsNothing);
  });

  testWidgets('bond_sgov 가격 조회 실패(lastClose 없음)면 원가 전액을 가짜 손실로 보여주지 않는다', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(totalCapital: 10000, bondSgovLastClose: null),
    );

    // holdingQty=20, avgCost=100.5 → 고쳐지기 전이었다면 "-$2010"이 보였을
    // 자리다. 가격을 못 구했으니 손익 자체를 표시하지 않아야 한다.
    expect(find.textContaining('-\$2010'), findsNothing);
    expect(find.textContaining('\$2010'), findsNothing);
  });

  testWidgets('bond_sgov 계산 손익은 목록에서 분리한다', (tester) async {
    await _pumpCard(
      tester,
      overrides: _baseOverrides(totalCapital: 10000, bondSgovLastClose: 105.0),
    );

    // evaluationAmount = 20*105 = 2100, 원가 20*100.5=2010 → +$90.
    expect(find.textContaining('+\$90'), findsNothing);
  });

  testWidgets('배분은 있는데 paper_enabled/mock_eligible이면 "사다리 승격 검토 가능" 배지가 뜬다', (
    tester,
  ) async {
    final allocations = [
      const StrategyAllocation(
        strategyId: 'bond_sgov',
        enabled: true,
        maxNotional: 1000,
        maxSingleOrderNotional: 500,
        notes: [],
      ),
    ];
    final runStates = [
      const StrategyRunState(
        strategyId: 'bond_sgov',
        mode: 'paper_enabled',
        notes: [],
      ),
    ];

    await _pumpCard(
      tester,
      overrides: _baseOverrides(
        totalCapital: 10000,
        allocations: allocations,
        runStates: runStates,
      ),
    );

    final bondTile = find.byKey(const ValueKey('strategy-list-tile-bond_sgov'));
    expect(
      find.descendant(of: bondTile, matching: find.text('사다리 승격 검토 가능')),
      findsOneWidget,
    );
  });

  testWidgets('배분이 없으면 paper_enabled여도 "사다리 승격 검토 가능" 배지가 뜨지 않는다', (
    tester,
  ) async {
    final runStates = [
      const StrategyRunState(
        strategyId: 'bond_sgov',
        mode: 'paper_enabled',
        notes: [],
      ),
    ];

    await _pumpCard(
      tester,
      overrides: _baseOverrides(totalCapital: 10000, runStates: runStates),
    );

    expect(find.text('사다리 승격 검토 가능'), findsNothing);
  });

  group('전략 일시정지 퀵 액션', () {
    List<StrategyRunState> operatingStates() => const [
      StrategyRunState(strategyId: 'dongpa_soxl', mode: 'operating', notes: []),
      StrategyRunState(
        strategyId: 'breakout_soxl',
        mode: 'preview_only',
        notes: [],
      ),
      StrategyRunState(strategyId: 'bond_sgov', mode: 'operating', notes: []),
    ];

    testWidgets('operating 전략에는 일시정지 아이콘이 보이고 preview_only에는 안 보인다', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        overrides: _baseOverrides(
          totalCapital: 10000,
          runStates: operatingStates(),
        ),
      );

      expect(
        find.byKey(const ValueKey('strategy-list-tile-pause-dongpa_soxl')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('strategy-list-tile-pause-breakout_soxl')),
        findsNothing,
      );
    });

    testWidgets('동파V2(shadow-only)에는 일시정지 아이콘이 없다', (tester) async {
      await _pumpCard(
        tester,
        overrides: _baseOverrides(
          totalCapital: 10000,
          runStates: operatingStates(),
        ),
      );

      expect(
        find.byKey(ValueKey('strategy-list-tile-pause-$dongpaV2StrategyId')),
        findsNothing,
      );
    });

    testWidgets('일시정지 아이콘 탭 → 취소하면 저장되지 않는다', (tester) async {
      final store = _FakeStrategySettingsStore(operatingStates());
      await _pumpCard(
        tester,
        overrides: _baseOverrides(
          totalCapital: 10000,
          runStates: operatingStates(),
          settingsStore: store,
        ),
      );

      await tester.tap(
        find.byKey(const ValueKey('strategy-list-tile-pause-dongpa_soxl')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();

      expect(
        store.runStates.firstWhere((s) => s.strategyId == 'dongpa_soxl').mode,
        'operating',
      );
    });

    testWidgets('일시정지 아이콘 탭 → 확인하면 해당 전략만 preview_only로 저장되고 다른 전략은 그대로다', (
      tester,
    ) async {
      final store = _FakeStrategySettingsStore(operatingStates());
      await _pumpCard(
        tester,
        overrides: _baseOverrides(
          totalCapital: 10000,
          runStates: operatingStates(),
          settingsStore: store,
        ),
      );

      await tester.tap(
        find.byKey(const ValueKey('strategy-list-tile-pause-dongpa_soxl')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('일시정지'));
      await tester.pumpAndSettle();

      expect(
        store.runStates.firstWhere((s) => s.strategyId == 'dongpa_soxl').mode,
        'preview_only',
      );
      // bond_sgov는 건드리지 않았으니 그대로 operating이어야 한다.
      expect(
        store.runStates.firstWhere((s) => s.strategyId == 'bond_sgov').mode,
        'operating',
      );
      // 화면도 즉시 갱신되어 배지가 "대기"로 바뀐다.
      final dongpaTile = find.byKey(
        const ValueKey('strategy-list-tile-dongpa_soxl'),
      );
      expect(
        find.descendant(of: dongpaTile, matching: find.text('대기')),
        findsOneWidget,
      );
    });
  });
}
