import 'dart:async';
import '../../core/us_market_hours.dart';
import '../../core/time.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/error.dart';
import '../../domain/orders/order_reconciliation.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/config/security_settings.dart';
import '../../providers/broker_provider.dart';
import '../../providers/orders_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/indicator_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/macro_provider.dart';
import '../../providers/market_provider.dart';
import '../../providers/paper_provider.dart';
import '../../providers/security_provider.dart';
import '../indicators/market_signals_tab.dart';
import '../theme/colors.dart';
import '../widgets/currency_toggle_button.dart';
import 'app_bottom_nav.dart';
import 'app_drawer.dart';
import 'app_section_labels.dart';
import 'nav_state.dart';

/// 백그라운드 진입 후 이 시간 이상 지나 복귀하면 앱 잠금이 재인증을 요구한다.
const _appLockReentryThreshold = Duration(seconds: 60);

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell, this.guideOpen = false});

  final StatefulNavigationShell shell;
  final bool guideOpen;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  /// 백그라운드/전환 중 잔고 등 민감정보가 태스크 스위처 스냅샷에 노출되지
  /// 않도록 하는 단색 가림막. inactive/paused 진입 시 즉시 표시하고
  /// resumed에서 제거한다 — 앱 잠금 설정과 무관하게 항상 동작한다.
  bool _showPrivacyOverlay = false;

  /// 앱 잠금(생체인증)이 콘텐츠를 차단 중인지 여부. 이 세션에서 아직
  /// 인증하지 않았으면 콜드 스타트에도 true로 시작해 민감정보가 한 프레임도
  /// 새지 않게 한다.
  bool _authenticated = false;
  bool _authenticating = false;
  bool _recoveringSecurity = false;
  String? _securityRecoveryError;
  String? _authError;
  DateTime? _backgroundedAt;
  Timer? _marketClock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _marketClock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (_backgroundedAt != null) return;
      final displayed = ref.read(dongpaNowProvider), now = DateTime.now();
      if (!isSameEtDay(displayed, now) ||
          usEquityOrderSession(displayed) != usEquityOrderSession(now)) {
        ref.invalidate(dongpaNowProvider);
      }
    });
    // 페이퍼 모드일 때만(기본 off) 최신 종가로 미체결 큐를 앱 진입 시 1회
    // 정산한다. 날짜 멱등이므로 재진입해도 안전하고, 실패해도 화면을 막지
    // 않는다(에러 무시).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(paperSettleOnEntryProvider.future).catchError((_) => 0);
      _runReconciliation();
    });
  }

  /// 재시작 대사 — 실경로 계좌의 브로커 실상태와 로컬 감사 기록을 대조한다.
  /// 위험 델타(미기록 체결·결과불명)는 서비스가 HALT를 트립한다. 트리거
  /// 조회 실패는 홈에서 마지막 조회 시각과 함께 표시한다.
  Future<void> _runReconciliation({bool force = false}) async {
    final service = ref.read(orderReconciliationServiceProvider);
    var checking = false;
    try {
      final repo = await ref.read(activeBrokerRepositoryProvider.future);
      if (repo == null ||
          !mounted ||
          !identical(service, ref.read(orderReconciliationServiceProvider))) {
        return;
      }
      if (repo.isMock) return;
      ref.read(foregroundReconciliationCountProvider.notifier).state++;
      checking = true;
      final report = await service.run(repo, force: force);
      if (report == null ||
          !mounted ||
          !identical(service, ref.read(orderReconciliationServiceProvider))) {
        return;
      }
      ref.read(lastReconcileReportProvider.notifier).state = report;
      ref.invalidate(brokerObservationProvider);
      ref.invalidate(trackedOrdersProvider);
      if (report.requiresHalt) ref.invalidate(haltTrippedProvider);
    } catch (_) {
      if (mounted &&
          identical(service, ref.read(orderReconciliationServiceProvider))) {
        ref.read(lastReconcileReportProvider.notifier).state = ReconcileReport(
          asOf: DateTime.now(),
          findings: const [],
          queryFailed: true,
          failureReason: '계좌 연결이나 주문 기록을 읽지 못했습니다.',
        );
      }
    } finally {
      if (checking &&
          mounted &&
          identical(service, ref.read(orderReconciliationServiceProvider))) {
        ref.read(foregroundReconciliationCountProvider.notifier).state--;
      }
    }
  }

  @override
  void dispose() {
    _marketClock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgroundedAt ??= DateTime.now();
        if (!_showPrivacyOverlay) setState(() => _showPrivacyOverlay = true);
        break;
      case AppLifecycleState.resumed:
        final backgroundedAt = _backgroundedAt;
        _backgroundedAt = null;
        // The operating date (and everything derived from it — price
        // freshness, order session, etc.) is only recomputed when
        // dongpaNowProvider changes. Without this, an app left open
        // overnight keeps using the timestamp from before backgrounding.
        ref.invalidate(dongpaNowProvider);
        ref.invalidate(accountSnapshotProvider);
        _runReconciliation(force: backgroundedAt != null);
        final settings = ref.read(securitySettingsProvider).valueOrNull;
        final elapsedLongEnough =
            backgroundedAt != null &&
            DateTime.now().difference(backgroundedAt) >=
                _appLockReentryThreshold;
        final relock = settings?.appLockEnabled == true && elapsedLongEnough;
        setState(() {
          _showPrivacyOverlay = false;
          if (relock) _authenticated = false;
        });
        break;
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _authenticate() async {
    if (!mounted || _authenticating) return;
    setState(() {
      _authenticating = true;
      _authError = null;
    });
    final ok = await ref
        .read(appLockServiceProvider)
        .authenticate(reason: '앱 잠금 해제를 위해 인증이 필요합니다');
    if (!mounted) return;
    setState(() {
      _authenticating = false;
      if (ok) {
        _authenticated = true;
      } else {
        _authError = '인증에 실패했습니다';
      }
    });
  }

  Future<void> _recoverSecuritySettings() async {
    if (_recoveringSecurity) return;
    setState(() {
      _recoveringSecurity = true;
      _securityRecoveryError = null;
    });
    try {
      final recovered = await ref
          .read(securitySettingsRepositoryProvider)
          .recover(authentication: ref.read(appLockServiceProvider));
      if (!mounted) return;
      if (recovered) {
        _authenticated = true;
        ref.invalidate(securitySettingsProvider);
      } else {
        _securityRecoveryError = '기기 인증을 완료해야 복구할 수 있습니다.';
      }
    } catch (_) {
      if (mounted) _securityRecoveryError = '보안 설정을 저장하지 못했습니다. 다시 시도하세요.';
    } finally {
      if (mounted) setState(() => _recoveringSecurity = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(securitySettingsProvider);

    ref.listen<AsyncValue<SecuritySettings>>(securitySettingsProvider, (
      previous,
      next,
    ) {
      final settings = next.valueOrNull;
      if (settings == null) return;
      ref
          .read(screenProtectionChannelProvider)
          .setEnabled(settings.screenProtectionEnabled);
      if (!settings.appLockEnabled && !_authenticated) {
        setState(() => _authenticated = true);
      }
    });

    // Unknown security settings cannot authorize showing financial content.
    if (settingsAsync.isLoading || settingsAsync.hasError) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: settingsAsync.hasError
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('보안 설정을 확인할 수 없습니다.'),
                    TextButton(
                      key: const ValueKey('security-settings-retry'),
                      onPressed: _recoveringSecurity
                          ? null
                          : () => ref.invalidate(securitySettingsProvider),
                      child: const Text('다시 확인'),
                    ),
                    if (settingsAsync.error is SecuritySettingsRecoveryError)
                      TextButton(
                        key: const ValueKey('security-settings-recover'),
                        onPressed: _recoveringSecurity
                            ? null
                            : _recoverSecuritySettings,
                        child: Text(
                          _recoveringSecurity ? '확인 중…' : '기기 인증으로 보호 설정 복구',
                        ),
                      ),
                    if (_securityRecoveryError != null)
                      Text(_securityRecoveryError!),
                  ],
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    final settings = settingsAsync.requireValue;
    return _buildShell(context, settings);
  }

  Widget _buildShell(BuildContext context, SecuritySettings settings) {
    final idx = widget.shell.currentIndex;
    final shell = widget.shell;
    final showingDetail =
        ref.watch(strategyDetailOpenProvider) || widget.guideOpen;
    final locked = settings.appLockEnabled && !_authenticated;

    if (locked && !_authenticating && _authError == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _authenticate());
    }

    return Stack(
      children: [
        ExcludeSemantics(
          excluding: locked || _showPrivacyOverlay,
          child: ExcludeFocus(
            excluding: locked || _showPrivacyOverlay,
            child: IgnorePointer(
              ignoring: locked || _showPrivacyOverlay,
              child: Scaffold(
                backgroundColor: AppColors.background,
                appBar: showingDetail
                    ? null
                    : AppBar(
                        toolbarHeight: 56,
                        backgroundColor: AppColors.background,
                        elevation: 0,
                        scrolledUnderElevation: 0,
                        leading: Builder(
                          builder: (ctx) => IconButton(
                            icon: const Icon(Icons.menu, size: 22),
                            tooltip: '메뉴',
                            onPressed: () => Scaffold.of(ctx).openDrawer(),
                          ),
                        ),
                        title: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _BrokerTitleBadge(
                              shortName: ref
                                  .watch(confirmedBrokerProvider)
                                  .when(
                                    skipLoadingOnRefresh: false,
                                    data: (broker) => broker.shortName,
                                    loading: () => '확인 중',
                                    error: (_, _) => '미확인',
                                  ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _buildTitle(idx, ref),
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        actions: [
                          ..._buildActions(ref, idx),
                          if (idx != 6)
                            IconButton(
                              tooltip: '설정',
                              icon: const Icon(Icons.settings_outlined),
                              onPressed: () => shell.goBranch(6),
                            ),
                        ],
                        bottom: const PreferredSize(
                          preferredSize: Size.fromHeight(1),
                          child: Divider(height: 1, color: AppColors.border),
                        ),
                      ),
                drawer: AppDrawer(currentIndex: idx),
                body: shell,
                bottomNavigationBar: showingDetail
                    ? null
                    : AppBottomNav(
                        currentIndex: idx,
                        onTap: (i) =>
                            shell.goBranch(i, initialLocation: i == idx),
                      ),
              ),
            ),
          ),
        ),
        if (_showPrivacyOverlay) const _PrivacyOverlay(),
        if (locked)
          _AppLockScreen(
            authenticating: _authenticating,
            error: _authError,
            onRetry: _authenticate,
          ),
      ],
    );
  }

  String _buildTitle(int idx, WidgetRef ref) {
    const tabs = appTabLabels;
    final tab = tabs[idx];
    final sub = switch (idx) {
      3 => marketSignalsLabel(ref.watch(marketSignalsSectionProvider)),
      4 =>
        ref.watch(strategyWorkspaceProvider) == StrategyWorkspace.loops
            ? '작은루프'
            : '큰루프',
      5 => accountLabel(ref.watch(accountSectionProvider)),
      _ => null,
    };
    return sub != null ? '$tab  ›  $sub' : tab;
  }

  List<Widget> _buildActions(WidgetRef ref, int idx) => switch (idx) {
    1 => [
      const CurrencyToggleButton(),
      IconButton(
        icon: const Icon(Icons.refresh),
        tooltip: '저장된 기록 새로고침',
        onPressed: () {
          ref.invalidate(trackedOrdersProvider);
          ref.invalidate(recentCancellationsProvider);
          ref.invalidate(brokerObservationProvider);
          ref.invalidate(dongpaPriceDataProvider);
          ref.invalidate(dongpaStateProvider);
        },
      ),
    ],
    2 => [
      IconButton(
        icon: const Icon(Icons.refresh),
        tooltip: '새로고침',
        onPressed: () {
          ref.invalidate(marketWatchSnapshotProvider);
          ref.invalidate(selectedMarketChartBarsProvider);
          ref.invalidate(selectedMarketRealtimeEventsProvider);
        },
      ),
    ],
    3 => [
      IconButton(
        icon: const Icon(Icons.refresh),
        tooltip: '새로고침',
        onPressed: () {
          ref.invalidate(selectedMarketPairProvider);
          ref.invalidate(selectedMarketChartBarsProvider);
          ref.invalidate(fredConfigProvider);
          ref.invalidate(fredApiRepositoryProvider);
          ref.invalidate(macroDashboardProvider);
        },
      ),
    ],
    4 => [
      IconButton(
        icon: const Icon(Icons.refresh),
        tooltip: '새로고침',
        onPressed: () {
          ref.invalidate(dongpaStateProvider);
          ref.invalidate(accountSnapshotProvider);
          ref.invalidate(strategyRunStatesProvider);
        },
      ),
    ],
    5 => [const CurrencyToggleButton()],
    _ => <Widget>[],
  };
}

/// 앱바 타이틀 앞에 붙는 현재 브로커 배지. 계좌 컨텍스트를 즉시 인지할 수
/// 있도록 하되 기존 타이틀 스타일을 압도하지 않게 작게 유지한다.
class _BrokerTitleBadge extends StatelessWidget {
  const _BrokerTitleBadge({required this.shortName});

  final String shortName;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        shortName,
        style: const TextStyle(
          color: AppColors.accentLight,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// 백그라운드/전환 중 태스크 스위처 스냅샷에 잔고 등이 노출되지 않도록
/// 콘텐츠 전체를 덮는 단색 가림막.
class _PrivacyOverlay extends StatelessWidget {
  const _PrivacyOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      key: const ValueKey('app-privacy-overlay'),
      child: ColoredBox(
        color: AppColors.background,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.candlestick_chart_outlined,
                size: 40,
                color: AppColors.accentLight.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 10),
              const Text(
                '동파법',
                style: TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 앱 잠금 설정이 켜져 있을 때 인증 성공까지 콘텐츠를 차단하는 화면.
class _AppLockScreen extends StatelessWidget {
  const _AppLockScreen({
    required this.authenticating,
    required this.error,
    required this.onRetry,
  });

  final bool authenticating;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: AppColors.background,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_outline,
                  size: 44,
                  color: AppColors.accentLight,
                ),
                const SizedBox(height: 14),
                const Text(
                  '앱 잠금',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 20),
                if (authenticating)
                  const CircularProgressIndicator()
                else ...[
                  if (error != null) ...[
                    Text(
                      error!,
                      style: const TextStyle(
                        color: AppColors.statusError,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  ElevatedButton.icon(
                    key: const ValueKey('app-lock-retry'),
                    onPressed: onRetry,
                    icon: const Icon(Icons.fingerprint, size: 18),
                    label: const Text('인증하기'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      shape: const RoundedRectangleBorder(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
