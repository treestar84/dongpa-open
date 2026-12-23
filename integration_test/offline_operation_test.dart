import 'capital_safety_scenario.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/providers/dongpa_automation_provider.dart';
import 'package:trade_bot/providers/dongpa_close_provider.dart';
import 'package:trade_bot/presentation/shell/dongpa_session_host.dart';
import 'package:trade_bot/presentation/operations/dongpa_close_card.dart';

class _NoBrokerHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Offline QA forbids HTTP clients');
}

class _LifecycleTrace with WidgetsBindingObserver {
  final states = <String>[];
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      states.add(state.name);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _NoBrokerHttp();
  tz.initializeTimeZones();
  testWidgets('isolated Android SQLite transaction and foreground session navigation', (
    t,
  ) async {
    final trace = _LifecycleTrace();
    binding.addObserver(trace);
    addTearDown(() => binding.removeObserver(trace));
    final path =
        '${await getDatabasesPath()}/offline-qa-${DateTime.now().microsecondsSinceEpoch}.db';
    final db = await AppDatabase.open(path: path);
    try {
      expect(await db.getVersion(), 13);
      await runCapitalSafetyScenario(db, '$path.no-legacy');
      debugPrint(
        'CAPITAL_SAFETY_PASS: scoped policy, aggregate budget, SQL rollback, duplicate, restore, expiry; HTTP disabled',
      );
      await expectLater(
        db.transaction((tx) async {
          await tx.insert('order_execution_policy_active', {
            'scope': 'fixture',
            'policy_id': 'fixture',
            'session_id': 'fixture',
          });
          throw StateError('injected rollback');
        }),
        throwsStateError,
      );
      expect(await db.query('order_execution_policy_active'), isEmpty);
      var calls = 0;
      final close = DongpaCloseController((active) async {
        calls++;
        return '오프라인 검증 $calls회 · 실제 API/주문 없음';
      });
      final orders = DongpaAutomationController(
        OrderExecutionPolicyStore(() async => db),
        (active) async => 'offline',
      );
      final show = ValueNotifier(true);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaCloseControllerProvider.overrideWith((ref) => close),
            dongpaAutomationProvider.overrideWith((ref) => orders),
          ],
          child: MaterialApp(
            home: DongpaSessionHost(
              child: Scaffold(
                appBar: AppBar(title: const Text('동파 오프라인 기기 검증')),
                body: ValueListenableBuilder<bool>(
                  valueListenable: show,
                  builder: (context, value, _) => Column(
                    children: [
                      TextButton(
                        onPressed: () => show.value = !show.value,
                        child: const Text('화면 이동'),
                      ),
                      if (value)
                        const Expanded(
                          child: SingleChildScrollView(
                            child: DongpaCloseCard(),
                          ),
                        )
                      else
                        const Text('다른 화면 · 세션 유지 확인'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(calls, 0);
      await t.tap(find.text('일말 자동 확인 시작'));
      await t.pumpAndSettle();
      expect(
        close.state.running,
        isTrue,
        reason:
            'calls=$calls lifecycle=${binding.lifecycleState} events=${trace.states} message=${close.state.message}',
      );
      await t.tap(find.text('화면 이동'));
      await t.pumpAndSettle();
      expect(
        close.state.running,
        isTrue,
        reason:
            'calls=$calls lifecycle=${binding.lifecycleState} events=${trace.states} message=${close.state.message}',
      );
      await close.tick();
      expect(calls, 2);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(close.state.running, isFalse);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(calls, 2);
      await t.tap(find.text('화면 이동'));
      await t.pumpAndSettle();
      expect(find.text('자동 확인 정지'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      show.dispose();
    } finally {
      await db.close();
      await deleteDatabase(path);
    }
  });
}
