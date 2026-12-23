import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/broker_verification_provider.dart';
import 'package:trade_bot/providers/dongpa_close_provider.dart';
import 'package:trade_bot/presentation/history/broker_verification_page.dart';

void main() {
  testWidgets(
    'explicit query, validation, stop, persisted events and retry error',
    (t) async {
      var runs = 0;
      final controller = DongpaCloseController((active) async {
        runs++;
        return '증거 저장';
      });
      var broken = false;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            orderAccountScopeProvider.overrideWith(
              (_) async => const OrderAccountScope(
                broker: BrokerId.kis,
                accountId: 'opaque',
                environment: 'live',
              ),
            ),
            brokerVerificationControllerProvider.overrideWith(
              (_) => controller,
            ),
            operationAuditEventsProvider.overrideWith((_) async {
              if (broken) throw StateError('db closed');
              return [
                {
                  'at': '2026-10-05T01:00:00Z',
                  'stage': 'costs',
                  'event': 'failed',
                  'failure': 'authentication',
                },
              ];
            }),
          ],
          child: const MaterialApp(home: BrokerVerificationPage()),
        ),
      );
      await t.pumpAndSettle();
      expect(runs, 0);
      await t.enterText(find.byType(TextField), 'bad-date');
      await t.tap(find.text('한 번 조회 검증'));
      await t.pumpAndSettle();
      expect(runs, 0);
      expect(find.textContaining('YYYYMMDD 형식'), findsOneWidget);
      await t.enterText(find.byType(TextField), '20261002');
      await t.tap(find.text('연속 조회 검증 시작'));
      await t.pumpAndSettle();
      expect(runs, 1);
      expect(controller.state.running, true);
      await t.tap(find.text('검증 중지'));
      await t.pumpAndSettle();
      expect(controller.state.running, false);
      await t.scrollUntilVisible(
        find.text('로그 새로고침'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('인증 오류'), findsOneWidget);
      broken = true;
      await t.tap(find.text('로그 새로고침'));
      await t.pumpAndSettle();
      expect(find.textContaining('운용 로그를 읽지 못했습니다'), findsOneWidget);
    },
  );
}
