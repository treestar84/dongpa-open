import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/ledger_review.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/dashboard/ledger_browser.dart';
import 'package:trade_bot/presentation/history/review_tab.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/widgets/history_chart.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

import 'support/review_ledger.dart';
import 'support/review_history.dart';

Future<void> _tap(WidgetTester t, Finder finder) async {
  await Scrollable.ensureVisible(t.element(finder), alignment: .4);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<ProviderContainer> _mount(
  WidgetTester tester, {
  Future<DongpaState> Function()? load,
  Future<BrokerId> Function()? confirm,
  Size size = const Size(400, 850),
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final c = ProviderContainer(
    overrides: [
      confirmedBrokerProvider.overrideWith(
        (ref) async => confirm == null ? BrokerId.kis : await confirm(),
      ),
      dongpaStateProvider.overrideWith(
        (ref) async =>
            load == null ? reviewState(reviewExample()) : await load(),
      ),
      regimeDecisionProvider.overrideWith(
        (_) async => throw StateError('offline'),
      ),
      dailyPerformanceHistoryProvider.overrideWith(
        (_) async => [reviewDay('2026-12-04'), reviewDay('2026-12-24')],
      ),
    ],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const Scaffold(body: ReviewTab(section: 'performance')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

void main() {
  testWidgets(
    'refresh waits for completion and removes stale chart and ledger state on failure, retry and broker mismatch',
    (tester) async {
      var result = Future.value(reviewState(reviewExample()));
      var choice = BrokerId.kis;
      final c = await _mount(
        tester,
        load: () => result,
        confirm: () async => choice,
      );
      expect(find.textContaining('계산 2026-12-24 · SF'), findsOneWidget);
      expect(find.textContaining('저장 종가 2026-12-28 · 예고 1행'), findsOneWidget);
      final charts = tester
          .widgetList<HistoryChart>(find.byType(HistoryChart))
          .toList();
      expect(charts.first.points.last.date.day, 24);
      expect(charts.last.points.last.date.day, 28);
      await _tap(tester, find.byTooltip('자산 추이 크게 보기'));
      expect(find.byTooltip('자산 추이 축소'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await _tap(tester, find.text('2026-11-27 · S11 D11 · SF'));
      expect(find.text('계산 근거'), findsOneWidget);
      final next = Completer<DongpaState>();
      result = next.future;
      var done = false;
      final future = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh()
          .whenComplete(() => done = true);
      await tester.pump();
      await tester.pump();
      expect(done, isFalse);
      expect(find.byType(HistoryChart), findsNothing);
      expect(find.text('계산 근거'), findsNothing);
      next.completeError(StateError('private-log'));
      await tester.pumpAndSettle();
      await future;
      expect(find.textContaining('private-log'), findsNothing);
      expect(find.textContaining('2026-12-24'), findsNothing);
      result = Future.value(reviewState(reviewExample()));
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('자산 추이 크게 보기'), findsOneWidget);
      expect(find.text('계산 근거'), findsNothing);
      choice = BrokerId.kiwoom;
      c.invalidate(confirmedBrokerProvider);
      await tester.pumpAndSettle();
      expect(find.byType(HistoryChart), findsNothing);
      expect(find.textContaining('2026-12-24'), findsNothing);
      choice = BrokerId.kis;
      await _tap(tester, find.text('다시 시도'));
      expect(find.byType(HistoryChart), findsNWidgets(2));
    },
  );

  testWidgets(
    'month, season, day and cost summaries open the exact source entries',
    (tester) async {
      await _mount(tester);
      Future<void> tapKey(String key) =>
          _tap(tester, find.byKey(ValueKey(key)));
      List<LedgerEntry> evidence() =>
          tester.widget<LedgerBrowser>(find.byType(LedgerBrowser)).entries;
      expect(
        find.textContaining(r'2026-12-24 관측 자산 $10,120.00'),
        findsNWidgets(2),
      );
      await _tap(tester, find.byTooltip('월별 PNL 마지막 페이지'));
      expect(find.text('2026-01'), findsOneWidget);
      await _tap(tester, find.byTooltip('월별 PNL 첫 페이지'));
      await tapKey('exits-2026-12');
      expect(evidence().map((e) => e.row.date), ['2026-11-27', '2026-12-04']);
      await tester.enterText(find.byType(TextField), 'S11 d11 sf 2026-12-04');
      await tester.pumpAndSettle();
      expect(find.textContaining('검색 결과 1 / 2행'), findsOneWidget);
      await _tap(tester, find.text('2026-11-27 · S11 D11 · SF'));
      expect(find.text('계산 근거'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ChoiceChip, '손절'));
      expect(find.text('계산 근거'), findsNothing);
      expect(find.textContaining('조건에 맞는 원장'), findsOneWidget);
      await _tap(tester, find.text('범위 해제 · 전체 원장'));
      expect(evidence().length, 15);
      await tapKey('exits-시즌 11');
      expect(evidence().length, 2);
      await tapKey('inspect-cost-issues');
      expect(evidence().single.row.date, '2026-12-04');
      expect(find.textContaining('기록 차이 0.01 USD'), findsOneWidget);
      await _tap(tester, find.byTooltip('이전 관측일'));
      await tapKey('inspect-day');
      expect(evidence().map((e) => e.row.date), ['2026-12-04', '2026-12-08']);
      await _tap(tester, find.byTooltip('다음 관측일'));
      await tapKey('inspect-day');
      expect(evidence().single.row.date, '2026-12-24');
    },
  );

  testWidgets(
    'a long ledger can reach the oldest entry and drops expansion on page and filter changes',
    (tester) async {
      final state = reviewSimulation();
      expect(state.records.length, greaterThan(30));
      await _mount(tester, load: () async => state);
      await _tap(tester, find.byTooltip('원장 마지막 페이지'));
      final first = find.textContaining('${state.records.first.date} · S');
      await _tap(tester, first);
      expect(find.text('계산 근거'), findsOneWidget);
      await _tap(tester, find.byTooltip('원장 이전 페이지'));
      expect(find.text('계산 근거'), findsNothing);
      expect(first, findsNothing);
      await _tap(tester, find.widgetWithText(ChoiceChip, '예고'));
      expect(find.byTooltip('원장 이전 페이지'), findsNothing);
      expect(find.textContaining('2026-06-02 · S'), findsOneWidget);
      await _tap(tester, find.textContaining('2026-06-02 · S'));
      expect(find.textContaining('예고 행 · 잔액'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ChoiceChip, '갱신'));
      final renewed = state.records.where((r) => r.isRenewed).last;
      await _tap(tester, find.textContaining('${renewed.date} · S'));
      expect(find.text('유효 복리율'), findsOneWidget);
    },
  );

  testWidgets(
    '320 logical pixels, double text, long formulas, comparison and saved records',
    (tester) async {
      await _mount(tester, size: const Size(320, 760), scale: 2);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('원장 탐색'));
      await _tap(tester, find.text('2026-11-27 · S11 D11 · SF'));
      expect(find.text('계산 근거'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('저장 기록'));
      for (final date in ['2026-12-04', '2026-12-24']) {
        await _tap(tester, find.byKey(ValueKey('compare-$date')));
      }
      expect(find.text('낙폭 차이'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a blank or damaged time axis never reports an invented balance',
    (tester) async {
      var rows = <DongpaBoardRow>[];
      final c = await _mount(tester, load: () async => reviewState(rows));
      expect(find.textContaining('계산을 마친 원장 행이 없습니다'), findsOneWidget);
      expect(find.textContaining('동파 총자산'), findsNothing);
      rows = [reviewRow('2026-02-31', assets: double.nan)];
      c.invalidate(dongpaStateProvider);
      await tester.pumpAndSettle();
      expect(find.textContaining('집계를 보류'), findsWidgets);
      expect(find.textContaining('동파 총자산'), findsNothing);
      expect(find.textContaining('NaN'), findsNothing);
    },
  );
  testWidgets(
    'windows reset to the latest day and let the user inspect peak, loss and recovery dates',
    (tester) async {
      await _mount(tester);
      await _tap(tester, find.widgetWithText(ChoiceChip, '90일'));
      expect(find.textContaining('2026-10-02 ~ 2026-12-24'), findsOneWidget);
      await _tap(tester, find.textContaining('저점 · 2026-12-08'));
      expect(find.text('2026-12-08'), findsOneWidget);
      expect(find.text(r'$39.00'), findsOneWidget);
      await _tap(tester, find.textContaining('최초 회복 · 2026-12-24'));
      expect(find.text('2026-12-24'), findsOneWidget);
      await _tap(tester, find.text('대조 근거 2건 보기'));
      expect(find.text('비용 대조 가능'), findsOneWidget);
      expect(find.textContaining('검색 결과 2 / 2행'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ChoiceChip, '확인 필요'));
      expect(find.textContaining('검색 결과 1 / 2행'), findsOneWidget);
    },
  );

  testWidgets(
    'partial sales, tiny differences and an unrecovered low retain their evidence',
    (tester) async {
      var rows = [
        reviewRow('2026-12-01', sold: '2026-12-02', net: 38.00000001),
      ];
      final c = await _mount(tester, load: () async => reviewState(rows));
      expect(find.textContaining('관측일이 둘 이상'), findsOneWidget);
      expect(find.textContaining('청산 기록 1건 확인 필요'), findsOneWidget);
      rows = [
        ...rows,
        reviewRow(
          '2026-12-02',
          assets: 9000,
          bought: false,
          sold: '2026-12-03',
          net: 1,
        ),
        reviewRow('2026-12-03', assets: 9200, bought: false),
      ];
      c.invalidate(dongpaStateProvider);
      await tester.pumpAndSettle();
      expect(find.textContaining('고점 회복을 관측하지 못했습니다'), findsOneWidget);
      expect(find.textContaining('0.000001 미만'), findsWidgets);
      expect(find.textContaining('매수 기록 확인 필요'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('inspect-cost-issues')));
      expect(find.textContaining('검색 결과 2 / 2행'), findsOneWidget);
      rows = [
        reviewRow('2026-12-01', sold: '2026-12-03', net: double.maxFinite),
        reviewRow('2026-12-02', sold: '2026-12-03', net: double.maxFinite),
        reviewRow('2026-12-03', bought: false),
      ];
      c.invalidate(dongpaStateProvider);
      await tester.pumpAndSettle();
      expect(find.text('합계 미확인'), findsNWidgets(2));
      expect(find.textContaining('Infinity'), findsNothing);
    },
  );
}
