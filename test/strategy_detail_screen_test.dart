// StrategyDetailScreen 구조 스모크 테스트(운용 탭 재설계 실행 순서 4번 D단계).
// 각 카드의 내부 로직은 breakout_ui_test.dart/bond_sgov_card_test.dart/
// operations_tab_test.dart/dongpa_live_order_section_test.dart가 이미
// 커버하므로, 여기서는 (1) 동파 V2가 공통 골격 없이 예외 처리되는지,
// (2) 4세그먼트가 렌더되고 전환이 실제로 동작하는지, (3) OperationsMode에
// 따라 설정 세그먼트의 DsExpandable 접힘/펼침이 달라지는지만 검증한다.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa_v2/dongpa_v2_engine.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_types.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/currency_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_v2_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

const _dongpaMobileSummary = DongpaMobileSummary(
  season: 1,
  buyCount: 0,
  stopLossCount: 0,
  seasonRealizedPnl: 0,
  seasonRealizedBuyPnlRate: 0,
  seasonRealizedCapitalPnlRate: 0,
  unrealizedPnl: 0,
  unrealizedBuyPnlRate: 0,
  unrealizedCapitalPnlRate: 0,
);

DongpaState _fakeDongpaState() => DongpaState(
  records: const [],
  prices: const [],
  currentMode: 'SF',
  currentCapital: 10000,
  totalRealizedPnl: 0,
  holdingQty: 0,
  cashBalance: 10000,
  totalAssets: 10000,
  boardSummary: const DongpaBoardSummary(
    assetPnlRate: 0,
    openPositionCount: 0,
    pendingPositionCount: 0,
    todayStopLossCount: 0,
    totalHoldQty: 0,
    totalBuyAmount: 0,
  ),
  mobileSummary: _dongpaMobileSummary,
  mobileView: const DongpaMobileView(
    asOfDate: '2026-07-25',
    previousTradingDate: '2026-07-24',
    season: 1,
    tradingDay: 1,
    holdingQty: 0,
    orderCards: [],
    pendingPositions: [],
    yesterdayFills: [],
    seasonSummary: _dongpaMobileSummary,
    cumulativeSummary: DongpaCumulativeSummary(
      totalRealizedPnl: 0,
      unrealizedPnl: 0,
      totalAssets: 10000,
      assetPnlRate: 0,
    ),
  ),
  orderLines: const [],
  mergedOrderLines: const [],
  weekModes: const [],
);

const _mockKisConfig = KisConfig(
  environment: 'mock',
  appkey: 'appkey',
  appsecret: 'secret',
  accountNo: '12345678',
  accountProductCode: '01',
);

