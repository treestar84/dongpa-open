import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/today/today_tab.dart';
import 'package:trade_bot/presentation/widgets/korean_text.dart';
import 'package:trade_bot/providers/daytime_pre_approval_provider.dart';

import 'market_sample.dart';
import 'ticket_sample.dart';

/// Only the labels for the review dialog are available. Any attempt to
/// fetch funds, dispatch or cancel fails the offline scenario.
class _PreviewAccount implements BrokerAccountRepository {
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  @override
  String get accountNo => 'example-0000';
  int requests = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    requests++;
    throw UnsupportedError('No broker transport');
  }
}

Future<void> exerciseTicket(
  WidgetTester t, {
  Future<void> Function(String)? capture,
  double? scale,
}) async {
  final preview = _PreviewAccount();
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...sampleTicketOverrides(),
        orderSubmissionRepositoryProvider('dongpa_soxl').overrideWith((
          ref,
        ) async {
          ref.keepAlive();
          return preview;
        }),
      ],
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
  expect(find.text('주문 검토'), findsNothing);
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
  expect(find.text('다른 주문·비용 제외'), findsOneWidget);
  expect(find.textContaining('약 ₩'), findsOneWidget);
  expect(find.text('주문 검토'), findsOneWidget);
  final cutoff = find.byKey(const ValueKey('today-live-cutoff'));
  expect(t.widget<KoreanText>(cutoff).text, '접수 마감 15:50 ET · 한국 11/14 05:50');
  await show(find.text('오늘 승인 항목'), .03);
  await capture?.call('23-ticket');
  final review = find.text('주문 검토');
  await show(review, .9);
  await capture?.call('27-actions');
  await t.tap(review);
  await settle();
  expect(find.text('실전 LOC 매수 제출'), findsOneWidget);
  expect(
    find.text(preventKoreanOrphanWrap('LOC 매수 최종\u00a0확인')),
    findsOneWidget,
  );
  expect(find.byKey(const ValueKey('today-confirm-validity')), findsOneWidget);
  expect(find.text('****0000'), findsWidgets);
  await capture?.call('28-confirm');
  final notice = find.byKey(const ValueKey('today-confirm-validity'));
  await show(notice, .85);
  expect(notice.hitTestable(), findsOneWidget);
  expect(find.text('실전 LOC 매수 제출').hitTestable(), findsOneWidget);
  await capture?.call('29-notice');
  await t.tap(
    find.descendant(of: find.byType(AlertDialog), matching: find.text('취소')),
  );
  await settle();
  expect(find.byType(AlertDialog), findsNothing);
  expect(preview.requests, 0);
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
