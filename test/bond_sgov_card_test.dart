import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/bondsgov/bond_sgov_store.dart';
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
import 'package:trade_bot/providers/gold_gld_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/dongpa_tqqq_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart'
    show accountSnapshotProvider;

import 'support/fake_path_provider.dart';

final _fixedNow = DateTime(2026, 7, 25, 9);

/// [BondSgovStore]의 인메모리 페이크. testWidgets 안에서는 실제 dart:io 파일
/// I/O가 완료되지 않아(플러터 테스트 셸 하위 프로세스 제약, 다른 *_card_test.dart
/// 파일들과 동일한 이유) pumpAndSettle이 영원히 끝나지 않는다 — 그래서 저장은
/// 전부 메모리 필드로만 처리한다.
class _FakeBondSgovStore extends BondSgovStore {
  _FakeBondSgovStore();

  BondSgovConfig config = BondSgovConfig.defaultConfig;
  List<BondSgovLedgerEntry> ledger = [];
  BondSgovDividendReminderState reminderState =
      const BondSgovDividendReminderState();

  @override
  Future<BondSgovConfig> loadConfig() async => config;

  @override
  Future<void> saveConfig(BondSgovConfig value) async {
    config = value;
  }

  @override
  Future<List<BondSgovLedgerEntry>> loadLedger() async => List.of(ledger);

  @override
  Future<void> appendLedger(BondSgovLedgerEntry entry) async {
    ledger = [...ledger, entry];
  }

  @override
  Future<BondSgovDividendReminderState> loadDividendReminderState() async =>
      reminderState;

  @override
  Future<void> saveDividendReminderState(
    BondSgovDividendReminderState state,
  ) async {
    reminderState = state;
  }
}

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

