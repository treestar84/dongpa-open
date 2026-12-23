import 'dart:async';
import 'package:trade_bot/presentation/shell/dongpa_session_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/providers/dongpa_close_provider.dart';
import 'package:trade_bot/presentation/operations/dongpa_close_card.dart';

void main() {
  test('single flight and revoked session cannot confirm after stop', () async {
    final pending = Completer<void>();
    var calls = 0, commits = 0;
    final controller = DongpaCloseController((active) async {
      calls++;
      await pending.future;
      if (active()) commits++;
      return 'done';
    });
    final first = controller.start();
    await Future<void>.delayed(Duration.zero);
    await controller.tick();
    controller.stop();
    pending.complete();
    await first;
    expect(calls, 1);
    expect(commits, 0);
    expect(controller.state.running, isFalse);
    controller.dispose();
  });
  test('one shot and disposal revoke active operation', () async {
    final controller = DongpaCloseController((active) async => '완료');
    await controller.start(repeat: false);
    expect(controller.state.running, isFalse);
    expect(controller.state.message, '완료');
    controller.dispose();
  });
  testWidgets(
    'explicit start, background pause, navigation dispose and no automatic resume',
    (t) async {
      var calls = 0;
      final controller = DongpaCloseController((active) async {
        calls++;
        return '마감 대기';
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dongpaCloseControllerProvider.overrideWith((ref) => controller),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: DongpaSessionHost(
                child: SingleChildScrollView(child: DongpaCloseCard()),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(calls, 0);
      await t.tap(find.text('일말 자동 확인 시작'));
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(controller.state.running, isTrue);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(controller.state.running, isFalse);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(calls, 1);
      await t.tap(find.text('일말 자동 확인 시작'));
      await t.pumpAndSettle();
      expect(calls, 2);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );
}
