import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/broker/guarded_broker_repository.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/protections/protection_config.dart';
import 'package:trade_bot/domain/protections/protection_models.dart';
import 'package:trade_bot/domain/protections/protections.dart';

ProtectionContext _ctx({
  List<ClosedTradeSummary> recentClosedTrades = const [],
  List<EquityPoint> equityCurve = const [],
  double currentExposure = 0,
  double totalAssets = 100000,
  double proposedOrderNotional = 0,
  List<SubmitAttempt> recentSubmitAttempts = const [],
  DateTime? asOf,
}) {
  return ProtectionContext(
    recentClosedTrades: recentClosedTrades,
    equityCurve: equityCurve,
    currentExposure: currentExposure,
    totalAssets: totalAssets,
    proposedOrderNotional: proposedOrderNotional,
    recentSubmitAttempts: recentSubmitAttempts,
    asOf: asOf ?? DateTime(2026, 7, 14),
  );
}

class _FakeBrokerAccountRepository implements BrokerAccountRepository {
  bool submitCalled = false;
  String? lastSide;

  @override
  BrokerId get brokerId => BrokerId.kis;

  @override
  bool get isMock => true;

  @override
  String get accountNo => '00000000-00';

  @override
  Future<AccountBalance> getBalance() async => const AccountBalance(
    cashUsd: 1000,
    totalEvalUsd: 0,
    unrealizedPnlUsd: 0,
    positions: [],
  );

  @override
  Future<List<PendingOrder>> getPendingOrders() async => [];

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => [];

  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async => const CurrentPrice(
    symbol: 'SOXL',
    price: 20,
    previousClose: 19,
    changeRate: 0.05,
  );

