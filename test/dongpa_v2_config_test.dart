import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';

void main() {
  test('effective-dated settings resolve all values without touching V1', () {
    final first = DongpaV2ConfigPeriod.standardDefault;
    final second = DongpaV2ConfigPeriod(
      effectiveDate: DateTime(2025, 6, 1),
      maxHorses: 5,
      profitCompoundRate: 0.8,
      lossCompoundRate: 0.25,
      monthlyWithdrawalRate: 0.1,
      monthlyWithdrawalDay: 15,
      commissionRate: 0.0007,
      secFeeRate: 0.00001,
      renewalPeriod: 8,
      aggressiveBuyRate: 0.04,
      aggressiveSellRate: 0.02,
      aggressiveHoldDays: 6,
      safeBuyRate: 0.025,
      safeSellRate: 0.001,
      safeHoldDays: 25,
    );
    final settings = DongpaV2Settings(
      startDate: DateTime(2025, 1, 1),
      initialCapital: 10000,
      periods: [first, second],
    );

    expect(settings.effectiveAt(DateTime(2025, 5, 31)), same(first));
    expect(settings.effectiveAt(DateTime(2025, 6, 1)), same(second));
    expect(settings.executionPolicy, DongpaV2ExecutionPolicy.shadowOnly);
    expect(settings.toJson()['schema_version'], 2);
    expect(
      DongpaV2Settings.fromJson(settings.toJson()).toJson(),
      settings.toJson(),
    );
  });

  test('invalid or ambiguous settings fail before replay', () {
    expect(
      () => DongpaV2Settings(
        startDate: DateTime(2025, 1, 1),
        initialCapital: 10000,
        periods: [
          DongpaV2ConfigPeriod.standardDefault,
          DongpaV2ConfigPeriod.standardDefault,
        ],
      ),
      throwsFormatException,
    );
    expect(
      () => DongpaV2Settings(
        startDate: DateTime(2025, 1, 1),
        initialCapital: 0,
        periods: [DongpaV2ConfigPeriod.standardDefault],
      ),
      throwsFormatException,
    );
    expect(
      () => DongpaV2Settings(
        startDate: DateTime(2025, 1, 1, 1),
        initialCapital: 10000,
        periods: [DongpaV2ConfigPeriod.standardDefault],
      ),
      throwsFormatException,
    );

    final malformed = DongpaV2Settings.standardDefault.toJson();
    malformed['adjustments'] = ['not-an-adjustment'];
    expect(() => DongpaV2Settings.fromJson(malformed), throwsFormatException);
    final missingAuditList = DongpaV2Settings.standardDefault.toJson()
      ..remove('adjustments');
    expect(
      () => DongpaV2Settings.fromJson(missingAuditList),
      throwsFormatException,
    );
    final missingPolicy = DongpaV2Settings.standardDefault.toJson()
      ..remove('execution_policy');
    expect(
      () => DongpaV2Settings.fromJson(missingPolicy),
      throwsFormatException,
    );
    final fractionalInteger = DongpaV2Settings.standardDefault.toJson();
    (fractionalInteger['periods'] as List<dynamic>).first['max_horses'] = 7.9;
    expect(
      () => DongpaV2Settings.fromJson(fractionalInteger),
      throwsFormatException,
    );
    expect(
      () => DongpaV2Settings(
        startDate: DateTime(2025, 1, 1),
        initialCapital: 10000,
        periods: [
          DongpaV2ConfigPeriod(
            effectiveDate: DateTime(2025, 1, 1),
            maxHorses: 7,
            profitCompoundRate: 0.75,
            lossCompoundRate: 0.3,
            monthlyWithdrawalRate: 0.05,
            monthlyWithdrawalDay: 20,
            commissionRate: 0.6,
            secFeeRate: 0.4,
            renewalPeriod: 10,
            aggressiveBuyRate: 0.05,
            aggressiveSellRate: 0.025,
            aggressiveHoldDays: 7,
            safeBuyRate: 0.03,
            safeSellRate: 0.002,
            safeHoldDays: 30,
          ),
        ],
      ),
      throwsFormatException,
    );
  });

  test('V2 is registered disabled and preview-only by default', () {
    final allocation = defaultAllocations(
      10000,
    ).singleWhere((item) => item.strategyId == dongpaV2StrategyId);
    final runState = defaultRunStates().singleWhere(
      (item) => item.strategyId == dongpaV2StrategyId,
    );
    expect(allocation.enabled, isFalse);
    expect(allocation.maxNotional, 0);
    expect(runState.mode, 'preview_only');

    final unsafeAllocation = allocation.copyWith(
      enabled: true,
      maxNotional: 10000,
      maxSingleOrderNotional: 1000,
    );
    final unsafeRunState = runState.copyWith(mode: 'operating');
    final safeAllocation = enforceStrategyAllocationSafety(unsafeAllocation);
    final safeRunState = enforceStrategyRunStateSafety(unsafeRunState);
    expect(safeAllocation.enabled, isFalse);
    expect(safeAllocation.maxNotional, 0);
    expect(safeAllocation.maxSingleOrderNotional, 0);
    expect(safeRunState.mode, 'preview_only');
    expect(
      strategyRunModeOf([unsafeRunState], dongpaV2StrategyId),
      'preview_only',
    );
  });
}
