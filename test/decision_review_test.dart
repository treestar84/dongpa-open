import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/presentation/history/review_tab.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'support/review_history.dart';

void main() {
  Future<ProviderContainer> mount(
    WidgetTester tester,
    List<AllocationPlan> plans, {
    List<DialChangeRecord> dials = const [],
    Future<OrderAccountScope?> Function()? scope,
    Future<List<AllocationPlan>> Function()? load,
  }) async {
    await tester.binding.setSurfaceSize(const Size(460, 1250));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [
        confirmedBrokerProvider.overrideWith((ref) async => BrokerId.kis),
        orderAccountScopeProvider.overrideWith((ref) async => scope?.call()),
        bigloopPlanHistoryProvider.overrideWith(
          (ref) async => load == null ? plans : await load(),
        ),
        bigloopDialHistoryProvider.overrideWith((ref) async => dials),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ReviewTab())),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets(
    'KST day rollover, absent reasons, legacy fallback, unknown weights and proposal exclusion',
    (tester) async {
      final at = DateTime.utc(2026, 12, 27, 15);
      await mount(tester, [
        reviewPlan(1, decision: at),
        reviewPlan(2, verdict: AllocationVerdict.rejected, weight: double.nan),
        reviewPlan(
          3,
          decision: at,
          verdict: AllocationVerdict.proposed,
          reasons: ['표시 금지'],
        ),
      ]);
      expect(find.textContaining('2026-12-28 00:00 KST'), findsOneWidget);
      expect(find.textContaining('계획 기준일'), findsOneWidget);
      expect(find.textContaining('플랜 제안'), findsNothing);
      await tester.tap(find.textContaining('플랜 승인'));
      await tester.pumpAndSettle();
      expect(find.textContaining('60.00%'), findsNWidgets(2));
      expect(find.textContaining('사유 기록 없음'), findsOneWidget);
      await tester.tap(find.textContaining('플랜 거부'));
      await tester.pumpAndSettle();
      expect(find.textContaining('미확인'), findsWidgets);
      expect(
        find.textContaining(RegExp(r'private-|NaN|Infinity')),
        findsNothing,
      );
      await tester.enterText(find.byType(TextField), '표시 금지');
      await tester.pumpAndSettle();
      expect(find.textContaining('조건에 맞는 결정'), findsOneWidget);
    },
  );

  testWidgets(
    'scope and history refresh hide old results immediately and clear filters',
    (tester) async {
      const scope = OrderAccountScope(
        broker: BrokerId.kis,
        accountId: 'private-account',
        environment: 'mock',
      );
      var future = Future<OrderAccountScope?>.value(scope);
      var fail = false;
      final rows = [
        reviewPlan(
          1,
          decision: DateTime.utc(2026, 12, 20),
          reasons: ['변동성 조정'],
        ),
      ];
      final container = await mount(
        tester,
        rows,
        scope: () => future,
        load: () async {
          if (fail) throw StateError('private-load-error');
          return [...rows];
        },
      );
      await tester.enterText(find.byType(TextField), '동파 2026-12 변동성');
      await tester.pumpAndSettle();
      expect(find.textContaining('플랜 승인'), findsOneWidget);
      final pending = Completer<OrderAccountScope?>();
      future = pending.future;
      container.invalidate(orderAccountScopeProvider);
      expect(container.read(orderAccountScopeProvider).isLoading, isTrue);
      await tester.pump();
      expect(find.textContaining('플랜 승인'), findsNothing);
      pending.complete(null);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        isEmpty,
      );
      fail = true;
      container.invalidate(bigloopPlanHistoryProvider);
      await tester.pumpAndSettle();
      expect(find.textContaining('플랜 승인'), findsNothing);
      expect(find.textContaining('private-'), findsNothing);
      fail = false;
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();
      expect(find.textContaining('플랜 승인'), findsOneWidget);
    },
  );
  testWidgets(
    'bad timestamps never show the epoch or a made-up decision time',
    (tester) async {
      await mount(
        tester,
        [
          AllocationPlan.fromJson({
            ...reviewPlan(1).toJson(),
            'decided_at': '?',
          }),
          AllocationPlan.fromJson({
            ...reviewPlan(2).toJson(),
            'as_of': '?',
            'decided_at': '?',
          }),
        ],
        dials: [
          DialChangeRecord.fromJson({
            'updated_at': '?',
            'value': 50,
            'previous_value': 40,
            'updated_by': 'user',
          }),
        ],
      );
      expect(find.textContaining('계획 기준일 2026-12-01 · UTC'), findsOneWidget);
      expect(find.textContaining('변경 시각 미확인'), findsOneWidget);
      expect(find.textContaining('결정 시각 미확인'), findsOneWidget);
      expect(find.textContaining(RegExp('1969|1970')), findsNothing);
    },
  );

  testWidgets(
    'equal instants retain source order through paging and combined search',
    (tester) async {
      final at = DateTime.utc(2026, 12, 27, 15);
      await mount(
        tester,
        [
          reviewPlan(0, decision: at, verdict: AllocationVerdict.expired),
          for (int i = 1; i <= 10; i++)
            reviewPlan(i, decision: at, reasons: ['사유번호-$i']),
          reviewPlan(
            11,
            decision: at,
            verdict: AllocationVerdict.rejected,
            reasons: ['마지막 근거'],
          ),
        ],
        dials: [
          DialChangeRecord(
            value: 50,
            previousValue: 40,
            updatedAt: at,
            updatedBy: 'user',
          ),
        ],
      );
      expect(
        tester.getTopLeft(find.textContaining('다이얼 40 → 50')).dy,
        lessThan(tester.getTopLeft(find.textContaining('플랜 만료')).dy),
      );
      expect(find.textContaining('플랜 거부'), findsNothing);
      await tester.tap(find.byTooltip('결정 이력 마지막 페이지'));
      await tester.pumpAndSettle();
      expect(find.textContaining('플랜 거부'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '동파 2026-12-28 마지막');
      await tester.pumpAndSettle();
      expect(find.textContaining('플랜 승인'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '만료'));
      await tester.pumpAndSettle();
      expect(find.textContaining('조건에 맞는 결정'), findsOneWidget);
      await tester.tap(find.byTooltip('검색 지우기'));
      await tester.pumpAndSettle();
      expect(find.textContaining('플랜 만료'), findsOneWidget);
    },
  );
  testWidgets(
    'account scope failure masks both histories and allows safe retry',
    (tester) async {
      var failed = true;
      await mount(
        tester,
        [reviewPlan(1)],
        scope: () async {
          if (failed) throw StateError('private-scope');
          return null;
        },
      );
      expect(find.textContaining('private-'), findsNothing);
      expect(find.textContaining('플랜 승인'), findsNothing);
      failed = false;
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();
      expect(find.textContaining('플랜 승인'), findsOneWidget);
      expect(find.textContaining('플랜은 증권사 단위'), findsOneWidget);
    },
  );
}
