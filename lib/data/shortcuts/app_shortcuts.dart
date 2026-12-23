import 'package:quick_actions/quick_actions.dart';

import '../../core/logger.dart';

const dongpaTodayOrderShortcutType = 'today_order';
const dongpaAccountShortcutType = 'account';

/// 앱 아이콘 길게 눌러 나오는 quick action 항목 정의. 순서가 곧 표시 순서다.
// icon은 네이티브 리소스(xcassets/drawable)를 참조하므로, 별도 아이콘 에셋을
// 추가하기 전까지는 지정하지 않는다(플랫폼 기본 표시로 폴백).
const dongpaShortcutItems = [
  ShortcutItem(type: dongpaTodayOrderShortcutType, localizedTitle: '오늘 주문'),
  ShortcutItem(type: dongpaAccountShortcutType, localizedTitle: '계좌'),
];

/// quick action의 shortcutType을 라우트 경로로 변환한다. 알림 payload
/// 라우팅([routeForDongpaNotificationPayload])과 동일한 대상 화면을 쓰되
/// 진입 트리거가 다르므로 별도 매핑을 둔다.
String? routeForDongpaShortcutType(String? type) {
  if (type == dongpaTodayOrderShortcutType) return '/today';
  if (type == dongpaAccountShortcutType) return '/account';
  return null;
}

/// quick actions 플러그인을 초기화하고 숏컷 2종을 등록한다. [onShortcutRoute]는
/// 콜드 스타트(앱이 숏컷으로 막 실행됨)와 실행 중(백그라운드에서 숏컷 탭) 양쪽
/// 모두에서 quick_actions의 단일 콜백을 통해 호출된다 — 플랫폼이 두 경우를
/// 구분하지 않고 동일 콜백으로 전달하므로 여기서도 분기하지 않는다.
Future<void> bootstrapAppShortcuts({
  required void Function(String route) onShortcutRoute,
  QuickActions? quickActions,
}) async {
  try {
    final actions = quickActions ?? const QuickActions();
    actions.initialize((shortcutType) {
      final route = routeForDongpaShortcutType(shortcutType);
      if (route != null) onShortcutRoute(route);
    });
    await actions.setShortcutItems(dongpaShortcutItems);
  } catch (e, stackTrace) {
    appLogger.w('앱 아이콘 quick actions 초기화 실패', error: e, stackTrace: stackTrace);
  }
}
