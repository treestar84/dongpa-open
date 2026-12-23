import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/notifications/notification_navigation.dart';
import 'package:trade_bot/data/notifications/notification_scheduler.dart';

void main() {
  test('notification payloads map to operating routes', () {
    expect(
      routeForDongpaNotificationPayload(DongpaNotificationKind.dailyOrder.name),
      '/today',
    );
    expect(
      routeForDongpaNotificationPayload(
        DongpaNotificationKind.brokerChecklist.name,
      ),
      '/today',
    );
    expect(
      routeForDongpaNotificationPayload(
        DongpaNotificationKind.accountReconciliation.name,
      ),
      '/account',
    );
    expect(
      routeForDongpaNotificationPayload('orderResolution|ord-73'),
      '/dashboard?section=orders&order=ord-73',
    );
    expect(
      routeForDongpaNotificationPayload('orderResolution'),
      '/dashboard?section=orders',
    );
    expect(routeForDongpaNotificationPayload('unknown'), isNull);
  });

  test('합성 계좌의 묶음 알림은 모든 주문 ID와 비식별 스코프를 보존한다', () {
    final scope = notificationScope('mock:synthetic');
    final route = Uri.parse(
      routeForDongpaNotificationPayload(
        resolutionPayload(scope, ['a+1', 'b/2']),
      )!,
    );
    expect(route.queryParametersAll['order'], ['a+1', 'b/2']);
    expect(route.queryParameters['scope'], scope);
    expect(route.toString(), isNot(contains('synthetic')));
  });

  test('navigation controller stores launch and runtime routes', () {
    final controller = DongpaNotificationNavigationController();

    controller.setLaunchPayload(
      DongpaNotificationKind.accountReconciliation.name,
    );
    expect(controller.initialLocation, '/account');

    controller.markAttached();
    controller.handleRuntimePayload(DongpaNotificationKind.dailyOrder.name);
    expect(controller.consumePendingLocation(), '/today');
    expect(controller.consumePendingLocation(), isNull);
  });
}
