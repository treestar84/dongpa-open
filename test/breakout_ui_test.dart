import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/breakout/breakout_simulator.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/bondief/bond_ief_config.dart';
import 'package:trade_bot/domain/bondief/bond_ief_types.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_config.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';
import 'package:trade_bot/domain/breakout/breakout_types.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/gold_gld/gold_gld_config.dart';
import 'package:trade_bot/domain/gold_gld/gold_gld_types.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/presentation/operations/strategy_detail_screen.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/bondief_provider.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/breakout_provider.dart';
import 'package:trade_bot/providers/gold_gld_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

BreakoutState _fakeBreakoutState() => BreakoutState(
  rows: [
    BreakoutSimRow(
      date: DateTime(2026, 5, 15),
      close: 44,
      n: 1.234,
      channelHigh: 45,
      channelLow: 40,
      exitChannelLow: 41,
      signal: BreakoutSignal.entry,
      unitCount: 0,
      holdingQty: 0,
      avgEntryPrice: 0,
      stopPrice: 0,
      cashBalance: 13000,
      evaluationAmount: 0,
      totalAssets: 13000,
      tradeCount: 0,
    ),
  ],
  orderLines: const [
    BreakoutOrderLine(
      orderType: 'MOC 매수',
      price: 44,
      qty: 5,
      reason: '진입: 20일 채널 돌파',
      sourceDate: '2026-05-15',
    ),
  ],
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
  lastPriceDate: '2026-05-15',
  lastClose: 44,
  lastN: 1.234,
);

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

/// 큰루프 OrderCoordinator 게이팅 테스트용 — SOXL 매도 라인 하나를 가진
/// 동파 상태(bigloopCoordinationProvider가 dongpa loop을 읽을 때 쓰인다).
DongpaState _dongpaStateWithSoxlSell() => DongpaState(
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
    asOfDate: '2026-05-15',
    previousTradingDate: '2026-05-14',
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
  orderLines: const [
    DongpaOrderLine(
      orderType: 'SELL_LOC',
      price: 44,
      qty: 3,
      sourceDate: '2026-05-14',
    ),
  ],
  mergedOrderLines: const [],
  weekModes: const [],
);

/// dongpa_tqqq(M4 위험 슬리브 다변화) coordinator 조회용 빈 상태 — 이 파일의
/// 관심사가 아니므로 주문 라인 없이 고정한다.
DongpaState _dongpaTqqqEmptyState() => DongpaState(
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
    asOfDate: '2026-05-15',
    previousTradingDate: '2026-05-14',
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
  }) async => throw UnimplementedError();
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

const _mockKisConfig = KisConfig(
  environment: 'mock',
  appkey: 'appkey',
  appsecret: 'secret',
  accountNo: '12345678',
  accountProductCode: '01',
);

