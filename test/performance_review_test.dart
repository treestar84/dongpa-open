import 'dart:async';

import 'package:trade_bot/data/repositories/broker_selection_store.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/presentation/history/review_tab.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

import 'support/review_history.dart';

void main() {
  Future<ProviderContainer> mount(
    WidgetTester tester,
    Future<List<DailyPerformance>> Function() read,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [
        confirmedBrokerProvider.overrideWith((ref) async => BrokerId.kis),
        dongpaStateProvider.overrideWith(
          (ref) async => throw StateError('private-calculation'),
        ),
        dailyPerformanceHistoryProvider.overrideWith((ref) => read()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: ReviewTab(section: 'performance')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('private-'), findsNothing);
    await tester.tap(find.text('저장 기록'));
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> select(WidgetTester t, String date) async {
    final button = find.byKey(ValueKey('compare-$date'));
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
  }

  testWidgets(
    'saved comparisons remain available on calculation failure and disappear during reread',
    (tester) async {
      var load = Future.value([
        reviewDay('2026-12-04', dd: -.03),
        reviewDay(
          '2026-12-24',
          assets: 10120,
          dd: -.01,
          qty: 27,
          cash: 5020,
          realized: 58,
          unrealized: 2,
        ),
      ]);
      final container = await mount(tester, () => load);
      await select(tester, '2026-12-24');
      await select(tester, '2026-12-04');
      expect(find.textContaining('2026-12-04 → 2026-12-24'), findsOneWidget);
      for (final label in [
        r'+$120.00',
        r'+$20.00',
        '+2주',
        r'+$38.00',
        r'-$8.00',
        '+2.00%p',
      ]) {
        expect(find.textContaining(label), findsWidgets);
      }
      final pending = Completer<List<DailyPerformance>>();
      load = pending.future;
      container.invalidate(dailyPerformanceHistoryProvider);
      expect(container.read(dailyPerformanceHistoryProvider).isLoading, isTrue);
      await tester.pump();
      expect(find.textContaining('2026-12-24'), findsNothing);
      pending.completeError(StateError('private-source'));
      await tester.pumpAndSettle();
      expect(find.textContaining('private-'), findsNothing);
      load = Future.value([]);
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();
      expect(find.textContaining('저장된 일별 기록이 없습니다'), findsOneWidget);
    },
  );

  testWidgets(
    'legacy rows, mixed phases, duplicate dates and wrong price dates never qualify',
    (tester) async {
      const old = DailyPerformance(
        date: '2026-11-23',
        totalAssets: 10000,
        cashBalance: 20,
        holdingQty: 25,
        realizedPnlToDate: 30,
        unrealizedPnl: 10,
        drawdownRate: 0,
      );
      await mount(
        tester,
        () async => [
          old,
          reviewDay('2026-12-01').copyWith(
            phase: PerformancePhase.beforeClose,
            priceDate: '2026-11-30',
          ),
          reviewDay('2026-12-02'),
          reviewDay('2026-12-02'),
          reviewDay('2026-12-03').copyWith(priceDate: '2026-12-02'),
          reviewDay('2026-12-04', dd: 1),
          reviewDay('2026-12-07'),
        ],
      );
      for (final d in [
        '2026-11-23',
        '2026-12-01',
        '2026-12-02',
        '2026-12-03',
        '2026-12-04',
      ]) {
        expect(find.byKey(ValueKey('compare-$d')), findsNothing);
      }
      expect(find.byKey(const ValueKey('compare-2026-12-07')), findsOneWidget);
      expect(find.textContaining('중복'), findsWidgets);
      await tester.enterText(find.byType(TextField), '2026-11-23');
      await tester.pumpAndSettle();
      expect(find.textContaining('2026-12-07'), findsNothing);
      expect(find.textContaining('기준 미상'), findsWidgets);
    },
  );
  testWidgets(
    'broker restoration and switches never subscribe to calculation, auto-write or account providers in saved view',
    (tester) async {
      final store = _Selection();
      var calls = 0;
      final seen = _Reads();
      final pending = Completer<List<DailyPerformance>>();
      final c = ProviderContainer(
        observers: [seen],
        overrides: [
          brokerSelectionStoreProvider.overrideWithValue(store),
          dailyPerformanceHistoryProvider.overrideWith((ref) async {
            calls++;
            if (ref.watch(selectedBrokerProvider) == BrokerId.kiwoom) {
              return pending.future;
            }
            return [reviewDay('2026-12-24')];
          }),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(
            home: Scaffold(body: ReviewTab(section: 'performance')),
          ),
        ),
      );
      await tester.tap(find.text('저장 기록'));
      await tester.pump();
      expect(calls, 0);
      store.result.complete(BrokerId.kis);
      await tester.pumpAndSettle();
      expect(calls, 1);
      await select(tester, '2026-12-24');
      await tester.enterText(find.byType(TextField), '2026');
      await tester.pumpAndSettle();
      await c.read(selectedBrokerProvider.notifier).select(BrokerId.kiwoom);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('2026-12-24'), findsNothing);
      pending.complete([reviewDay('2026-12-23')]);
      await tester.pumpAndSettle();
      expect(find.textContaining('키움증권'), findsOneWidget);
      expect(find.textContaining('2026-12-23'), findsWidgets);
      expect(find.byType(InputChip), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        isEmpty,
      );
      expect(seen.forbidden, isEmpty);
    },
  );

  testWidgets(
    'saved pages preserve two picks across search, reset and phase choices',
    (tester) async {
      await mount(
        tester,
        () async => [
          for (final d in [1, 2, 3, 4, 7, 8, 9, 10, 11, 14, 15, 16])
            reviewDay('2026-12-${d.toString().padLeft(2, '0')}'),
        ],
      );
      await select(tester, '2026-12-16');
      await tester.ensureVisible(find.byTooltip('저장 기록 마지막 페이지'));
      await tester.tap(find.byTooltip('저장 기록 마지막 페이지'));
      await tester.pumpAndSettle();
      await select(tester, '2026-12-01');
      expect(find.textContaining('2026-12-01 → 2026-12-16'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, '마감 전'));
      await tester.tap(find.widgetWithText(ChoiceChip, '마감 전'));
      await tester.pumpAndSettle();
      expect(find.textContaining('조건에 맞는 저장 기록'), findsOneWidget);
      expect(find.byType(InputChip), findsNWidgets(2));
      await tester.ensureVisible(find.byIcon(Icons.cancel).first);
      await tester.tap(find.byIcon(Icons.cancel).first);
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsOneWidget);
    },
  );
}

class _Selection extends BrokerSelectionStore {
  final result = Completer<BrokerId?>();
  @override
  Future<BrokerId?> load() => result.future;
  @override
  Future<void> save(BrokerId broker) async {}
}

class _Reads extends ProviderObserver {
  final forbidden = <Object>[];
  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) {
    if (<Object>{
      accountSnapshotProvider,
      sessionPerformanceAutoRecordProvider,
      sessionPerformanceWriteProvider,
      dongpaStateProvider,
      dongpaPriceDataProvider,
      activeBrokerRepositoryProvider,
    }.contains(provider)) {
      forbidden.add(provider);
    }
  }
}
