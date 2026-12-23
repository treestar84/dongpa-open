// VerificationPage 위젯 테스트. 성과 통계·구성 스윕·페이퍼 세션 카드 3개를
// 조건부로 호스팅하는지, 그리고 전략 탭 고급 섹션의 진입 타일 탭이
// VerificationPage를 push하는지 검증한다. 카드 내부 로직은 각 카드 단위
// 테스트가 담당하므로 여기서는 호스팅·진입 배선만 확인한다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/paper/paper_session_models.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/presentation/verification/verification_page.dart';
import 'package:trade_bot/providers/backtest_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/paper_provider.dart';

BacktestStats _stats({int tradeCount = 8}) => BacktestStats(
  totalReturnRate: 0.1234,
  cagr: 0.15,
  sharpe: 1.2,
  sortino: 1.5,
  calmar: 2.1,
  maxDrawdownRate: 0.08,
  maxDrawdownDays: 12,
  sqn: 2.34,
  meanProfitPValue: 0.01,
  profitFactor: 1.8,
  winRate: 0.6,
  maxConsecutiveWins: 4,
  maxConsecutiveLosses: 2,
  tradeCount: tradeCount,
);

final _priceData = DongpaPriceData(
  prices: const [('2022-01-03', 100), ('2022-01-04', 101)],
  rsiPrices: const [('2022-01-03', 90), ('2022-01-04', 88)],
  symbolPrices: const {
    'SOXL': [('2022-01-03', 100), ('2022-01-04', 101)],
  },
);

Future<void> _pumpPage(
  WidgetTester tester, {
  required String dongpaMode,
  required int tradeCount,
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 1800));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongpaBacktestStatsProvider.overrideWith(
          (ref) async => _stats(tradeCount: tradeCount),
        ),
        dailyPerformanceHistoryProvider.overrideWith((ref) async => const []),
        dongpaConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaPriceDataProvider.overrideWith((ref) async => _priceData),
        strategyRunStatesProvider.overrideWith(
          (ref) async => [
            StrategyRunState(
              strategyId: 'dongpa_soxl',
              mode: dongpaMode,
              notes: const [],
            ),
          ],
        ),
        paperWalletProvider.overrideWith(
          (ref) async => const PaperWallet(cashUsd: 9000, holdings: {}),
        ),
        paperQueueProvider.overrideWith((ref) async => const <PaperOrder>[]),
        paperFillHistoryProvider.overrideWith(
          (ref) async => const <PaperFillReport>[],
        ),
      ],
      child: const MaterialApp(home: VerificationPage()),
    ),
  );
  await tester.pumpAndSettle();
}

/// 고급 섹션 진입 타일 push 테스트용 StrategyDetailScreen(dongpa_soxl) 펌프.
/// 계산·스토어를 건드리지 않도록 핵심 provider는 완료되지 않는 future로
/// 로딩 상태에 고정하고, KIS 설정은 미구성으로 둔다. 진입 카드
/// ([_VerificationEntryCard], 계획·주문 세그먼트의 DongpaLiveOrderSection
/// 안에 있다)만 렌더되면 된다.
Future<void> _pumpOperations(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(800, 1800));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongpaStateProvider.overrideWith(
          (ref) => Completer<DongpaState>().future,
        ),
        dongpaPriceDataProvider.overrideWith(
          (ref) => Completer<DongpaPriceData>().future,
        ),
        dongpaConfigProvider.overrideWith(
          (ref) => Completer<DongpaConfig>().future,
        ),
        strategyRunStatesProvider.overrideWith(
          (ref) => Completer<List<StrategyRunState>>().future,
        ),
        kisConfigProvider.overrideWith((ref) async => null),
        activeBrokerRepositoryProvider.overrideWith((ref) async => null),
      ],
      child: const MaterialApp(
        home: StrategyDetailScreen(strategyId: 'dongpa_soxl'),
      ),
    ),
  );
  // 핵심 provider가 로딩 상태로 고정돼 CircularProgressIndicator가 계속
  // 돌기 때문에 pumpAndSettle 대신 고정 pump로 프레임만 진행한다.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('page hosts all three cards when each is visible', (
    tester,
  ) async {
    await _pumpPage(tester, dongpaMode: 'paper_enabled', tradeCount: 8);

    expect(find.widgetWithText(AppBar, '검증·시뮬레이션'), findsOneWidget);
    expect(find.byKey(const ValueKey('backtest-stats-card')), findsOneWidget);
    expect(find.text('구성 스윕'), findsOneWidget);
    expect(find.byKey(const ValueKey('paper-session-card')), findsOneWidget);
  });

  testWidgets(
    'page renders with only always-on sweep card when others are collapsed',
    (tester) async {
      await _pumpPage(tester, dongpaMode: 'operating', tradeCount: 0);

      expect(find.widgetWithText(AppBar, '검증·시뮬레이션'), findsOneWidget);
      // 성과 통계는 트레이드 0건, 페이퍼는 paper_enabled가 아니라 접힌다.
      expect(find.byKey(const ValueKey('backtest-stats-card')), findsNothing);
      expect(find.byKey(const ValueKey('paper-session-card')), findsNothing);
      // 구성 스윕은 조건 없이 항상 렌더된다.
      expect(find.text('구성 스윕'), findsOneWidget);
    },
  );

  testWidgets('advanced section entry tile pushes VerificationPage', (
    tester,
  ) async {
    await _pumpOperations(tester);

    // 계획·주문 세그먼트로 전환하면 DongpaLiveOrderSection과 그 안의
    // 검증·시뮬레이션 진입 카드가 렌더된다.
    await tester.tap(find.text('계획·주문'));
    await tester.pump();

    final entry = find.byKey(const ValueKey('open-verification-page'));
    expect(entry, findsOneWidget);
    expect(find.byType(VerificationPage), findsNothing);

    // 운용 안내가 늘어나도 실제 사용자처럼 스크롤하여 버튼을 누른다.
    await tester.ensureVisible(entry);
    await tester.pump();
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(VerificationPage), findsOneWidget);
    expect(find.widgetWithText(AppBar, '검증·시뮬레이션'), findsOneWidget);
  });
}
