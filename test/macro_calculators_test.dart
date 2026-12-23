import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/macro/macro_calculators.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

const _sectorSymbols = [
  'XLK',
  'XLY',
  'XLF',
  'XLV',
  'XLI',
  'XLC',
  'XLE',
  'XLP',
  'XLU',
  'XLB',
  'XLRE',
];

void main() {
  test('macro statuses calculate with real FRED series identifiers', () {
    final series = {
      'NFCI': _series('NFCI', [-0.6]),
      'BAMLH0A0HYM2': _series('BAMLH0A0HYM2', [3.2]),
      'T10Y3M': _series('T10Y3M', [0.8]),
      'DFII10': _series('DFII10', [1.2]),
      'T10YIE': _series('T10YIE', [2.2]),
      'T5YIE': _series('T5YIE', [2.1]),
      'VIXCLS': _series('VIXCLS', [14.0]),
      'WALCL': _series('WALCL', [8000000, 8100000]),
      'RRPONTSYD': _series('RRPONTSYD', [300000]),
      'CFNAI': _series('CFNAI', [0.20]),
      'DTWEXBGS': _series('DTWEXBGS', [120, 118]),
      'UMCSENT': _series('UMCSENT', [78.0, 82.0]),
      'ICSA': _weeklySeries('ICSA', count: 20, value: 230000),
      'SAHMREALTIME': _monthlySeries('SAHMREALTIME', count: 15, value: 0.15),
      'M2SL': _monthlyGrowthSeries('M2SL', count: 15, base: 20000, yoyPct: 4.0),
      'IPG3344S': _monthlyGrowthSeries(
        'IPG3344S',
        count: 15,
        base: 100,
        yoyPct: 8.0,
      ),
      'NEWORDER': _monthlyGrowthSeries(
        'NEWORDER',
        count: 15,
        base: 70000,
        yoyPct: 3.0,
      ),
    };

    final statuses = calculateMacroStatuses(
      fredSeries: series,
      etfBars: {
        'SPY': _bars(100),
        'QQQ': _bars(100),
        'IWM': _bars(100),
        'HYG': _bars(100),
        for (final symbol in _sectorSymbols) symbol: _bars(100),
      },
      now: DateTime.utc(2026, 6, 8),
      calendarEvents: [
        MacroCalendarEvent(
          title: 'Employment Situation',
          date: DateTime.utc(2026, 6, 10),
          source: 'fixture',
          importance: 3,
        ),
      ],
      putCallRatio: MacroPutCallRatioSnapshot(
        ratio: 0.92,
        date: DateTime.utc(2026, 6, 7),
        source: 'fixture',
      ),
    );

    expect(statuses, hasLength(MacroIndicatorId.values.length));
    expect(statuses.map((status) => status.id), MacroIndicatorId.values);
    expect(statuses.every((status) => status.isAvailable), isTrue);
    for (final status in statuses.where((status) => status.isAvailable)) {
      final decision = status.compactDecision;
      expect(
        decision.confirmationMetric.value,
        allOf(contains('품질'), contains('점')),
        reason: status.id.name,
      );
      expect(
        decision.blockerRiskMetric.value,
        allOf(contains('위험'), contains('점')),
        reason: status.id.name,
      );
    }
    final financialConditions = statuses.first;
    expect(financialConditions.metrics['nfci'], -0.6);
    expect(financialConditions.metrics['nfciPrevious30'], -0.6);
    expect(financialConditions.metrics['nfciChange30'], 0);
    expect(financialConditions.metrics['nfciMinimum365'], -0.6);
    expect(financialConditions.metrics['nfciMaximum365'], -0.6);
    expect(financialConditions.metrics['nfciRange365'], 0);
    expect(financialConditions.metrics['nfciObservationCount365'], 1);
    expect(financialConditions.metrics['nfciFiniteObservationCount365'], 1);
    expect(financialConditions.metrics['nfciFiniteObservationRatio365'], 1);
    expect(financialConditions.metrics['nfciRangePosition'], 0);
    expect(financialConditions.metrics['nfciTighteningDays'], 0);
    expect(financialConditions.metrics['nfciRiskDays'], 0);
    expect(financialConditions.metrics['nfciStressDays'], 0);
    expect(financialConditions.metrics['nfciPhase'], 0);
    expect(financialConditions.metrics['nfciAverageDistance'], 0.6);
    expect(
      financialConditions.metrics['nfciRiskDistance'],
      closeTo(1.3, 1e-12),
    );
    expect(financialConditions.metrics['nfciStressWatch'], 0);
    expect(financialConditions.metrics['nfciQualityScore'], 68);
    expect(financialConditions.metrics['nfciStressIntensityScore'], 0);
    expect(
      financialConditions.metrics['nfciEasingImpulseScore'],
      closeTo(64.857, 0.001),
    );
    expect(financialConditions.metrics['nfciEasingSignal'], 0);
    expect(financialConditions.metrics['supportiveThreshold'], -0.3);
    expect(financialConditions.title, '금융환경');
    expect(financialConditions.displayLabel, '우호적');
    expect(financialConditions.valueLabel, '-0.60');
    expect(financialConditions.isAvailable, isTrue);
    expect(
      financialConditions.compactDecision.stateOrScore,
      contains('${financialConditions.score}점'),
    );
    expect(financialConditions.compactDecision.primaryMetric.label, '주요');
    expect(financialConditions.compactDecision.primaryMetric.value, '-0.60');
    expect(
      financialConditions.compactDecision.confirmationMetric.value,
      isNotEmpty,
    );
    expect(
      financialConditions.compactDecision.blockerRiskMetric.value,
      isNotEmpty,
    );
    expect(
      financialConditions.compactDecision.freshnessAvailabilityLabel,
      '2026-01-01',
    );
    final creditRisk = statuses[1];
    expect(creditRisk.metrics['highYieldOas'], 3.2);
    expect(creditRisk.metrics['highYieldOasPrevious90'], 3.2);
    expect(creditRisk.metrics['highYieldOasChange90'], 0);
    expect(creditRisk.metrics['highYieldOasMinimum365'], 3.2);
    expect(creditRisk.metrics['highYieldOasMaximum365'], 3.2);
    expect(creditRisk.metrics['highYieldOasRange365'], 0);
    expect(creditRisk.metrics['highYieldOasObservationCount365'], 1);
    expect(creditRisk.metrics['highYieldOasFiniteObservationCount365'], 1);
    expect(creditRisk.metrics['highYieldOasFiniteObservationRatio365'], 1);
    expect(creditRisk.metrics['highYieldOasRangePosition'], 0);
    expect(creditRisk.metrics['highYieldOasStressDays'], 0);
    expect(creditRisk.metrics['highYieldOasRiskDays'], 0);
    expect(creditRisk.metrics['highYieldOasPeak30'], 3.2);
    expect(creditRisk.metrics['highYieldOasDaysSincePeak30'], 0);
    expect(creditRisk.metrics['highYieldOasPeakDrawdownPct'], 0);
    expect(creditRisk.metrics['highYieldOasReliefConfirmationScore'], 0);
    expect(creditRisk.metrics['highYieldOasReliefSignal'], 0);
    expect(creditRisk.metrics['highYieldOasPhase'], 0);
    expect(creditRisk.metrics['highYieldOasRiskDistance'], 3.8);
    expect(creditRisk.metrics['highYieldOasStressWatch'], 0);
    expect(creditRisk.metrics['highYieldOasQualityScore'], 68);
    expect(creditRisk.metrics['creditRiskThreshold'], 7.0);
    final yieldCurve = statuses[2];
    expect(yieldCurve.metrics['yieldCurveSpread'], 0.8);
    expect(yieldCurve.metrics['yieldCurvePrevious90'], 0.8);
    expect(yieldCurve.metrics['yieldCurveChange90'], 0);
    expect(yieldCurve.metrics['yieldCurveInversionDays'], 0);
    expect(yieldCurve.metrics['yieldCurveMinimum90'], 0.8);
    expect(yieldCurve.metrics['yieldCurveMaximum90'], 0.8);
    expect(yieldCurve.metrics['yieldCurveRange90'], 0);
    expect(yieldCurve.metrics['yieldCurveTrough90'], 0.8);
    expect(yieldCurve.metrics['yieldCurveDaysSinceTrough90'], 0);
    expect(yieldCurve.metrics['yieldCurveTroughRecovery'], 0);
    expect(yieldCurve.metrics['yieldCurveObservationCount365'], 1);
    expect(yieldCurve.metrics['yieldCurveFiniteObservationCount365'], 1);
    expect(yieldCurve.metrics['yieldCurveFiniteObservationRatio365'], 1);
    expect(yieldCurve.metrics['yieldCurvePhase'], 0);
    expect(yieldCurve.metrics['yieldCurveRecessionWatch'], 0);
    expect(yieldCurve.metrics['yieldCurveQualityScore'], 68);
    expect(yieldCurve.metrics['yieldCurveRecessionPressureScore'], 0);
    expect(yieldCurve.metrics['yieldCurveSteepeningConfirmationScore'], 0);
    expect(yieldCurve.metrics['yieldCurveZeroRecoverySignal'], 0);
    expect(yieldCurve.metrics['steepThreshold'], 1.2);
    expect(yieldCurve.metrics['supportiveThreshold'], 0.5);
    expect(yieldCurve.metrics['inversionThreshold'], 0.0);
    expect(yieldCurve.metrics['cautionThreshold'], -0.5);
    expect(yieldCurve.metrics['recessionRiskThreshold'], -1.2);
    final realYield = statuses[3];
    expect(realYield.metrics['realYield'], 1.2);
    expect(realYield.metrics['realYieldPrevious90'], 1.2);
    expect(realYield.metrics['realYieldChange90'], 0);
    expect(realYield.metrics['realYieldMinimum365'], 1.2);
    expect(realYield.metrics['realYieldMaximum365'], 1.2);
    expect(realYield.metrics['realYieldRange365'], 0);
    expect(realYield.metrics['realYieldPeak90'], 1.2);
    expect(realYield.metrics['realYieldDaysSincePeak90'], 0);
    expect(realYield.metrics['realYieldPeakDrawdownPct'], 0);
    expect(realYield.metrics['realYieldObservationCount365'], 1);
    expect(realYield.metrics['realYieldFiniteObservationCount365'], 1);
    expect(realYield.metrics['realYieldFiniteObservationRatio365'], 1);
    expect(realYield.metrics['realYieldRangePosition'], 0);
    expect(realYield.metrics['realYieldPressureDays'], 0);
    expect(realYield.metrics['realYieldRiskDays'], 0);
    expect(realYield.metrics['realYieldPhase'], 0);
    expect(realYield.metrics['realYieldBurdenDistance'], closeTo(1.4, 1e-12));
    expect(realYield.metrics['realYieldDiscountRateWatch'], 0);
    expect(realYield.metrics['realYieldQualityScore'], 68);
    expect(
      realYield.metrics['realYieldDiscountRatePressureScore'],
      closeTo(3.333333, 0.000001),
    );
    expect(realYield.metrics['realYieldReliefConfirmationScore'], 0);
    expect(realYield.metrics['realYieldReliefSignal'], 0);
    expect(realYield.metrics['verySupportiveThreshold'], 0.5);
    expect(realYield.metrics['supportiveThreshold'], 1.0);
    expect(realYield.metrics['stableThreshold'], 1.6);
    expect(realYield.metrics['neutralThreshold'], 2.1);
    expect(realYield.metrics['cautionThreshold'], 2.6);
    expect(realYield.metrics['riskThreshold'], 3.1);
    final inflationExpectations = statuses[4];
    expect(inflationExpectations.metrics['breakeven10y'], 2.2);
    expect(inflationExpectations.metrics['breakeven10yPrevious5'], 2.2);
    expect(inflationExpectations.metrics['breakeven10yPrevious20'], 2.2);
    expect(inflationExpectations.metrics['breakeven10yPrevious90'], 2.2);
    expect(inflationExpectations.metrics['breakeven10yChange5'], 0);
    expect(inflationExpectations.metrics['breakeven10yChange20'], 0);
    expect(inflationExpectations.metrics['breakeven10yChange90'], 0);
    expect(inflationExpectations.metrics['breakeven10yMinimum365'], 2.2);
    expect(inflationExpectations.metrics['breakeven10yMaximum365'], 2.2);
    expect(inflationExpectations.metrics['breakeven10yRange365'], 0);
    expect(inflationExpectations.metrics['breakeven10yPeak365'], 2.2);
    expect(inflationExpectations.metrics['breakeven10yDaysSincePeak365'], 0);
    expect(inflationExpectations.metrics['breakeven10yPeakDrawdown'], 0);
    expect(inflationExpectations.metrics['breakeven10yObservationCount365'], 1);
    expect(
      inflationExpectations.metrics['breakeven10yFiniteObservationCount365'],
      1,
    );
    expect(
      inflationExpectations.metrics['breakeven10yFiniteObservationRatio365'],
      1,
    );
    expect(inflationExpectations.metrics['breakeven10yRangePosition'], 0);
    expect(inflationExpectations.metrics['breakeven10yAnchoredDays'], 1);
    expect(inflationExpectations.metrics['breakeven10yOverheatingDays'], 0);
    expect(inflationExpectations.metrics['breakeven10yDeflationDays'], 0);
    expect(inflationExpectations.metrics['breakeven10yPhase'], 2);
    expect(
      inflationExpectations.metrics['breakeven10yUpperBandDistance'],
      closeTo(0.2, 1e-12),
    );
    expect(
      inflationExpectations.metrics['breakeven10yLowerBandDistance'],
      closeTo(0.5, 1e-12),
    );
    expect(inflationExpectations.metrics['breakeven5y'], 2.1);
    expect(inflationExpectations.metrics['breakeven5yNearestLagDays'], 0);
    expect(inflationExpectations.metrics['breakeven5yPrevious30'], 2.1);
    expect(inflationExpectations.metrics['breakeven5yPrevious90'], 2.1);
    expect(inflationExpectations.metrics['breakeven5yChange30'], 0);
    expect(inflationExpectations.metrics['breakeven5yChange90'], 0);
    expect(inflationExpectations.metrics['breakeven5yObservationCount365'], 1);
    expect(
      inflationExpectations.metrics['breakeven5yFiniteObservationCount365'],
      1,
    );
    expect(
      inflationExpectations.metrics['breakeven5yFiniteObservationRatio365'],
      1,
    );
    expect(inflationExpectations.metrics['breakeven5yQualityScore'], 68);
    expect(
      inflationExpectations.metrics['breakeven5y10ySpread'],
      closeTo(-0.1, 1e-12),
    );
    expect(inflationExpectations.metrics['breakeven5y10ySpreadChange30'], 0);
    expect(inflationExpectations.metrics['breakevenFrontEndPremiumScore'], 0);
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumLevelScore'],
      0,
    );
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumCurveScore'],
      0,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumSpreadChange30Score'],
      0,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumFiveYearChange30Score'],
      0,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumRelativeMomentumScore'],
      0,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumTenYearAnchorMultiplier'],
      1,
    );
    expect(inflationExpectations.metrics['breakevenFrontEndPremiumSignal'], 0);
    expect(inflationExpectations.metrics['breakeven10yInflationWatch'], 0);
    expect(inflationExpectations.metrics['breakeven10yQualityScore'], 68);
    expect(inflationExpectations.metrics['breakeven10yTailRiskScore'], 0);
    expect(
      inflationExpectations.metrics['breakeven10yReaccelerationPressureScore'],
      closeTo(1.333, 0.001),
    );
    expect(
      inflationExpectations.metrics['breakeven10yReaccelerationLevelScore'],
      0,
    );
    expect(
      inflationExpectations.metrics['breakeven10yReaccelerationChange5Score'],
      0,
    );
    expect(
      inflationExpectations.metrics['breakeven10yReaccelerationUpperBandScore'],
      closeTo(11.111, 0.001),
    );
    expect(
      inflationExpectations.metrics['breakeven10yReaccelerationWatchScore'],
      0,
    );
    expect(
      inflationExpectations.metrics['breakeven10yReaccelerationSignal'],
      0,
    );
    expect(
      inflationExpectations.metrics['breakeven10yCoolingConfirmationScore'],
      0,
    );
    expect(inflationExpectations.metrics['breakeven10yCoolingSignal'], 0);
    expect(inflationExpectations.metrics['deflationRiskThreshold'], 1.2);
    expect(inflationExpectations.metrics['stableThreshold'], 1.2);
    expect(inflationExpectations.metrics['goldilocksHighThreshold'], 2.4);
    expect(inflationExpectations.metrics['neutralThreshold'], 2.7);
    expect(inflationExpectations.metrics['cautionThreshold'], 3.0);
    final volatility = statuses[5];
    expect(volatility.metrics['vix'], 14.0);
    expect(volatility.metrics['vixPrevious90'], 14.0);
    expect(volatility.metrics['vixChange90'], 0);
    expect(volatility.metrics['vixMinimum365'], 14.0);
    expect(volatility.metrics['vixMaximum365'], 14.0);
    expect(volatility.metrics['vixAverage365'], 14.0);
    expect(volatility.metrics['vixStdDev365'], isNull);
    expect(volatility.metrics['vixZScore365'], isNull);
    expect(volatility.metrics['vixPercentile365'], isNull);
    expect(volatility.metrics['vixRange365'], 0);
    expect(volatility.metrics['vixObservationCount365'], 1);
    expect(volatility.metrics['vixFiniteObservationCount365'], 1);
    expect(volatility.metrics['vixFiniteObservationRatio365'], 1);
    expect(volatility.metrics['vixRangePosition'], 0);
    expect(volatility.metrics['vixCalmDays'], 1);
    expect(volatility.metrics['vixComplacencyDays'], 0);
    expect(volatility.metrics['vixElevatedDays'], 0);
    expect(volatility.metrics['vixShockDays'], 0);
    expect(volatility.metrics['vixPhase'], 0);
    expect(volatility.metrics['vixElevatedDistance'], 12.0);
    expect(volatility.metrics['vixRiskDistance'], 18.0);
    expect(volatility.metrics['vixVolatilityWatch'], 0);
    expect(volatility.metrics['vixQualityScore'], 68);
    expect(volatility.metrics['vixShockIntensityScore'], 0);
    expect(volatility.metrics['vixRegimePressureScore'], isNull);
    expect(volatility.metrics['complacencyThreshold'], 13.0);
    expect(volatility.metrics['supportiveThreshold'], 17.0);
    expect(volatility.metrics['stableThreshold'], 21.0);
    expect(volatility.metrics['neutralThreshold'], 26.0);
    expect(volatility.metrics['cautionThreshold'], 32.0);
    expect(volatility.metrics['riskThreshold'], 40.0);
    final fedLiquidity = statuses[6];
    expect(fedLiquidity.metrics['fedBalanceSheet'], 8100);
    expect(fedLiquidity.metrics['fedBalanceSheetPrevious90'], 8000);
    expect(fedLiquidity.metrics['fedBalanceSheetChange90'], 100);
    expect(
      fedLiquidity.metrics['fedBalanceSheetChange90Pct'],
      closeTo(1.25, 0.001),
    );
    expect(fedLiquidity.metrics['reverseRepo'], 300);
    expect(fedLiquidity.metrics['netLiquidity'], 7800);
    expect(fedLiquidity.metrics['fedBalanceSheetMinimum365'], 8000);
    expect(fedLiquidity.metrics['fedBalanceSheetMaximum365'], 8100);
    expect(fedLiquidity.metrics['fedBalanceSheetRange365'], 100);
    expect(fedLiquidity.metrics['fedBalanceSheetTrough365'], 8000);
    expect(fedLiquidity.metrics['fedBalanceSheetDaysSinceTrough365'], 100);
    expect(fedLiquidity.metrics['fedBalanceSheetTroughRecovery'], 100);
    expect(fedLiquidity.metrics['fedBalanceSheetTroughRecoveryPct'], 1.25);
    expect(fedLiquidity.metrics['fedBalanceSheetObservationCount365'], 2);
    expect(fedLiquidity.metrics['fedBalanceSheetFiniteObservationCount365'], 2);
    expect(fedLiquidity.metrics['fedBalanceSheetFiniteObservationRatio365'], 1);
    expect(fedLiquidity.metrics['fedBalanceSheetRangePosition'], 1.0);
    expect(
      fedLiquidity.metrics['reverseRepoAbsorptionRatio'],
      closeTo(0.037037, 0.000001),
    );
    expect(fedLiquidity.metrics['fedLiquidityExpansionDays'], 0);
    expect(fedLiquidity.metrics['fedLiquidityContractionDays'], 0);
    expect(fedLiquidity.metrics['fedLiquidityStressDays'], 0);
    expect(fedLiquidity.metrics['fedLiquidityPhase'], 1);
    expect(
      fedLiquidity.metrics['fedLiquidityNeutralDistance'],
      closeTo(1.75, 0.001),
    );
    expect(
      fedLiquidity.metrics['fedLiquidityStressDistance'],
      closeTo(5.25, 0.001),
    );
    expect(fedLiquidity.metrics['fedLiquidityWatch'], 0);
    expect(fedLiquidity.metrics['fedLiquidityQualityScore'], 82);
    expect(
      fedLiquidity.metrics['fedLiquidityStressIntensityScore'],
      closeTo(2.469, 0.001),
    );
    expect(
      fedLiquidity.metrics['fedLiquidityReexpansionConfirmationScore'],
      closeTo(61.773, 0.001),
    );
    expect(fedLiquidity.metrics['fedLiquidityReexpansionSignal'], 0);
    expect(fedLiquidity.metrics['supportiveThreshold'], 2.0);
    expect(fedLiquidity.metrics['stableThreshold'], -0.5);
    expect(fedLiquidity.metrics['neutralThreshold'], -2.0);
    expect(fedLiquidity.metrics['cautionThreshold'], -4.0);
    final growthCycle = statuses[7];
    expect(growthCycle.metrics['cfnaiMa3'], 0.20);
    expect(growthCycle.metrics['cfnaiMa3Previous30'], 0.20);
    expect(growthCycle.metrics['cfnaiMa3Change30'], 0);
    expect(growthCycle.metrics['cfnaiMa3Previous90'], 0.20);
    expect(growthCycle.metrics['cfnaiMa3Change90'], 0);
    expect(growthCycle.metrics['cfnaiMa3Minimum365'], 0.20);
    expect(growthCycle.metrics['cfnaiMa3Maximum365'], 0.20);
    expect(growthCycle.metrics['cfnaiMa3Range365'], 0);
    expect(growthCycle.metrics['cfnaiMa3Trough365'], 0.20);
    expect(growthCycle.metrics['cfnaiMa3ObservationsSinceTrough365'], 0);
    expect(growthCycle.metrics['cfnaiMa3TroughRecovery'], 0);
    expect(growthCycle.metrics['cfnaiMa3ObservationCount365'], 1);
    expect(growthCycle.metrics['cfnaiMa3FiniteObservationCount365'], 1);
    expect(growthCycle.metrics['cfnaiMa3FiniteObservationRatio365'], 1);
    expect(growthCycle.metrics['cfnaiMa3RangePosition'], 0);
    expect(growthCycle.metrics['cfnaiMa3ExpansionMonths'], 1);
    expect(growthCycle.metrics['cfnaiMa3ContractionMonths'], 0);
    expect(growthCycle.metrics['cfnaiMa3RecessionRiskMonths'], 0);
    expect(growthCycle.metrics['cfnaiMa3Phase'], 1);
    expect(growthCycle.metrics['cfnaiMa3ExpansionDistance'], 0.20);
    expect(
      growthCycle.metrics['cfnaiMa3RecessionRiskDistance'],
      closeTo(0.90, 1e-9),
    );
    expect(growthCycle.metrics['cfnaiMa3GrowthWatch'], 0);
    expect(growthCycle.metrics['cfnaiMa3QualityScore'], 68);
    expect(growthCycle.metrics['cfnaiMa3DownturnPressureScore'], 0);
    expect(growthCycle.metrics['cfnaiMa3ReaccelerationConfirmationScore'], 0);
    expect(growthCycle.metrics['cfnaiMa3ReaccelerationSignal'], 0);
    expect(growthCycle.metrics['cfnaiMonthly'], 0.20);
    expect(growthCycle.metrics['cfnaiMonthlyChange30'], 0);
    expect(growthCycle.metrics['boomThreshold'], 0.70);
    expect(growthCycle.metrics['supportiveThreshold'], 0.30);
    expect(growthCycle.metrics['expansionThreshold'], 0.0);
    expect(growthCycle.metrics['contractionThreshold'], -0.35);
    expect(growthCycle.metrics['recessionRiskThreshold'], -0.70);
    final dollarPressure = statuses[8];
    expect(dollarPressure.metrics['broadDollarIndex'], 118.0);
    expect(dollarPressure.metrics['broadDollarPrevious30'], 120.0);
    expect(dollarPressure.metrics['broadDollarPrevious60'], 120.0);
    expect(dollarPressure.metrics['broadDollarPrevious90'], 120.0);
    expect(
      dollarPressure.metrics['broadDollarChange30Pct'],
      closeTo(-1.666, 0.001),
    );
    expect(
      dollarPressure.metrics['broadDollarChange60Pct'],
      closeTo(-1.666, 0.001),
    );
    expect(
      dollarPressure.metrics['broadDollarChange90Pct'],
      closeTo(-1.666, 0.001),
    );
    expect(dollarPressure.metrics['broadDollarMinimum365'], 118.0);
    expect(dollarPressure.metrics['broadDollarMaximum365'], 120.0);
    expect(dollarPressure.metrics['broadDollarRange365'], 2.0);
    expect(dollarPressure.metrics['broadDollarPeak365'], 120.0);
    expect(dollarPressure.metrics['broadDollarDaysSincePeak365'], 100);
    expect(dollarPressure.metrics['broadDollarPeakDrawdown'], -2.0);
    expect(
      dollarPressure.metrics['broadDollarPeakDrawdownPct'],
      closeTo(-1.666, 0.001),
    );
    expect(dollarPressure.metrics['broadDollarObservationCount365'], 2);
    expect(dollarPressure.metrics['broadDollarFiniteObservationCount365'], 2);
    expect(dollarPressure.metrics['broadDollarFiniteObservationRatio365'], 1);
    expect(dollarPressure.metrics['broadDollarRangePosition'], 0.0);
    expect(dollarPressure.metrics['broadDollarStrengthDays'], 0);
    expect(dollarPressure.metrics['broadDollarRiskDays'], 0);
    expect(dollarPressure.metrics['broadDollarReliefDays'], 0);
    expect(dollarPressure.metrics['broadDollarPhase'], 1);
    expect(
      dollarPressure.metrics['broadDollarNeutralDistance'],
      closeTo(3.166, 0.001),
    );
    expect(
      dollarPressure.metrics['broadDollarRiskDistance'],
      closeTo(5.666, 0.001),
    );
    expect(dollarPressure.metrics['broadDollarWatch'], 0);
    expect(dollarPressure.metrics['broadDollarQualityScore'], 82);
    expect(dollarPressure.metrics['broadDollarStressPressureScore'], 0);
    expect(dollarPressure.metrics['broadDollarReliefImpulseScore'], 27);
    expect(
      dollarPressure.metrics['broadDollarReliefConfirmationScore'],
      closeTo(51.592, 0.001),
    );
    expect(dollarPressure.metrics['broadDollarReliefSignal'], 0);
    expect(dollarPressure.metrics['supportiveThreshold'], -3.0);
    expect(dollarPressure.metrics['stableThreshold'], -1.0);
    expect(dollarPressure.metrics['neutralThreshold'], 1.5);
    expect(dollarPressure.metrics['cautionThreshold'], 4.0);
    final marketBreadth = statuses[9];
    expect(marketBreadth.metrics['marketBreadthPositive'], 4);
    expect(marketBreadth.metrics['marketBreadthAvailable'], 4);
    expect(marketBreadth.metrics['marketBreadthRatio'], 1.0);
    expect(marketBreadth.metrics['marketBreadthSpyClose'], 199.0);
    expect(marketBreadth.metrics['marketBreadthSpyMa50'], 174.5);
    expect(marketBreadth.metrics['marketBreadthSpyAbove'], 1.0);
    expect(marketBreadth.metrics['marketBreadthSpyAbove200'], isNull);
    expect(marketBreadth.metrics['marketBreadthSpyRangePosition'], isNull);
    expect(marketBreadth.metrics['marketBreadthSpyParticipationScore'], 55);
    expect(marketBreadth.metrics['marketBreadthQqqAbove'], 1.0);
    expect(marketBreadth.metrics['marketBreadthIwmAbove'], 1.0);
    expect(marketBreadth.metrics['marketBreadthHygAbove'], 1.0);
    expect(marketBreadth.metrics['marketBreadthLongTrendPositive'], 0);
    expect(marketBreadth.metrics['marketBreadthLongTrendAvailable'], 0);
    expect(marketBreadth.metrics['marketBreadthLongTrendRatio'], isNull);
    expect(marketBreadth.metrics['marketBreadthMomentumPositive'], 4);
    expect(marketBreadth.metrics['marketBreadthMomentumAvailable'], 4);
    expect(marketBreadth.metrics['marketBreadthMomentumRatio'], 1.0);
    expect(marketBreadth.metrics['marketBreadthRiskAppetitePositive'], 3);
    expect(marketBreadth.metrics['marketBreadthRiskAppetiteAvailable'], 3);
    expect(marketBreadth.metrics['marketBreadthRiskAppetiteRatio'], 1.0);
    expect(marketBreadth.metrics['marketBreadthCreditAbove'], 1);
    expect(marketBreadth.metrics['marketBreadthSmallCapsAbove'], 1);
    expect(marketBreadth.metrics['marketBreadthPhase'], 2);
    expect(marketBreadth.metrics['marketBreadthWatch'], 0);
    expect(marketBreadth.metrics['marketBreadthQualityScore'], 60);
    expect(marketBreadth.metrics['marketBreadthFragilityScore'], 0);
    expect(marketBreadth.metrics['marketBreadthParticipationThrustScore'], 48);
    expect(marketBreadth.metrics['marketBreadthLeadershipScore'], 55);
    expect(marketBreadth.metrics['marketBreadthExpansionSupportScore'], 55);
    expect(marketBreadth.metrics['marketBreadthLeadershipGapScore'], 0);
    expect(marketBreadth.metrics['marketBreadthSmallCapMomentumGap'], 0);
    expect(marketBreadth.metrics['marketBreadthCreditMomentumGap'], 0);
    expect(marketBreadth.metrics['marketBreadthSmallCapRangeGap'], isNull);
    expect(marketBreadth.metrics['marketBreadthCreditRangeGap'], isNull);
    expect(marketBreadth.metrics['marketBreadthLeadershipDivergenceScore'], 0);
    expect(marketBreadth.metrics['marketBreadthLeadershipDivergenceWatch'], 0);
    expect(marketBreadth.metrics['verySupportiveThreshold'], 1.0);
    expect(marketBreadth.metrics['supportiveThreshold'], 0.75);
    expect(marketBreadth.metrics['stableThreshold'], 0.5);
    expect(marketBreadth.metrics['cautionThreshold'], 0.25);
  });

  test(
    'financial conditions expose range, persistence, and stress metrics',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'NFCI': MacroSeries(
            id: 'NFCI',
            title: 'NFCI',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: -0.50),
              MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: 0.10),
              MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 0.40),
              MacroDataPoint(date: DateTime.utc(2026, 1, 4), value: 0.80),
              MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 1.30),
            ],
          ),
        },
        etfBars: const {},
      );

      final financialConditions = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.financialConditions,
      );

      expect(financialConditions.state, MacroSignalState.stress);
      expect(financialConditions.metrics['nfci'], 1.30);
      expect(financialConditions.metrics['nfciChange30'], 1.80);
      expect(financialConditions.metrics['nfciMinimum365'], -0.50);
      expect(financialConditions.metrics['nfciMaximum365'], 1.30);
      expect(financialConditions.metrics['nfciRange365'], 1.80);
      expect(financialConditions.metrics['nfciObservationCount365'], 5);
      expect(financialConditions.metrics['nfciFiniteObservationCount365'], 5);
      expect(financialConditions.metrics['nfciFiniteObservationRatio365'], 1);
      expect(financialConditions.metrics['nfciRangePosition'], 1.0);
      expect(financialConditions.metrics['nfciTighteningDays'], 3);
      expect(financialConditions.metrics['nfciRiskDays'], 2);
      expect(financialConditions.metrics['nfciStressDays'], 1);
      expect(financialConditions.metrics['nfciPhase'], -2);
      expect(financialConditions.metrics['nfciAverageDistance'], -1.30);
      expect(
        financialConditions.metrics['nfciRiskDistance'],
        closeTo(-0.60, 1e-12),
      );
      expect(financialConditions.metrics['nfciStressWatch'], 1);
      expect(financialConditions.metrics['nfciQualityScore'], 82);
      expect(
        financialConditions.metrics['nfciStressIntensityScore'],
        closeTo(83.2, 0.000001),
      );
      expect(financialConditions.metrics['nfciEasingImpulseScore'], 0);
      expect(financialConditions.metrics['nfciEasingSignal'], 0);
      expect(financialConditions.detailLines.last, contains('3일째'));
    },
  );

  test('financial conditions score easing transition after stress fades', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'NFCI': MacroSeries(
          id: 'NFCI',
          title: 'NFCI',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 0.80),
            MacroDataPoint(date: DateTime.utc(2026, 2, 1), value: 0.40),
            MacroDataPoint(date: DateTime.utc(2026, 3, 1), value: -0.10),
            MacroDataPoint(date: DateTime.utc(2026, 4, 1), value: -0.45),
          ],
        ),
      },
      etfBars: const {},
    );

    final financialConditions = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.financialConditions,
    );

    expect(financialConditions.state, MacroSignalState.supportive);
    expect(financialConditions.metrics['nfci'], -0.45);
    expect(financialConditions.metrics['nfciChange30'], closeTo(-0.35, 1e-12));
    expect(financialConditions.metrics['nfciChange90'], closeTo(-1.25, 1e-12));
    expect(financialConditions.metrics['nfciTighteningDays'], 0);
    expect(financialConditions.metrics['nfciRiskDays'], 0);
    expect(financialConditions.metrics['nfciStressDays'], 0);
    expect(
      financialConditions.metrics['nfciStressIntensityScore'],
      closeTo(0, 0.000001),
    );
    expect(
      financialConditions.metrics['nfciEasingImpulseScore'],
      closeTo(92.143, 0.001),
    );
    expect(financialConditions.metrics['nfciEasingSignal'], 1);
    expect(financialConditions.detailLines.last, contains('완화 전환 점수'));
  });

  test(
    'financial conditions do not signal easing tailwind without transition',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'NFCI': MacroSeries(
            id: 'NFCI',
            title: 'NFCI',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: -0.61),
              MacroDataPoint(date: DateTime.utc(2026, 2, 1), value: -0.61),
              MacroDataPoint(date: DateTime.utc(2026, 3, 1), value: -0.61),
              MacroDataPoint(date: DateTime.utc(2026, 4, 1), value: -0.61),
            ],
          ),
        },
        etfBars: const {},
      );

      final financialConditions = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.financialConditions,
      );

      expect(financialConditions.state, MacroSignalState.supportive);
      expect(
        financialConditions.metrics['nfciEasingImpulseScore'],
        greaterThan(65),
      );
      expect(financialConditions.metrics['nfciEasingTransitionEvidence'], 0);
      expect(financialConditions.metrics['nfciEasingSignal'], 0);
      expect(financialConditions.detailLines.last, contains('악화 전환'));
    },
  );

  test('financial conditions reject non-finite FRED observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'NFCI': _series('NFCI', [double.nan]),
      },
      etfBars: const {},
    );

    final financialConditions = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.financialConditions,
    );

    expect(financialConditions.isAvailable, isFalse);
    expect(financialConditions.detailLines.single, contains('비정상'));
  });

  test('financial conditions use date-sorted latest observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'NFCI': MacroSeries(
          id: 'NFCI',
          title: 'NFCI',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 0.50),
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: -0.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 0.35),
          ],
        ),
      },
      etfBars: const {},
    );

    final financialConditions = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.financialConditions,
    );

    expect(financialConditions.metrics['nfci'], 0.50);
    expect(financialConditions.updatedAt, DateTime.utc(2026, 1, 5));
    expect(financialConditions.metrics['nfciTighteningDays'], 3);
    expect(financialConditions.metrics['nfciRiskDays'], 0);
  });

  test(
    'financial conditions do not bridge tightening duration across bad points',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'NFCI': MacroSeries(
            id: 'NFCI',
            title: 'NFCI',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 0.40),
              MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: double.nan),
              MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 0.50),
            ],
          ),
        },
        etfBars: const {},
      );

      final financialConditions = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.financialConditions,
      );

      expect(financialConditions.isAvailable, isTrue);
      expect(financialConditions.metrics['nfci'], 0.50);
      expect(financialConditions.metrics['nfciTighteningDays'], 1);
      expect(financialConditions.metrics['nfciPrevious30'], 0.40);
      expect(financialConditions.metrics['nfciMinimum365'], 0.40);
      expect(financialConditions.metrics['nfciObservationCount365'], 3);
      expect(financialConditions.metrics['nfciFiniteObservationCount365'], 2);
      expect(
        financialConditions.metrics['nfciFiniteObservationRatio365'],
        closeTo(0.666666, 0.000001),
      );
      expect(financialConditions.metrics['nfciQualityScore'], 72);
      expect(
        financialConditions.metrics['nfciStressIntensityScore'],
        closeTo(34.183333, 0.000001),
      );
    },
  );

  test('fed liquidity exposes balance sheet range and contraction metrics', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'WALCL': MacroSeries(
          id: 'WALCL',
          title: 'WALCL',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 9000000),
            MacroDataPoint(date: DateTime.utc(2025, 4, 2), value: 8500000),
            MacroDataPoint(date: DateTime.utc(2025, 4, 3), value: 8400000),
            MacroDataPoint(date: DateTime.utc(2025, 4, 4), value: 8300000),
          ],
        ),
        'RRPONTSYD': MacroSeries(
          id: 'RRPONTSYD',
          title: 'RRPONTSYD',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 4, 4), value: 700000),
          ],
        ),
      },
      etfBars: const {},
    );

    final fedLiquidity = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.fedLiquidity,
    );

    expect(fedLiquidity.state, MacroSignalState.risk);
    expect(fedLiquidity.metrics['fedBalanceSheet'], 8300);
    expect(fedLiquidity.metrics['fedBalanceSheetPrevious90'], 9000);
    expect(fedLiquidity.metrics['fedBalanceSheetChange90'], -700);
    expect(
      fedLiquidity.metrics['fedBalanceSheetChange90Pct'],
      closeTo(-7.777, 0.001),
    );
    expect(fedLiquidity.metrics['fedBalanceSheetMinimum365'], 8300);
    expect(fedLiquidity.metrics['fedBalanceSheetMaximum365'], 9000);
    expect(fedLiquidity.metrics['fedBalanceSheetRange365'], 700);
    expect(fedLiquidity.metrics['fedBalanceSheetTrough365'], 8300);
    expect(fedLiquidity.metrics['fedBalanceSheetDaysSinceTrough365'], 0);
    expect(fedLiquidity.metrics['fedBalanceSheetTroughRecovery'], 0);
    expect(fedLiquidity.metrics['fedBalanceSheetTroughRecoveryPct'], 0);
    expect(fedLiquidity.metrics['fedBalanceSheetObservationCount365'], 4);
    expect(fedLiquidity.metrics['fedBalanceSheetFiniteObservationCount365'], 4);
    expect(fedLiquidity.metrics['fedBalanceSheetFiniteObservationRatio365'], 1);
    expect(fedLiquidity.metrics['fedBalanceSheetRangePosition'], 0.0);
    expect(fedLiquidity.metrics['reverseRepo'], 700);
    expect(fedLiquidity.metrics['netLiquidity'], 7600);
    expect(
      fedLiquidity.metrics['reverseRepoAbsorptionRatio'],
      closeTo(0.084337, 0.000001),
    );
    expect(
      fedLiquidity.metrics['netLiquidityCoverageRatio'],
      closeTo(0.915663, 0.000001),
    );
    expect(fedLiquidity.metrics['fedLiquidityExpansionDays'], 0);
    expect(fedLiquidity.metrics['fedLiquidityContractionDays'], 3);
    expect(fedLiquidity.metrics['fedLiquidityStressDays'], 3);
    expect(fedLiquidity.metrics['fedLiquidityPhase'], -2);
    expect(
      fedLiquidity.metrics['fedLiquidityNeutralDistance'],
      closeTo(-7.277, 0.001),
    );
    expect(
      fedLiquidity.metrics['fedLiquidityStressDistance'],
      closeTo(-3.777, 0.001),
    );
    expect(fedLiquidity.metrics['fedLiquidityWatch'], 1);
    expect(fedLiquidity.metrics['fedLiquidityQualityScore'], 82);
    expect(
      fedLiquidity.metrics['fedLiquidityStressIntensityScore'],
      closeTo(71.222, 0.001),
    );
    expect(
      fedLiquidity.metrics['fedLiquidityBufferScore'],
      closeTo(39.050, 0.001),
    );
    expect(fedLiquidity.metrics['fedLiquidityReexpansionConfirmationScore'], 0);
    expect(fedLiquidity.metrics['fedLiquidityReexpansionSignal'], 0);
    expect(fedLiquidity.detailLines.last, contains('3일째'));
  });

  test('fed liquidity scores post-trough WALCL reexpansion confirmation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'WALCL': MacroSeries(
          id: 'WALCL',
          title: 'WALCL',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 8000000),
            MacroDataPoint(date: DateTime.utc(2025, 4, 1), value: 7900000),
            MacroDataPoint(date: DateTime.utc(2025, 5, 1), value: 8050000),
            MacroDataPoint(date: DateTime.utc(2025, 6, 1), value: 8200000),
            MacroDataPoint(date: DateTime.utc(2025, 7, 1), value: 8350000),
          ],
        ),
        'RRPONTSYD': MacroSeries(
          id: 'RRPONTSYD',
          title: 'RRPONTSYD',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 7, 1), value: 200000),
          ],
        ),
      },
      etfBars: const {},
    );

    final fedLiquidity = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.fedLiquidity,
    );

    expect(fedLiquidity.state, MacroSignalState.supportive);
    expect(fedLiquidity.metrics['fedBalanceSheet'], 8350);
    expect(fedLiquidity.metrics['fedBalanceSheetPrevious30'], 8200);
    expect(fedLiquidity.metrics['fedBalanceSheetPrevious90'], 7900);
    expect(fedLiquidity.metrics['fedBalanceSheetChange30'], 150);
    expect(fedLiquidity.metrics['fedBalanceSheetChange90'], 450);
    expect(
      fedLiquidity.metrics['fedBalanceSheetChange30Pct'],
      closeTo(1.829268, 0.000001),
    );
    expect(
      fedLiquidity.metrics['fedBalanceSheetChange90Pct'],
      closeTo(5.696203, 0.000001),
    );
    expect(fedLiquidity.metrics['fedBalanceSheetTrough365'], 7900);
    expect(fedLiquidity.metrics['fedBalanceSheetDaysSinceTrough365'], 91);
    expect(fedLiquidity.metrics['fedBalanceSheetTroughRecovery'], 450);
    expect(
      fedLiquidity.metrics['fedBalanceSheetTroughRecoveryPct'],
      closeTo(5.696203, 0.000001),
    );
    expect(fedLiquidity.metrics['fedLiquidityExpansionDays'], 31);
    expect(fedLiquidity.metrics['fedLiquidityContractionDays'], 0);
    expect(
      fedLiquidity.metrics['reverseRepoAbsorptionRatio'],
      closeTo(0.023952, 0.000001),
    );
    expect(
      fedLiquidity.metrics['netLiquidityCoverageRatio'],
      closeTo(0.976048, 0.000001),
    );
    expect(
      fedLiquidity.metrics['fedLiquidityReexpansionConfirmationScore'],
      closeTo(98.802, 0.001),
    );
    expect(fedLiquidity.metrics['fedLiquidityReexpansionSignal'], 1);
    expect(fedLiquidity.detailLines.last, contains('재팽창 확인 점수'));
  });

  test('fed liquidity rejects non-finite WALCL observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'WALCL': _series('WALCL', [double.nan]),
      },
      etfBars: const {},
    );

    final fedLiquidity = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.fedLiquidity,
    );

    expect(fedLiquidity.isAvailable, isFalse);
    expect(fedLiquidity.detailLines.single, contains('비정상'));
  });

  test('fed liquidity uses date-sorted latest WALCL and RRP observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'WALCL': MacroSeries(
          id: 'WALCL',
          title: 'WALCL',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 4, 4), value: 8200000),
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 8000000),
            MacroDataPoint(date: DateTime.utc(2025, 4, 2), value: 8100000),
          ],
        ),
        'RRPONTSYD': MacroSeries(
          id: 'RRPONTSYD',
          title: 'RRPONTSYD',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 4, 5), value: 999000),
            MacroDataPoint(date: DateTime.utc(2025, 4, 4), value: 250000),
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 500000),
          ],
        ),
      },
      etfBars: const {},
    );

    final fedLiquidity = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.fedLiquidity,
    );

    expect(fedLiquidity.metrics['fedBalanceSheet'], 8200);
    expect(fedLiquidity.updatedAt, DateTime.utc(2025, 4, 4));
    expect(fedLiquidity.metrics['reverseRepo'], 250);
    expect(fedLiquidity.metrics['netLiquidity'], 7950);
    expect(
      fedLiquidity.metrics['netLiquidityCoverageRatio'],
      closeTo(0.969512, 0.000001),
    );
    expect(
      fedLiquidity.metrics['fedLiquidityBufferScore'],
      closeTo(71.473, 0.001),
    );
  });

  test(
    'fed liquidity does not bridge contraction duration across bad points',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'WALCL': MacroSeries(
            id: 'WALCL',
            title: 'WALCL',
            points: [
              MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 9000000),
              MacroDataPoint(date: DateTime.utc(2025, 4, 2), value: 8400000),
              MacroDataPoint(date: DateTime.utc(2025, 4, 3), value: double.nan),
              MacroDataPoint(date: DateTime.utc(2025, 4, 4), value: 8300000),
            ],
          ),
        },
        etfBars: const {},
      );

      final fedLiquidity = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.fedLiquidity,
      );

      expect(fedLiquidity.isAvailable, isTrue);
      expect(fedLiquidity.metrics['fedBalanceSheet'], 8300);
      expect(fedLiquidity.metrics['fedLiquidityContractionDays'], 1);
      expect(fedLiquidity.metrics['fedLiquidityStressDays'], 1);
      expect(fedLiquidity.metrics['fedBalanceSheetPrevious90'], 9000);
      expect(fedLiquidity.metrics['fedBalanceSheetMinimum365'], 8300);
      expect(fedLiquidity.metrics['fedBalanceSheetObservationCount365'], 4);
      expect(
        fedLiquidity.metrics['fedBalanceSheetFiniteObservationCount365'],
        3,
      );
      expect(
        fedLiquidity.metrics['fedBalanceSheetFiniteObservationRatio365'],
        closeTo(0.75, 0.001),
      );
      expect(fedLiquidity.metrics['fedLiquidityQualityScore'], 74.5);
      expect(
        fedLiquidity.metrics['fedLiquidityStressIntensityScore'],
        closeTo(63.200, 0.001),
      );
      expect(fedLiquidity.metrics['fedLiquidityBufferScore'], isNull);
    },
  );

  test(
    'growth cycle exposes CFNAI range, phase, duration, and watch metrics',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'CFNAIMA3': MacroSeries(
            id: 'CFNAIMA3',
            title: 'CFNAIMA3',
            points: [
              MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 0.5),
              MacroDataPoint(date: DateTime.utc(2025, 4, 1), value: -0.1),
              MacroDataPoint(date: DateTime.utc(2025, 5, 1), value: -0.35),
              MacroDataPoint(date: DateTime.utc(2025, 6, 1), value: -0.75),
            ],
          ),
        },
        etfBars: const {},
      );

      final growthCycle = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.growthCycle,
      );

      expect(growthCycle.state, MacroSignalState.stress);
      expect(growthCycle.metrics['cfnaiMa3'], -0.75);
      expect(growthCycle.metrics['cfnaiMa3Previous30'], -0.35);
      expect(growthCycle.metrics['cfnaiMa3Previous90'], 0.5);
      expect(growthCycle.metrics['cfnaiMa3Change30'], closeTo(-0.40, 1e-9));
      expect(growthCycle.metrics['cfnaiMa3Change90'], closeTo(-1.25, 1e-9));
      expect(growthCycle.metrics['cfnaiMa3Minimum365'], -0.75);
      expect(growthCycle.metrics['cfnaiMa3Maximum365'], 0.5);
      expect(growthCycle.metrics['cfnaiMa3Range365'], closeTo(1.25, 1e-9));
      expect(growthCycle.metrics['cfnaiMa3Trough365'], -0.75);
      expect(growthCycle.metrics['cfnaiMa3ObservationsSinceTrough365'], 0);
      expect(growthCycle.metrics['cfnaiMa3TroughRecovery'], 0);
      expect(growthCycle.metrics['cfnaiMa3ObservationCount365'], 4);
      expect(growthCycle.metrics['cfnaiMa3FiniteObservationCount365'], 4);
      expect(growthCycle.metrics['cfnaiMa3FiniteObservationRatio365'], 1);
      expect(growthCycle.metrics['cfnaiMa3RangePosition'], 0.0);
      expect(growthCycle.metrics['cfnaiMa3ExpansionMonths'], 0);
      expect(growthCycle.metrics['cfnaiMa3ContractionMonths'], 3);
      expect(growthCycle.metrics['cfnaiMa3RecessionRiskMonths'], 1);
      expect(growthCycle.metrics['cfnaiMa3Phase'], -2);
      expect(growthCycle.metrics['cfnaiMa3ExpansionDistance'], -0.75);
      expect(
        growthCycle.metrics['cfnaiMa3RecessionRiskDistance'],
        closeTo(-0.05, 1e-9),
      );
      expect(growthCycle.metrics['cfnaiMa3GrowthWatch'], 1);
      expect(growthCycle.metrics['cfnaiMa3QualityScore'], 82);
      expect(
        growthCycle.metrics['cfnaiMa3DownturnPressureScore'],
        closeTo(84.458, 0.001),
      );
      expect(growthCycle.metrics['cfnaiMa3ExpansionMomentumScore'], 0);
      expect(growthCycle.metrics['cfnaiMa3ReaccelerationConfirmationScore'], 0);
      expect(growthCycle.metrics['cfnaiMa3ReaccelerationSignal'], 0);
      expect(growthCycle.detailLines.last, contains('3개월째'));
    },
  );

  test('growth cycle scores post-trough CFNAI reacceleration confirmation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'CFNAIMA3': MacroSeries(
          id: 'CFNAIMA3',
          title: 'CFNAIMA3',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 0.5),
            MacroDataPoint(date: DateTime.utc(2025, 4, 1), value: -0.4),
            MacroDataPoint(date: DateTime.utc(2025, 5, 1), value: -0.2),
            MacroDataPoint(date: DateTime.utc(2025, 6, 1), value: 0.15),
            MacroDataPoint(date: DateTime.utc(2025, 7, 1), value: 0.28),
          ],
        ),
      },
      etfBars: const {},
    );

    final growthCycle = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.growthCycle,
    );

    expect(growthCycle.state, MacroSignalState.supportive);
    expect(growthCycle.metrics['cfnaiMa3'], 0.28);
    expect(growthCycle.metrics['cfnaiMa3Previous30'], 0.15);
    expect(growthCycle.metrics['cfnaiMa3Previous90'], -0.4);
    expect(growthCycle.metrics['cfnaiMa3Change30'], closeTo(0.13, 1e-9));
    expect(growthCycle.metrics['cfnaiMa3Change90'], closeTo(0.68, 1e-9));
    expect(growthCycle.metrics['cfnaiMa3Trough365'], -0.4);
    expect(growthCycle.metrics['cfnaiMa3ObservationsSinceTrough365'], 3);
    expect(
      growthCycle.metrics['cfnaiMa3TroughRecovery'],
      closeTo(0.68, 1e-9),
    );
    expect(growthCycle.metrics['cfnaiMa3ExpansionMonths'], 2);
    expect(growthCycle.metrics['cfnaiMa3ContractionMonths'], 0);
    expect(
      growthCycle.metrics['cfnaiMa3ReaccelerationConfirmationScore'],
      closeTo(72.8, 0.01),
    );
    expect(growthCycle.metrics['cfnaiMa3ReaccelerationSignal'], 1);
    expect(growthCycle.detailLines.last, contains('재확장 확인 점수'));
  });

  test('growth cycle rejects non-finite CFNAI observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'CFNAI': _series('CFNAI', [double.nan]),
      },
      etfBars: const {},
    );

    final growthCycle = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.growthCycle,
    );

    expect(growthCycle.isAvailable, isFalse);
    expect(growthCycle.detailLines.single, contains('비정상'));
  });

  test('growth cycle uses date-sorted latest CFNAI observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'CFNAIMA3': MacroSeries(
          id: 'CFNAIMA3',
          title: 'CFNAIMA3',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 6, 1), value: 0.1),
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: -0.1),
            MacroDataPoint(date: DateTime.utc(2025, 5, 1), value: 0.05),
          ],
        ),
      },
      etfBars: const {},
    );

    final growthCycle = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.growthCycle,
    );

    expect(growthCycle.metrics['cfnaiMa3'], 0.1);
    expect(growthCycle.updatedAt, DateTime.utc(2025, 6, 1));
    expect(growthCycle.metrics['cfnaiMa3Previous30'], 0.05);
    expect(growthCycle.metrics['cfnaiMa3Minimum365'], -0.1);
    expect(
      growthCycle.metrics['cfnaiMa3ExpansionMomentumScore'],
      closeTo(31.25, 0.001),
    );
    expect(growthCycle.detailLines.last, contains('확장탄력 점수'));
  });

  test(
    'growth cycle does not bridge contraction duration across bad points',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'CFNAIMA3': MacroSeries(
            id: 'CFNAIMA3',
            title: 'CFNAIMA3',
            points: [
              MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 0.2),
              MacroDataPoint(date: DateTime.utc(2025, 2, 1), value: -0.4),
              MacroDataPoint(date: DateTime.utc(2025, 3, 1), value: double.nan),
              MacroDataPoint(date: DateTime.utc(2025, 4, 1), value: -0.5),
            ],
          ),
        },
        etfBars: const {},
      );

      final growthCycle = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.growthCycle,
      );

      expect(growthCycle.metrics['cfnaiMa3'], -0.5);
      expect(growthCycle.metrics['cfnaiMa3Previous30'], -0.4);
      expect(growthCycle.metrics['cfnaiMa3Previous90'], 0.2);
      expect(growthCycle.metrics['cfnaiMa3Minimum365'], -0.5);
      expect(growthCycle.metrics['cfnaiMa3ObservationCount365'], 4);
      expect(growthCycle.metrics['cfnaiMa3FiniteObservationCount365'], 3);
      expect(
        growthCycle.metrics['cfnaiMa3FiniteObservationRatio365'],
        closeTo(0.75, 0.001),
      );
      expect(growthCycle.metrics['cfnaiMa3ContractionMonths'], 1);
      expect(growthCycle.metrics['cfnaiMa3RecessionRiskMonths'], 0);
      expect(growthCycle.metrics['cfnaiMa3QualityScore'], 74.5);
      expect(
        growthCycle.metrics['cfnaiMa3DownturnPressureScore'],
        closeTo(50.583, 0.001),
      );
      expect(growthCycle.metrics['cfnaiMa3ExpansionMomentumScore'], 0);
    },
  );

  test(
    'dollar pressure exposes range, phase, persistence, and watch metrics',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'DTWEXBGS': MacroSeries(
            id: 'DTWEXBGS',
            title: 'DTWEXBGS',
            points: [
              MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 100.0),
              MacroDataPoint(date: DateTime.utc(2025, 2, 1), value: 100.0),
              MacroDataPoint(date: DateTime.utc(2025, 4, 2), value: 106.0),
              MacroDataPoint(date: DateTime.utc(2025, 4, 3), value: 108.0),
              MacroDataPoint(date: DateTime.utc(2025, 4, 4), value: 110.0),
            ],
          ),
        },
        etfBars: const {},
      );

      final dollarPressure = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.dollarPressure,
      );

      expect(dollarPressure.state, MacroSignalState.risk);
      expect(dollarPressure.metrics['broadDollarIndex'], 110.0);
      expect(dollarPressure.metrics['broadDollarPrevious30'], 100.0);
      expect(dollarPressure.metrics['broadDollarPrevious60'], 100.0);
      expect(dollarPressure.metrics['broadDollarPrevious90'], 100.0);
      expect(dollarPressure.metrics['broadDollarChange30Pct'], 10.0);
      expect(dollarPressure.metrics['broadDollarChange60Pct'], 10.0);
      expect(dollarPressure.metrics['broadDollarChange90Pct'], 10.0);
      expect(dollarPressure.metrics['broadDollarMinimum365'], 100.0);
      expect(dollarPressure.metrics['broadDollarMaximum365'], 110.0);
      expect(dollarPressure.metrics['broadDollarRange365'], 10.0);
      expect(dollarPressure.metrics['broadDollarPeak365'], 110.0);
      expect(dollarPressure.metrics['broadDollarDaysSincePeak365'], 0);
      expect(dollarPressure.metrics['broadDollarPeakDrawdown'], 0);
      expect(dollarPressure.metrics['broadDollarPeakDrawdownPct'], 0);
      expect(dollarPressure.metrics['broadDollarObservationCount365'], 5);
      expect(dollarPressure.metrics['broadDollarFiniteObservationCount365'], 5);
      expect(dollarPressure.metrics['broadDollarFiniteObservationRatio365'], 1);
      expect(dollarPressure.metrics['broadDollarRangePosition'], 1.0);
      expect(dollarPressure.metrics['broadDollarStrengthDays'], 3);
      expect(dollarPressure.metrics['broadDollarRiskDays'], 3);
      expect(dollarPressure.metrics['broadDollarReliefDays'], 0);
      expect(dollarPressure.metrics['broadDollarPhase'], -2);
      expect(dollarPressure.metrics['broadDollarNeutralDistance'], -8.5);
      expect(dollarPressure.metrics['broadDollarRiskDistance'], -6.0);
      expect(dollarPressure.metrics['broadDollarWatch'], 1);
      expect(dollarPressure.metrics['broadDollarQualityScore'], 82);
      expect(
        dollarPressure.metrics['broadDollarStressPressureScore'],
        closeTo(79.7, 0.001),
      );
      expect(dollarPressure.metrics['broadDollarReliefImpulseScore'], 0);
      expect(dollarPressure.metrics['broadDollarReliefConfirmationScore'], 0);
      expect(dollarPressure.metrics['broadDollarReliefSignal'], 0);
      expect(dollarPressure.detailLines.last, contains('3일째'));
    },
  );

  test('dollar pressure rejects non-finite broad dollar observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'DTWEXBGS': _series('DTWEXBGS', [double.nan]),
      },
      etfBars: const {},
    );

    final dollarPressure = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.dollarPressure,
    );

    expect(dollarPressure.isAvailable, isFalse);
    expect(dollarPressure.detailLines.single, contains('비정상'));
  });

  test('dollar pressure uses date-sorted latest broad dollar observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'DTWEXBGS': MacroSeries(
          id: 'DTWEXBGS',
          title: 'DTWEXBGS',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 4, 4), value: 121.0),
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 118.0),
            MacroDataPoint(date: DateTime.utc(2025, 4, 2), value: 120.0),
          ],
        ),
      },
      etfBars: const {},
    );

    final dollarPressure = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.dollarPressure,
    );

    expect(dollarPressure.metrics['broadDollarIndex'], 121.0);
    expect(dollarPressure.updatedAt, DateTime.utc(2025, 4, 4));
    expect(dollarPressure.metrics['broadDollarPrevious60'], 118.0);
    expect(dollarPressure.metrics['broadDollarMinimum365'], 118.0);
    expect(dollarPressure.metrics['broadDollarReliefImpulseScore'], 0);
  });

  test('dollar pressure scores broad dollar relief impulse', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'DTWEXBGS': MacroSeries(
          id: 'DTWEXBGS',
          title: 'DTWEXBGS',
          points: [
            MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 120.0),
            MacroDataPoint(date: DateTime.utc(2025, 2, 1), value: 117.0),
            MacroDataPoint(date: DateTime.utc(2025, 3, 2), value: 114.0),
            MacroDataPoint(date: DateTime.utc(2025, 4, 1), value: 110.0),
          ],
        ),
      },
      etfBars: const {},
    );

    final dollarPressure = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.dollarPressure,
    );

    expect(dollarPressure.state, MacroSignalState.supportive);
    expect(
      dollarPressure.metrics['broadDollarChange30Pct'],
      closeTo(-3.509, 0.001),
    );
    expect(
      dollarPressure.metrics['broadDollarChange60Pct'],
      closeTo(-8.333, 0.001),
    );
    expect(
      dollarPressure.metrics['broadDollarChange90Pct'],
      closeTo(-8.333, 0.001),
    );
    expect(dollarPressure.metrics['broadDollarRangePosition'], 0.0);
    expect(dollarPressure.metrics['broadDollarReliefDays'], 31);
    expect(dollarPressure.metrics['broadDollarStressPressureScore'], 0);
    expect(dollarPressure.metrics['broadDollarReliefImpulseScore'], 100);
    expect(dollarPressure.metrics['broadDollarPeak365'], 120.0);
    expect(dollarPressure.metrics['broadDollarDaysSincePeak365'], 90);
    expect(dollarPressure.metrics['broadDollarPeakDrawdown'], -10.0);
    expect(
      dollarPressure.metrics['broadDollarPeakDrawdownPct'],
      closeTo(-8.333, 0.001),
    );
    expect(
      dollarPressure.metrics['broadDollarReliefConfirmationScore'],
      closeTo(100, 0.001),
    );
    expect(dollarPressure.metrics['broadDollarReliefSignal'], 1);
    expect(dollarPressure.detailLines.last, contains('완화 확인 점수'));
  });

  test(
    'dollar pressure does not bridge strength duration across bad points',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'DTWEXBGS': MacroSeries(
            id: 'DTWEXBGS',
            title: 'DTWEXBGS',
            points: [
              MacroDataPoint(date: DateTime.utc(2025, 1, 1), value: 100.0),
              MacroDataPoint(date: DateTime.utc(2025, 3, 1), value: 104.0),
              MacroDataPoint(date: DateTime.utc(2025, 3, 2), value: double.nan),
              MacroDataPoint(date: DateTime.utc(2025, 4, 1), value: 106.0),
            ],
          ),
        },
        etfBars: const {},
      );

      final dollarPressure = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.dollarPressure,
      );

      expect(dollarPressure.metrics['broadDollarIndex'], 106.0);
      expect(dollarPressure.metrics['broadDollarPrevious30'], 104.0);
      expect(dollarPressure.metrics['broadDollarPrevious60'], 100.0);
      expect(dollarPressure.metrics['broadDollarObservationCount365'], 4);
      expect(dollarPressure.metrics['broadDollarFiniteObservationCount365'], 3);
      expect(
        dollarPressure.metrics['broadDollarFiniteObservationRatio365'],
        closeTo(0.75, 0.001),
      );
      expect(dollarPressure.metrics['broadDollarStrengthDays'], 1);
      expect(dollarPressure.metrics['broadDollarRiskDays'], 1);
      expect(dollarPressure.metrics['broadDollarQualityScore'], 74.5);
      expect(
        dollarPressure.metrics['broadDollarStressPressureScore'],
        closeTo(61.038, 0.001),
      );
      expect(dollarPressure.metrics['broadDollarReliefImpulseScore'], 0);
    },
  );

  test(
    'market breadth exposes long trend, momentum, range, and watch metrics',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: const {},
        etfBars: {
          'SPY': _trendBars(count: 252, start: 300, step: 1),
          'QQQ': _trendBars(count: 252, start: 250, step: 1),
          'IWM': _trendBars(count: 252, start: 500, step: -1),
          'HYG': _trendBars(count: 252, start: 90, step: -0.1),
        },
      );

      final marketBreadth = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.marketBreadth,
      );

      expect(marketBreadth.state, MacroSignalState.stable);
      expect(marketBreadth.updatedAt, DateTime.utc(2026, 9, 9));
      expect(marketBreadth.metrics['marketBreadthPositive'], 2);
      expect(marketBreadth.metrics['marketBreadthAvailable'], 4);
      expect(marketBreadth.metrics['marketBreadthRatio'], 0.5);
      expect(marketBreadth.metrics['marketBreadthLongTrendPositive'], 2);
      expect(marketBreadth.metrics['marketBreadthLongTrendAvailable'], 4);
      expect(marketBreadth.metrics['marketBreadthLongTrendRatio'], 0.5);
      expect(marketBreadth.metrics['marketBreadthMomentumPositive'], 2);
      expect(marketBreadth.metrics['marketBreadthMomentumAvailable'], 4);
      expect(marketBreadth.metrics['marketBreadthMomentumRatio'], 0.5);
      expect(marketBreadth.metrics['marketBreadthRiskAppetitePositive'], 2);
      expect(marketBreadth.metrics['marketBreadthRiskAppetiteAvailable'], 3);
      expect(
        marketBreadth.metrics['marketBreadthRiskAppetiteRatio'],
        closeTo(0.666666, 0.000001),
      );
      expect(
        marketBreadth.metrics['marketBreadthSpyParticipationScore'],
        closeTo(98.75, 0.01),
      );
      expect(
        marketBreadth.metrics['marketBreadthQqqParticipationScore'],
        closeTo(99.92, 0.01),
      );
      expect(
        marketBreadth.metrics['marketBreadthIwmParticipationScore'],
        closeTo(0.08, 0.01),
      );
      expect(
        marketBreadth.metrics['marketBreadthHygParticipationScore'],
        closeTo(0.74, 0.01),
      );
      expect(marketBreadth.metrics['marketBreadthCreditAbove'], 0);
      expect(marketBreadth.metrics['marketBreadthSmallCapsAbove'], 0);
      expect(marketBreadth.metrics['marketBreadthPhase'], 0);
      expect(marketBreadth.metrics['marketBreadthWatch'], 1);
      expect(marketBreadth.metrics['marketBreadthQualityScore'], 100);
      expect(
        marketBreadth.metrics['marketBreadthFragilityScore'],
        closeTo(57.666, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthParticipationThrustScore'],
        closeTo(42.333, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthLeadershipScore'],
        closeTo(99.337, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthExpansionSupportScore'],
        closeTo(0.408, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthLeadershipGapScore'],
        closeTo(98.929, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthSmallCapMomentumGap'],
        closeTo(11.201, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthCreditMomentumGap'],
        closeTo(6.756, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthSmallCapRangeGap'],
        closeTo(0.992, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthCreditRangeGap'],
        closeTo(0.959, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthLeadershipDivergenceScore'],
        closeTo(91.614, 0.001),
      );
      expect(
        marketBreadth.metrics['marketBreadthLeadershipDivergenceWatch'],
        1,
      );
      expect(marketBreadth.metrics['marketBreadthSpyMa200'], 451.5);
      expect(
        marketBreadth.metrics['marketBreadthSpyChange20Pct'],
        closeTo(3.766478, 0.000001),
      );
      expect(
        marketBreadth.metrics['marketBreadthSpyRangePosition'],
        closeTo(0.996047, 0.000001),
      );
      expect(marketBreadth.metrics['marketBreadthIwmAbove'], 0);
      expect(marketBreadth.metrics['marketBreadthIwmAbove200'], 0);
      expect(
        marketBreadth.metrics['marketBreadthIwmChange20Pct'],
        closeTo(-7.434944, 0.000001),
      );
      expect(
        marketBreadth.metrics['marketBreadthIwmRangePosition'],
        closeTo(0.003952, 0.000001),
      );
      expect(marketBreadth.detailLines.last, contains('Watch'));
    },
  );

  test('market breadth keeps missing HYG and IWM axes neutral', () {
    final statuses = calculateMacroStatuses(
      fredSeries: const {},
      etfBars: {'SPY': _bars(60), 'QQQ': _bars(60)},
    );

    final marketBreadth = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.marketBreadth,
    );

    expect(marketBreadth.metrics['marketBreadthPositive'], 2);
    expect(marketBreadth.metrics['marketBreadthAvailable'], 2);
    expect(marketBreadth.metrics['marketBreadthRatio'], 1);
    expect(marketBreadth.metrics['marketBreadthLongTrendAvailable'], 0);
    expect(marketBreadth.metrics['marketBreadthLongTrendRatio'], isNull);
    expect(marketBreadth.metrics['marketBreadthRiskAppetitePositive'], 2);
    expect(marketBreadth.metrics['marketBreadthRiskAppetiteAvailable'], 2);
    expect(marketBreadth.metrics['marketBreadthRiskAppetiteRatio'], 1);
    expect(marketBreadth.metrics['marketBreadthCreditAbove'], isNull);
    expect(marketBreadth.metrics['marketBreadthSmallCapsAbove'], isNull);
    expect(marketBreadth.metrics['marketBreadthSpyMa200'], isNull);
    expect(marketBreadth.metrics['marketBreadthSpyAbove200'], isNull);
    expect(marketBreadth.metrics['marketBreadthWatch'], 0);
    expect(marketBreadth.metrics['marketBreadthQualityScore'], 30);
    expect(marketBreadth.metrics['marketBreadthFragilityScore'], 0);
    expect(marketBreadth.metrics['marketBreadthParticipationThrustScore'], 18);
    expect(marketBreadth.metrics['marketBreadthLeadershipScore'], 55);
    expect(marketBreadth.metrics['marketBreadthExpansionSupportScore'], isNull);
    expect(marketBreadth.metrics['marketBreadthLeadershipGapScore'], isNull);
    expect(marketBreadth.metrics['marketBreadthLeadershipDivergenceScore'], 0);
    expect(marketBreadth.metrics['marketBreadthLeadershipDivergenceWatch'], 0);
    expect(marketBreadth.detailLines.last, isNot(contains('Watch')));
  });

  test(
    'market breadth ignores stale ETF series in cross-sectional breadth',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: const {},
        etfBars: {
          'SPY': _trendBars(count: 252, start: 300, step: 1),
          'QQQ': _trendBars(count: 252, start: 250, step: 1),
          'IWM': _trendBars(
            count: 252,
            start: 500,
            step: -1,
            startDate: DateTime.utc(2025, 1),
          ),
          'HYG': _trendBars(
            count: 252,
            start: 90,
            step: -0.1,
            startDate: DateTime.utc(2025, 1),
          ),
        },
      );

      final marketBreadth = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.marketBreadth,
      );

      expect(marketBreadth.updatedAt, DateTime.utc(2026, 9, 9));
      expect(marketBreadth.metrics['marketBreadthPositive'], 2);
      expect(marketBreadth.metrics['marketBreadthAvailable'], 2);
      expect(marketBreadth.metrics['marketBreadthRatio'], 1);
      expect(marketBreadth.metrics['marketBreadthCreditAbove'], isNull);
      expect(marketBreadth.metrics['marketBreadthSmallCapsAbove'], isNull);
      expect(marketBreadth.metrics['marketBreadthQualityScore'], 50);
      expect(
        marketBreadth.metrics['marketBreadthParticipationThrustScore'],
        40,
      );
    },
  );

  test(
    'market breadth does not count flat 52-week range as usable position',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: const {},
        etfBars: {
          'SPY': _flatBars(count: 252, value: 100),
          'QQQ': _flatBars(count: 252, value: 100),
          'IWM': _flatBars(count: 252, value: 100),
          'HYG': _flatBars(count: 252, value: 100),
        },
      );

      final marketBreadth = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.marketBreadth,
      );

      expect(marketBreadth.metrics['marketBreadthSpyRangePosition'], isNull);
      expect(marketBreadth.metrics['marketBreadthQqqRangePosition'], isNull);
      expect(marketBreadth.metrics['marketBreadthQualityScore'], 82);
      expect(
        marketBreadth.metrics['marketBreadthParticipationThrustScore'],
        closeTo(67.24, 0.001),
      );
    },
  );

  test('credit risk exposes spread persistence, range, and stress metrics', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'BAMLH0A0HYM2': MacroSeries(
          id: 'BAMLH0A0HYM2',
          title: 'BAMLH0A0HYM2',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 3.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: 4.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 5.60),
            MacroDataPoint(date: DateTime.utc(2026, 1, 4), value: 6.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 7.20),
          ],
        ),
      },
      etfBars: const {},
    );

    final creditRisk = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.creditRisk,
    );

    expect(creditRisk.state, MacroSignalState.risk);
    expect(creditRisk.metrics['highYieldOas'], 7.20);
    expect(creditRisk.metrics['highYieldOasChange30'], 4.00);
    expect(creditRisk.metrics['highYieldOasMinimum365'], 3.20);
    expect(creditRisk.metrics['highYieldOasMaximum365'], 7.20);
    expect(creditRisk.metrics['highYieldOasRange365'], 4.00);
    expect(creditRisk.metrics['highYieldOasObservationCount365'], 5);
    expect(creditRisk.metrics['highYieldOasFiniteObservationCount365'], 5);
    expect(creditRisk.metrics['highYieldOasFiniteObservationRatio365'], 1);
    expect(creditRisk.metrics['highYieldOasRangePosition'], 1.0);
    expect(creditRisk.metrics['highYieldOasStressDays'], 3);
    expect(creditRisk.metrics['highYieldOasRiskDays'], 1);
    expect(creditRisk.metrics['highYieldOasPeak30'], 7.20);
    expect(creditRisk.metrics['highYieldOasDaysSincePeak30'], 0);
    expect(creditRisk.metrics['highYieldOasPeakDrawdownPct'], 0);
    expect(
      creditRisk.metrics['highYieldOasReliefConfirmationScore'],
      closeTo(8.742857, 0.000001),
    );
    expect(creditRisk.metrics['highYieldOasReliefSignal'], 0);
    expect(creditRisk.metrics['highYieldOasPhase'], -2);
    expect(
      creditRisk.metrics['highYieldOasRiskDistance'],
      closeTo(-0.20, 1e-12),
    );
    expect(creditRisk.metrics['highYieldOasStressWatch'], 1);
    expect(creditRisk.metrics['highYieldOasQualityScore'], 82);
    expect(
      creditRisk.metrics['highYieldOasStressIntensityScore'],
      closeTo(74.5, 0.000001),
    );
    expect(creditRisk.detailLines.last, contains('3일째'));
  });

  test('credit risk exposes peak relief confirmation after HY OAS cools', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'BAMLH0A0HYM2': MacroSeries(
          id: 'BAMLH0A0HYM2',
          title: 'BAMLH0A0HYM2',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 7.60),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 6.80),
            MacroDataPoint(date: DateTime.utc(2026, 1, 12), value: 5.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 20), value: 4.10),
            MacroDataPoint(date: DateTime.utc(2026, 1, 31), value: 3.40),
          ],
        ),
      },
      etfBars: const {},
    );

    final creditRisk = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.creditRisk,
    );

    expect(creditRisk.metrics['highYieldOas'], 3.40);
    expect(
      creditRisk.metrics['highYieldOasChange30'],
      closeTo(-4.20, 0.000001),
    );
    expect(creditRisk.metrics['highYieldOasPeak30'], 7.60);
    expect(creditRisk.metrics['highYieldOasDaysSincePeak30'], 30);
    expect(
      creditRisk.metrics['highYieldOasPeakDrawdownPct'],
      closeTo(-55.263157, 0.000001),
    );
    expect(
      creditRisk.metrics['highYieldOasReliefConfirmationScore'],
      closeTo(92.8, 0.000001),
    );
    expect(creditRisk.metrics['highYieldOasReliefSignal'], 1);
    expect(creditRisk.detailLines.last, contains('완화 확인'));
  });

  test('credit risk rejects non-finite FRED observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'BAMLH0A0HYM2': _series('BAMLH0A0HYM2', [double.nan]),
      },
      etfBars: const {},
    );

    final creditRisk = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.creditRisk,
    );

    expect(creditRisk.isAvailable, isFalse);
    expect(creditRisk.detailLines.single, contains('비정상'));
  });

  test('credit risk uses date-sorted latest observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'BAMLH0A0HYM2': MacroSeries(
          id: 'BAMLH0A0HYM2',
          title: 'BAMLH0A0HYM2',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 6.10),
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 3.40),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 5.70),
          ],
        ),
      },
      etfBars: const {},
    );

    final creditRisk = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.creditRisk,
    );

    expect(creditRisk.metrics['highYieldOas'], 6.10);
    expect(creditRisk.updatedAt, DateTime.utc(2026, 1, 5));
    expect(creditRisk.metrics['highYieldOasStressDays'], 3);
  });

  test('credit risk does not bridge stress duration across bad points', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'BAMLH0A0HYM2': MacroSeries(
          id: 'BAMLH0A0HYM2',
          title: 'BAMLH0A0HYM2',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 5.80),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: double.nan),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 6.20),
          ],
        ),
      },
      etfBars: const {},
    );

    final creditRisk = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.creditRisk,
    );

    expect(creditRisk.isAvailable, isTrue);
    expect(creditRisk.metrics['highYieldOas'], 6.20);
    expect(creditRisk.metrics['highYieldOasStressDays'], 1);
    expect(creditRisk.metrics['highYieldOasPrevious30'], 5.80);
    expect(creditRisk.metrics['highYieldOasMinimum365'], 5.80);
    expect(creditRisk.metrics['highYieldOasObservationCount365'], 3);
    expect(creditRisk.metrics['highYieldOasFiniteObservationCount365'], 2);
    expect(
      creditRisk.metrics['highYieldOasFiniteObservationRatio365'],
      closeTo(0.666666, 0.000001),
    );
    expect(creditRisk.metrics['highYieldOasQualityScore'], 72);
    expect(
      creditRisk.metrics['highYieldOasStressIntensityScore'],
      closeTo(43.333333, 0.000001),
    );
  });

  test('yield curve exposes inversion duration, depth, and phase metrics', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10Y3M': MacroSeries(
          id: 'T10Y3M',
          title: 'T10Y3M',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 0.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: -0.10),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: -0.40),
            MacroDataPoint(date: DateTime.utc(2026, 1, 4), value: -0.70),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: -0.30),
          ],
        ),
      },
      etfBars: const {},
    );

    final yieldCurve = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.yieldCurve,
    );

    expect(yieldCurve.state, MacroSignalState.caution);
    expect(yieldCurve.metrics['yieldCurveSpread'], -0.30);
    expect(yieldCurve.metrics['yieldCurveChange30'], -0.50);
    expect(yieldCurve.metrics['yieldCurveZeroDistance'], -0.30);
    expect(yieldCurve.metrics['yieldCurveInversionDays'], 4);
    expect(yieldCurve.metrics['yieldCurveMinimum90'], -0.70);
    expect(yieldCurve.metrics['yieldCurveMaximum90'], 0.20);
    expect(yieldCurve.metrics['yieldCurveRange90'], closeTo(0.90, 1e-12));
    expect(yieldCurve.metrics['yieldCurveTrough90'], -0.70);
    expect(yieldCurve.metrics['yieldCurveDaysSinceTrough90'], 1);
    expect(
      yieldCurve.metrics['yieldCurveTroughRecovery'],
      closeTo(0.40, 1e-12),
    );
    expect(yieldCurve.metrics['yieldCurveObservationCount365'], 5);
    expect(yieldCurve.metrics['yieldCurveFiniteObservationCount365'], 5);
    expect(yieldCurve.metrics['yieldCurveFiniteObservationRatio365'], 1);
    expect(yieldCurve.metrics['yieldCurveInversionLow'], -0.70);
    expect(yieldCurve.metrics['yieldCurvePhase'], -2);
    expect(yieldCurve.metrics['yieldCurveRecessionWatch'], 0);
    expect(yieldCurve.metrics['yieldCurveQualityScore'], 82);
    expect(
      yieldCurve.metrics['yieldCurveRecessionPressureScore'],
      closeTo(31.61, 0.01),
    );
    expect(
      yieldCurve.metrics['yieldCurveSteepeningConfirmationScore'],
      closeTo(23.0, 0.000001),
    );
    expect(yieldCurve.metrics['yieldCurveZeroRecoverySignal'], 0);
    expect(yieldCurve.detailLines.last, contains('4일째'));
  });

  test('yield curve scores post-inversion steepening confirmation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10Y3M': MacroSeries(
          id: 'T10Y3M',
          title: 'T10Y3M',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: -0.80),
            MacroDataPoint(date: DateTime.utc(2026, 1, 15), value: -1.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 31), value: -0.20),
            MacroDataPoint(date: DateTime.utc(2026, 2, 15), value: 0.40),
          ],
        ),
      },
      etfBars: const {},
    );

    final yieldCurve = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.yieldCurve,
    );

    expect(yieldCurve.state, MacroSignalState.stable);
    expect(yieldCurve.metrics['yieldCurveSpread'], 0.40);
    expect(yieldCurve.metrics['yieldCurveChange30'], closeTo(1.40, 0.000001));
    expect(yieldCurve.metrics['yieldCurveChange90'], closeTo(1.20, 0.000001));
    expect(yieldCurve.metrics['yieldCurveInversionDays'], 0);
    expect(yieldCurve.metrics['yieldCurveTrough90'], -1.00);
    expect(yieldCurve.metrics['yieldCurveDaysSinceTrough90'], 31);
    expect(
      yieldCurve.metrics['yieldCurveTroughRecovery'],
      closeTo(1.40, 0.000001),
    );
    expect(
      yieldCurve.metrics['yieldCurveSteepeningConfirmationScore'],
      closeTo(96.52, 0.000001),
    );
    expect(yieldCurve.metrics['yieldCurveZeroRecoverySignal'], 1);
    expect(yieldCurve.detailLines.last, contains('0선 위로 회복'));
  });

  test('yield curve rejects non-finite FRED observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10Y3M': _series('T10Y3M', [double.nan]),
      },
      etfBars: const {},
    );

    final yieldCurve = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.yieldCurve,
    );

    expect(yieldCurve.isAvailable, isFalse);
    expect(yieldCurve.detailLines.single, contains('비정상'));
  });

  test('yield curve uses date-sorted latest observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10Y3M': MacroSeries(
          id: 'T10Y3M',
          title: 'T10Y3M',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: -0.25),
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 0.40),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: -0.10),
          ],
        ),
      },
      etfBars: const {},
    );

    final yieldCurve = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.yieldCurve,
    );

    expect(yieldCurve.metrics['yieldCurveSpread'], -0.25);
    expect(yieldCurve.updatedAt, DateTime.utc(2026, 1, 5));
    expect(yieldCurve.metrics['yieldCurveInversionDays'], 3);
  });

  test('yield curve does not bridge inversion duration across bad points', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10Y3M': MacroSeries(
          id: 'T10Y3M',
          title: 'T10Y3M',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: -0.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: double.nan),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: -0.30),
          ],
        ),
      },
      etfBars: const {},
    );

    final yieldCurve = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.yieldCurve,
    );

    expect(yieldCurve.isAvailable, isTrue);
    expect(yieldCurve.metrics['yieldCurveSpread'], -0.30);
    expect(yieldCurve.metrics['yieldCurveInversionDays'], 1);
    expect(yieldCurve.metrics['yieldCurvePrevious30'], -0.20);
    expect(yieldCurve.metrics['yieldCurveMinimum90'], -0.30);
    expect(yieldCurve.metrics['yieldCurveObservationCount365'], 3);
    expect(yieldCurve.metrics['yieldCurveFiniteObservationCount365'], 2);
    expect(
      yieldCurve.metrics['yieldCurveFiniteObservationRatio365'],
      closeTo(0.666666, 0.000001),
    );
    expect(yieldCurve.metrics['yieldCurveQualityScore'], 72);
  });

  test(
    'real yield exposes discount-rate pressure, range, and phase metrics',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'DFII10': MacroSeries(
            id: 'DFII10',
            title: 'DFII10',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 1.10),
              MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: 1.80),
              MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 2.70),
              MacroDataPoint(date: DateTime.utc(2026, 1, 4), value: 2.90),
              MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 3.20),
            ],
          ),
        },
        etfBars: const {},
      );

      final realYield = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.realYield,
      );

      expect(realYield.state, MacroSignalState.stress);
      expect(realYield.metrics['realYield'], 3.20);
      expect(realYield.metrics['realYieldChange30'], 2.10);
      expect(realYield.metrics['realYieldMinimum365'], 1.10);
      expect(realYield.metrics['realYieldMaximum365'], 3.20);
      expect(realYield.metrics['realYieldRange365'], closeTo(2.10, 1e-12));
      expect(realYield.metrics['realYieldPeak90'], 3.20);
      expect(realYield.metrics['realYieldDaysSincePeak90'], 0);
      expect(realYield.metrics['realYieldPeakDrawdownPct'], 0);
      expect(realYield.metrics['realYieldObservationCount365'], 5);
      expect(realYield.metrics['realYieldFiniteObservationCount365'], 5);
      expect(realYield.metrics['realYieldFiniteObservationRatio365'], 1);
      expect(realYield.metrics['realYieldRangePosition'], 1.0);
      expect(realYield.metrics['realYieldPressureDays'], 3);
      expect(realYield.metrics['realYieldRiskDays'], 1);
      expect(realYield.metrics['realYieldPhase'], -2);
      expect(
        realYield.metrics['realYieldBurdenDistance'],
        closeTo(-0.60, 1e-12),
      );
      expect(realYield.metrics['realYieldDiscountRateWatch'], 1);
      expect(realYield.metrics['realYieldQualityScore'], 82);
      expect(
        realYield.metrics['realYieldDiscountRatePressureScore'],
        closeTo(83.80, 0.001),
      );
      expect(realYield.metrics['realYieldReliefConfirmationScore'], 0);
      expect(realYield.metrics['realYieldReliefSignal'], 0);
      expect(realYield.detailLines.last, contains('3일째'));
    },
  );

  test('real yield scores peak relief after TIPS pressure cools', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'DFII10': MacroSeries(
          id: 'DFII10',
          title: 'DFII10',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 1.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 15), value: 3.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 31), value: 2.40),
            MacroDataPoint(date: DateTime.utc(2026, 2, 15), value: 1.70),
          ],
        ),
      },
      etfBars: const {},
    );

    final realYield = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.realYield,
    );

    expect(realYield.state, MacroSignalState.neutral);
    expect(realYield.metrics['realYield'], 1.70);
    expect(realYield.metrics['realYieldChange30'], closeTo(-1.30, 1e-12));
    expect(realYield.metrics['realYieldChange90'], closeTo(0.50, 1e-12));
    expect(realYield.metrics['realYieldPeak90'], 3.00);
    expect(realYield.metrics['realYieldDaysSincePeak90'], 31);
    expect(
      realYield.metrics['realYieldPeakDrawdownPct'],
      closeTo(-43.333333, 0.000001),
    );
    expect(realYield.metrics['realYieldPressureDays'], 0);
    expect(realYield.metrics['realYieldRiskDays'], 0);
    expect(
      realYield.metrics['realYieldReliefConfirmationScore'],
      closeTo(88.4, 0.000001),
    );
    expect(realYield.metrics['realYieldReliefSignal'], 1);
    expect(realYield.detailLines.last, contains('완화 확인 점수'));
  });

  test('real yield rejects non-finite FRED observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'DFII10': _series('DFII10', [double.nan]),
      },
      etfBars: const {},
    );

    final realYield = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.realYield,
    );

    expect(realYield.isAvailable, isFalse);
    expect(realYield.detailLines.single, contains('비정상'));
  });

  test('real yield uses date-sorted latest observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'DFII10': MacroSeries(
          id: 'DFII10',
          title: 'DFII10',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 2.80),
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 1.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 2.65),
          ],
        ),
      },
      etfBars: const {},
    );

    final realYield = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.realYield,
    );

    expect(realYield.metrics['realYield'], 2.80);
    expect(realYield.updatedAt, DateTime.utc(2026, 1, 5));
    expect(realYield.metrics['realYieldPressureDays'], 3);
  });

  test('real yield does not bridge pressure duration across bad points', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'DFII10': MacroSeries(
          id: 'DFII10',
          title: 'DFII10',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.70),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: double.nan),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 2.80),
          ],
        ),
      },
      etfBars: const {},
    );

    final realYield = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.realYield,
    );

    expect(realYield.isAvailable, isTrue);
    expect(realYield.metrics['realYield'], 2.80);
    expect(realYield.metrics['realYieldPressureDays'], 1);
    expect(realYield.metrics['realYieldPrevious30'], 2.70);
    expect(realYield.metrics['realYieldMinimum365'], 2.70);
    expect(realYield.metrics['realYieldObservationCount365'], 3);
    expect(realYield.metrics['realYieldFiniteObservationCount365'], 2);
    expect(
      realYield.metrics['realYieldFiniteObservationRatio365'],
      closeTo(0.666666, 0.000001),
    );
    expect(realYield.metrics['realYieldQualityScore'], 72);
    expect(
      realYield.metrics['realYieldDiscountRatePressureScore'],
      closeTo(49.257, 0.001),
    );
  });

  test(
    'inflation expectations expose anchored range and reacceleration metrics',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'T10YIE': MacroSeries(
            id: 'T10YIE',
            title: 'T10YIE',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.00),
              MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: 2.20),
              MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 2.45),
              MacroDataPoint(date: DateTime.utc(2026, 1, 4), value: 2.75),
              MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 3.05),
            ],
          ),
        },
        etfBars: const {},
      );

      final inflationExpectations = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.inflationExpectations,
      );

      expect(inflationExpectations.state, MacroSignalState.risk);
      expect(inflationExpectations.metrics['breakeven10y'], 3.05);
      expect(inflationExpectations.metrics['breakeven10yPrevious5'], 2.00);
      expect(inflationExpectations.metrics['breakeven10yPrevious20'], 2.00);
      expect(
        inflationExpectations.metrics['breakeven10yChange5'],
        closeTo(1.05, 1e-12),
      );
      expect(
        inflationExpectations.metrics['breakeven10yChange20'],
        closeTo(1.05, 1e-12),
      );
      expect(
        inflationExpectations.metrics['breakeven10yChange30'],
        closeTo(1.05, 1e-12),
      );
      expect(inflationExpectations.metrics['breakeven10yMinimum365'], 2.00);
      expect(inflationExpectations.metrics['breakeven10yMaximum365'], 3.05);
      expect(
        inflationExpectations.metrics['breakeven10yRange365'],
        closeTo(1.05, 1e-12),
      );
      expect(inflationExpectations.metrics['breakeven10yPeak365'], 3.05);
      expect(inflationExpectations.metrics['breakeven10yDaysSincePeak365'], 0);
      expect(inflationExpectations.metrics['breakeven10yPeakDrawdown'], 0);
      expect(
        inflationExpectations.metrics['breakeven10yObservationCount365'],
        5,
      );
      expect(
        inflationExpectations.metrics['breakeven10yFiniteObservationCount365'],
        5,
      );
      expect(
        inflationExpectations.metrics['breakeven10yFiniteObservationRatio365'],
        1,
      );
      expect(inflationExpectations.metrics['breakeven10yRangePosition'], 1.0);
      expect(inflationExpectations.metrics['breakeven10yAnchoredDays'], 0);
      expect(inflationExpectations.metrics['breakeven10yOverheatingDays'], 2);
      expect(inflationExpectations.metrics['breakeven10yDeflationDays'], 0);
      expect(inflationExpectations.metrics['breakeven10yPhase'], -2);
      expect(
        inflationExpectations.metrics['breakeven10yUpperBandDistance'],
        closeTo(-0.65, 1e-12),
      );
      expect(
        inflationExpectations.metrics['breakeven10yLowerBandDistance'],
        closeTo(1.35, 1e-12),
      );
      expect(inflationExpectations.metrics['breakeven10yInflationWatch'], 1);
      expect(inflationExpectations.metrics['breakeven10yQualityScore'], 82);
      expect(
        inflationExpectations.metrics['breakeven10yTailRiskScore'],
        closeTo(71.333, 0.001),
      );
      expect(
        inflationExpectations.metrics['breakeven10yUpsideTailRiskScore'],
        closeTo(71.333, 0.001),
      );
      expect(
        inflationExpectations.metrics['breakeven10yDownsideTailRiskScore'],
        0,
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationPressureScore'],
        closeTo(95.5, 0.001),
      );
      expect(
        inflationExpectations.metrics['breakeven10yReaccelerationLevelScore'],
        100,
      );
      expect(
        inflationExpectations.metrics['breakeven10yReaccelerationChange5Score'],
        100,
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationChange20Score'],
        100,
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationChange30Score'],
        100,
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationChange90Score'],
        100,
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationUpperBandScore'],
        100,
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationRangeUpperScore'],
        100,
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationOverheatingScore'],
        10,
      );
      expect(
        inflationExpectations.metrics['breakeven10yReaccelerationWatchScore'],
        100,
      );
      expect(
        inflationExpectations.metrics['breakeven10yReaccelerationSignal'],
        1,
      );
      expect(
        inflationExpectations.metrics['breakeven10yCoolingConfirmationScore'],
        0,
      );
      expect(inflationExpectations.metrics['breakeven10yCoolingSignal'], 0);
      expect(inflationExpectations.detailLines.last, contains('재가속 압력 점수'));
      expect(inflationExpectations.detailLines.last, contains('5/20일 단기 상승'));
    },
  );

  test('inflation expectations reject non-finite FRED observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10YIE': _series('T10YIE', [double.nan]),
      },
      etfBars: const {},
    );

    final inflationExpectations = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.inflationExpectations,
    );

    expect(inflationExpectations.isAvailable, isFalse);
    expect(inflationExpectations.detailLines.single, contains('비정상'));
  });

  test('inflation expectations use date-sorted latest observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10YIE': MacroSeries(
          id: 'T10YIE',
          title: 'T10YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 2.30),
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 1.90),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 2.20),
          ],
        ),
      },
      etfBars: const {},
    );

    final inflationExpectations = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.inflationExpectations,
    );

    expect(inflationExpectations.metrics['breakeven10y'], 2.30);
    expect(inflationExpectations.updatedAt, DateTime.utc(2026, 1, 5));
    expect(inflationExpectations.metrics['breakeven10yAnchoredDays'], 5);
  });

  test('inflation expectations score five-year front-end premium', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10YIE': MacroSeries(
          id: 'T10YIE',
          title: 'T10YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 2.30),
          ],
        ),
        'T5YIE': MacroSeries(
          id: 'T5YIE',
          title: 'T5YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 2.75),
          ],
        ),
      },
      etfBars: const {},
    );

    final inflationExpectations = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.inflationExpectations,
    );

    expect(inflationExpectations.metrics['breakeven5y'], 2.75);
    expect(inflationExpectations.metrics['breakeven5yNearestLagDays'], 0);
    expect(inflationExpectations.metrics['breakeven5yPrevious30'], 2.20);
    expect(
      inflationExpectations.metrics['breakeven5yChange30'],
      closeTo(0.55, 1e-12),
    );
    expect(
      inflationExpectations.metrics['breakeven5y10ySpread'],
      closeTo(0.45, 1e-12),
    );
    expect(inflationExpectations.metrics['breakeven5y10ySpreadPrevious30'], 0);
    expect(
      inflationExpectations.metrics['breakeven5y10ySpreadChange30'],
      closeTo(0.45, 1e-12),
    );
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumScore'],
      closeTo(94.545, 0.001),
    );
    expect(inflationExpectations.metrics['breakeven5yQualityScore'], 82);
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumLevelScore'],
      closeTo(72.727, 0.001),
    );
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumCurveScore'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumSpreadChange30Score'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumFiveYearChange30Score'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumRelativeMomentumScore'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumTenYearAnchorMultiplier'],
      1,
    );
    expect(inflationExpectations.metrics['breakevenFrontEndPremiumSignal'], 1);
    expect(inflationExpectations.detailLines.last, contains('전단 프리미엄 점수'));
  });

  test(
    'inflation expectations do not bridge tail duration across bad points',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'T10YIE': MacroSeries(
            id: 'T10YIE',
            title: 'T10YIE',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.80),
              MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: double.nan),
              MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 2.90),
            ],
          ),
        },
        etfBars: const {},
      );

      final inflationExpectations = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.inflationExpectations,
      );

      expect(inflationExpectations.isAvailable, isTrue);
      expect(inflationExpectations.metrics['breakeven10y'], 2.90);
      expect(inflationExpectations.metrics['breakeven10yOverheatingDays'], 1);
      expect(inflationExpectations.metrics['breakeven10yPrevious30'], 2.80);
      expect(inflationExpectations.metrics['breakeven10yMinimum365'], 2.80);
      expect(
        inflationExpectations.metrics['breakeven10yObservationCount365'],
        3,
      );
      expect(
        inflationExpectations.metrics['breakeven10yFiniteObservationCount365'],
        2,
      );
      expect(
        inflationExpectations.metrics['breakeven10yFiniteObservationRatio365'],
        closeTo(0.666666, 0.000001),
      );
      expect(inflationExpectations.metrics['breakeven10yQualityScore'], 72);
      expect(
        inflationExpectations.metrics['breakeven10yTailRiskScore'],
        closeTo(44.4, 0.001),
      );
      expect(
        inflationExpectations.metrics['breakeven10yUpsideTailRiskScore'],
        closeTo(44.4, 0.001),
      );
      expect(
        inflationExpectations.metrics['breakeven10yDownsideTailRiskScore'],
        0,
      );
    },
  );

  test('inflation expectations expose low-side deflation risk metrics', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10YIE': MacroSeries(
          id: 'T10YIE',
          title: 'T10YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: 1.60),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 1.30),
            MacroDataPoint(date: DateTime.utc(2026, 1, 4), value: 1.10),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 1.00),
          ],
        ),
      },
      etfBars: const {},
    );

    final inflationExpectations = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.inflationExpectations,
    );

    expect(inflationExpectations.state, MacroSignalState.caution);
    expect(inflationExpectations.metrics['breakeven10y'], 1.00);
    expect(
      inflationExpectations.metrics['breakeven10yChange30'],
      closeTo(-1.00, 1e-12),
    );
    expect(inflationExpectations.metrics['breakeven10yAnchoredDays'], 0);
    expect(inflationExpectations.metrics['breakeven10yOverheatingDays'], 0);
    expect(inflationExpectations.metrics['breakeven10yDeflationDays'], 2);
    expect(inflationExpectations.metrics['breakeven10yPhase'], -1);
    expect(
      inflationExpectations.metrics['breakeven10yUpperBandDistance'],
      closeTo(1.40, 1e-12),
    );
    expect(
      inflationExpectations.metrics['breakeven10yLowerBandDistance'],
      closeTo(-0.70, 1e-12),
    );
    expect(inflationExpectations.metrics['breakeven10yInflationWatch'], 1);
    expect(
      inflationExpectations.metrics['breakeven10yTailRiskScore'],
      closeTo(82.667, 0.001),
    );
    expect(inflationExpectations.metrics['breakeven10yUpsideTailRiskScore'], 0);
    expect(
      inflationExpectations.metrics['breakeven10yDownsideTailRiskScore'],
      closeTo(82.667, 0.001),
    );
    expect(
      inflationExpectations.metrics['breakeven10yCoolingConfirmationScore'],
      0,
    );
    expect(
      inflationExpectations.metrics['breakeven10yReaccelerationWatchScore'],
      0,
      reason: '하방 디플레 감시는 상방 재가속 압력에 더하지 않는다.',
    );
    expect(inflationExpectations.metrics['breakeven10yCoolingSignal'], 0);
    expect(inflationExpectations.detailLines.last, contains('하단 이탈'));
  });

  test(
    'inflation expectations confirm cooling after breakeven peak passes',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'T10YIE': MacroSeries(
            id: 'T10YIE',
            title: 'T10YIE',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 1.40),
              MacroDataPoint(date: DateTime.utc(2026, 3, 1), value: 3.00),
              MacroDataPoint(date: DateTime.utc(2026, 4, 15), value: 2.60),
              MacroDataPoint(date: DateTime.utc(2026, 5, 30), value: 2.35),
              MacroDataPoint(date: DateTime.utc(2026, 6, 30), value: 2.20),
            ],
          ),
        },
        etfBars: const {},
      );

      final inflationExpectations = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.inflationExpectations,
      );

      expect(inflationExpectations.state, MacroSignalState.supportive);
      expect(inflationExpectations.metrics['breakeven10y'], 2.20);
      expect(inflationExpectations.metrics['breakeven10yPrevious5'], 2.35);
      expect(inflationExpectations.metrics['breakeven10yPrevious20'], 2.35);
      expect(inflationExpectations.metrics['breakeven10yPrevious30'], 2.35);
      expect(inflationExpectations.metrics['breakeven10yPrevious90'], 3.00);
      expect(
        inflationExpectations.metrics['breakeven10yChange5'],
        closeTo(-0.15, 1e-12),
      );
      expect(
        inflationExpectations.metrics['breakeven10yChange20'],
        closeTo(-0.15, 1e-12),
      );
      expect(
        inflationExpectations.metrics['breakeven10yChange30'],
        closeTo(-0.15, 1e-12),
      );
      expect(
        inflationExpectations.metrics['breakeven10yChange90'],
        closeTo(-0.80, 1e-12),
      );
      expect(inflationExpectations.metrics['breakeven10yPeak365'], 3.00);
      expect(
        inflationExpectations.metrics['breakeven10yDaysSincePeak365'],
        121,
      );
      expect(
        inflationExpectations.metrics['breakeven10yPeakDrawdown'],
        closeTo(-0.80, 1e-12),
      );
      expect(
        inflationExpectations.metrics['breakeven10yRangePosition'],
        closeTo(0.5, 1e-12),
      );
      expect(inflationExpectations.metrics['breakeven10yOverheatingDays'], 0);
      expect(inflationExpectations.metrics['breakeven10yInflationWatch'], 0);
      expect(
        inflationExpectations.metrics['breakeven10yTailRiskScore'],
        closeTo(15.7, 0.001),
      );
      expect(
        inflationExpectations
            .metrics['breakeven10yReaccelerationPressureScore'],
        closeTo(1.333, 0.001),
      );
      expect(
        inflationExpectations.metrics['breakeven10yReaccelerationSignal'],
        0,
      );
      expect(
        inflationExpectations.metrics['breakeven10yCoolingConfirmationScore'],
        closeTo(99, 0.001),
      );
      expect(inflationExpectations.metrics['breakeven10yCoolingSignal'], 1);
      expect(inflationExpectations.detailLines.last, contains('냉각 확인 점수'));
    },
  );

  test('inflation expectations expose front-end breakeven premium metrics', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10YIE': MacroSeries(
          id: 'T10YIE',
          title: 'T10YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 15), value: 2.25),
            MacroDataPoint(date: DateTime.utc(2026, 1, 30), value: 2.30),
            MacroDataPoint(date: DateTime.utc(2026, 2, 15), value: 2.35),
          ],
        ),
        'T5YIE': MacroSeries(
          id: 'T5YIE',
          title: 'T5YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.10),
            MacroDataPoint(date: DateTime.utc(2026, 1, 15), value: 2.25),
            MacroDataPoint(date: DateTime.utc(2026, 1, 30), value: 2.45),
            MacroDataPoint(date: DateTime.utc(2026, 2, 15), value: 2.70),
          ],
        ),
      },
      etfBars: const {},
    );

    final inflationExpectations = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.inflationExpectations,
    );

    expect(inflationExpectations.metrics['breakeven5y'], 2.70);
    expect(inflationExpectations.metrics['breakeven5yNearestLagDays'], 0);
    expect(inflationExpectations.metrics['breakeven5yPrevious30'], 2.25);
    expect(
      inflationExpectations.metrics['breakeven5yChange30'],
      closeTo(0.45, 1e-12),
    );
    expect(
      inflationExpectations.metrics['breakeven5y10ySpread'],
      closeTo(0.35, 1e-12),
    );
    expect(inflationExpectations.metrics['breakeven5y10ySpreadPrevious30'], 0);
    expect(
      inflationExpectations.metrics['breakeven5y10ySpreadChange30'],
      closeTo(0.35, 1e-12),
    );
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumScore'],
      closeTo(92.727, 0.001),
    );
    expect(inflationExpectations.metrics['breakeven5yQualityScore'], 82);
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumLevelScore'],
      closeTo(63.636, 0.001),
    );
    expect(
      inflationExpectations.metrics['breakevenFrontEndPremiumCurveScore'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumSpreadChange30Score'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumFiveYearChange30Score'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumRelativeMomentumScore'],
      100,
    );
    expect(
      inflationExpectations
          .metrics['breakevenFrontEndPremiumTenYearAnchorMultiplier'],
      1,
    );
    expect(inflationExpectations.metrics['breakevenFrontEndPremiumSignal'], 1);
  });

  test('inflation expectations ignore stale five-year breakeven premium', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10YIE': MacroSeries(
          id: 'T10YIE',
          title: 'T10YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.20),
            MacroDataPoint(date: DateTime.utc(2026, 1, 20), value: 2.25),
          ],
        ),
        'T5YIE': MacroSeries(
          id: 'T5YIE',
          title: 'T5YIE',
          points: [MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 2.90)],
        ),
      },
      etfBars: const {},
    );

    final inflationExpectations = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.inflationExpectations,
    );

    expect(inflationExpectations.metrics.containsKey('breakeven5y'), isFalse);
    expect(
      inflationExpectations.metrics.containsKey('breakeven5yPrevious30'),
      isFalse,
    );
    expect(
      inflationExpectations.metrics.containsKey('breakeven5y10ySpread'),
      isFalse,
    );
    expect(
      inflationExpectations.metrics.containsKey('breakeven5yNearestLagDays'),
      isFalse,
    );
    expect(inflationExpectations.metrics['breakeven5yQualityScore'], 48);
    expect(
      inflationExpectations.metrics.containsKey(
        'breakevenFrontEndPremiumScore',
      ),
      isFalse,
    );
    expect(
      inflationExpectations.metrics.containsKey(
        'breakevenFrontEndPremiumSignal',
      ),
      isFalse,
    );
    expect(
      inflationExpectations.detailLines.last,
      isNot(contains('전단 프리미엄 점수')),
    );
  });

  test('inflation expectations require exact date five-year pairing', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'T10YIE': MacroSeries(
          id: 'T10YIE',
          title: 'T10YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 15), value: 2.20),
            MacroDataPoint(date: DateTime.utc(2026, 2, 15), value: 2.35),
          ],
        ),
        'T5YIE': MacroSeries(
          id: 'T5YIE',
          title: 'T5YIE',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 15), value: 2.25),
            MacroDataPoint(date: DateTime.utc(2026, 2, 14), value: 2.80),
          ],
        ),
      },
      etfBars: const {},
    );

    final inflationExpectations = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.inflationExpectations,
    );

    expect(inflationExpectations.metrics.containsKey('breakeven5y'), isFalse);
    expect(
      inflationExpectations.metrics.containsKey('breakeven5y10ySpread'),
      isFalse,
    );
    expect(
      inflationExpectations.metrics.containsKey(
        'breakevenFrontEndPremiumScore',
      ),
      isFalse,
    );
    expect(
      inflationExpectations.metrics.containsKey(
        'breakevenFrontEndPremiumSignal',
      ),
      isFalse,
    );
  });

  test('volatility exposes range, persistence, and shock metrics', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'VIXCLS': MacroSeries(
          id: 'VIXCLS',
          title: 'VIXCLS',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 15.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: 21.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 27.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 4), value: 33.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 36.00),
          ],
        ),
      },
      etfBars: const {},
    );

    final volatility = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.volatility,
    );

    expect(volatility.state, MacroSignalState.risk);
    expect(volatility.metrics['vix'], 36.00);
    expect(volatility.metrics['vixChange5'], 21.00);
    expect(volatility.metrics['vixChange30'], 21.00);
    expect(volatility.metrics['vixMinimum365'], 15.00);
    expect(volatility.metrics['vixMaximum365'], 36.00);
    expect(volatility.metrics['vixAverage365'], closeTo(26.40, 1e-12));
    expect(volatility.metrics['vixStdDev365'], closeTo(7.683749, 0.000001));
    expect(volatility.metrics['vixZScore365'], closeTo(1.249390, 0.000001));
    expect(volatility.metrics['vixPercentile365'], 1.0);
    expect(volatility.metrics['vixRange365'], 21.00);
    expect(volatility.metrics['vixObservationCount365'], 5);
    expect(volatility.metrics['vixFiniteObservationCount365'], 5);
    expect(volatility.metrics['vixFiniteObservationRatio365'], 1);
    expect(volatility.metrics['vixRangePosition'], 1.0);
    expect(volatility.metrics['vixCalmDays'], 0);
    expect(volatility.metrics['vixComplacencyDays'], 0);
    expect(volatility.metrics['vixElevatedDays'], 3);
    expect(volatility.metrics['vixShockDays'], 2);
    expect(volatility.metrics['vixPeak30'], 36.00);
    expect(volatility.metrics['vixDaysSincePeak30'], 0);
    expect(volatility.metrics['vixPeakDrawdownPct'], 0);
    expect(volatility.metrics['vixReliefConfirmationScore'], 15);
    expect(volatility.metrics['vixPeakReliefSignal'], 0);
    expect(volatility.metrics['vixPhase'], -2);
    expect(volatility.metrics['vixElevatedDistance'], -10.00);
    expect(volatility.metrics['vixRiskDistance'], -4.00);
    expect(volatility.metrics['vixVolatilityWatch'], 1);
    expect(volatility.metrics['vixQualityScore'], 82);
    expect(
      volatility.metrics['vixShockIntensityScore'],
      closeTo(75.683, 0.001),
    );
    expect(volatility.metrics['vixComplacencyCompressionScore'], 0);
    expect(
      volatility.metrics['vixRegimePressureScore'],
      closeTo(73.216, 0.001),
    );
    expect(volatility.detailLines.last, contains('3일째'));
    expect(volatility.detailLines.last, contains('정규화 국면압력'));
  });

  test('volatility exposes peak relief metrics after spike fades', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'VIXCLS': MacroSeries(
          id: 'VIXCLS',
          title: 'VIXCLS',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 36.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: 34.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 31.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 6), value: 27.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 9), value: 24.00),
          ],
        ),
      },
      etfBars: const {},
    );

    final volatility = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.volatility,
    );

    expect(volatility.state, MacroSignalState.neutral);
    expect(volatility.metrics['vix'], 24.00);
    expect(volatility.metrics['vixChange5'], -10.00);
    expect(volatility.metrics['vixChange30'], -12.00);
    expect(volatility.metrics['vixElevatedDays'], 0);
    expect(volatility.metrics['vixShockDays'], 0);
    expect(volatility.metrics['vixPeak30'], 36.00);
    expect(volatility.metrics['vixDaysSincePeak30'], 8);
    expect(
      volatility.metrics['vixPeakDrawdownPct'],
      closeTo(-33.333333, 0.000001),
    );
    expect(
      volatility.metrics['vixReliefConfirmationScore'],
      closeTo(98.0, 0.000001),
    );
    expect(volatility.metrics['vixPeakReliefSignal'], 1);
    expect(volatility.detailLines.last, contains('완화 확인 점수'));
    expect(volatility.detailLines.last, contains('정점 통과'));
  });

  test('volatility rejects non-finite FRED observations', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'VIXCLS': _series('VIXCLS', [double.nan]),
      },
      etfBars: const {},
    );

    final volatility = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.volatility,
    );

    expect(volatility.isAvailable, isFalse);
    expect(volatility.detailLines.single, contains('비정상'));
  });

  test('volatility uses date-sorted latest observation', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'VIXCLS': MacroSeries(
          id: 'VIXCLS',
          title: 'VIXCLS',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 5), value: 12.50),
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 18.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 14.00),
          ],
        ),
      },
      etfBars: const {},
    );

    final volatility = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.volatility,
    );

    expect(volatility.metrics['vix'], 12.50);
    expect(volatility.updatedAt, DateTime.utc(2026, 1, 5));
    expect(volatility.metrics['vixPeak30'], 18.00);
    expect(volatility.metrics['vixDaysSincePeak30'], 4);
    expect(volatility.metrics['vixReliefConfirmationScore'], 0);
    expect(volatility.metrics['vixPeakReliefSignal'], 0);
    expect(volatility.metrics['vixCalmDays'], 3);
    expect(volatility.metrics['vixComplacencyDays'], 1);
    expect(volatility.metrics['vixZScore365'], closeTo(-1.005141, 0.000001));
    expect(volatility.metrics['vixPercentile365'], closeTo(0.333333, 0.000001));
    expect(
      volatility.metrics['vixComplacencyCompressionScore'],
      closeTo(53.821, 0.001),
    );
    expect(volatility.metrics['vixRegimePressureScore'], closeTo(3.229, 0.001));
    expect(volatility.detailLines.last, contains('과안도 구간'));
  });

  test('volatility does not bridge elevated duration across bad points', () {
    final statuses = calculateMacroStatuses(
      fredSeries: {
        'VIXCLS': MacroSeries(
          id: 'VIXCLS',
          title: 'VIXCLS',
          points: [
            MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 28.00),
            MacroDataPoint(date: DateTime.utc(2026, 1, 2), value: double.nan),
            MacroDataPoint(date: DateTime.utc(2026, 1, 3), value: 29.00),
          ],
        ),
      },
      etfBars: const {},
    );

    final volatility = statuses.singleWhere(
      (status) => status.id == MacroIndicatorId.volatility,
    );

    expect(volatility.isAvailable, isTrue);
    expect(volatility.metrics['vix'], 29.00);
    expect(volatility.metrics['vixElevatedDays'], 1);
    expect(volatility.metrics['vixPrevious30'], 28.00);
    expect(volatility.metrics['vixMinimum365'], 28.00);
    expect(volatility.metrics['vixObservationCount365'], 3);
    expect(volatility.metrics['vixFiniteObservationCount365'], 2);
    expect(
      volatility.metrics['vixFiniteObservationRatio365'],
      closeTo(0.666666, 0.000001),
    );
    expect(volatility.metrics['vixQualityScore'], 72);
    expect(
      volatility.metrics['vixShockIntensityScore'],
      closeTo(34.102, 0.001),
    );
    expect(volatility.metrics['vixComplacencyCompressionScore'], 0);
  });

  test(
    'missing FRED series become unavailable instead of fake green signals',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: const {},
        etfBars: const {},
      );

      expect(statuses, hasLength(MacroIndicatorId.values.length));
      expect(statuses.every((status) => !status.isAvailable), isTrue);
      expect(statuses.first.valueLabel, '데이터 없음');
      expect(statuses.first.compactDecision.stateOrScore, contains('데이터 없음'));
      expect(statuses.first.compactDecision.primaryMetric.value, '데이터 없음');
      expect(
        statuses.first.compactDecision.freshnessAvailabilityLabel,
        '데이터 없음',
      );
      final snapshot = MacroDashboardSnapshot(
        statuses: statuses,
        fetchedAt: DateTime.utc(2026, 6, 8),
        sourceLabel: 'missing',
      );
      expect(snapshot.riskScore, isNull);
      expect(snapshot.overallState, isNull);
    },
  );

  test(
    'external macro inputs produce scorable statuses when sources exist',
    () {
      final statuses = calculateMacroStatuses(
        fredSeries: {
          'UMCSENT': MacroSeries(
            id: 'UMCSENT',
            title: 'UMCSENT',
            points: [
              MacroDataPoint(date: DateTime.utc(2026, 1, 1), value: 64.0),
              MacroDataPoint(date: DateTime.utc(2026, 4, 1), value: 58.0),
            ],
          ),
        },
        etfBars: {
          'SPY': _trendBars(count: 80, start: 100, step: 0.2),
          'XLK': _trendBars(count: 80, start: 100, step: 0.6),
          'XLY': _trendBars(count: 80, start: 100, step: 0.5),
          'XLF': _trendBars(count: 80, start: 100, step: 0.4),
        },
        now: DateTime.utc(2026, 6, 8),
        calendarEvents: [
          MacroCalendarEvent(
            title: 'Consumer Price Index',
            date: DateTime.utc(2026, 6, 9),
            source: 'fixture',
            importance: 3,
          ),
        ],
        putCallRatio: MacroPutCallRatioSnapshot(
          ratio: 1.24,
          date: DateTime.utc(2026, 6, 7),
          source: 'fixture',
        ),
      );

      final calendar = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.economicCalendarRisk,
      );
      final putCall = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.putCallRatio,
      );
      final consumer = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.consumerExpectationStress,
      );
      final sectors = statuses.singleWhere(
        (status) => status.id == MacroIndicatorId.sectorRelativeStrength,
      );

      expect(calendar.isAvailable, isTrue);
      expect(calendar.valueLabel, 'D-1');
      expect(calendar.metrics['economicCalendarRiskScore'], greaterThan(80));
      expect(putCall.isAvailable, isTrue);
      expect(putCall.valueLabel, '1.24');
      expect(putCall.state, MacroSignalState.risk);
      expect(consumer.isAvailable, isTrue);
      expect(consumer.valueLabel, '58.0');
      expect(consumer.state, MacroSignalState.risk);
      expect(sectors.isAvailable, isTrue);
      expect(sectors.valueLabel, '3/3');
      expect(sectors.metrics['sectorRelativeOutperformRatio'], 1);
    },
  );

  test('missing macro inputs do not dilute the headline score', () {
    final snapshot = MacroDashboardSnapshot(
      statuses: [
        MacroIndicatorStatus(
          id: MacroIndicatorId.financialConditions,
          title: '금융환경',
          subtitle: 'Chicago Fed NFCI',
          state: MacroSignalState.supportive,
          valueLabel: '-0.5',
          updatedAt: DateTime.utc(2026, 6, 8),
          detailLines: const ['available'],
        ),
        for (final id in MacroIndicatorId.values.skip(1))
          MacroIndicatorStatus.unavailable(
            id: id,
            title: id.name,
            subtitle: id.name,
            reason: 'missing',
          ),
      ],
      fetchedAt: DateTime.utc(2026, 6, 8),
      sourceLabel: 'partial',
    );

    expect(snapshot.riskScore, 82);
    expect(snapshot.overallState, MacroSignalState.supportive);
  });

  // ==== 신규 거시 5종: 7단계 사다리 경계 + 산식 손계산 검증 ====

  MacroIndicatorStatus statusOf(
    MacroIndicatorId id,
    Map<String, MacroSeries> series,
  ) {
    final statuses = calculateMacroStatuses(
      fredSeries: series,
      etfBars: const {},
    );
    return statuses[MacroIndicatorId.values.indexOf(id)];
  }

  group('laborMomentum (ICSA 4주 이평) ladder', () {
    void expectState(double ma4Value, MacroSignalState expected) {
      final status = statusOf(MacroIndicatorId.laborMomentum, {
        'ICSA': _weeklySeries('ICSA', count: 20, value: ma4Value),
      });
      expect(status.state, expected, reason: 'ma4=$ma4Value');
      expect(status.metrics['initialClaimsMa4'], closeTo(ma4Value, 1e-6));
    }

    test('boundary ladder', () {
      expectState(200000, MacroSignalState.verySupportive);
      expectState(210000, MacroSignalState.supportive); // 경계: <210k 아님
      expectState(215000, MacroSignalState.supportive);
      expectState(225000, MacroSignalState.stable);
      expectState(235000, MacroSignalState.stable);
      expectState(245000, MacroSignalState.neutral);
      expectState(252000, MacroSignalState.neutral);
      expectState(260000, MacroSignalState.caution);
      expectState(270000, MacroSignalState.caution);
      expectState(280000, MacroSignalState.risk);
      expectState(300000, MacroSignalState.risk);
      expectState(320000, MacroSignalState.stress);
      expectState(330000, MacroSignalState.stress);
    });

    test('8주 +16% 급등 시 한 단계 강등', () {
      // 최근 4주 창(i=0..3)=232k, 8주 전 4주 창(i=8..11)=200k → +16% 급등.
      // 232k는 stable 구간이나 급등 강등으로 neutral이 된다.
      final points = <MacroDataPoint>[];
      final latest = DateTime.utc(2026, 1, 1);
      for (var i = 19; i >= 0; i -= 1) {
        final value = i <= 3
            ? 232000.0
            : (i >= 8 && i <= 11)
            ? 200000.0
            : 215000.0;
        points.add(
          MacroDataPoint(
            date: latest.subtract(Duration(days: 7 * i)),
            value: value,
          ),
        );
      }
      final status = statusOf(MacroIndicatorId.laborMomentum, {
        'ICSA': MacroSeries(id: 'ICSA', title: 'ICSA', points: points),
      });
      expect(status.metrics['initialClaimsMa4'], closeTo(232000, 1e-6));
      expect(status.metrics['initialClaimsSurge8wPct'], closeTo(16.0, 1e-6));
      expect(status.metrics['laborMomentumSurgeDowngrade'], 1.0);
      expect(status.state, MacroSignalState.neutral); // stable → 한 단계 강등
    });

    test('4주 미만이면 데이터 없음', () {
      final status = statusOf(MacroIndicatorId.laborMomentum, {
        'ICSA': _weeklySeries('ICSA', count: 3, value: 230000),
      });
      expect(status.isAvailable, isFalse);
    });
  });

  group('sahmRule (SAHMREALTIME) ladder', () {
    void expectState(double value, MacroSignalState expected) {
      final status = statusOf(MacroIndicatorId.sahmRule, {
        'SAHMREALTIME': _monthlySeries('SAHMREALTIME', count: 6, value: value),
      });
      expect(status.state, expected, reason: 'sahm=$value');
    }

    test('boundary ladder', () {
      expectState(0.05, MacroSignalState.verySupportive);
      expectState(0.10, MacroSignalState.supportive); // 경계
      expectState(0.15, MacroSignalState.supportive);
      expectState(0.20, MacroSignalState.stable);
      expectState(0.24, MacroSignalState.stable);
      expectState(0.28, MacroSignalState.neutral);
      expectState(0.30, MacroSignalState.neutral);
      expectState(0.33, MacroSignalState.caution);
      expectState(0.40, MacroSignalState.caution);
      expectState(0.50, MacroSignalState.risk); // 침체 발동선
      expectState(0.60, MacroSignalState.risk);
      expectState(0.80, MacroSignalState.stress);
      expectState(0.90, MacroSignalState.stress);
    });
  });

  group('moneySupply (M2SL YoY) ladder', () {
    void expectState(double yoyPct, MacroSignalState expected) {
      final status = statusOf(MacroIndicatorId.moneySupply, {
        'M2SL': _monthlyGrowthSeries(
          'M2SL',
          count: 15,
          base: 10000,
          yoyPct: yoyPct,
        ),
      });
      expect(status.state, expected, reason: 'yoy=$yoyPct');
      expect(status.metrics['moneySupplyYoyPct'], closeTo(yoyPct, 1e-6));
    }

    // YoY는 부동소수 잔차로 정확한 경계값 판정이 불안정하므로 각 밴드 내부값으로
    // 양쪽을 브래킷해 사다리 순서를 검증한다.
    test('band ladder', () {
      expectState(12, MacroSignalState.verySupportive);
      expectState(6.5, MacroSignalState.supportive);
      expectState(3.5, MacroSignalState.stable);
      expectState(1, MacroSignalState.neutral);
      expectState(-1, MacroSignalState.caution);
      expectState(-3, MacroSignalState.risk);
      expectState(-6, MacroSignalState.stress);
    });

    test('13개월 미만이면 데이터 없음', () {
      final status = statusOf(MacroIndicatorId.moneySupply, {
        'M2SL': _monthlySeries('M2SL', count: 6, value: 10000),
      });
      expect(status.isAvailable, isFalse);
    });
  });

  group('semiconductorCycle (IPG3344S YoY + 모멘텀) ladder', () {
    void expectBase(double yoyPct, MacroSignalState expected) {
      final status = statusOf(MacroIndicatorId.semiconductorCycle, {
        'IPG3344S': _semiSeries(yoy: yoyPct, momentum3m: 0),
      });
      expect(status.state, expected, reason: 'yoy=$yoyPct m=0');
      expect(status.metrics['semiconductorCycleYoyPct'], closeTo(yoyPct, 1e-6));
      expect(status.metrics['semiconductorCycleMomentum3mPct'], closeTo(0, 1e-6));
    }

    test('base band ladder (모멘텀 0)', () {
      expectBase(15, MacroSignalState.verySupportive);
      expectBase(9, MacroSignalState.supportive);
      expectBase(4, MacroSignalState.stable);
      expectBase(0, MacroSignalState.neutral);
      expectBase(-4, MacroSignalState.caution);
      expectBase(-9, MacroSignalState.risk);
      expectBase(-15, MacroSignalState.stress);
    });

    test('모멘텀 부호로 한 단계 보정', () {
      // yoy 0 → 기본 neutral. 모멘텀 +5% → 한 단계 개선(stable).
      final up = statusOf(MacroIndicatorId.semiconductorCycle, {
        'IPG3344S': _semiSeries(yoy: 0, momentum3m: 5),
      });
      expect(up.metrics['semiconductorCycleMomentum3mPct'], closeTo(5, 1e-6));
      expect(up.state, MacroSignalState.stable);
      // 모멘텀 -5% → 한 단계 강등(caution).
      final down = statusOf(MacroIndicatorId.semiconductorCycle, {
        'IPG3344S': _semiSeries(yoy: 0, momentum3m: -5),
      });
      expect(down.state, MacroSignalState.caution);
    });
  });

  group('capexCycle (NEWORDER YoY) ladder', () {
    void expectBase(double yoyPct, MacroSignalState expected) {
      final status = statusOf(MacroIndicatorId.capexCycle, {
        'NEWORDER': _monthlyGrowthSeries(
          'NEWORDER',
          count: 15,
          base: 10000,
          yoyPct: yoyPct,
        ),
      });
      expect(status.state, expected, reason: 'yoy=$yoyPct');
      expect(status.metrics['capexCycleYoyPct'], closeTo(yoyPct, 1e-6));
      expect(status.metrics['capexCycleConsecutiveDeclines'], 0);
    }

    test('base band ladder (연속 하락 없음)', () {
      expectBase(12, MacroSignalState.verySupportive);
      expectBase(7, MacroSignalState.supportive);
      expectBase(3.5, MacroSignalState.stable);
      expectBase(0.5, MacroSignalState.neutral);
      expectBase(-2.5, MacroSignalState.caution);
      expectBase(-6, MacroSignalState.risk);
      expectBase(-10, MacroSignalState.stress);
    });

    test('2개월 연속 전월비 하락 시 한 단계 강등', () {
      // yoy 3 → 기본 stable. 최근 2개월 연속 감소 → neutral로 강등.
      final status = statusOf(MacroIndicatorId.capexCycle, {
        'NEWORDER': _capexDeclineSeries(yoy: 3),
      });
      expect(status.metrics['capexCycleYoyPct'], closeTo(3, 1e-6));
      expect(status.metrics['capexCycleConsecutiveDeclines'], 2);
      expect(status.metrics['capexCycleMomentumDowngrade'], 1.0);
      expect(status.state, MacroSignalState.neutral);
    });
  });
}