Future<void> _pumpBreakoutOperations(
  WidgetTester tester, {
  String breakoutMode = 'preview_only',
  RegimeLevel regimeLevel = RegimeLevel.defensive,
  List<Override> extraOverrides = const [],
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 2200));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...extraOverrides,
        breakoutConfigProvider.overrideWith(
          (ref) async => BreakoutConfig.defaultConfig,
        ),
        breakoutStateProvider.overrideWith((ref) async => _fakeBreakoutState()),
        strategyRunStatesProvider.overrideWith(
          (ref) async => [
            const StrategyRunState(
              strategyId: 'dongpa_soxl',
              mode: 'operating',
              notes: [],
            ),
            StrategyRunState(
              strategyId: 'breakout_soxl',
              mode: breakoutMode,
              notes: const [],
            ),
          ],
        ),
        regimeConfirmationProvider.overrideWith(
          (ref) async => RegimeConfirmation(
            rawLevel: regimeLevel,
            resolvedLevel: regimeLevel,
            isConfirmed: true,
            confirmDays: 3,
          ),
        ),
        dongpaStateProvider.overrideWith(
          (ref) => Completer<DongpaState>().future,
        ),
        kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
        // 설정 세그먼트의 StrategySettingsPanel(사다리 컨트롤)이 함께
        // 마운트되므로 배분 provider도 오버라이드해 실제 스토어 I/O를 피한다.
        strategyAllocationsProvider.overrideWith(
          (ref) async => defaultAllocations(13000),
        ),
        // custom 모드로 고정해 설정 카드가 DsExpandable로 접히지 않게 한다.
        operationsModeProvider.overrideWith((ref) => OperationsMode.custom),
      ],
      child: const MaterialApp(
        home: StrategyDetailScreen(strategyId: 'breakout_soxl'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 4세그먼트 탭(개요/계획·주문/모니터링/설정)을 [label]로 전환한다.
Future<void> _switchSegment(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  test('breakout engine builds pending MOC buy from a channel breakout', () {
    // 25봉 평탄(40) + 마지막 봉 돌파(50) → 진입 신호 → 다음-거래일 MOC 매수 예정.
    final prices = <(DateTime, double)>[];
    var day = DateTime(2026, 4, 1);
    for (var i = 0; i < 25; i++) {
      prices.add((day, 40));
      day = day.add(const Duration(days: 1));
    }
    prices.add((day, 50));

    final state = buildBreakoutState(
      BreakoutConfig(startDate: DateTime(2026, 4, 1), initialCapital: 13000),
      prices,
      day,
    );

    expect(state.rows, isNotEmpty);
    expect(state.rows.last.signal, BreakoutSignal.entry);
    expect(state.orderLines, isNotEmpty);
    expect(state.orderLines.first.orderType, contains('매수'));
  });

  testWidgets(
    'breakout strategy renders config/data/order cards and blocks preview submit',
    (tester) async {
      await _pumpBreakoutOperations(tester);
      await _switchSegment(tester, '설정');

      expect(
        find.byKey(const ValueKey('breakout-config-card')),
        findsOneWidget,
      );
      expect(find.text('돌파매매 설정'), findsOneWidget);

      // 레짐 배지 표시 + defensive → 신규 진입 유의 상태 배지.
      expect(
        find.byKey(const ValueKey('breakout-regime-badge')),
        findsOneWidget,
      );
      expect(find.text('신규 진입 유의'), findsOneWidget);

      // 동파 설정 카드는 돌파 선택 시 나타나지 않는다(문구 격리).
      expect(find.text('동파법 설정'), findsNothing);

      await _switchSegment(tester, '모니터링');
      expect(find.byKey(const ValueKey('breakout-data-card')), findsOneWidget);

      await _switchSegment(tester, '계획·주문');
      expect(find.byKey(const ValueKey('breakout-order-card')), findsOneWidget);

      // preview_only → 주문 전송 차단 안내 + 제출 버튼 비활성.
      expect(
        find.byKey(const ValueKey('breakout-order-preview-blocked')),
        findsOneWidget,
      );
      final submit = tester.widget<InkWell>(
        find.descendant(
          of: find.byKey(const ValueKey('breakout-order-submit')),
          matching: find.byType(InkWell),
        ),
      );
      expect(submit.onTap, isNull);
    },
  );

  testWidgets('paper_enabled 상태에서 제출 버튼→확인→submitOrder 호출(MOC)', (
    tester,
  ) async {
    final repo = _RecordingRepo();
    await _pumpBreakoutOperations(
      tester,
      breakoutMode: 'paper_enabled',
      extraOverrides: [
        orderSubmissionRepositoryProvider.overrideWith(
          (ref, strategyId) async => repo,
        ),
        activeBrokerConfigStatusProvider.overrideWith(
          (ref) async => const BrokerConfigStatus(
            brokerId: BrokerId.kis,
            isConfigured: true,
            environment: 'mock',
            accountMask: '1234',
          ),
        ),
      ],
    );
    await _switchSegment(tester, '계획·주문');

    // 미리보기 아님 → 제출 버튼 활성.
    final submitFinder = find.byKey(const ValueKey('breakout-order-submit'));
    expect(submitFinder, findsOneWidget);
    await tester.ensureVisible(submitFinder);
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();

    // 확인 다이얼로그 1회 → 제출.
    expect(
      find.byKey(const ValueKey('breakout-order-confirm-dialog')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('breakout-order-confirm-submit')),
    );
    await tester.pumpAndSettle();

    expect(repo.submitted, hasLength(1));
    expect(repo.submitted.single['symbol'], 'SOXL');
    expect(repo.submitted.single['side'], 'buy');
    expect(repo.submitted.single['method'], 'MOC');
    expect(repo.submitted.single['qty'], '5');
  });

  testWidgets('큰루프 coordinator가 억제 대상으로 판정하면 돌파 제출을 차단한다', (tester) async {
    final repo = _RecordingRepo();
    await tester.binding.setSurfaceSize(const Size(900, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          breakoutConfigProvider.overrideWith(
            (ref) async => BreakoutConfig.defaultConfig,
          ),
          breakoutStateProvider.overrideWith(
            (ref) async => _fakeBreakoutState(),
          ),
          // 동파가 같은 종목(SOXL)에 반대방향(매도) 주문을 내면
          // OrderCoordinator가 돌파 매수를 당일 억제 대상으로 판정한다.
          dongpaStateProvider.overrideWith(
            (ref) async => _dongpaStateWithSoxlSell(),
          ),
          // 큰루프 coordinator가 이제 dongpa_tqqq(M4 위험 슬리브 다변화)도
          // 함께 조회한다 — bond_ief/gold_gld 도입 때와 동일 이유로 빈
          // 상태로 오버라이드해 즉시 resolve시킨다.
          dongpaTqqqConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          dongpaTqqqStateProvider.overrideWith(
            (ref) async => _dongpaTqqqEmptyState(),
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
          // 큰루프 coordinator가 이제 bond_ief/gold_gld도 함께 조회한다
          // 실제 스토어(JsonStore 파일
          // I/O)를 그대로 두면 위젯 테스트의 pumpAndSettle이 이 provider의
          // 완결을 놓쳐 fail-open(coordination=null)으로 새어나간다. bond_sgov
          // 와 동일하게 빈 상태로 오버라이드해 즉시 resolve시킨다.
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
              const StrategyRunState(
                strategyId: 'dongpa_soxl',
                mode: 'operating',
                notes: [],
              ),
              const StrategyRunState(
                strategyId: 'breakout_soxl',
                mode: 'paper_enabled',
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
          kisConfigProvider.overrideWith((ref) async => _mockKisConfig),
          accountSnapshotProvider.overrideWith((ref) async => null),
          orderSubmissionRepositoryProvider.overrideWith(
            (ref, strategyId) async => repo,
          ),
          strategyAllocationsProvider.overrideWith(
            (ref) async => defaultAllocations(13000),
          ),
          activeBrokerConfigStatusProvider.overrideWith(
            (ref) async => const BrokerConfigStatus(
              brokerId: BrokerId.kis,
              isConfigured: true,
              environment: 'mock',
              accountMask: '1234',
            ),
          ),
        ],
        child: const MaterialApp(
          home: StrategyDetailScreen(strategyId: 'breakout_soxl'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _switchSegment(tester, '계획·주문');

    final submitFinder = find.byKey(const ValueKey('breakout-order-submit'));
    expect(submitFinder, findsOneWidget);
    await tester.ensureVisible(submitFinder);
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('breakout-order-confirm-submit')),
    );
    await tester.pumpAndSettle();

    expect(repo.submitted, isEmpty);
    expect(find.textContaining('자전거래 방지'), findsOneWidget);
  });
}
