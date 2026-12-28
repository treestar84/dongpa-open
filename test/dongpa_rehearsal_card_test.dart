import 'dart:async';
import 'dart:convert';
import 'package:timezone/data/latest.dart' as zones;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_rehearsal_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';
import 'package:trade_bot/domain/dongpa/dongpa_settlement.dart';
import 'package:trade_bot/presentation/operations/dongpa_rehearsal_card.dart';
import 'package:trade_bot/presentation/today/rehearsal_page.dart';
import 'package:trade_bot/presentation/today/today_tab.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/dongpa_rehearsal_provider.dart';

class _Controller extends DongpaRehearsalController {
  _Controller()
    : super(
        DongpaRehearsalStore(
          () async => throw StateError('UI must not open broker/database'),
        ),
      ) {
    state = AsyncData(DongpaRehearsalView(null, const []));
  }
  int pauses = 0, starts = 0;
  void show(
    String status, {
    String? message,
    RehearsalScenario scenario = RehearsalScenario.normal,
    bool sellPriority = false,
    int cursor = 0,
    List<Map<String, Object?>> rows = const [],
  }) {
    final definition = sampleDongpaRehearsal(
      scenario: scenario,
      sellPriority: sellPriority,
    );
    state = AsyncData(
      DongpaRehearsalView(
        DongpaRehearsalSnapshot({
          'id': 'a' * 48,
          'definition': jsonEncode(definition.toJson()),
          'ledger': jsonEncode(
            DongpaLedger.initial(
              definition.config,
              definition.initialAsOf,
            ).toJson(),
          ),
          'cursor': cursor,
          'status': status,
          'message': message,
        }),
        rows,
      ),
    );
  }

  @override
  Future<void> initialize() async {
    state = AsyncData(DongpaRehearsalView(null, const []));
  }

  @override
  Future<void> create(
    RehearsalScenario scenario, {
    bool sellPriority = false,
  }) async {
    show('paused');
  }

  @override
  Future<void> start({bool continuous = true}) async {
    starts++;
    show('running');
  }

  @override
  Future<void> pause() async {
    pauses++;
    if (mounted && state.valueOrNull?.session?.status == 'running') {
      show('paused');
    }
  }

  void error() {
    state = AsyncError(StateError('disk'), StackTrace.current);
  }
}