MacroSeries _series(String id, List<double> values) {
  return MacroSeries(
    id: id,
    title: id,
    points: [
      for (var i = 0; i < values.length; i++)
        MacroDataPoint(
          date: DateTime.utc(2026, 1, 1 + i * 100),
          value: values[i],
        ),
    ],
  );
}

List<MarketChartBar> _bars(int count) {
  return [
    for (var i = 0; i < count; i++)
      MarketChartBar(
        time: DateTime.utc(2026, 1, 1 + i),
        open: 100.0 + i,
        high: 101.0 + i,
        low: 99.0 + i,
        close: 100.0 + i,
        volume: 1000,
      ),
  ];
}

/// 최신값 2026-01-01, 7일 간격 평탄 주간 시계열(ICSA용).
MacroSeries _weeklySeries(
  String id, {
  required int count,
  required double value,
}) {
  final latest = DateTime.utc(2026, 1, 1);
  return MacroSeries(
    id: id,
    title: id,
    points: [
      for (var i = count - 1; i >= 0; i -= 1)
        MacroDataPoint(
          date: latest.subtract(Duration(days: 7 * i)),
          value: value,
        ),
    ],
  );
}

/// 최신값 2026-01-01, 1개월 간격 평탄 월간 시계열(레벨 기반 지표용).
MacroSeries _monthlySeries(
  String id, {
  required int count,
  required double value,
}) {
  return MacroSeries(
    id: id,
    title: id,
    points: [
      for (var i = count - 1; i >= 0; i -= 1)
        MacroDataPoint(date: DateTime.utc(2026, 1 - i, 1), value: value),
    ],
  );
}

