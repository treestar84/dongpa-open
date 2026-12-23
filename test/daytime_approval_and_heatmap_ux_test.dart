import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trade_bot/data/broker/outbound_rate_limiter.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/strategy/kis_self_trade_guard.dart';
import 'package:trade_bot/presentation/widgets/korean_text.dart';
import 'package:trade_bot/presentation/theme/colors.dart';
import 'package:trade_bot/providers/daytime_pre_approval_provider.dart';
import 'package:trade_bot/providers/order_color_mode_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tz.initializeTimeZones);

  test(
    'preventKoreanOrphanWrap inserts word joiners inside Hangul words only',
    () {
      final formatted = preventKoreanOrphanWrap('시장 대비 강도');
      expect(formatted, '시\u2060장 대\u2060비 강\u2060도');
      expect(formatted.contains(' '), isTrue);
      expect(preventKoreanOrphanWrap('고점·저점 구조'), '고\u2060점·저\u2060점 구\u2060조');
    },
  );

  const active = OrderAccountScope(
    broker: BrokerId.kis,
    environment: 'live',
    accountId: 'demo-opaque-id',
  );
  const lines = [
    DongpaOrderLine(
      orderType: 'BUY_LOC',
      price: 42.5,
      qty: 4,
      sourceDate: '2026-11-13',
    ),
    DongpaOrderLine(
      orderType: 'SELL_LOC',
      price: 48,
      qty: 4,
      sourceDate: '2026-11-10',
    ),
  ];
  final morning = DateTime.utc(2026, 11, 13, 1);
  const day = '2026-11-13';
  String? digest({
    List<DongpaOrderLine> orders = lines,
    OrderAccountScope? scope = active,
    double? close = 42,
    String? date = day,
  }) => computeDongpaOrderLinesDigest(
    orders,
    scope: scope,
    tradingDay: date,
    referenceClose: close,
  );

  test('a review is local to a live account, session and exact candidate', () {
    final original = digest();
    expect(original, isNotNull);
    expect(digest(date: '2026-11-12'), isNull);
    expect(digest(date: null), isNull);
    expect(digest(close: double.nan), isNull);
    expect(digest(scope: null), isNull);
    expect(
      digest(
        scope: const OrderAccountScope(
          broker: BrokerId.kis,
          environment: 'mock',
          accountId: 'demo-opaque-id',
        ),
      ),
      isNull,
    );
    expect(
      digest(
        scope: const OrderAccountScope(
          broker: BrokerId.kis,
          environment: 'live',
          accountId: 'another-id',
        ),
      ),
      isNot(original),
    );
    expect(
      digest(
        scope: const OrderAccountScope(
          broker: BrokerId.kiwoom,
          environment: 'live',
          accountId: 'demo-opaque-id',
        ),
      ),
      isNot(original),
    );
    expect(digest(close: 42.1), isNot(original));
    expect(
      digest(
        orders: [
          lines.first,
          const DongpaOrderLine(
            orderType: 'SELL_LOC',
            price: 48,
            qty: 4,
            sourceDate: '2026-11-10',
            reservationDate: '2026-11-20',
          ),
        ],
      ),
      isNot(original),
    );
    expect(
      digest(
        orders: [
          lines.first,
          const DongpaOrderLine(
            orderType: 'SELL_LOC',
            price: 48,
            qty: 4,
            sourceDate: '2026-11-10',
            stopLossDate: '2026-11-23',
          ),
        ],
      ),
      isNot(original),
    );
  });

  test(
    'storage persists no account or amount and clear cannot race initial load',
    () async {
      SharedPreferences.setMockInitialValues({});
      final notifier = DaytimePreApprovalNotifier();
      final key = digest()!;
      expect(
        await notifier.save(digest: key, tradingDay: day, now: morning),
        isTrue,
      );
      final record = notifier.state!;
      final stored = record.toJson();
      expect(
        stored.keys,
        unorderedEquals(['plan_digest', 'trading_day', 'saved_at']),
      );
      expect(stored.toString(), isNot(contains(active.accountId)));
      expect(
        DaytimePreApprovalRecord.tryFromJson(
          stored,
        )!.matches(key, day, DateTime.utc(2026, 11, 13, 17)),
        isTrue,
      );
      expect(
        record.matches(key, day, morning.subtract(const Duration(seconds: 1))),
        isFalse,
      );
      expect(
        record.matches(key, day, morning.add(const Duration(days: 1))),
        isFalse,
      );
      expect(record.matches(key, '2026-11-12', morning), isFalse);
      expect(
        DaytimePreApprovalRecord.tryFromJson({...stored, 'saved_at': false}),
        isNull,
      );
      expect(
        DaytimePreApprovalRecord.tryFromJson({
          ...stored,
          'trading_day': '2026-11-12',
        }),
        isNull,
      );
      final restored = DaytimePreApprovalNotifier();
      await Future<void>.delayed(Duration.zero);
      expect(restored.state?.planDigest, key);
      final clearing = DaytimePreApprovalNotifier();
      expect(await clearing.clear(), isTrue);
      expect(clearing.state, isNull);
      expect(
        await notifier.save(
          digest: key,
          tradingDay: day,
          now: DateTime.utc(2026, 11, 13, 16),
        ),
        isFalse,
      );
      for (final n in [notifier, restored, clearing]) {
        n.dispose();
      }
    },
  );

  test(
    'Monday morning in Korea targets Monday, holidays never roll forward',
    () {
      String? daylight(DateTime d) => reviewTradingDay(d, regular: false);
      expect(daylight(DateTime.utc(2026, 11, 15, 22)), '2026-11-16');
      expect(daylight(DateTime.utc(2026, 11, 15, 20, 59)), isNull);
      expect(daylight(DateTime.utc(2026, 11, 26, 3)), isNull);
      expect(daylight(DateTime.utc(2026, 11, 14, 5)), isNull);
      expect(daylight(DateTime.utc(2026, 11, 13, 14, 29)), day);
      expect(daylight(DateTime.utc(2026, 11, 13, 14, 30)), isNull);
      expect(daylight(DateTime.utc(2026, 6, 9, 13, 30)), isNull);
      expect(daylight(DateTime.utc(2030, 6, 11, 4)), isNull);
      expect(
        reviewTradingDay(DateTime.utc(2026, 11, 13, 19), regular: true),
        day,
      );
    },
  );

  test('a failed preflight releases only its own queue slot', () async {
    final limiter = OutboundRateLimiter(
      minInterval: const Duration(milliseconds: 1),
    );
    final gate = Completer<void>();
    final log = <int>[];
    final a = limiter.acquire(
      prepare: () async {
        log.add(1);
        await gate.future;
        throw StateError('cancelled');
      },
    );
    final b = limiter.acquire(prepare: () async => log.add(2));
    final c = limiter.acquire(prepare: () async => log.add(3));
    await Future<void>.delayed(Duration.zero);
    expect(log, [1]);
    gate.complete();
    await expectLater(a, throwsStateError);
    await Future.wait([b, c]);
    expect(log, [1, 2, 3]);
  });

  test(
    'OrderColorModeNotifier toggles between Korean and US color schemes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final notifier = OrderColorModeNotifier();
      expect(notifier.state, OrderColorMode.korean);
      expect(notifier.state.buyColor(), AppColors.positive);
      expect(notifier.state.sellColor(), AppColors.negative);

      await notifier.toggle();
      expect(notifier.state, OrderColorMode.us);
      expect(notifier.state.buyColor(), AppColors.buy);
      expect(notifier.state.sellColor(), AppColors.sell);
    },
  );

  test(
    'far-target comparison preserves execution priority and excludes unsafe cases',
    () {
      const buyLine = DongpaOrderLine(
        orderType: 'BUY_LOC',
        price: 31.50,
        qty: 5,
        sourceDate: '2026-11-13',
      );
      const farSellLine = DongpaOrderLine(
        orderType: 'SELL_LOC',
        price: 45.00, // +50% above $30.00 reference close
        qty: 5,
        sourceDate: '2026-11-01',
        stopLossDate: '2026-12-10',
      );
      final coordination = coordinateOrderLines(
        lines: const [
          CoordinatorLine(
            strategyId: 'dongpa_soxl',
            symbol: 'SOXL',
            side: CoordinatorSide.buy,
            price: 31.50,
            qty: 5,
            method: 'LOC',
            sourceRef: '2026-11-13',
          ),
          CoordinatorLine(
            strategyId: 'dongpa_soxl',
            symbol: 'SOXL',
            side: CoordinatorSide.sell,
            price: 45.00,
            qty: 5,
            method: 'LOC',
            sourceRef: '2026-11-01',
          ),
        ],
        availableCashUsd: 100000,
      );

      const settings = KisSelfTradeGuardSettings(
        enabled: true,
        conflictResolutionEnabled: true,
        smartTargetFilterEnabled: true,
      );
      KisSelfTradeGuardDecision guard(DongpaOrderLine sell) =>
          evaluateSelfTradeGuard(
            settings: settings,
            coordination: coordination,
            lines: [buyLine, sell],
            strategyId: 'dongpa_soxl',
            todayDate: '2026-11-13',
          );
      final decision = guard(farSellLine);
      expect(decision.status, KisSelfTradeGuardStatus.resolved);
      expect(decision.submitLines, [farSellLine]);
      expect(decision.skippedBuyLines, [buyLine]);
      expect(
        previewFarTargets(
          settings: settings,
          decision: decision,
          referenceClose: 30,
        ),
        (sellShares: 5, buyShares: 5, threshold: 0.15),
      );
      for (final badStop in [
        null,
        '2026-11-12',
        '2026-11-13',
        '2026-11-31',
        'invalid',
      ]) {
        final sell = DongpaOrderLine(
          orderType: 'SELL_LOC',
          price: 45,
          qty: 5,
          sourceDate: '2026-11-01',
          stopLossDate: badStop,
        );
        expect(
          previewFarTargets(
            settings: settings,
            decision: guard(sell),
            referenceClose: 30,
          ),
          isNull,
        );
      }
      expect(
        previewFarTargets(
          settings: settings,
          decision: decision,
          referenceClose: 40,
        ),
        isNull,
      );
      expect(
        previewFarTargets(
          settings: settings,
          decision: guard(
            const DongpaOrderLine(
              orderType: 'SELL_MOC',
              price: 45,
              qty: 5,
              sourceDate: '2026-11-01',
              stopLossDate: '2026-12-10',
            ),
          ),
          referenceClose: 30,
        ),
        isNull,
      );
      expect(
        KisSelfTradeGuardSettings.fromJson({
          ...settings.toJson(),
          'unreachable_target_gap_pct': 'oops',
        }).smartTargetFilterActive,
        isFalse,
      );
    },
  );

  test(
    'OutboundRateLimiter spaces concurrent bursts according to minInterval',
    () async {
      final limiter = OutboundRateLimiter(
        minInterval: const Duration(milliseconds: 35),
      );
      final timestamps = <DateTime>[];
      await Future.wait([
        for (var i = 0; i < 3; i++)
          limiter.acquire().then((_) => timestamps.add(DateTime.now())),
      ]);

      expect(timestamps, hasLength(3));
      expect(
        timestamps[2].difference(timestamps[0]).inMilliseconds,
        greaterThanOrEqualTo(60),
      );
    },
  );
}
