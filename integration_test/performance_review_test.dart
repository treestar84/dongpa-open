import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trade_bot/data/repositories/broker_selection_store.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/presentation/history/review_tab.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

import '../test/support/review_history.dart';
import '../test/support/review_ledger.dart';

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Offline review');
}

class _LocalSelection extends BrokerSelectionStore {
  @override
  Future<BrokerId?> load() async => BrokerId.kis;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _Offline();

  testWidgets(
    'Follow monthly PNL, common date, cost exception, two saved days and a decision without an account',
    (t) async {
      final router = GoRouter(
        initialLocation: '/dashboard?section=performance',
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (context, state) => Scaffold(
              body: SafeArea(
                child: ReviewTab(section: state.uri.queryParameters['section']),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      final simulation = reviewState(reviewExample());
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            brokerSelectionStoreProvider.overrideWithValue(_LocalSelection()),
            orderAccountScopeProvider.overrideWith((_) async => null),
            dongpaStateProvider.overrideWith((_) async => simulation),
            regimeDecisionProvider.overrideWith(
              (_) async => throw StateError('offline'),
            ),
            dailyPerformanceHistoryProvider.overrideWith(
              (_) async => [
                reviewDay('2026-12-04'),
                reviewDay('2026-12-24', assets: 10120, qty: 27),
              ],
            ),
            bigloopPlanHistoryProvider.overrideWith(
              (_) async => [
                reviewPlan(1, decision: DateTime.utc(2026, 12, 27, 15)),
              ],
            ),
            bigloopDialHistoryProvider.overrideWith((_) async => []),
          ],
          child: MaterialApp.router(routerConfig: router, theme: AppTheme.dark),
        ),
      );
      Future<void> settle() async {
        await t.pump();
        await t.pumpAndSettle(const Duration(milliseconds: 100));
      }

      Future<void> tap(Finder target) async {
        await Scrollable.ensureVisible(t.element(target), alignment: .4);
        await settle();
        await t.tap(target);
        await settle();
      }

      Future<void> tapKey(String key) => tap(find.byKey(ValueKey(key)));
      await settle();
      expect(find.textContaining('계산 2026-12-24'), findsOneWidget);
      expect(find.textContaining('저장 종가 2026-12-28'), findsOneWidget);
      await tap(find.text('구간 손익'));
      await tapKey('exits-2026-12');
      expect(find.text('2026-12 청산 근거'), findsOneWidget);
      await tap(find.text('2026-11-27 · S11 D11 · SF'));
      expect(find.text('계산 근거'), findsOneWidget);
      await tap(find.text('범위 해제 · 전체 원장'));
      await tap(find.byTooltip('이전 관측일'));
      await tapKey('inspect-day');
      expect(find.text('2026-12-08 관측·청산'), findsOneWidget);
      await tapKey('inspect-cost-issues');
      expect(find.text('비용 차이·확인 불가'), findsOneWidget);
      expect(find.textContaining('기록 차이 0.01 USD'), findsOneWidget);
      await tap(find.text('저장 기록'));
      await tapKey('compare-2026-12-24');
      await tapKey('compare-2026-12-04');
      expect(find.text(r'+$120.00'), findsOneWidget);
      await tap(find.text('결정 이력'));
      expect(find.textContaining('2026-12-28 00:00 KST'), findsOneWidget);
      await tap(find.textContaining('플랜 승인'));
      expect(find.text('60.00%'), findsNWidgets(2));
      expect(find.text('사유 기록 없음'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
