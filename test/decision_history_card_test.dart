// 운용 탭 Zone 4 "최근 의사결정" 타임라인 위젯 테스트(2026-07-26 고도화).
// 다이얼 이력 + 플랜 이력 머지·정렬·최근 5건 제한·operationsMode 게이팅을
// 검증한다.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/presentation/operations/decision_history_card.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';

AllocationPlan _fakePlan({
  required String id,
  required AllocationVerdict verdict,
  required DateTime decidedAt,
}) => AllocationPlan(
  planId: id,
  asOf: decidedAt,
  dialValue: 30,
  sigmaTarget: 0.06,
  drawdownFactor: 1.0,
  totalCapital: 10000,
  allocations: const [],
  rationale: const [],
  verdict: verdict,
  decidedAt: decidedAt,
  inputsHash: 'hash-$id',
);

Future<void> _pumpCard(
  WidgetTester tester, {
  List<DialChangeRecord> dialHistory = const [],
  List<AllocationPlan> planHistory = const [],
  OperationsMode mode = OperationsMode.custom,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        operationsModeProvider.overrideWith((ref) => mode),
        bigloopDialHistoryProvider.overrideWith((ref) async => dialHistory),
        bigloopPlanHistoryProvider.overrideWith((ref) async => planHistory),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: DecisionHistoryCard()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('simple 모드면 아무것도 렌더하지 않는다', (tester) async {
    await _pumpCard(tester, mode: OperationsMode.simple);

    expect(find.byKey(const ValueKey('decision-history-card')), findsNothing);
  });

  testWidgets('기록이 없으면 안내 문구를 보여준다', (tester) async {
    await _pumpCard(tester);

    expect(find.textContaining('아직 결정 이력이 없습니다.'), findsOneWidget);
  });

  testWidgets('다이얼 이력과 플랜 이력을 시간순으로 머지해 보여준다', (tester) async {
    await _pumpCard(
      tester,
      dialHistory: [
        DialChangeRecord(
          value: 50,
          previousValue: 30,
          updatedAt: DateTime(2026, 7, 20, 9),
          updatedBy: 'user',
        ),
      ],
      planHistory: [
        _fakePlan(
          id: 'p1',
          verdict: AllocationVerdict.approved,
          decidedAt: DateTime(2026, 7, 21, 9),
        ),
      ],
    );

    final dialFinder = find.textContaining('다이얼 30 → 50');
    final planFinder = find.textContaining('플랜 승인');
    expect(dialFinder, findsOneWidget);
    expect(planFinder, findsOneWidget);

    // 플랜(7/21)이 다이얼 변경(7/20)보다 최신이라 위에 렌더된다.
    final dialY = tester.getTopLeft(dialFinder).dy;
    final planY = tester.getTopLeft(planFinder).dy;
    expect(planY, lessThan(dialY));
  });

  testWidgets('제안(proposed) 상태 플랜은 타임라인에서 제외된다', (tester) async {
    await _pumpCard(
      tester,
      planHistory: [
        _fakePlan(
          id: 'p1',
          verdict: AllocationVerdict.proposed,
          decidedAt: DateTime(2026, 7, 21, 9),
        ),
      ],
    );

    expect(find.textContaining('아직 결정 이력이 없습니다.'), findsOneWidget);
  });

  testWidgets('최근 5건만 표시한다', (tester) async {
    final dialHistory = [
      for (var i = 0; i < 8; i++)
        DialChangeRecord(
          value: i,
          previousValue: i - 1,
          updatedAt: DateTime(2026, 7, 1 + i, 9),
          updatedBy: 'user',
        ),
    ];

    await _pumpCard(tester, dialHistory: dialHistory);

    // 최신 5건(3~7)만 보이고 오래된 것(0~2)은 안 보인다.
    expect(find.textContaining('다이얼 6 → 7'), findsOneWidget);
    expect(find.textContaining('다이얼 2 → 3'), findsOneWidget);
    expect(find.textContaining('다이얼 1 → 2'), findsNothing);
  });
}
