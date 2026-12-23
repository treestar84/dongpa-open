import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'notification_scheduler.dart';

const dongpaDefaultNotificationRoute = '/today';

String notificationScope(String accountKey) =>
    sha256.convert(utf8.encode(accountKey)).toString();

String resolutionPayload(String scope, List<String> ids) => Uri(
  path: 'orderResolution',
  queryParameters: {'scope': scope, 'order': ids},
).toString();

String? routeForDongpaNotificationPayload(String? payload) {
  final resolution = DongpaNotificationKind.orderResolution.name;
  if (payload != null && payload.startsWith('$resolution?')) {
    final uri = Uri.tryParse(payload);
    final scope = uri?.queryParameters['scope'];
    final ids = uri?.queryParametersAll['order'];
    if (scope == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(scope) ||
        ids == null ||
        ids.isEmpty ||
        ids.any((id) => id.isEmpty)) {
      return null;
    }
    return Uri(
      path: '/dashboard',
      queryParameters: {'section': 'orders', 'scope': scope, 'order': ids},
    ).toString();
  }
  if (payload == resolution) return '/dashboard?section=orders';
  if (payload != null && payload.startsWith('$resolution|')) {
    final id = payload.substring(resolution.length + 1);
    return Uri(
      path: '/dashboard',
      queryParameters: {'section': 'orders', if (id.isNotEmpty) 'order': id},
    ).toString();
  }
  if (payload == DongpaNotificationKind.dailyOrder.name) return '/today';
  if (payload == DongpaNotificationKind.brokerChecklist.name) return '/today';
  if (payload == DongpaNotificationKind.accountReconciliation.name) {
    return '/account';
  }
  return null;
}

class DongpaNotificationNavigationController extends ChangeNotifier {
  String _initialLocation = dongpaDefaultNotificationRoute;
  String? _pendingLocation;
  var _attached = false;

  String get initialLocation => _initialLocation;

  void setLaunchPayload(String? payload) {
    final route = routeForDongpaNotificationPayload(payload);
    if (route == null) return;
    _initialLocation = route;
  }

  void handleRuntimePayload(String? payload) {
    final route = routeForDongpaNotificationPayload(payload);
    if (route == null) return;
    handleRoute(route);
  }

  /// 알림 payload 외의 진입 경로(앱 아이콘 quick actions 등)가 특정 라우트로
  /// 이동해야 할 때 쓰는 범용 진입점. 아직 라우터가 붙기 전(콜드 스타트)이면
  /// 초기 위치로, 이미 붙은 뒤(실행 중)면 대기 위치로 반영해 알림 payload와
  /// 동일한 두 경로(콜드/런타임)를 모두 커버한다.
  void handleRoute(String route) {
    if (_attached) {
      _pendingLocation = route;
      notifyListeners();
    } else {
      _initialLocation = route;
    }
  }

  void markAttached() {
    _attached = true;
  }

  String? consumePendingLocation() {
    final location = _pendingLocation;
    _pendingLocation = null;
    return location;
  }
}
