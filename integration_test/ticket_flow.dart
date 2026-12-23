import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/today/today_tab.dart';
import 'package:trade_bot/providers/daytime_pre_approval_provider.dart';

import 'market_sample.dart';
import 'ticket_sample.dart';

Future<void> exerciseTicket(
  WidgetTester t, {
  Future<void> Function(String)? capture,
  double? scale,
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: sampleTicketOverrides(),
      child: MaterialApp(
        theme: AppTheme.dark,
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          appBar: AppBar(title: const Text('동파  /  합성 예시 · 주문 없음')),
          body: scale == null
              ? const TodayTab()
              : Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: const TodayTab(),
                  ),
                ),
        ),
      ),
    ),
  );
  Future<void> settle() async {
    await t.pump();
    await t.pumpAndSettle(const Duration(milliseconds: 100));
  }

  Future<void> show(Finder finder, double alignment) async {
    await Scrollable.ensureVisible(t.element(finder), alignment: alignment);
    await settle();
  }

  await settle();
  final container = ProviderScope.containerOf(
    t.element(find.byType(TodayTab)),
    listen: false,
  );
  expect(samplePlan.orderLines, hasLength(1));
  final save = find.byKey(const ValueKey('today-daytime-preapprove-button'));
  final clear = find.byKey(const ValueKey('today-daytime-preapprove-clear'));
  expect(save, findsOneWidget);
  expect(find.text('승인'), findsNothing);
  await show(save, .75);
  await t.tap(save);
  await settle();
  expect(container.read(daytimePreApprovalProvider), isNotNull);
  expect(find.text('낮 사전승인 저장 완료'), findsOneWidget);
  await show(find.text('주문 승인 대기'), .05);
  await capture?.call('22-review');
  container.read(sampleTimeProvider.notifier).state = sampleNow;
  await settle();
  expect(find.text('낮에 검토한 계획과 일치'), findsOneWidget);
  expect(find.textContaining('잔여'), findsOneWidget);
  expect(find.text('비용 제외'), findsOneWidget);
  expect(find.textContaining('약 ₩'), findsOneWidget);
  expect(find.text('승인'), findsOneWidget);
  await show(find.text('오늘 승인 항목'), .03);
  await capture?.call('23-ticket');
  final toggle = find.byKey(const ValueKey('today-order-color-mode-toggle'));
  await show(toggle, .2);
  await t.tap(toggle);
  await settle();
  expect(find.text('미국식 색상'), findsOneWidget);
  container.read(sampleBudgetProvider.notifier).state = 500;
  await settle();
  expect(find.text('낮에 검토한 계획과 일치'), findsNothing);
  expect(find.textContaining('수량 또는 제출 대상이 조정'), findsOneWidget);
  expect(find.textContaining('현금 한도 반영'), findsOneWidget);
  container.read(sampleBudgetProvider.notifier).state = 10000;
  container.read(sampleAccountProvider.notifier).state = 'another-example';
  await settle();
  expect(find.text('저장한 계획과 다릅니다'), findsOneWidget);
  await show(clear, .5);
  await t.tap(clear);
  await settle();
  expect(container.read(daytimePreApprovalProvider), isNull);
  expect(clear, findsNothing);
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox.shrink());
  await settle();
}
