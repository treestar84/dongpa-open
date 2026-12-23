import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_rehearsal_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';
import 'package:trade_bot/domain/dongpa/dongpa_settlement.dart';
import 'package:trade_bot/presentation/operations/dongpa_rehearsal_card.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_rehearsal_provider.dart';

class _Controller extends DongpaRehearsalController {
  _Controller()
    : super(
        DongpaRehearsalStore(
          () async => throw StateError('UI must not open broker/database'),
        ),
      ) {
    state = const AsyncData(DongpaRehearsalView(null, []));
  }
  int pauses = 0, starts = 0;
  final definition = sampleDongpaRehearsal();
  void show(String status, {String? message}) {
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
          'cursor': 0,
          'status': status,
          'message': message,
        }),
        [],
      ),
    );
  }

  @override
  Future<void> initialize() async {
    state = const AsyncData(DongpaRehearsalView(null, []));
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
      expect(find.textContaining('상태: 정지'), findsOneWidget);
      controller.show('review', message: '비용 확인 대기');
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(start).onPressed, isNull);
      expect(find.text('비용 확인 대기'), findsOneWidget);
      controller.error();
      await t.pumpAndSettle();
      expect(find.text('검증 원장을 읽거나 저장하지 못했습니다.'), findsOneWidget);
      await t.tap(find.text('다시 읽기'));
      await t.pumpAndSettle();
      expect(find.textContaining('상태:'), findsNothing);
      expect(brokerReads, 0);
      expect(t.takeException(), isNull);
    },
  );
}
