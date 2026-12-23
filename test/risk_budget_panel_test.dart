// 성과 반영 옵션과 운용 모드별 리스크 예산 패널 표시를 검증한다.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/presentation/operations/risk_budget_panel.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';

class _FakeBigLoopStore extends BigLoopStore {
  _FakeBigLoopStore();

  List<RiskBudget>? riskBudgets;
  bool failRead = false;
  bool failWrite = false;
  Map<String, StrategyPerformanceStats> perfStats = {};

  @override
  Future<List<RiskBudget>> loadRiskBudgets() async {
    if (failRead) throw StateError('test read failed');
    return riskBudgets ?? defaultRiskBudgetList();
  }

  @override
  Future<void> saveRiskBudgets(List<RiskBudget> budgets) async {
    if (failWrite) throw StateError('test write failed');
    riskBudgets = List.of(budgets);
  }

  @override
  Future<Map<String, StrategyPerformanceStats>> loadPerfStats() async =>
      Map.of(perfStats);
}

void main() {
  Future<void> pumpPanel(
    WidgetTester tester, {
    required _FakeBigLoopStore bigLoopStore,
    OperationsMode mode = OperationsMode.custom,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bigLoopStoreProvider.overrideWithValue(bigLoopStore),
          operationsModeProvider.overrideWith((ref) => mode),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: RiskBudgetPanel())),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('simple 모드면 아무것도 렌더하지 않는다', (tester) async {
    await pumpPanel(
      tester,
      bigLoopStore: _FakeBigLoopStore(),
      mode: OperationsMode.simple,
    );

    expect(find.text('리스크 예산'), findsNothing);
    expect(
      find.byKey(const ValueKey('bigloop-tilt-toggle-dongpa_soxl')),
      findsNothing,
    );
  });

  testWidgets('custom 모드면 리스크 예산 패널가 보인다', (tester) async {
    await pumpPanel(tester, bigLoopStore: _FakeBigLoopStore());

    expect(find.text('리스크 예산'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('bigloop-tilt-toggle-dongpa_soxl')),
      findsOneWidget,
    );
  });

  testWidgets('기본은 off이고, 켜면 tiltEnabled가 저장된다', (tester) async {
    final bigLoopStore = _FakeBigLoopStore();
    await pumpPanel(tester, bigLoopStore: bigLoopStore);

    final toggle = find.byKey(
      const ValueKey('bigloop-tilt-toggle-dongpa_soxl'),
    );
    expect(toggle, findsOneWidget);
    expect(tester.widget<Switch>(toggle).value, isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();

    final saved = bigLoopStore.riskBudgets!;
    final dongpaBudget = saved.firstWhere((b) => b.strategyId == 'dongpa_soxl');
    expect(dongpaBudget.tiltEnabled, isTrue);
  });

  testWidgets('예산 읽기 실패는 다시 조회할 수 있고 저장 실패를 운용 근거로 남기지 않는다', (t) async {
    final store = _FakeBigLoopStore()..failRead = true;
    await pumpPanel(t, bigLoopStore: store);
    expect(find.text('다시 읽기'), findsOneWidget);
    store.failRead = false;
    await t.tap(find.text('다시 읽기'));
    await t.pumpAndSettle();
    final toggle = find.byKey(
      const ValueKey('bigloop-tilt-toggle-dongpa_soxl'),
    );
    final container = ProviderScope.containerOf(
      t.element(toggle),
      listen: false,
    );
    store.failWrite = true;
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(t.widget<Switch>(toggle).value, isFalse);
    expect(container.read(bigloopPendingRationaleProvider), isEmpty);
    expect(find.textContaining('저장하지 못했습니다'), findsOneWidget);
    store.failWrite = false;
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(t.widget<Switch>(toggle).value, isTrue);
    expect(container.read(bigloopPendingRationaleProvider), hasLength(1));
  });

  testWidgets('토글은 budget 값 자체는 바꾸지 않는다', (tester) async {
    final bigLoopStore = _FakeBigLoopStore();
    await pumpPanel(tester, bigLoopStore: bigLoopStore);

    final before = defaultRiskBudgetList().firstWhere(
      (b) => b.strategyId == 'dongpa_soxl',
    );

    await tester.tap(
      find.byKey(const ValueKey('bigloop-tilt-toggle-dongpa_soxl')),
    );
    await tester.pumpAndSettle();

    final after = bigLoopStore.riskBudgets!.firstWhere(
      (b) => b.strategyId == 'dongpa_soxl',
    );
    expect(after.budget, before.budget);
  });
}