  @override
  Future<double> getUsdKrwRate() async => 1350;

  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async => const OrderableAmount(
    currency: 'USD',
    orderableAmountUsd: 1000,
    maxOrderableQty: 100,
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
    submitCalled = true;
    lastSide = side;
    return const OrderSubmitResult(orderNo: 'ORD-1', orderTime: '090000');
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async =>
      const CancelResult(cancelOrderNo: 'C-1', originalOrderNo: 'ORD-1');
}

void main() {
  group('StoplossGuard', () {
    test('룩백 내 손절 tradeLimit 미달이면 통과', () {
      const guard = StoplossGuard(
        lookbackDays: 20,
        tradeLimit: 3,
        stopDurationDays: 5,
      );
      final ctx = _ctx(
        recentClosedTrades: [
          ClosedTradeSummary(
            date: DateTime(2026, 7, 10),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
          ClosedTradeSummary(
            date: DateTime(2026, 7, 12),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
        ],
      );
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });

    test(
      '룩백 내 손절이 tradeLimit 도달하면 lock, lockedUntil = 마지막 손절일 + stopDuration',
      () {
        const guard = StoplossGuard(
          lookbackDays: 20,
          tradeLimit: 3,
          stopDurationDays: 5,
        );
        // 마지막 손절 7/10 + 5일 = 7/15. asOf 7/14 < 7/15 → 아직 잠금.
        final asOf = DateTime(2026, 7, 14);
        final ctx = _ctx(
          asOf: asOf,
          recentClosedTrades: [
            ClosedTradeSummary(
              date: DateTime(2026, 7, 1),
              realizedPnl: -10,
              wasStopLoss: true,
            ),
            ClosedTradeSummary(
              date: DateTime(2026, 7, 5),
              realizedPnl: -10,
              wasStopLoss: true,
            ),
            ClosedTradeSummary(
              date: DateTime(2026, 7, 10),
              realizedPnl: -10,
              wasStopLoss: true,
            ),
          ],
        );
        final verdict = guard.evaluate(ctx);
        expect(verdict.isLock, isTrue);
        expect(verdict.lockedUntil, DateTime(2026, 7, 15));
      },
    );

    test('tradeLimit 도달해도 마지막 손절일 + stopDuration 경과하면 통과(지속시간 만료)', () {
      const guard = StoplossGuard(
        lookbackDays: 20,
        tradeLimit: 3,
        stopDurationDays: 5,
      );
      // 마지막 손절 7/10 + 5일 = 7/15. asOf 7/16 ≥ 7/15 → 만료 해제.
      final asOf = DateTime(2026, 7, 16);
      final ctx = _ctx(
        asOf: asOf,
        recentClosedTrades: [
          ClosedTradeSummary(
            date: DateTime(2026, 7, 1),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
          ClosedTradeSummary(
            date: DateTime(2026, 7, 5),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
          ClosedTradeSummary(
            date: DateTime(2026, 7, 10),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
        ],
      );
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });

    test('룩백 범위 밖의 손절은 카운트되지 않음', () {
      const guard = StoplossGuard(
        lookbackDays: 20,
        tradeLimit: 3,
        stopDurationDays: 5,
      );
      final asOf = DateTime(2026, 7, 14);
      final ctx = _ctx(
        asOf: asOf,
        recentClosedTrades: [
          ClosedTradeSummary(
            date: DateTime(2026, 5, 1),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
          ClosedTradeSummary(
            date: DateTime(2026, 5, 5),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
          ClosedTradeSummary(
            date: DateTime(2026, 5, 10),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
        ],
      );
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });
  });

  group('MaxDrawdownGuard', () {
    test('드로다운이 임계 미달이면 통과', () {
      const guard = MaxDrawdownGuard(
        lookbackDays: 60,
        maxDrawdownRate: 0.20,
        stopDurationDays: 10,
      );
      final ctx = _ctx(
        equityCurve: [
          EquityPoint(date: DateTime(2026, 7, 1), totalAssets: 100000),
          EquityPoint(date: DateTime(2026, 7, 10), totalAssets: 95000),
          EquityPoint(date: DateTime(2026, 7, 14), totalAssets: 98000),
        ],
      );
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });

    test(
      'peak-to-trough 드로다운이 임계 초과하면 lock, lockedUntil = 트로프일 + stopDuration',
      () {
        const guard = MaxDrawdownGuard(
          lookbackDays: 60,
          maxDrawdownRate: 0.20,
          stopDurationDays: 10,
        );
        // 트로프 7/10 + 10일 = 7/20. asOf 7/14 < 7/20 → 아직 잠금.
        final asOf = DateTime(2026, 7, 14);
        final ctx = _ctx(
          asOf: asOf,
          equityCurve: [
            EquityPoint(date: DateTime(2026, 7, 1), totalAssets: 100000),
            EquityPoint(date: DateTime(2026, 7, 10), totalAssets: 75000),
            EquityPoint(date: DateTime(2026, 7, 14), totalAssets: 78000),
          ],
        );
        final verdict = guard.evaluate(ctx);
        expect(verdict.isLock, isTrue);
        expect(verdict.lockedUntil, DateTime(2026, 7, 20));
      },
    );

    test('대기 기간 만료 후에도 현재 낙폭이 한도 초과이면 잠금 유지', () {
      const guard = MaxDrawdownGuard(
        lookbackDays: 60,
        maxDrawdownRate: 0.20,
        stopDurationDays: 10,
      );
      // 트로프 7/10 + 10일 = 7/20. asOf 7/25 ≥ 7/20 → 만료 해제.
      final asOf = DateTime(2026, 7, 25);
      final ctx = _ctx(
        asOf: asOf,
        equityCurve: [
          EquityPoint(date: DateTime(2026, 7, 1), totalAssets: 100000),
          EquityPoint(date: DateTime(2026, 7, 10), totalAssets: 75000),
          EquityPoint(date: DateTime(2026, 7, 14), totalAssets: 78000),
        ],
      );
      expect(guard.evaluate(ctx).isLock, isTrue);
    });
  });

  group('CooldownPeriod', () {
    test('손절 청산 없으면 통과', () {
      const guard = CooldownPeriod(cooldownDays: 2);
      final ctx = _ctx(asOf: DateTime(2026, 7, 14));
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });

    test('쿨다운 기간 미경과면 lock', () {
      const guard = CooldownPeriod(cooldownDays: 2);
      final asOf = DateTime(2026, 7, 14);
      final ctx = _ctx(
        asOf: asOf,
        recentClosedTrades: [
          ClosedTradeSummary(
            date: DateTime(2026, 7, 13),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
        ],
      );
      final verdict = guard.evaluate(ctx);
      expect(verdict.isLock, isTrue);
      expect(
        verdict.lockedUntil,
        DateTime(2026, 7, 13).add(const Duration(days: 2)),
      );
    });

    test('쿨다운 기간 경과하면 통과', () {
      const guard = CooldownPeriod(cooldownDays: 2);
      final asOf = DateTime(2026, 7, 16);
      final ctx = _ctx(
        asOf: asOf,
        recentClosedTrades: [
          ClosedTradeSummary(
            date: DateTime(2026, 7, 13),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
        ],
      );
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });
  });

  group('ExposureGate', () {
    const guard = ExposureGate(maxExposureRate: 0.8);

    test('정확히 0.8이면 통과(경계값은 초과가 아님)', () {
      final ctx = _ctx(
        totalAssets: 100000,
        currentExposure: 60000,
        proposedOrderNotional: 20000,
      );
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });

    test('0.8 초과하면 lock (allowOverride면 overridable 표시)', () {
      final ctx = _ctx(
        totalAssets: 100000,
        currentExposure: 60000,
        proposedOrderNotional: 20001,
      );
      final verdict = guard.evaluate(ctx);
      expect(verdict.isLock, isTrue);
      // 기본 allowOverride=true이므로 overridable 잠금.
      expect(verdict.overridable, isTrue);
    });

    test('오버라이드 비활성이면 한도 초과 시 lock (overrideActive=false)', () {
      const g = ExposureGate(
        maxExposureRate: 0.8,
        allowOverride: true,
        overrideActive: false,
      );
      final ctx = _ctx(
        totalAssets: 100000,
        currentExposure: 60000,
        proposedOrderNotional: 20001,
      );
      expect(g.evaluate(ctx).isLock, isTrue);
    });

    test('오버라이드 활성이면 한도 초과에도 사유를 남긴 채 통과 (overrideActive=true)', () {
      const g = ExposureGate(
        maxExposureRate: 0.8,
        allowOverride: true,
        overrideActive: true,
      );
      final ctx = _ctx(
        totalAssets: 100000,
        currentExposure: 60000,
        proposedOrderNotional: 20001,
      );
      final verdict = g.evaluate(ctx);
      expect(verdict.isAllow, isTrue);
      expect(verdict.reason, contains('오버라이드'));
    });

    test(
      'allowOverride=false면 overrideActive여도 단단한 lock (overridable=false)',
      () {
        const g = ExposureGate(
          maxExposureRate: 0.8,
          allowOverride: false,
          overrideActive: true,
        );
        final ctx = _ctx(
          totalAssets: 100000,
          currentExposure: 60000,
          proposedOrderNotional: 20001,
        );
        final verdict = g.evaluate(ctx);
        expect(verdict.isLock, isTrue);
        expect(verdict.overridable, isFalse);
      },
    );
  });

  group('StagnationBreaker', () {
    const guard = StagnationBreaker(sameErrorLimit: 3, noProgressLimit: 5);

    test('동일 오류 연속 sameErrorLimit 도달 시 lock', () {
      final base = DateTime(2026, 7, 14, 9);
      final ctx = _ctx(
        recentSubmitAttempts: [
          SubmitAttempt(
            timestamp: base,
            succeeded: false,
            errorKey: 'PRICE_OUT_OF_RANGE',
          ),
          SubmitAttempt(
            timestamp: base.add(const Duration(minutes: 1)),
            succeeded: false,
            errorKey: 'PRICE_OUT_OF_RANGE',
          ),
          SubmitAttempt(
            timestamp: base.add(const Duration(minutes: 2)),
            succeeded: false,
            errorKey: 'PRICE_OUT_OF_RANGE',
          ),
        ],
      );
      expect(guard.evaluate(ctx).isLock, isTrue);
    });

    test('연속 실패가 noProgressLimit 도달하면 lock(에러키 달라도)', () {
      final base = DateTime(2026, 7, 14, 9);
      final ctx = _ctx(
        recentSubmitAttempts: List.generate(
          5,
          (i) => SubmitAttempt(
            timestamp: base.add(Duration(minutes: i)),
            succeeded: false,
            errorKey: 'ERR_$i',
          ),
        ),
      );
      expect(guard.evaluate(ctx).isLock, isTrue);
    });

    test('연속성 중간에 성공이 끼면 카운터 리셋되어 통과', () {
      final base = DateTime(2026, 7, 14, 9);
      final ctx = _ctx(
        recentSubmitAttempts: [
          SubmitAttempt(
            timestamp: base,
            succeeded: false,
            errorKey: 'PRICE_OUT_OF_RANGE',
          ),
          SubmitAttempt(
            timestamp: base.add(const Duration(minutes: 1)),
            succeeded: false,
            errorKey: 'PRICE_OUT_OF_RANGE',
          ),
          SubmitAttempt(
            timestamp: base.add(const Duration(minutes: 2)),
            succeeded: true,
          ),
          SubmitAttempt(
            timestamp: base.add(const Duration(minutes: 3)),
            succeeded: false,
            errorKey: 'PRICE_OUT_OF_RANGE',
          ),
        ],
      );
      expect(guard.evaluate(ctx).isAllow, isTrue);
    });
  });

  group('ProtectionChain', () {
    test('firstLock은 등록 순서상 첫 lock을 반환', () {
      final asOf = DateTime(2026, 7, 14);
      const chain = ProtectionChain([
        CooldownPeriod(cooldownDays: 2),
        ExposureGate(maxExposureRate: 0.8),
      ]);
      final ctx = _ctx(
        asOf: asOf,
        recentClosedTrades: [
          ClosedTradeSummary(
            date: DateTime(2026, 7, 13),
            realizedPnl: -10,
            wasStopLoss: true,
          ),
        ],
        totalAssets: 100000,
        currentExposure: 90000,
        proposedOrderNotional: 20000,
      );
      final lock = chain.firstLock(ctx);
      expect(lock, isNotNull);
      expect(lock!.sourceId, 'cooldown_period');
    });

    test('전부 통과면 firstLock은 null', () {
      const chain = ProtectionChain([
        CooldownPeriod(cooldownDays: 2),
        ExposureGate(maxExposureRate: 0.8),
      ]);
      final ctx = _ctx();
      expect(chain.firstLock(ctx), isNull);
    });
  });

  group('ProtectionSettings 기본값', () {
    test('전 가드 기본 enabled=false이면 빈 체인', () {
      final chain = buildChain(ProtectionSettings.defaults);
      expect(chain.protections, isEmpty);
      expect(chain.firstLock(_ctx()), isNull);
    });

    test('exposureOverrideActive=false면 노출 게이트 활성 시 한도 초과가 lock', () {
      final settings = ProtectionSettings.defaults.copyWith(
        exposureGateEnabled: true,
        exposureGateMaxExposureRate: 0.8,
        exposureOverrideActive: false,
      );
      final chain = buildChain(settings);
      final ctx = _ctx(
        totalAssets: 100000,
        currentExposure: 90000,
        proposedOrderNotional: 20000,
      );
      final lock = chain.firstLock(ctx);
      expect(lock, isNotNull);
      expect(lock!.sourceId, 'exposure_gate');
      expect(lock.overridable, isTrue);
    });

    test('exposureOverrideActive=true면 노출 게이트가 한도 초과를 통과시킴', () {
      final settings = ProtectionSettings.defaults.copyWith(
        exposureGateEnabled: true,
        exposureGateMaxExposureRate: 0.8,
        exposureOverrideActive: true,
      );
      final chain = buildChain(settings);
      final ctx = _ctx(
        totalAssets: 100000,
        currentExposure: 90000,
        proposedOrderNotional: 20000,
      );
      expect(chain.firstLock(ctx), isNull);
    });

    test('exposureOverrideActive는 JSON 왕복에서 보존된다', () {
      final settings = ProtectionSettings.defaults.copyWith(
        exposureOverrideActive: true,
      );
      final restored = ProtectionSettings.fromJson(settings.toJson());
      expect(restored.exposureOverrideActive, isTrue);
    });

    test('노출 게이트: 총자산 0 이하(손상)면 fail-closed lock — 오버라이드 불가', () {
      final gate = ExposureGate(maxExposureRate: 0.8);
      final ctx = _ctx(
        totalAssets: 0,
        currentExposure: 0,
        proposedOrderNotional: 10000,
      );
      final verdict = gate.evaluate(ctx);
      expect(verdict.isLock, isTrue);
      expect(verdict.overridable, isFalse);
    });

    test('노출 게이트: 비유한 입력(NaN)도 fail-closed lock', () {
      final gate = ExposureGate(maxExposureRate: 0.8);
      final ctx = _ctx(
        totalAssets: double.nan,
        currentExposure: 1000,
        proposedOrderNotional: 1000,
      );
      expect(gate.evaluate(ctx).isLock, isTrue);
    });
  });

  group('GuardedBrokerRepository', () {
    test(
      'exposure evaluates the submitted amount, not the simulated split size',
      () async {
        final inner = _FakeBrokerAccountRepository();
        final guarded = GuardedBrokerRepository(
          inner: inner,
          chainBuilder: () =>
              const ProtectionChain([ExposureGate(maxExposureRate: 0.8)]),
          contextBuilder: () => _ctx(
            totalAssets: 1000,
            currentExposure: 600,
            proposedOrderNotional: 1,
          ),
        );
        await expectLater(
          guarded.submitOrder(
            symbol: 'SOXL',
            exchange: 'NASD',
            side: 'buy',
            qty: '11',
            price: '20',
          ),
          throwsA(isA<BusinessError>()),
        );
        expect(inner.submitCalled, isFalse);
        await guarded.submitOrder(
          symbol: 'SOXL',
          exchange: 'NASD',
          side: 'buy',
          qty: '10',
          price: '20',
        );
        expect(inner.submitCalled, isTrue);
      },
    );
    test('lock 상태면 buy 주문은 BusinessError로 거부', () async {
      final inner = _FakeBrokerAccountRepository();
      final guarded = GuardedBrokerRepository(
        inner: inner,
        chainBuilder: () =>
            const ProtectionChain([ExposureGate(maxExposureRate: 0.8)]),
        contextBuilder: () => _ctx(
          totalAssets: 100000,
          currentExposure: 90000,
          proposedOrderNotional: 20000,
        ),
      );

      await expectLater(
        guarded.submitOrder(
          symbol: 'SOXL',
          exchange: 'NASD',
          side: 'buy',
          qty: '10',
          price: '20',
        ),
        throwsA(isA<BusinessError>()),
      );
      expect(inner.submitCalled, isFalse);
    });

    test('lock 상태에서도 sell 주문은 통과(exit_owner 규율)', () async {
      final inner = _FakeBrokerAccountRepository();
      final guarded = GuardedBrokerRepository(
        inner: inner,
        chainBuilder: () =>
            const ProtectionChain([ExposureGate(maxExposureRate: 0.8)]),
        contextBuilder: () => _ctx(
          totalAssets: 100000,
          currentExposure: 90000,
          proposedOrderNotional: 20000,
        ),
      );

      final result = await guarded.submitOrder(
        symbol: 'SOXL',
        exchange: 'NASD',
        side: 'sell',
        qty: '10',
        price: '20',
      );

      expect(result.orderNo, 'ORD-1');
      expect(inner.submitCalled, isTrue);
      expect(inner.lastSide, 'sell');
    });

    test('통과 상태면 buy 주문도 inner로 위임', () async {
      final inner = _FakeBrokerAccountRepository();
      final guarded = GuardedBrokerRepository(
        inner: inner,
        chainBuilder: () => const ProtectionChain([]),
        contextBuilder: () => _ctx(),
      );

      final result = await guarded.submitOrder(
        symbol: 'SOXL',
        exchange: 'NASD',
        side: 'buy',
        qty: '10',
        price: '20',
      );

      expect(result.orderNo, 'ORD-1');
      expect(inner.submitCalled, isTrue);
    });
  });
}
