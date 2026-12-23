import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/domain/orders/order_execution_policy.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/dongpa_automation_provider.dart';
import 'package:trade_bot/presentation/operations/dongpa_automation_card.dart';
import 'package:trade_bot/presentation/shell/dongpa_session_host.dart';

class _Policies extends OrderExecutionPolicyStore {
  _Policies() : super(() => throw StateError('No actual DB in UI test'));
  OrderExecutionPolicy? approved;
  int revocations = 0;
  Completer<String>? pending;
  @override
  Future<String> approve(OrderExecutionPolicy policy, String session) async {
    approved = policy;
    return pending == null ? 'd' * 64 : pending!.future;
  }

  @override
  Future<void> revoke(String scope, {required String sessionId}) async {
    revocations++;
  }
}

void main() {
  tzdata.initializeTimeZones();
  testWidgets('Korean morning approval defaults to the upcoming US session', (
    t,
  ) async {
    final policies = _Policies();
    final controller = DongpaAutomationController(
      policies,
      (active) async => 'fixture only',
    );
    final morning = tz.TZDateTime(
      tz.getLocation('Asia/Seoul'),
      2026,
      10,
      13,
      9,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaAutomationProvider.overrideWith((ref) => controller),
          orderAccountScopeProvider.overrideWith(
            (ref) async => OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'a' * 64,
              environment: 'live',
            ),
          ),
          activeBrokerConfigStatusProvider.overrideWith(
            (ref) async => const BrokerConfigStatus(
              brokerId: BrokerId.kis,
              isConfigured: true,
              environment: 'live',
              accountMask: 'fixture-mask',
            ),
          ),
          dongpaEffectiveConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          orderClockProvider.overrideWithValue(() => toEt(morning)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: DongpaAutomationCard()),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('한도 확인·자동 주문 승인'));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      '20261013',
    );
    Future<void> preset(String id) async {
      final finder = find.byKey(ValueKey(id));
      await t.ensureVisible(finder);
      await t.pumpAndSettle();
      await t.tap(finder);
      await t.pumpAndSettle();
    }

    String field(int i) =>
        t.widget<TextField>(find.byType(TextField).at(i)).controller!.text;
    await preset('policy-days-7');
    expect(field(0), '20261019');
    await preset('policy-days-28');
    expect(field(0), '20261109');
    await preset('policy-fill-one-seed');
    expect(field(1), '2000.00');
    expect(field(2), isEmpty);
    expect(field(3), isEmpty);
    await t.enterText(find.byType(TextField).at(2), '6');
    await t.enterText(find.byType(TextField).at(3), '3');
    await t.pumpAndSettle();
    await t.ensureVisible(find.byType(CheckboxListTile));
    await t.tap(find.byType(CheckboxListTile));
    await t.pumpAndSettle();
    expect(
      t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    await preset('policy-days-1');
    expect(field(0), '20261013');
    expect(
      t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await preset('policy-fill-one-seed');
    expect(field(2), '6');
    expect(field(3), '3');
    expect(policies.approved, isNull);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'locking or backgrounding revokes order approval and resume never restarts it',
    (t) async {
      final policies = _Policies();
      var calls = 0;
      final controller = DongpaAutomationController(policies, (active) async {
        calls++;
        return 'fixture only';
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaAutomationProvider.overrideWith((ref) => controller),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DongpaSessionHost(child: SizedBox.shrink())),
          ),
        ),
      );
      await t.pumpAndSettle();
      await controller.approveAndStart(
        OrderExecutionPolicy(
          scope: 'kis:live:${'a' * 64}',
          configHash: 'b' * 64,
          firstDate: '20261013',
          lastDate: '20261013',
          dailyBuyCents: 50000,
          maxQty: 20,
          dailyOrders: 5,
          approvedAt: DateTime(2026, 10, 13),
        ),
      );
      await t.pumpAndSettle();
      expect(controller.state.running, isTrue);
      expect(calls, 1);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pumpAndSettle();
      expect(controller.state.running, isFalse);
      expect(policies.revocations, 1);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      await controller.tick();
      expect(controller.state.running, isFalse);
      expect(calls, 1);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'automatic orders require explicit filled limits and consent, then can stop',
    (t) async {
      final policies = _Policies();
      var calls = 0;
      final controller = DongpaAutomationController(policies, (active) async {
        calls++;
        return 'fixture only';
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaAutomationProvider.overrideWith((ref) => controller),
            orderAccountScopeProvider.overrideWith(
              (ref) async => OrderAccountScope(
                broker: BrokerId.kis,
                accountId: 'a' * 64,
                environment: 'live',
              ),
            ),
            activeBrokerConfigStatusProvider.overrideWith(
              (ref) async => const BrokerConfigStatus(
                brokerId: BrokerId.kis,
                isConfigured: true,
                environment: 'live',
                accountMask: 'fixture-mask',
              ),
            ),
            dongpaEffectiveConfigProvider.overrideWith(
              (ref) async => DongpaConfig.defaultConfig,
            ),
            orderClockProvider.overrideWithValue(
              () => DateTime(2026, 10, 5, 15, 40),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: DongpaAutomationCard()),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(calls, 0);
      await t.tap(find.text('한도 확인·자동 주문 승인'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '승인하고 시작'))
            .onPressed,
        isNull,
      );
      await t.enterText(find.byType(TextField).at(0), '20261009');
      await t.enterText(find.byType(TextField).at(1), '500.001');
      await t.enterText(find.byType(TextField).at(2), '20');
      await t.enterText(find.byType(TextField).at(3), '5');
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await t.tap(find.text('승인하고 시작'));
      await t.pumpAndSettle();
      expect(policies.approved, isNull);
      expect(find.textContaining('소수점 두 자리'), findsOneWidget);
      await t.enterText(find.byType(TextField).at(1), '500');
      await t.pump();
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await t.tap(find.text('승인하고 시작'));
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(policies.approved!.dailyBuyCents, 50000);
      expect(policies.approved!.maxQty, 20);
      await t.tap(find.text('자동 주문 중지'));
      await t.pumpAndSettle();
      expect(controller.state.running, isFalse);
      expect(policies.revocations, 1);
      expect(t.takeException(), isNull);
    },
  );
  test(
    'stop during policy persistence revokes without starting; errors stop future ticks',
    () async {
      final policies = _Policies()..pending = Completer<String>();
      var calls = 0;
      final controller = DongpaAutomationController(policies, (active) async {
        calls++;
        throw StateError('injected');
      });
      final policy = OrderExecutionPolicy(
        scope: 'kis:live:${'a' * 64}',
        configHash: 'b' * 64,
        firstDate: '20261005',
        lastDate: '20261005',
        dailyBuyCents: 100,
        maxQty: 1,
        dailyOrders: 1,
        approvedAt: DateTime(2026, 10, 5),
      );
      final starting = controller.approveAndStart(policy);
      controller.stop();
      policies.pending!.complete('c' * 64);
      await expectLater(starting, throwsA(anything));
      expect(calls, 0);
      expect(policies.revocations, 1);
      policies.pending = null;
      await controller.approveAndStart(policy);
      expect(calls, 1);
      expect(controller.state.running, isFalse);
      await controller.tick();
      expect(calls, 1);
      controller.dispose();
    },
  );
}
