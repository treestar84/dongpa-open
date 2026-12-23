import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/orders/live_capital_guard.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/strategy/strategy_allocation.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import '../integration_test/capital_safety_scenario.dart';
import 'support/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TrackedOrder order({int qty = 1, double price = 10}) => TrackedOrder(
    id: 'buy',
    phase: OrderPhase.submitted,
    method: 'LIMIT',
    side: OrderSide.buy,
    qty: qty,
    price: price,
    createdAt: DateTime(2026),
    symbol: 'SOXL',
    exchange: 'AMEX',
    strategyId: 'dongpa_soxl',
  );
  AccountBalance balance({
    double cash = 100,
    double eval = 50,
    bool verified = true,
  }) => AccountBalance(
    cashUsd: cash,
    cashUsdVerified: verified,
    totalEvalUsd: eval,
    unrealizedPnlUsd: 0,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'AMEX',
        qty: '1',
        avgPrice: 50,
        evalUsd: eval,
        pnlUsd: 0,
      ),
    ],
  );
  void check({
    double cap = 100,
    double cash = 100,
    double eval = 50,
    bool verified = true,
    List<TrackedOrder> pending = const [],
    double price = 10,
  }) => validateCapitalExposure(
    balance: balance(cash: cash, eval: eval, verified: verified),
    allocation: StrategyAllocation(
      strategyId: 'dongpa_soxl',
      enabled: true,
      maxNotional: cap,
      maxSingleOrderNotional: 100,
      notes: const [],
    ),
    confirmedCapital: 100,
    order: order(price: price),
    openBuys: pending,
  );
  test('holdings + pending + new buy + cost buffer, exact cents boundary', () {
    check(cap: 60.05);
    expect(() => check(cap: 60.04), throwsA(isA<BusinessError>()));
    expect(
      () => check(cap: 100, pending: [order(price: 40)]),
      throwsA(isA<BusinessError>()),
    );
    expect(() => check(cash: 10), throwsA(isA<BusinessError>()));
    expect(() => check(verified: false), throwsA(isA<BusinessError>()));
    expect(() => check(eval: double.nan), throwsA(isA<BusinessError>()));
    expect(() => check(cap: double.infinity), throwsA(isA<BusinessError>()));
    // Falling mark-to-market cannot free acquisition risk budget.
    expect(() => check(eval: 10, cap: 50), throwsA(isA<BusinessError>()));
  });
  test(
    'actual account policy → confirmed lots → atomic order → rollback/restore',
    () async {
      tz.initializeTimeZones();
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('capital-e2e');
      final original = PathProviderPlatform.instance;
      PathProviderPlatform.instance = FakePathProviderPlatform(dir);
      final db = await AppDatabase.open(
        path: '${dir.path}/db',
        factory: databaseFactoryFfi,
      );
      try {
        await runCapitalSafetyScenario(db, '${dir.path}/no-legacy');
      } finally {
        await db.close();
        PathProviderPlatform.instance = original;
        await dir.delete(recursive: true);
      }
    },
  );
}