/// 최근 4개월은 [base]×(1+yoy), 12개월 전은 [base]로 두어 YoY가 정확히
/// [yoyPct]가 되게 하고, 최근 구간은 평탄(전월비 0)으로 유지한다.
MacroSeries _monthlyGrowthSeries(
  String id, {
  required int count,
  required double base,
  required double yoyPct,
}) {
  final grown = base * (1 + yoyPct / 100);
  return MacroSeries(
    id: id,
    title: id,
    points: [
      for (var i = count - 1; i >= 0; i -= 1)
        MacroDataPoint(
          date: DateTime.utc(2026, 1 - i, 1),
          value: i < 4 ? grown : base,
        ),
    ],
  );
}

/// IPG3344S 합성: 최신=100, 3개월 전=100/(1+m), 12개월 전=100/(1+yoy)로 두어
/// YoY와 3개월 모멘텀을 각각 정확히 [yoy]·[momentum3m](%)로 만든다.
MacroSeries _semiSeries({required double yoy, required double momentum3m}) {
  final points = <MacroDataPoint>[];
  for (var i = 14; i >= 0; i -= 1) {
    final double value;
    if (i == 3) {
      value = 100 / (1 + momentum3m / 100);
    } else if (i == 12) {
      value = 100 / (1 + yoy / 100);
    } else {
      value = 100;
    }
    points.add(MacroDataPoint(date: DateTime.utc(2026, 1 - i, 1), value: value));
  }
  return MacroSeries(id: 'IPG3344S', title: 'IPG3344S', points: points);
}