/// 큰루프 OrderCoordinator 게이팅 테스트용 — 큰 매수 주문 하나를 가진 동파
/// 상태(bigloopCoordinationProvider가 예수금 경합을 계산할 때 쓰인다).
DongpaState _dongpaStateWithLargeBuy() => DongpaState(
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

BondSgovState _fakeState({
  bool pendingDividendReminder = false,
  List<BondSgovOrderLine> orderLines = const [],
}) => BondSgovState(
  holdingQty: 20,
  avgCost: 100.5,
  evaluationAmount: 2010.0,
  totalDividends: 12.34,
  orderLines: orderLines,
  lastPriceDate: '2026-07-23',
  lastClose: 100.5,
  lastRebalanceDate: '2026-07-20',
  pendingDividendReminder: pendingDividendReminder,
);

Future<void> _pumpBondSgovOperations(
  WidgetTester tester, {
  String runMode = 'preview_only',
  List<BondSgovOrderLine> orderLines = const [],
  bool pendingDividendReminder = false,
  List<Override> extraOverrides = const [],
  _FakeBondSgovStore? store,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 2200));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  // OperationsTab 전체가 아니라 bond_sgov StrategyDetailScreen만 단독으로
  // 마운트한다 — 전체 탭은 dongpa/KIS/breakout 등 이 테스트와 무관한 provider
  // 체인을 대거 끌고 들어와(실제 네트워크·파일 I/O를 시도해) 위젯 테스트가
  // 멈춘다(operations_tab_test.dart는 그 provider들을 전부 오버라이드해서
  // 회피한다 — 여기선 카드 단독 마운트로 같은 문제를 원천적으로 피한다).
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...extraOverrides,
        dongpaNowProvider.overrideWithValue(_fixedNow),
        orderClockProvider.overrideWithValue(() => _fixedNow),
        bondSgovStoreProvider.overrideWithValue(store ?? _FakeBondSgovStore()),
        bondSgovConfigProvider.overrideWith(
          (ref) async => BondSgovConfig.defaultConfig,
        ),
        bondSgovStateProvider.overrideWith(
          (ref) async => _fakeState(
            pendingDividendReminder: pendingDividendReminder,
            orderLines: orderLines,
          ),
        ),
        // 큰루프 coordinator가 이제 bond_ief/gold_gld도 함께 조회한다
        // 실제 스토어(JsonStore 파일
        // I/O)를 그대로 두면 위젯 테스트의 pumpAndSettle이 이 provider의
        // 완결을 놓쳐 fail-open(coordination=null)으로 새어나간다. bond_sgov와
        // 동일하게 빈 상태로 오버라이드해 즉시 resolve시킨다.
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
            StrategyRunState(
              strategyId: 'bond_sgov',
              mode: runMode,
              notes: const [],
            ),
          ],
        ),
      ],
      child: const MaterialApp(
        home: StrategyDetailScreen(strategyId: 'bond_sgov'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 4세그먼트 탭([_detailSegments])을 [label]로 전환한다.
Future<void> _switchSegment(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bond_sgov_card_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  testWidgets('보유·평가액·배당누계가 요약 카드에 표시된다', (tester) async {
    await _pumpBondSgovOperations(tester);
    await _switchSegment(tester, '모니터링');

    expect(
      find.byKey(const ValueKey('bond-sgov-summary-card')),
      findsOneWidget,
    );
    // AppBar 제목도 같은 문구를 쓰므로(strategyLabel) 요약 카드 하나로 특정한다.
    expect(find.text('채권/현금 전환(SGOV)'), findsNWidgets(2));
    expect(find.text('20주'), findsOneWidget);
    expect(find.text('\$100.50'), findsOneWidget);
    expect(find.text('\$2010.00'), findsOneWidget);
    expect(find.text('\$12.34'), findsOneWidget);
  });

  testWidgets('배당 리마인더 배너 표시 및 확인 버튼 동작', (tester) async {
    final store = _FakeBondSgovStore();
    await _pumpBondSgovOperations(
      tester,
      pendingDividendReminder: true,
      store: store,
    );
    await _switchSegment(tester, '계획·주문');

    expect(
      find.byKey(const ValueKey('bond-sgov-dividend-banner')),
      findsOneWidget,
    );

    final ackButton = find.byKey(const ValueKey('bond-sgov-dividend-ack'));
    await tester.ensureVisible(ackButton);
    await tester.tap(ackButton);
    await tester.pumpAndSettle();

    // 확인 후 페이크 스토어에 이번 달로 저장됐는지 검증한다(실제 파일 I/O는
    // 위젯 테스트 안에서 완결되지 않으므로 별도 real store를 새로 읽지 않는다).
    expect(store.reminderState.lastNotifiedMonth, monthKey(_fixedNow));
  });

  testWidgets('배당 리마인더 배너 없음 — 이번 달 확인 완료 문구', (tester) async {
    await _pumpBondSgovOperations(tester);
    await _switchSegment(tester, '계획·주문');

    expect(
      find.byKey(const ValueKey('bond-sgov-dividend-banner')),
      findsNothing,
    );
    expect(find.text('이번 달 배당 확인 완료'), findsOneWidget);
  });

  testWidgets('preview_only에서는 승인 버튼이 비활성화된다', (tester) async {
    await _pumpBondSgovOperations(
      tester,
      orderLines: const [
        BondSgovOrderLine(
          orderType: 'LOC 매수',
          price: 100.0,
          qty: 5,
          reason: '주간 리밸런싱',
          sourceDate: '2026-07-23',
        ),
      ],
    );
    await _switchSegment(tester, '계획·주문');

    expect(
      find.byKey(const ValueKey('bond-sgov-order-preview-blocked')),
      findsOneWidget,
    );

    final approve = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const ValueKey('bond-sgov-order-approve')),
        matching: find.byType(InkWell),
      ),
    );
    expect(approve.onTap, isNull);
  });

  testWidgets('paper_enabled에서는 승인 버튼이 활성화된다', (tester) async {
    await _pumpBondSgovOperations(
      tester,
      runMode: 'paper_enabled',
      orderLines: const [
        BondSgovOrderLine(
          orderType: 'LOC 매수',
          price: 100.0,
          qty: 5,
          reason: '주간 리밸런싱',
          sourceDate: '2026-07-23',
        ),
      ],
    );
    await _switchSegment(tester, '계획·주문');

    expect(
      find.byKey(const ValueKey('bond-sgov-order-preview-blocked')),
      findsNothing,
    );

    final approve = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const ValueKey('bond-sgov-order-approve')),
        matching: find.byType(InkWell),
      ),
    );
    expect(approve.onTap, isNotNull);
  });

  testWidgets('큰루프 coordinator가 예수금 경합으로 0주 조정하면 제출을 차단한다', (tester) async {
    final repo = _RecordingRepo();
    await _pumpBondSgovOperations(
      tester,
      runMode: 'paper_enabled',
      orderLines: const [
        BondSgovOrderLine(
          orderType: 'LOC 매수',
          price: 100.0,
          qty: 10,
          reason: '주간 리밸런싱',
          sourceDate: '2026-07-23',
        ),
      ],
      extraOverrides: [
        // 동파가 같은 가용 예수금을 거의 다 쓰는 큰 매수를 내면
        // OrderCoordinator가 예수금 경합으로 bond_sgov 매수를 0주로
        // 축소 조정한다(§10.1 예수금 경합, REQ-074).
        dongpaStateProvider.overrideWith(
          (ref) async => _dongpaStateWithLargeBuy(),
        ),
        // 큰루프 coordinator가 이제 dongpa_tqqq(M4 위험 슬리브 다변화)도
        // 함께 조회한다 — 실제 스토어를 그대로 두면 pumpAndSettle이 완결을
        // 놓쳐 fail-open으로 새어나간다(bond_ief/gold_gld 도입 때 실측된
        // 회귀와 동일 패턴).
        dongpaTqqqConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaTqqqStateProvider.overrideWith(
          (ref) async => _dongpaTqqqEmptyState(),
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

    final submitFinder = find.byKey(const ValueKey('bond-sgov-order-approve'));
    expect(submitFinder, findsOneWidget);
    await tester.ensureVisible(submitFinder);
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('bond-sgov-order-confirm-submit')),
    );
    await tester.pumpAndSettle();

    expect(repo.submitted, isEmpty);
    expect(find.textContaining('예수금 부족'), findsOneWidget);
  });
}