/// dongpa_soxl 상세 화면을 마운트한다. 4세그먼트 공통 골격 + Dongpa 전용
/// 카드(라이브 주문 섹션 포함)가 필요로 하는 provider를 모두 오버라이드한다.
Future<void> _pumpDongpaDetail(
  WidgetTester tester, {
  OperationsMode mode = OperationsMode.custom,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongpaStateProvider.overrideWith((ref) async => _fakeDongpaState()),
        dongpaConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaPriceDataProvider.overrideWith(
          (ref) async => const DongpaPriceData(
            prices: [('2026-07-24', 42)],
            rsiPrices: [('2026-07-24', 50)],
            symbolPrices: {},
            fetchedAt: '2026-07-25T00:00:00Z',
          ),
        ),
        kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
        accountSnapshotProvider.overrideWith((ref) async => null),
        strategyAllocationsProvider.overrideWith(
          (ref) async => defaultAllocations(13000),
        ),
        strategyRunStatesProvider.overrideWith(
          (ref) async => [
            const StrategyRunState(
              strategyId: 'dongpa_soxl',
              mode: 'operating',
              notes: [],
            ),
          ],
        ),
        operationsModeProvider.overrideWith((ref) => mode),
      ],
      child: const MaterialApp(
        home: StrategyDetailScreen(strategyId: 'dongpa_soxl'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _switchSegment(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('동파 V2는 공통 골격 없이 DongpaV2OperationView를 예외 처리한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(700, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = DongpaV2Settings(
      startDate: DateTime(2025, 1, 2),
      initialCapital: 10000,
      periods: [DongpaV2ConfigPeriod.standardDefault],
    );
    final state = const DongpaV2Engine().build(
      settings: settings,
      prices: [
        DongpaV2PriceBar(date: DateTime(2024, 12, 31), close: 100),
        DongpaV2PriceBar(date: DateTime(2025, 1, 2), close: 100),
        DongpaV2PriceBar(date: DateTime(2025, 1, 3), close: 99),
      ],
      rsiPrices: const [],
      suppliedWeeklyRsi: [
        (DateTime(2024, 12, 21), DateTime(2024, 12, 27), 55),
        (DateTime(2024, 12, 28), DateTime(2025, 1, 3), 56),
      ],
      asOfDate: DateTime(2025, 1, 3),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaV2SettingsProvider.overrideWith((ref) async => settings),
          dongpaV2StateProvider.overrideWith((ref) async => state),
          usdKrwRateProvider.overrideWith(
            (ref) => UsdKrwRateInfo(
              rate: 1300,
              source: 'scenario mock',
              fetchedAt: DateTime(2025, 1, 2),
            ),
          ),
        ],
        child: const MaterialApp(
          home: StrategyDetailScreen(strategyId: dongpaV2StrategyId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('동파 V2 · Shadow'), findsOneWidget);
    // 공통 골격(4세그먼트 탭)이 없다 — 세그먼트 라벨이 전혀 렌더되지 않는다.
    expect(find.text('개요'), findsNothing);
    expect(find.text('계획·주문'), findsNothing);
  });

  testWidgets('dongpa_soxl: 4세그먼트가 렌더되고 전환하면 다른 카드가 보인다', (tester) async {
    await _pumpDongpaDetail(tester);

    // 4세그먼트 라벨이 모두 있다.
    for (final label in const ['개요', '계획·주문', '모니터링', '설정']) {
      expect(find.text(label), findsOneWidget);
    }

    // 기본은 개요.
    expect(
      find.byKey(const PageStorageKey('strategy-detail-overview')),
      findsOneWidget,
    );
    expect(
      find.byKey(const PageStorageKey('strategy-detail-orders')),
      findsNothing,
    );

    await _switchSegment(tester, '계획·주문');
    expect(
      find.byKey(const PageStorageKey('strategy-detail-orders')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('live-dongpa-operation-status')),
      findsOneWidget,
    );

    await _switchSegment(tester, '모니터링');
    expect(
      find.byKey(const PageStorageKey('strategy-detail-monitoring')),
      findsOneWidget,
    );
    // DongpaDataCard와 HistoryAuditTab 감사 요약이 같은 라벨을 함께 쓴다.
    expect(find.text('마지막 가격일'), findsNWidgets(2));

    await _switchSegment(tester, '설정');
    expect(
      find.byKey(const PageStorageKey('strategy-detail-settings')),
      findsOneWidget,
    );
    // 설정 세그먼트는 DongpaConfigCard 필드가 많아 길다 — StrategySettingsPanel은
    // 목록 하단이라 ListView 가상화로 아직 빌드되지 않았을 수 있으므로 스크롤
    // 해서 빌드를 유도한다.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('strategy-settings-editor')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.byKey(const ValueKey('strategy-settings-editor')),
      findsOneWidget,
    );
  });

  testWidgets('dongpa_soxl: 실데이터 분량 가격 이력이어도 모니터링 세그먼트가 오버플로우 없이 렌더된다', (
    tester,
  ) async {
    // 실기기 화면 비율(휴대폰) + 다량의 가격 이력으로, DongpaDataCard가
    // 고정 높이로 얹혀 있으면 재현되는 레이아웃 오버플로우를 검증한다.
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final manyPrices = [
      for (var i = 0; i < 60; i++) ('2026-05-${(i % 28) + 1}', 40.0 + i),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaStateProvider.overrideWith((ref) async => _fakeDongpaState()),
          dongpaConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          dongpaPriceDataProvider.overrideWith(
            (ref) async => DongpaPriceData(
              prices: manyPrices,
              rsiPrices: manyPrices,
              symbolPrices: const {},
              fetchedAt: '2026-07-25T00:00:00Z',
            ),
          ),
          kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
          accountSnapshotProvider.overrideWith((ref) async => null),
          strategyAllocationsProvider.overrideWith(
            (ref) async => defaultAllocations(13000),
          ),
          strategyRunStatesProvider.overrideWith(
            (ref) async => [
              const StrategyRunState(
                strategyId: 'dongpa_soxl',
                mode: 'operating',
                notes: [],
              ),
            ],
          ),
          operationsModeProvider.overrideWith((ref) => OperationsMode.custom),
        ],
        child: const MaterialApp(
          home: StrategyDetailScreen(strategyId: 'dongpa_soxl'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _switchSegment(tester, '모니터링');

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const PageStorageKey('strategy-detail-monitoring')),
      findsOneWidget,
    );
  });

  testWidgets('OperationsMode.simple이면 설정 카드가 접히고, custom이면 펼쳐진다', (
    tester,
  ) async {
    await _pumpDongpaDetail(tester, mode: OperationsMode.simple);
    await _switchSegment(tester, '설정');

    // 접힌 상태 — 내부 폼 필드는 아직 트리에 없다.
    expect(
      find.byKey(const ValueKey('dongpa-config-initial-capital')),
      findsNothing,
    );
    expect(find.text('동파 설정'), findsOneWidget);
    expect(find.text('고급 운용'), findsOneWidget);

    await tester.tap(find.text('동파 설정'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('dongpa-config-initial-capital')),
      findsOneWidget,
    );
  });

  testWidgets('breakout_soxl 상세 화면도 4세그먼트를 공유한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          breakoutConfigProvider.overrideWith(
            (ref) async => BreakoutConfig.defaultConfig,
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => const BreakoutState(
              rows: [],
              orderLines: [],
              holdingQty: 0,
              unitCount: 0,
              avgEntryPrice: 0,
              stopPrice: 0,
              cashBalance: 13000,
              evaluationAmount: 0,
              totalAssets: 13000,
              totalRealizedPnl: 0,
              tradeCount: 0,
              stopLossCount: 0,
            ),
          ),
          strategyRunStatesProvider.overrideWith(
            (ref) async => const [
              StrategyRunState(
                strategyId: 'breakout_soxl',
                mode: 'preview_only',
                notes: [],
              ),
            ],
          ),
          regimeConfirmationProvider.overrideWith(
            (ref) async => const RegimeConfirmation(
              rawLevel: RegimeLevel.defensive,
              resolvedLevel: RegimeLevel.defensive,
              isConfirmed: true,
              confirmDays: 3,
            ),
          ),
          dongpaStateProvider.overrideWith(
            (ref) => Future.value(_fakeDongpaState()),
          ),
          kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
          strategyAllocationsProvider.overrideWith(
            (ref) async => defaultAllocations(13000),
          ),
          operationsModeProvider.overrideWith((ref) => OperationsMode.custom),
        ],
        child: const MaterialApp(
          home: StrategyDetailScreen(strategyId: 'breakout_soxl'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in const ['개요', '계획·주문', '모니터링', '설정']) {
      expect(find.text(label), findsOneWidget);
    }
    await _switchSegment(tester, '설정');
    expect(find.byKey(const ValueKey('breakout-config-card')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('strategy-settings-editor')),
      findsOneWidget,
    );
  });
}
