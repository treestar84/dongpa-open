import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/auth/app_lock_service.dart';
import 'package:trade_bot/data/repositories/security_settings_repository.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/presentation/shell/app_shell.dart';
import 'package:trade_bot/providers/security_provider.dart';

class _FakeSecuritySettingsRepository extends SecuritySettingsRepository {
  _FakeSecuritySettingsRepository(this.settings);

  SecuritySettings settings;

  @override
  Future<SecuritySettings> load() async => settings;

  @override
  Future<void> save(SecuritySettings settings) async {
    this.settings = settings;
  }
}

class _RecoveryRepository extends _FakeSecuritySettingsRepository {
  _RecoveryRepository() : super(SecuritySettings.defaults);
  bool damaged = true;
  @override
  Future<SecuritySettings> load() async {
    if (damaged) throw const SecuritySettingsRecoveryError();
    return settings;
  }

  @override
  Future<void> save(SecuritySettings settings) async {
    await super.save(settings);
    damaged = false;
  }
}

class _RecoveryAuth extends AppLockService {
  bool succeeds = false;
  @override
  Future<bool> authenticate({required String reason}) async => succeeds;
}

// AppShell은 실제 StatefulNavigationShell을 요구하므로, 실제 탭 위젯이 끌고 오는
// 무거운 provider 그래프를 피하기 위해 단일 branch·플레이스홀더 body로 최소
// 라우터를 구성한다.
GoRouter _buildRouter() => GoRouter(
  initialLocation: '/home',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => AppShell(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/home',
              builder: (context, state) => const Center(
                child: Text(
                  'placeholder-body',
                  key: ValueKey('placeholder-body'),
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  ],
);

void main() {
  testWidgets(
    'damaged policy recovery requires authentication and restores protection',
    (tester) async {
      final repo = _RecoveryRepository();
      final auth = _RecoveryAuth();
      final router = _buildRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsRepositoryProvider.overrideWithValue(repo),
            appLockServiceProvider.overrideWithValue(auth),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('placeholder-body')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('security-settings-recover')));
      await tester.pumpAndSettle();
      expect(repo.damaged, isTrue);
      expect(find.byKey(const ValueKey('placeholder-body')), findsNothing);
      auth.succeeds = true;
      await tester.tap(find.byKey(const ValueKey('security-settings-recover')));
      await tester.pumpAndSettle();
      expect(repo.settings.appLockEnabled, isTrue);
      expect(repo.settings.screenProtectionEnabled, isTrue);
      expect(find.byKey(const ValueKey('placeholder-body')), findsOneWidget);
    },
  );
  testWidgets(
    'security settings loading or failure never exposes content; retry recovers',
    (tester) async {
      final pending = Completer<SecuritySettings>();
      var attempts = 0;
      final router = _buildRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsProvider.overrideWith((ref) {
              attempts++;
              return attempts == 1
                  ? pending.future
                  : Future.value(SecuritySettings.defaults);
            }),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('placeholder-body')), findsNothing);
      pending.completeError(StateError('settings unavailable'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('placeholder-body')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('security-settings-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('placeholder-body')), findsOneWidget);
    },
  );
  testWidgets('privacy overlay shows while backgrounded and clears on resume', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securitySettingsRepositoryProvider.overrideWithValue(
            _FakeSecuritySettingsRepository(SecuritySettings.defaults),
          ),
        ],
        child: MaterialApp.router(routerConfig: _buildRouter()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('placeholder-body')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-privacy-overlay')), findsNothing);

    // inactive/paused 진입 시 즉시 가림막이 뜬다 — 앱 잠금 설정과 무관하게
    // 항상 동작해야 한다(기본 앱 잠금 off). AppShell의 State가 직접
    // WidgetsBindingObserver이므로 didChangeAppLifecycleState를 직접
    // 호출해 라이프사이클 전이를 구동한다.
    final observer =
        tester.state(find.byType(AppShell)) as WidgetsBindingObserver;
    observer.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump();
    expect(find.byKey(const ValueKey('app-privacy-overlay')), findsOneWidget);

    observer.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const ValueKey('app-privacy-overlay')), findsNothing);
  });

  testWidgets('app lock blocks content until authentication succeeds', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      const localAuthChannel = MethodChannel('plugins.flutter.io/local_auth');
      var authResult = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        localAuthChannel,
        (call) async {
          if (call.method == 'isDeviceSupported') return true;
          if (call.method == 'authenticate') return authResult;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          localAuthChannel,
          null,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securitySettingsRepositoryProvider.overrideWithValue(
              _FakeSecuritySettingsRepository(
                const SecuritySettings(
                  appLockEnabled: true,
                  screenProtectionEnabled: true,
                ),
              ),
            ),
          ],
          child: MaterialApp.router(routerConfig: _buildRouter()),
        ),
      );
      await tester.pumpAndSettle();

      // 콜드 스타트 + 앱 잠금 on: 인증 실패 상태 → 잠금 화면(재시도 버튼)이
      // 콘텐츠 위에 떠 있다. Stack이라 콘텐츠 자체는 트리에 남지만 잠금
      // 화면이 시각적으로 덮어 스크린샷/조작을 차단한다.
      expect(find.byKey(const ValueKey('app-lock-retry')), findsOneWidget);
      expect(find.bySemanticsLabel('placeholder-body'), findsNothing);

      authResult = true;
      await tester.tap(find.byKey(const ValueKey('app-lock-retry')));
      await tester.pumpAndSettle();

      // 인증 성공 후 잠금 화면이 사라진다.
      expect(find.byKey(const ValueKey('app-lock-retry')), findsNothing);
      expect(find.byKey(const ValueKey('placeholder-body')), findsOneWidget);
      expect(find.bySemanticsLabel('placeholder-body'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });
}