void main() {
  setUpAll(zones.initializeTimeZones);
  testWidgets(
    'offline labels, session controls, background stop and errors need no broker',
    (t) async {
      final controller = _Controller();
      var brokerReads = 0;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaRehearsalControllerProvider.overrideWith((ref) => controller),
            activeBrokerRepositoryProvider.overrideWith((ref) async {
              brokerReads++;
              throw StateError('network forbidden');
            }),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: DongpaRehearsalCard()),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('합성 시세 15거래일'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('create-offline-rehearsal')));
      await t.pumpAndSettle();
      final start = find.byKey(const ValueKey('start-offline-rehearsal'));
      await t.ensureVisible(start);
      await t.pumpAndSettle();
      await t.tap(start);
      await t.pumpAndSettle();
      expect(controller.starts, 1);
      expect(find.textContaining('가상 시계 자동 진행 중'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pumpAndSettle();
      expect(controller.pauses, greaterThan(0));
      expect(controller.state.value!.session!.status, 'paused');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(controller.starts, 1);
      expect(find.textContaining('상태 · 정지'), findsOneWidget);
      controller.show('review', message: '비용 확인 대기');
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(start).onPressed, isNull);
      expect(find.text('비용 확인 대기'), findsOneWidget);
      controller.error();
      await t.pumpAndSettle();
      expect(find.text('검증 원장을 읽거나 저장하지 못했습니다.'), findsOneWidget);
      await t.tap(find.text('다시 읽기'));
      await t.pumpAndSettle();
      expect(find.textContaining('상태 ·'), findsNothing);
      expect(brokerReads, 0);
      expect(t.takeException(), isNull);
    },
  );
  for (final (loading, priority) in [
    (true, false),
    (false, false),
    (true, true),
    (false, true),
  ]) {
    testWidgets(
      'Today offers lazy training without an account or price state · loading $loading priority $priority',
      (tester) async {
        final pending = Completer<DongpaState>();
        final controller = _Controller();
        var created = 0, brokerReads = 0;
        final now = DateTime.utc(2026, 6, 13, 14);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dongpaRehearsalControllerProvider.overrideWith((_) {
                created++;
                return controller;
              }),
              confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
              orderAccountScopeProvider.overrideWith((_) async => null),
              kisConfigProvider.overrideWith((_) async => null),
              haltTrippedProvider.overrideWith((_) async => false),
              orderClockProvider.overrideWithValue(() => now),
              dongpaNowProvider.overrideWithValue(now),
              trackedOrdersProvider.overrideWith((_) async => []),
              accountSnapshotProvider.overrideWith((_) async => null),
              activeBrokerRepositoryProvider.overrideWith((_) async {
                brokerReads++;
                return null;
              }),
              unknownOrderResolutionProvider.overrideWith((_) async {}),
              dongpaStateProvider.overrideWith((_) async {
                if (loading) return pending.future;
                throw StateError('synthetic missing prices');
              }),
              dongpaPriceDataProvider.overrideWith(
                (_) async => throw StateError('offline'),
              ),
            ],
            child: const MaterialApp(home: Scaffold(body: TodayTab())),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(created, 0);
        final reads = brokerReads;
        final entry = find.byKey(
          ValueKey(
            priority ? 'today-attention-open-disconnected' : 'today-rehearsal',
          ),
        );
        await tester.scrollUntilVisible(
          entry,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(entry);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(RehearsalPage), findsOneWidget);
        expect(created, 1);
        expect(controller.starts, 0);
        expect(brokerReads, reads);
        expect(tester.takeException(), isNull);
        await tester.pageBack();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(TodayTab), findsOneWidget);
        expect(controller.starts, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'restored unknown receipt retains its own scenario, not the new form',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = _Controller()
        ..show(
          'review',
          scenario: RehearsalScenario.unknownReceipt,
          sellPriority: true,
          message: 'secret/path/error:12345678',
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaRehearsalControllerProvider.overrideWith((_) => controller),
          ],
          child: MaterialApp(
            builder: (_, child) => MediaQuery(
              data: const MediaQueryData(
                textScaler: TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const RehearsalPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final current = find.byKey(const ValueKey('current-rehearsal-scenario'));
      expect(tester.widget<Text>(current).data, '접수 불명 중단');
      expect(find.text('매도 우선 적용'), findsOneWidget);
      expect(find.textContaining('다시 보내지 마세요'), findsOneWidget);
      expect(find.textContaining('secret/'), findsNothing);
      expect(find.text('정상 연속 운용'), findsOneWidget);
      final selector = find.byKey(const ValueKey('rehearsal-scenario'));
      await tester.ensureVisible(selector);
      await tester.pumpAndSettle();
      await tester.tap(selector);
      await tester.pumpAndSettle();
      await tester.tap(find.text('부분 체결 중단').last);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(current).data, '접수 불명 중단');
      expect(find.textContaining('일부만 체결된 경우'), findsOneWidget);
      expect(controller.starts, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'all 15 dates remain inspectable and a corrupt row never becomes a zero fee',
    (tester) async {
      final calendar = sampleDongpaRehearsal().days;
      final rows = <Map<String, Object?>>[
        for (final day in calendar)
          {
            'trading_date': day.date,
            'phase': 'completed',
            'payload': jsonEncode({
              'source': 'synthetic-offline-fixture',
              'lines': [
                {
                  'id': 'buy:${day.date}',
                  'side': 'buy',
                  'method': 'LOC',
                  'qty': 1,
                  'price': 45.0,
                },
              ],
              'buySuppressed': false,
              'closing': {
                'source': 'synthetic-offline-fixture',
                'cashUsd': '12000',
                'qty': 1,
                'statements': [
                  ExecutionStatement(
                    orderId: 'paper-${day.date}',
                    lineId: 'buy:${day.date}',
                    date: day.date,
                    side: 'buy',
                    orderedQty: 1,
                    filledQty: 1,
                    grossUsd: day.close.toString(),
                    status: ExecutionStatus.filled,
                    costs: ExecutionCosts(
                      orderId: 'paper-${day.date}',
                      date: day.date,
                      filledQty: 1,
                      grossUsd: day.close.toString(),
                      commissionUsd: '0.02',
                      secUsd: '0',
                      otherUsd: '0',
                      source: ExecutionCostSource.paperAssumption,
                      evidence: 'offline sample',
                    ),
                  ).toJson(),
                ],
              },
              'settlement': {
                'feesUsd': '0.02',
                'realizedUsd': '-1',
                'withdrawalPlannedUsd': '0',
              },
            }),
          },
      ];
      final controller = _Controller()
        ..show('completed', cursor: 15, rows: rows);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaRehearsalControllerProvider.overrideWith((_) => controller),
          ],
          child: const MaterialApp(home: RehearsalPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(r'정산 완료 가정 비용 $0.3000'), findsOneWidget);
      expect(find.text('날짜별 근거 · 15일'), findsOneWidget);
      final first = find.byKey(
        ValueKey('rehearsal-day-${calendar.first.date}'),
      );
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(find.textContaining('실현 USD -1'), findsOneWidget);
      controller.show(
        'completed',
        cursor: 15,
        rows: [
          rows.first,
          {...rows[1], 'payload': 'secret:invalid'},
          ...rows.skip(2),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('정산 누계 비용 확인 불가'), findsOneWidget);
      expect(find.textContaining('표시 자료 손상'), findsOneWidget);
      expect(find.textContaining('실현 USD -1'), findsOneWidget);
      expect(find.textContaining('secret:'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
