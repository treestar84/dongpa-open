import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/logger.dart';
import 'presentation/shell/dongpa_session_host.dart';
import 'data/notifications/notification_navigation.dart';
import 'data/notifications/notification_scheduler.dart';
import 'domain/config/notification_settings.dart';
import 'presentation/account/account_tab.dart';
import 'presentation/guide/guide_entry.dart';
import 'presentation/guide/operating_guide_screen.dart';
import 'presentation/history/review_tab.dart';
import 'presentation/design_system/design_system_preview_screen.dart';
import 'presentation/indicators/market_signals_tab.dart';
import 'presentation/market/market_tab.dart';
import 'presentation/operations/operations_tab.dart';
import 'presentation/settings/settings_tab.dart';
import 'presentation/shell/app_shell.dart';
import 'presentation/theme/app_theme.dart';
import 'presentation/today/today_tab.dart';
import 'providers/event_notification_provider.dart';
import 'providers/notification_provider.dart';

GoRouter createTradeRouter({String initialLocation = '/today'}) => GoRouter(
  initialLocation: initialLocation,
  routes: [
    GoRoute(
      path: '/design-system',
      builder: (context, state) => const DesignSystemPreviewScreen(),
    ),
    GoRoute(path: '/history', redirect: (context, state) => '/dashboard'),
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => DongpaSessionHost(
        child: AppShell(
          shell: shell,
          guideOpen: state.uri.path == operatingGuidePath,
        ),
      ),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/today',
              builder: (context, state) => const TodayTab(),
              routes: [
                GoRoute(
                  path: 'guide',
                  builder: (_, _) => const OperatingGuideScreen(),
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/dashboard',
              builder: (context, state) => ReviewTab(
                section: state.uri.queryParameters['section'],
                orderId: state.uri.queryParameters.containsKey('scope')
                    ? null
                    : state.uri.queryParameters['order'],
                noticeScope: state.uri.queryParameters['scope'],
                fromAccount: state.uri.queryParameters['from'] == 'account',
                dongpaDay: state.uri.queryParameters['dongpaDay'],
                noticeOrders: state.uri.queryParametersAll['order'] ?? const [],
                unconfirmed:
                    state.uri.queryParameters['filter'] == 'unconfirmed',
              ),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/market',
              builder: (context, state) => const MarketTab(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/insights',
              builder: (context, state) => const MarketSignalsTab(),
            ),
            GoRoute(
              path: '/indicators',
              builder: (context, state) => const MarketSignalsTab(
                initialSection: MarketSignalsSection.symbol,
              ),
            ),
            GoRoute(
              path: '/macro',
              builder: (context, state) => const MarketSignalsTab(
                initialSection: MarketSignalsSection.macro,
              ),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/operations',
              builder: (context, state) => const OperationsTab(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/account',
              builder: (context, state) => const AccountTab(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/settings',
              builder: (context, state) => const SettingsTab(),
            ),
          ],
        ),
      ],
    ),
  ],
);

class TradeApp extends StatefulWidget {
  const TradeApp({
    super.key,
    this.notificationNavigation,
    this.enableNotificationScheduleSync = true,
  });

  final DongpaNotificationNavigationController? notificationNavigation;
  final bool enableNotificationScheduleSync;

  @override
  State<TradeApp> createState() => _TradeAppState();
}

class _TradeAppState extends State<TradeApp> {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    final notificationNavigation = widget.notificationNavigation;
    _router = createTradeRouter(
      initialLocation:
          notificationNavigation?.initialLocation ??
          dongpaDefaultNotificationRoute,
    );
    notificationNavigation?.markAttached();
    notificationNavigation?.addListener(_handleNotificationNavigation);
  }

  @override
  void dispose() {
    widget.notificationNavigation?.removeListener(
      _handleNotificationNavigation,
    );
    _router.dispose();
    super.dispose();
  }

  void _handleNotificationNavigation() {
    final location = widget.notificationNavigation?.consumePendingLocation();
    if (location == null) return;
    _router.go(location);
  }

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp.router(
      title: '동파 트레이더',
      theme: AppTheme.dark,
      routerConfig: _router,
      debugShowCheckedModeBanner: false,
    );
    if (!widget.enableNotificationScheduleSync) return app;
    return _NotificationScheduleSync(child: _EventNotificationSync(child: app));
  }
}

/// 이벤트 구동 즉시 알림 3종(보호 장치/주문 해소/시세 stale) 훅을 앱
/// 루트에서 1회 배선한다. [_NotificationScheduleSync]와 동일한 이유로
/// 위젯 트리 최상단에 둔다 — 특정 화면에 있을 때만 감시되면 그 화면을
/// 벗어난 사이의 이벤트를 놓치기 때문이다. watch만 하고 화면에는 아무것도
/// 그리지 않는다(report-only 부수효과 전용).
class _EventNotificationSync extends ConsumerWidget {
  const _EventNotificationSync({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(protectionAlertHookProvider);
    ref.watch(orderResolutionAlertHookProvider);
    ref.watch(priceStaleAlertHookProvider);
    return child;
  }
}

class _NotificationScheduleSync extends ConsumerStatefulWidget {
  const _NotificationScheduleSync({required this.child});

  final Widget child;

  @override
  ConsumerState<_NotificationScheduleSync> createState() =>
      _NotificationScheduleSyncState();
}

class _NotificationScheduleSyncState
    extends ConsumerState<_NotificationScheduleSync> {
  String? _lastSyncSignature;
  var _syncing = false;

  @override
  Widget build(BuildContext context) {
    final settingsValue = ref.watch(notificationSettingsProvider);
    final settings = settingsValue.valueOrNull;
    final profileValue = settings?.enabled != true
        ? null
        : settings?.accountReconciliationReminder == true
        ? ref.watch(accountAwareNotificationProfileProvider)
        : ref.watch(notificationProfileProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sync(settingsValue, profileValue);
    });

    return widget.child;
  }

  Future<void> _sync(
    AsyncValue<NotificationSettings> settingsValue,
    AsyncValue<DongpaNotificationProfile>? profileValue,
  ) async {
    if (_syncing) return;
    final settings = settingsValue.valueOrNull;
    if (settings == null) return;
    if (settings.enabled && profileValue?.hasValue != true) return;

    final profile = profileValue?.valueOrNull;
    final signature = '${settings.toJson()}|${_profileSignature(profile)}';
    if (_lastSyncSignature == signature) return;

    _lastSyncSignature = signature;
    _syncing = true;
    try {
      await ref
          .read(notificationSchedulerProvider)
          .reschedule(settings, profile: profile);
    } catch (e, stackTrace) {
      appLogger.w('알림 스케줄 동기화 실패', error: e, stackTrace: stackTrace);
    } finally {
      _syncing = false;
    }
  }

  String _profileSignature(DongpaNotificationProfile? profile) {
    if (profile == null) return 'none';
    return [
      profile.dailyOrderActive,
      profile.brokerChecklistActive,
      profile.accountReconciliationActive,
    ].join(',');
  }
}