/// NEWORDER 합성: 최근 3개월(102→101→100)로 2개월 연속 전월비 하락을 만들고,
/// 12개월 전 값으로 YoY를 [yoy](%)에 맞춘다.
MacroSeries _capexDeclineSeries({required double yoy}) {
  final base12 = 100 / (1 + yoy / 100);
  final points = <MacroDataPoint>[];
  for (var i = 14; i >= 0; i -= 1) {
    final double value;
    if (i == 1) {
      value = 101;
    } else if (i == 2) {
      value = 102;
    } else if (i == 12) {
      value = base12;
    } else {
      value = 100;
    }
    points.add(MacroDataPoint(date: DateTime.utc(2026, 1 - i, 1), value: value));
  }
  return MacroSeries(id: 'NEWORDER', title: 'NEWORDER', points: points);
}

List<MarketChartBar> _trendBars({
  required int count,
  required double start,
  required double step,
  DateTime? startDate,
}) {
  final firstDate = startDate ?? DateTime.utc(2026, 1);
  return [
    for (var i = 0; i < count; i++)
      MarketChartBar(
        time: firstDate.add(Duration(days: i)),
        open: start + step * i,
        high: start + step * i + 1,
        low: start + step * i - 1,
        close: start + step * i,
        volume: 1000,
      ),
  ];
}

List<MarketChartBar> _flatBars({required int count, required double value}) {
  return [
    for (var i = 0; i < count; i++)
      MarketChartBar(
        time: DateTime.utc(2026, 1, 1 + i),
        open: value,
        high: value,
        low: value,
        close: value,
        volume: 1000,
      ),
  ];
}
