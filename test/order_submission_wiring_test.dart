import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/broker/guarded_broker_repository.dart';
import 'package:trade_bot/data/broker/halt_gate_broker_repository.dart';
import 'package:trade_bot/data/orders/lifecycle_tracked_broker_repository.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/data/paper/paper_broker_repository.dart';
import 'package:trade_bot/data/paper/paper_session_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/paper_provider.dart';
import 'package:trade_bot/providers/protection_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _FakeRepo implements BrokerAccountRepository {
  _FakeRepo({this.mock = true});

  final bool mock;
  int submitCount = 0;

  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => mock;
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
    submitCount++;
    return const OrderSubmitResult(orderNo: 'X', orderTime: 't');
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

DongpaState _miniState() => DongpaState(
  records: const [],
  prices: const [],
  currentMode: 'safe',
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
  mobileSummary: const DongpaMobileSummary(
    season: 1,
    buyCount: 0,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 0,
    unrealizedBuyPnlRate: 0,
    unrealizedCapitalPnlRate: 0,
  ),
  mobileView: const DongpaMobileView(
    asOfDate: '2026-06-10',
    previousTradingDate: '2026-06-09',
    season: 1,
    tradingDay: 1,
    holdingQty: 0,
    orderCards: [],
    pendingPositions: [],
    yesterdayFills: [],
    seasonSummary: DongpaMobileSummary(
      season: 1,
      buyCount: 0,
      stopLossCount: 0,
      seasonRealizedPnl: 0,
      seasonRealizedBuyPnlRate: 0,
      seasonRealizedCapitalPnlRate: 0,
      unrealizedPnl: 0,
      unrealizedBuyPnlRate: 0,
      unrealizedCapitalPnlRate: 0,
    ),
    cumulativeSummary: DongpaCumulativeSummary(
      totalRealizedPnl: 0,
      unrealizedPnl: 0,
      totalAssets: 0,
      assetPnlRate: 0,
    ),
  ),
  orderLines: const [],
  mergedOrderLines: const [],
  weekModes: const [],
);

List<StrategyRunState> _runStates(String dongpaMode, String breakoutMode) => [
  StrategyRunState(
    strategyId: 'dongpa_soxl',
    mode: dongpaMode,
    notes: const [],
  ),
  StrategyRunState(
    strategyId: 'breakout_soxl',
    mode: breakoutMode,
    notes: const [],
  ),
];

Future<ProviderContainer> _warm(ProviderContainer c) async {
  await c.read(activeBrokerRepositoryProvider.future);
  await c.read(strategyRunStatesProvider.future);
  await c.read(protectionSettingsProvider.future);
  await c.read(paperSessionStoreProvider.future);
  await c.read(dongpaStateProvider.future);
  await c.read(dongpaEffectiveConfigProvider.future);
  await c.read(mockSubmitHistoryProvider.future);
  return c;
}

ProviderContainer _container({
  required BrokerAccountRepository inner,
  required String dongpaMode,
  required ProtectionSettings settings,
  String breakoutMode = 'preview_only',
}) {
  return ProviderContainer(
    overrides: [
      activeBrokerRepositoryProvider.overrideWith((ref) async => inner),
      dongpaConfigProvider.overrideWith(
        (ref) async => DongpaConfig.defaultConfig,
      ),
      strategyAllocationsProvider.overrideWith(
        (ref) async => defaultAllocations(10000),
      ),
      strategyRunStatesProvider.overrideWith(
        (ref) async => _runStates(dongpaMode, breakoutMode),
      ),
      protectionSettingsProvider.overrideWith((ref) async => settings),
      paperSessionStoreProvider.overrideWith(
        (ref) async => const PaperSessionStore(),
      ),
      dongpaStateProvider.overrideWith((ref) async => _miniState()),
      dongpaEffectiveConfigProvider.overrideWith(
        (ref) async => DongpaConfig.defaultConfig,
      ),
      mockSubmitHistoryProvider.overrideWith((ref) async => const []),
    ],
  );
}

