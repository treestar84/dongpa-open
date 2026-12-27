import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/bondief/bond_ief_config.dart';
import 'package:trade_bot/domain/bondief/bond_ief_types.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_config.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/gold_gld/gold_gld_config.dart';
import 'package:trade_bot/domain/gold_gld/gold_gld_types.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/providers/bondief_provider.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/gold_gld_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart'
    show accountSnapshotProvider;

import 'support/fake_path_provider.dart';

final _fixedNow = DateTime(2026, 7, 25, 9);

const _mobileSummary = DongpaMobileSummary(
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

DongpaState _fakeTqqqState({
  List<DongpaOrderLine> orderLines = const [],
  String currentMode = 'SF',
}) => DongpaState(
  records: const [],
  prices: const [],
  currentMode: currentMode,
  currentCapital: 8000,
  totalRealizedPnl: 25,
  holdingQty: 10,
  cashBalance: 4000,
  totalAssets: 8025,
  boardSummary: const DongpaBoardSummary(
    assetPnlRate: 0,
    openPositionCount: 0,
    pendingPositionCount: 0,
    todayStopLossCount: 0,
    totalHoldQty: 10,
    totalBuyAmount: 400,
  ),
  mobileSummary: _mobileSummary,
  mobileView: const DongpaMobileView(
    asOfDate: '2026-07-23',
    previousTradingDate: '2026-07-22',
    season: 1,
    tradingDay: 1,
    holdingQty: 10,
    orderCards: [],
    pendingPositions: [],
    yesterdayFills: [],
    seasonSummary: _mobileSummary,
    cumulativeSummary: DongpaCumulativeSummary(
      totalRealizedPnl: 25,
      unrealizedPnl: 0,
      totalAssets: 8025,
      assetPnlRate: 0,
    ),
  ),
  lastPriceDate: '2026-07-23',
  orderLines: orderLines,
  mergedOrderLines: const [],
  weekModes: const [],
);

/// 큰루프 OrderCoordinator 게이팅 테스트용 — 큰 매수 주문 하나를 가진 동파V1
/// 상태(bigloopCoordinationProvider가 예수금 경합을 계산할 때 쓰인다).
DongpaState _dongpaSoxlStateWithLargeBuy() => DongpaState(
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
  mobileSummary: _mobileSummary,
  mobileView: const DongpaMobileView(
    asOfDate: '2026-07-23',
    previousTradingDate: '2026-07-22',
    season: 1,
    tradingDay: 1,
    holdingQty: 0,
    orderCards: [],
    pendingPositions: [],
    yesterdayFills: [],
    seasonSummary: _mobileSummary,
    cumulativeSummary: DongpaCumulativeSummary(
      totalRealizedPnl: 0,
      unrealizedPnl: 0,
      totalAssets: 10000,
      assetPnlRate: 0,
    ),
  ),
  orderLines: const [
    DongpaOrderLine(
      orderType: 'BUY_LOC',
      price: 100,
      qty: 1000,
      sourceDate: '2026-07-23',
    ),
  ],
  mergedOrderLines: const [],
  weekModes: const [],
);

class _RecordingRepo implements BrokerAccountRepository {
  final List<Map<String, String>> submitted = [];

  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => true;
  @override
  String get accountNo => 'FAKE';
  @override
  Future<AccountBalance> getBalance() async => throw UnimplementedError();
  @override
  Future<List<PendingOrder>> getPendingOrders() async => const [];
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => const [];
  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async => throw UnimplementedError();
  @override
  Future<double> getUsdKrwRate() async => 1300;
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async => const OrderableAmount(
    currency: 'USD',
    orderableAmountUsd: 999999,
    maxOrderableQty: 999999,
    exchangeRate: 1350,
  );

  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    submitted.add({
      'symbol': symbol,
      'side': side,
      'qty': qty,
      'price': price,
      'method': method,
    });
    return const OrderSubmitResult(orderNo: 'OK', orderTime: 't');
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async => throw UnimplementedError();
}

Future<void> _pumpDongpaTqqqOperations(
  WidgetTester tester, {
  String runMode = 'preview_only',
  List<DongpaOrderLine> orderLines = const [],
  List<Override> extraOverrides = const [],
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 2200));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongpaNowProvider.overrideWithValue(_fixedNow),
        orderClockProvider.overrideWithValue(() => _fixedNow),
        dongpaTqqqConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaTqqqStateProvider.overrideWith(
          (ref) async => _fakeTqqqState(orderLines: orderLines),
        ),
        // 큰루프 coordinator가 형제 슬리브(dongpa_soxl/bond_sgov/bond_ief/
        // gold_gld)도 함께 조회한다 — 실제 스토어를 그대로 두면
        // pumpAndSettle이 완결을 놓쳐 fail-open으로 새어나간다.
        dongpaStateProvider.overrideWith(
          (ref) async => _fakeTqqqState(orderLines: const []),
        ),
        breakoutStateProvider.overrideWith(
          (ref) async => const BreakoutState(
            rows: [],
            orderLines: [],
            holdingQty: 0,
            unitCount: 0,
            avgEntryPrice: 0,
            stopPrice: 0,
            cashBalance: 0,
            evaluationAmount: 0,
            totalAssets: 0,
            totalRealizedPnl: 0,
            tradeCount: 0,
            stopLossCount: 0,
          ),
        ),
        bondSgovConfigProvider.overrideWith(
          (ref) async => const BondSgovConfig(),
        ),
        bondSgovStateProvider.overrideWith(
          (ref) async => const BondSgovState(
            holdingQty: 0,
            avgCost: 0,
            evaluationAmount: 0,
            totalDividends: 0,
            orderLines: [],
          ),
        ),
        bondIefConfigProvider.overrideWith(
          (ref) async => const BondIefConfig(),
        ),
        bondIefStateProvider.overrideWith(
          (ref) async => const BondIefState(
            holdingQty: 0,
            avgCost: 0,
            evaluationAmount: 0,
            totalDividends: 0,
            orderLines: [],
          ),
        ),
        goldGldConfigProvider.overrideWith(
          (ref) async => const GoldGldConfig(),
        ),
        goldGldStateProvider.overrideWith(
          (ref) async => const GoldGldState(
            holdingQty: 0,
            avgCost: 0,
            evaluationAmount: 0,
            orderLines: [],
          ),
        ),
        strategyRunStatesProvider.overrideWith(
          (ref) async => [
            StrategyRunState(
              strategyId: 'dongpa_tqqq',
              mode: runMode,
              notes: const [],
            ),
          ],
        ),
        // extraOverrides를 맨 뒤에 둬 앞서 넣은 형제 슬리브 기본값(예:
        // dongpaStateProvider 빈 상태)을 필요 시 덮어쓸 수 있게 한다.
        ...extraOverrides,
      ],
      child: const MaterialApp(
        home: StrategyDetailScreen(strategyId: 'dongpa_tqqq'),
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dongpa_tqqq_card_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  testWidgets('보유·자본·실현손익이 요약 카드에 표시된다', (tester) async {
    await _pumpDongpaTqqqOperations(tester);
    await _switchSegment(tester, '모니터링');

    expect(
      find.byKey(const ValueKey('dongpa-tqqq-summary-card')),
      findsOneWidget,
    );
    expect(find.text('10주'), findsOneWidget);
    expect(find.text('\$8000.00'), findsOneWidget);
    expect(find.text('\$25.00'), findsOneWidget);
    expect(find.text('안전(SF)'), findsOneWidget);
  });

  testWidgets('preview_only에서는 승인 버튼이 비활성화된다', (tester) async {
    await _pumpDongpaTqqqOperations(
      tester,
      orderLines: const [
        DongpaOrderLine(
          orderType: 'BUY_LOC',
          price: 60,
          qty: 5,
          sourceDate: '2026-07-23',
        ),
      ],
    );
    await _switchSegment(tester, '계획·주문');

    expect(
      find.byKey(const ValueKey('dongpa-tqqq-order-preview-blocked')),
      findsOneWidget,
    );
    final approve = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const ValueKey('dongpa-tqqq-order-approve')),
        matching: find.byType(InkWell),
      ),
    );
    expect(approve.onTap, isNull);
  });

  testWidgets('paper_enabled에서는 승인 버튼이 활성화된다', (tester) async {
    await _pumpDongpaTqqqOperations(
      tester,
      runMode: 'paper_enabled',
      orderLines: const [
        DongpaOrderLine(
          orderType: 'BUY_LOC',
          price: 60,
          qty: 5,
          sourceDate: '2026-07-23',
        ),
      ],
    );
    await _switchSegment(tester, '계획·주문');

    expect(
      find.byKey(const ValueKey('dongpa-tqqq-order-preview-blocked')),
      findsNothing,
    );
    final approve = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const ValueKey('dongpa-tqqq-order-approve')),
        matching: find.byType(InkWell),
      ),
    );
    expect(approve.onTap, isNotNull);
  });

  testWidgets('큰루프 coordinator가 예수금 경합으로 0주 조정하면 제출을 차단한다', (tester) async {
    final repo = _RecordingRepo();
    await _pumpDongpaTqqqOperations(
      tester,
      runMode: 'paper_enabled',
      orderLines: const [
        DongpaOrderLine(
          orderType: 'BUY_LOC',
          price: 60,
          qty: 10,
          sourceDate: '2026-07-23',
        ),
      ],
      extraOverrides: [
        dongpaStateProvider.overrideWith(
          (ref) async => _dongpaSoxlStateWithLargeBuy(),
        ),
        accountSnapshotProvider.overrideWith(
          (ref) async => AccountSnapshot(
            environment: 'mock',
            fetchedAt: _fixedNow,
            balance: const AccountBalance(
              cashUsd: 1000,
              totalEvalUsd: 0,
              unrealizedPnlUsd: 0,
              positions: [],
            ),
            pendingOrders: const [],
            filledOrders: const [],
          ),
        ),
        activeBrokerConfigStatusProvider.overrideWith(
          (ref) async => const BrokerConfigStatus(
            brokerId: BrokerId.kis,
            isConfigured: true,
            environment: 'mock',
            accountMask: '1234',
          ),
        ),
        orderSubmissionRepositoryProvider.overrideWith(
          (ref, strategyId) async => repo,
        ),
      ],
    );
    await _switchSegment(tester, '계획·주문');

    final submitFinder = find.byKey(
      const ValueKey('dongpa-tqqq-order-approve'),
    );
    expect(submitFinder, findsOneWidget);
    await tester.ensureVisible(submitFinder);
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('dongpa-tqqq-order-confirm-submit')),
    );
    await tester.pumpAndSettle();

    expect(repo.submitted, isEmpty);
    expect(find.textContaining('예수금 부족'), findsOneWidget);
  });
}
