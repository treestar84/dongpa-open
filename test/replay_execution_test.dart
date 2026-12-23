import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_simulator.dart';
import 'package:trade_bot/data/breakout/breakout_simulator.dart';
import 'package:trade_bot/domain/backtest/replay_execution.dart';
import 'package:trade_bot/domain/dongpa/dongpa_capital_adjustment.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';

void main() {
  final start = DateTime(2026, 1, 2);
  final prices = [(start, 100.0), (DateTime(2026, 1, 5), 100.0)];
  final config = DongpaConfig.defaultConfig.copyWith(
    startDate: start,
    initialCapital: 1000,
    seedSplit: 1,
    safeBuyRate: 0,
    commissionRate: 0.001,
  );

  test(
    'report execution prevents V1 fee overdraft without altering core formula',
    () {
      final legacy = simulate(config, prices, [], {}, prices.last.$1);
      expect(legacy.first.cashBalance, -1);
      final funded = simulate(
        config,
        prices,
        [],
        {},
        prices.last.$1,
        replayExecution: ReplayExecution(),
      );
      expect(funded.first.buyQty, isNull);
      expect(funded.first.cashBalance, 1000);
    },
  );

  test('capital target is not cash; explicit transfers conserve equity', () {
    final c = config.copyWith(renewalPeriod: 1);
    final rows = simulate(
      c,
      prices,
      [],
      {},
      prices.last.$1,
      capitalAdjustments: [
        DongpaCapitalAdjustment(
          id: 'budget',
          effectiveFrom: start,
          targetCapital: 5000,
        ),
      ],
      replayExecution: ReplayExecution(
        blockedBuyDates: prices.map((p) => p.$1).toSet(),
        cashMovements: {prices.last.$1: -250},
      ),
    );
    expect(rows.first.capital, 5000);
    expect(rows.first.totalAssets, 1000);
    expect(rows.last.totalAssets, 750);
  });

  test('unsettled proceeds remain assets but cannot fund a buy', () {
    final rows = simulate(
      config,
      prices,
      [],
      {},
      prices.last.$1,
      replayExecution: ReplayExecution(reservedCash: {start: 1000}),
    );
    expect(rows.first.buyQty, isNull);
    expect(rows.first.totalAssets, 1000);
  });

  test('bad or unconsumed execution facts fail closed', () {
    for (final value in [double.nan, double.infinity]) {
      expect(
        () => ReplayExecution(cashMovements: {start: value}),
        throwsArgumentError,
      );
    }
    expect(
      () => ReplayExecution(reservedCash: {start: -1}),
      throwsArgumentError,
    );
    expect(
      () => simulate(
        config,
        prices,
        [],
        {},
        prices.last.$1,
        replayExecution: ReplayExecution(cashMovements: {start: -1001}),
      ),
      throwsStateError,
    );
    expect(
      () => simulate(
        config,
        prices,
        [],
        {},
        prices.last.$1,
        replayExecution: ReplayExecution(
          cashMovements: {DateTime(2026, 1, 3): 1},
        ),
      ),
      throwsArgumentError,
    );
    expect(
      () => simulateBreakout(
        BreakoutConfig.defaultConfig.copyWith(startDate: start),
        prices,
        prices.last.$1,
        replayExecution: ReplayExecution(reservedCash: {start: 20000}),
      ),
      throwsStateError,
    );
  });
}