void main() {
  test('Dongpa V2 cannot resolve any broker submission repository', () async {
    final inner = _FakeRepo(mock: false);
    final c = _container(
      inner: inner,
      dongpaMode: 'operating',
      settings: ProtectionSettings.defaults,
    );
    addTearDown(c.dispose);

    final repo = await c.read(
      orderSubmissionRepositoryProvider(dongpaV2StrategyId).future,
    );
    expect(repo, isNull);
    expect(inner.submitCount, 0);
  });

  test('default off returns the exact inner repository (identity)', () async {
    final inner = _FakeRepo();
    final c = await _warm(
      _container(
        inner: inner,
        dongpaMode: 'preview_only',
        settings: ProtectionSettings.defaults,
      ),
    );
    addTearDown(c.dispose);

    final repo = await c.read(
      orderSubmissionRepositoryProvider('dongpa_soxl').future,
    );
    expect(identical(repo, inner), isTrue);
  });

  test('paper_enabled routes through PaperBrokerRepository', () async {
    final inner = _FakeRepo();
    final c = await _warm(
      _container(
        inner: inner,
        dongpaMode: 'paper_enabled',
        settings: ProtectionSettings.defaults,
      ),
    );
    addTearDown(c.dispose);

    final repo = await c.read(
      orderSubmissionRepositoryProvider('dongpa_soxl').future,
    );
    expect(repo, isA<PaperBrokerRepository>());
  });

  test('any enabled guard wraps in GuardedBrokerRepository', () async {
    final inner = _FakeRepo();
    final c = await _warm(
      _container(
        inner: inner,
        dongpaMode: 'preview_only',
        settings: ProtectionSettings.defaults.copyWith(
          stoplossGuardEnabled: true,
        ),
      ),
    );
    addTearDown(c.dispose);

    final repo = await c.read(
      orderSubmissionRepositoryProvider('dongpa_soxl').future,
    );
    expect(repo, isA<GuardedBrokerRepository>());
  });

  test('real submission (isMock=false, not paper) wraps in '
      'LifecycleTrackedBrokerRepository', () async {
    final inner = _FakeRepo(mock: false);
    final c = await _warm(
      _container(
        inner: inner,
        dongpaMode: 'operating',
        settings: ProtectionSettings.defaults,
      ),
    );
    addTearDown(c.dispose);

    final repo = await c.read(
      orderSubmissionRepositoryProvider('dongpa_soxl').future,
    );
    // 실경로 최외곽은 HALT 게이트, 그 안이 생명주기 래퍼다.
    expect(repo, isA<HaltGateBrokerRepository>());
    expect(
      (repo as HaltGateBrokerRepository).inner,
      isA<LifecycleTrackedBrokerRepository>(),
    );
  });

  test(
    'dongpa paper + breakout operating: breakout is NOT routed to paper',
    () async {
      // 실계좌(isMock=false)에 동파 paper·돌파 operating 조합. 전략별 라우팅이
      // 분리되지 않았다면 돌파 주문이 동파의 paper 모드로 새어 PaperBroker로
      // 갔었다(fail-safe였으나 오라우팅). 분리 후: 동파는 Paper, 돌파는 실경로
      // 생명주기 래퍼로 각각 자기 모드를 따른다.
      final inner = _FakeRepo(mock: false);
      final c = await _warm(
        _container(
          inner: inner,
          dongpaMode: 'paper_enabled',
          breakoutMode: 'operating',
          settings: ProtectionSettings.defaults,
        ),
      );
      addTearDown(c.dispose);

      final dongpaRepo = await c.read(
        orderSubmissionRepositoryProvider('dongpa_soxl').future,
      );
      final breakoutRepo = await c.read(
        orderSubmissionRepositoryProvider('breakout_soxl').future,
      );

      expect(dongpaRepo, isA<PaperBrokerRepository>());
      expect(breakoutRepo, isNot(isA<PaperBrokerRepository>()));
      expect(breakoutRepo, isA<HaltGateBrokerRepository>());
      expect(
        (breakoutRepo as HaltGateBrokerRepository).inner,
        isA<LifecycleTrackedBrokerRepository>(),
      );
    },
  );

  test('LifecycleTrackedBrokerRepository rejects LOC past cutoff with '
      'BusinessError (TIF gate enforced on the real path)', () async {
    final inner = _FakeRepo(mock: false);
    // 2026-06-10은 정규 거래일(NYSE). 15:59 ET는 LOC 컷오프(15:55)·MOC
    // 컷오프(15:50)를 모두 지난 시각이라 접수 불가여야 한다. provider는
    // 실제 nowEt 시계를 쓰므로 컷오프 거부는 결정론적 시계를 주입해 래퍼를
    // 직접 구동해 검증한다(래핑 적용 자체는 위 provider 테스트가 커버).
    final wrapped = LifecycleTrackedBrokerRepository(
      inner: inner,
      store: TrackedOrderStore(brokerScope: 'test'),
      clock: () => DateTime(2026, 6, 10, 15, 59),
    );

    await expectLater(
      wrapped.submitOrder(
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        qty: '1',
        price: '10.00',
        method: 'LOC',
      ),
      throwsA(isA<BusinessError>()),
    );
    // 컷오프 거부는 inner에 도달하지 않는다.
    expect(inner.submitCount, 0);
  });

  test('콜드 스타트: 설정 로드 전이라도 가드가 스킵되지 않는다(fail-closed)', () async {
    // 모의 계좌라 실경로 생명주기 래퍼가 없어, 가드 적용 시 최외곽이
    // Guarded다 — valueOrNull 시절엔 콜드 스타트에 가드가 스킵돼 inner
    // identity가 그대로 반환됐다(가드 우회).
    final inner = _FakeRepo();
    final c = ProviderContainer(
      overrides: [
        activeBrokerRepositoryProvider.overrideWith((ref) async => inner),
        strategyRunStatesProvider.overrideWith(
          (ref) async => _runStates('preview_only', 'preview_only'),
        ),
        // 설정 저장소가 느리게 로드되는 콜드 스타트를 흉내낸다. valueOrNull
        // 시절엔 이 지연 동안 가드가 off로 오간주돼 실주문이 서킷브레이커를
        // 우회했다. fail-closed에선 로드를 await하므로 가드가 적용된다.
        protectionSettingsProvider.overrideWith((ref) async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return ProtectionSettings.defaults.copyWith(
            stoplossGuardEnabled: true,
          );
        }),
        paperSessionStoreProvider.overrideWith(
          (ref) async => const PaperSessionStore(),
        ),
        dongpaStateProvider.overrideWith((ref) async => _miniState()),
        dongpaEffectiveConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        mockSubmitHistoryProvider.overrideWith((ref) async => const []),
      ],
    );
    addTearDown(c.dispose);

    // _warm 없이 곧바로 읽는다 — provider가 설정 로드를 await한다.
    final repo = await c.read(
      orderSubmissionRepositoryProvider('dongpa_soxl').future,
    );
    expect(repo, isA<GuardedBrokerRepository>());
  });

  test('콜드 스타트: paper_enabled가 실계좌 경로로 새지 않는다(fail-closed)', () async {
    final inner = _FakeRepo(mock: false);
    final c = ProviderContainer(
      overrides: [
        activeBrokerRepositoryProvider.overrideWith((ref) async => inner),
        // 실행 모드 저장소가 느리게 로드되는 콜드 스타트. skip되면 실계좌
        // (isMock=false)로 실주문이 나가버린다 — paper 라우팅이 우회됨.
        strategyRunStatesProvider.overrideWith((ref) async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return _runStates('paper_enabled', 'preview_only');
        }),
        protectionSettingsProvider.overrideWith(
          (ref) async => ProtectionSettings.defaults,
        ),
        paperSessionStoreProvider.overrideWith(
          (ref) async => const PaperSessionStore(),
        ),
        dongpaStateProvider.overrideWith((ref) async => _miniState()),
        dongpaEffectiveConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        mockSubmitHistoryProvider.overrideWith((ref) async => const []),
      ],
    );
    addTearDown(c.dispose);

    final repo = await c.read(
      orderSubmissionRepositoryProvider('dongpa_soxl').future,
    );
    expect(repo, isA<PaperBrokerRepository>());
  });

  test('effective config equals base when no override approved', () async {
    final base = DongpaConfig.defaultConfig.copyWith(seedSplit: 7);
    final c = ProviderContainer(
      overrides: [dongpaConfigProvider.overrideWith((ref) async => base)],
    );
    addTearDown(c.dispose);

    final effective = await c.read(dongpaEffectiveConfigProvider.future);
    expect(identical(effective, base), isTrue);
  });
}
