import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/indicator_structure_calculators.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('indicator quality audit', () {
    test('core numeric outputs match independent oracle calculations', () {
      final bars = _qualityBars();
      final benchmark = _benchmarkBars();
      final statuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmark,
      );

      final rs = statuses._byFamily(IndicatorFamily.relativeStrength);
      final mansfield = statuses._byFamily(
        IndicatorFamily.mansfieldRelativeStrength,
      );
      final trendTemplate = statuses._byFamily(IndicatorFamily.trendTemplate);
      final smartMoney = statuses._byFamily(IndicatorFamily.smartMoneyConcept);
      final overlays = statuses._byFamily(IndicatorFamily.overlays);
      final anchoredVwap = statuses._byFamily(IndicatorFamily.anchoredVwap);
      final adxDmi = statuses._byFamily(IndicatorFamily.adxDmi);
      final obv = statuses._byFamily(IndicatorFamily.onBalanceVolume);
      final volumeProfile = statuses._byFamily(IndicatorFamily.volumeProfile);
      final superTrend = statuses._byFamily(IndicatorFamily.superTrend);

      final oracle = _Oracle(bars, benchmark);
      final anchoredVwapOracle = oracle.anchoredVwap();
      final adxDmiOracle = oracle.wilderAdxDmi(period: 14);
      final obvOracle = oracle.onBalanceVolume();
      final volumeProfileOracle = oracle.volumeProfile();
      final autoAnchoredVwapOracle = oracle.autoAnchoredVwap();
      final previousLevelSweepOracle = oracle.smartMoneyPreviousLevelSweep();
      final smcOrderBlockZone = smartMoneyConceptStatus(_auditBullishBosBars());
      final smcFvgOpen = smartMoneyConceptStatus(_auditBullishFvgBars());
      final smcFvgRetest = smartMoneyConceptStatus(
        _auditBullishFvgRetestBars(),
      );
      final smcFvgMostlyFilled = smartMoneyConceptStatus(
        _auditMostlyFilledBullishFvgBars(),
      );

      expect(rs.metrics['rs'], closeTo(oracle.relativeStrength(), 1e-12));
      expect(
        mansfield.metrics['mansfield'],
        closeTo(oracle.mansfieldRelativeStrength(), 1e-10),
      );
      expect(
        mansfield.metrics['mansfieldLeadershipRiskScore'],
        closeTo(oracle.mansfieldLeadershipRiskScore(), 1e-10),
      );
      expect(
        rs.metrics['rsLine'],
        closeTo(oracle.relativeStrengthLine(), 1e-12),
      );
      expect(
        rs.metrics['rsAverageDistance'],
        closeTo(oracle.relativeStrengthAverageDistance(), 1e-12),
      );
      expect(
        rs.metrics['rsAverageDistancePct'],
        closeTo(oracle.relativeStrengthAverageDistancePct(), 1e-12),
      );
      expect(
        rs.metrics['rsLineHigh'],
        closeTo(oracle.relativeStrengthLineHigh(), 1e-12),
      );
      expect(
        rs.metrics['rsLineLow'],
        closeTo(oracle.relativeStrengthLineLow(), 1e-12),
      );
      expect(
        rs.metrics['rsLinePositionPercent'],
        closeTo(oracle.relativeStrengthLinePosition(), 1e-12),
      );
      expect(
        rs.metrics['rsDrawdownFromHighPercent'],
        closeTo(oracle.relativeStrengthDrawdownFromHigh(), 1e-12),
      );
      expect(rs.metrics['rsConsistencyScore'], 100);
      expect(
        rs.metrics['rsQualityScore'],
        closeTo(oracle.relativeStrengthQualityScore(), 1e-12),
      );
      expect(
        rs.metrics['rsRelativeWeaknessRiskScore'],
        closeTo(oracle.relativeStrengthWeaknessRiskScore(), 1e-12),
      );
      expect(trendTemplate.metrics['sma50'], closeTo(oracle.sma(50), 1e-12));
      expect(trendTemplate.metrics['sma150'], closeTo(oracle.sma(150), 1e-12));
      expect(trendTemplate.metrics['sma200'], closeTo(oracle.sma(200), 1e-12));
      expect(
        trendTemplate.metrics['high52w'],
        closeTo(oracle.high52w(), 1e-12),
      );
      expect(trendTemplate.metrics['low52w'], closeTo(oracle.low52w(), 1e-12));
      expect(
        trendTemplate.metrics['trendTemplateBaseHigh20'],
        closeTo(oracle.trendTemplateBaseHigh20(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateBaseLow20'],
        closeTo(oracle.trendTemplateBaseLow20(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateBaseRange20Pct'],
        closeTo(oracle.trendTemplateBaseRange20Pct(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateBaseRange50Pct'],
        closeTo(oracle.trendTemplateBaseRange50Pct(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateBaseContractionPct'],
        closeTo(oracle.trendTemplateBaseContractionPct(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateBasePositionPct'],
        closeTo(oracle.trendTemplateBasePositionPct(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateVolumeDryUpPct'],
        closeTo(oracle.trendTemplateVolumeDryUpPct(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateBreakoutMarginPct'],
        closeTo(oracle.trendTemplateBreakoutMarginPct(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateVolumeAccumulationScore'],
        closeTo(oracle.trendTemplateVolumeAccumulationScore(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateBaseReadinessScore'],
        closeTo(oracle.trendTemplateBaseReadinessScore(), 1e-12),
      );
      expect(
        trendTemplate.metrics['trendTemplateWithin25PercentHigh'],
        trendTemplate.metrics['trendTemplateCondition7'],
      );
      expect(
        smartMoney.metrics['previousDailyHigh'],
        closeTo(previousLevelSweepOracle.daily.high, 1e-12),
      );
      expect(
        smartMoney.metrics['previousDailyLow'],
        closeTo(previousLevelSweepOracle.daily.low, 1e-12),
      );
      expect(
        smartMoney.metrics['previousWeeklyHigh'],
        closeTo(previousLevelSweepOracle.weekly.high, 1e-12),
      );
      expect(
        smartMoney.metrics['previousWeeklyLow'],
        closeTo(previousLevelSweepOracle.weekly.low, 1e-12),
      );
      expect(
        smartMoney.metrics['previousMonthlyHigh'],
        closeTo(previousLevelSweepOracle.monthly.high, 1e-12),
      );
      expect(
        smartMoney.metrics['previousMonthlyLow'],
        closeTo(previousLevelSweepOracle.monthly.low, 1e-12),
      );
      expect(
        smartMoney.metrics['smcPreviousLevelSweepState'],
        previousLevelSweepOracle.state,
      );
      expect(
        smartMoney.metrics['smcPreviousLevelSweepScore'],
        closeTo(previousLevelSweepOracle.score, 1e-12),
      );
      expect(
        smartMoney.metrics['smcPreviousLevelSweepRisk'],
        closeTo(previousLevelSweepOracle.risk, 1e-12),
      );
      expect(
        smartMoney.metrics['smcPreviousLevelNearestDistancePct'],
        closeTo(previousLevelSweepOracle.nearestDistancePct, 1e-12),
      );
      expect(
        smartMoney.metrics['previousDailyHighSweep'],
        previousLevelSweepOracle.dailyHighSweep,
      );
      expect(
        smartMoney.metrics['previousDailyLowSweep'],
        previousLevelSweepOracle.dailyLowSweep,
      );
      expect(
        smartMoney.metrics['previousWeeklyHighSweep'],
        previousLevelSweepOracle.weeklyHighSweep,
      );
      expect(
        smartMoney.metrics['previousWeeklyLowSweep'],
        previousLevelSweepOracle.weeklyLowSweep,
      );
      expect(
        smartMoney.metrics['previousMonthlyHighSweep'],
        previousLevelSweepOracle.monthlyHighSweep,
      );
      expect(
        smartMoney.metrics['previousMonthlyLowSweep'],
        previousLevelSweepOracle.monthlyLowSweep,
      );
      expect(
        smcOrderBlockZone.metrics['orderBlockDistancePct'],
        closeTo(
          _signedRangeDistancePct(
            close: smcOrderBlockZone.metrics['close']!,
            low: smcOrderBlockZone.metrics['orderBlockLow']!,
            high: smcOrderBlockZone.metrics['orderBlockHigh']!,
          ),
          1e-12,
        ),
      );
      expect(
        smcOrderBlockZone.metrics['orderBlockMitigationState'],
        _expectedOrderBlockMitigationState(
          close: smcOrderBlockZone.metrics['close']!,
          low: smcOrderBlockZone.metrics['orderBlockLow']!,
          high: smcOrderBlockZone.metrics['orderBlockHigh']!,
          invalidated: smcOrderBlockZone.metrics['orderBlockInvalidated'] == 1,
          positionPercent:
              smcOrderBlockZone.metrics['orderBlockPositionPercent']!,
        ),
      );
      expect(
        smcFvgOpen.metrics['fairValueGapDistancePct'],
        closeTo(
          _signedRangeDistancePct(
            close: smcFvgOpen.metrics['close']!,
            low: smcFvgOpen.metrics['fairValueGapLow']!,
            high: smcFvgOpen.metrics['fairValueGapHigh']!,
          ),
          1e-12,
        ),
      );
      expect(
        smcFvgOpen.metrics['fairValueGapMitigationState'],
        _expectedFairValueGapMitigationState(
          close: smcFvgOpen.metrics['close']!,
          low: smcFvgOpen.metrics['fairValueGapLow']!,
          high: smcFvgOpen.metrics['fairValueGapHigh']!,
          fillPercent: smcFvgOpen.metrics['fairValueGapFillPercent']!,
        ),
      );
      expect(smcFvgRetest.metrics['fairValueGapMitigationState'], 2);
      expect(smcFvgMostlyFilled.metrics['fairValueGapMitigationState'], -1);
      expect(
        smartMoney.metrics['smcConfidenceScore'],
        closeTo(
          _sumMetrics(smartMoney.metrics, const [
            'smcConfidenceConfluenceComponent',
            'smcConfidenceRiskComponent',
            'smcConfidenceLiquidityComponent',
          ]),
          1e-12,
        ),
      );
      expect(
        smartMoney.metrics['smcExecutionRiskScore'],
        closeTo(
          _sumMetrics(smartMoney.metrics, const [
            'smcExecutionStructureRisk',
            'smcExecutionEventRisk',
            'smcExecutionInvalidationRisk',
            'smcExecutionOrderBlockExtensionRisk',
            'smcExecutionZoneRisk',
            'smcExecutionFairValueGapRisk',
            'smcExecutionLiquidityProximityRisk',
            'smcExecutionPreviousLevelSweepRisk',
          ]),
          1e-12,
        ),
      );
      expect(
        overlays.metrics['donchianMidpoint'],
        closeTo(oracle.donchianMidpoint(), 1e-12),
      );
      expect(
        overlays.metrics['tetherLine'],
        closeTo(oracle.tetherLine(), 1e-12),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAnchorIndex'],
        anchoredVwapOracle.anchorIndex,
      );
      expect(
        anchoredVwap.metrics['anchoredVwap'],
        closeTo(anchoredVwapOracle.vwap, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapDistancePct'],
        closeTo(anchoredVwapOracle.distancePct, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapBandDeviation'],
        closeTo(anchoredVwapOracle.bandDeviation, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapDeviation'],
        closeTo(anchoredVwapOracle.deviation, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapTotalVolume'],
        closeTo(anchoredVwapOracle.totalVolume, 1e-6),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapClose'],
        closeTo(anchoredVwapOracle.close, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAnchorLow'],
        closeTo(anchoredVwapOracle.anchorLow, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAnchorHigh'],
        closeTo(anchoredVwapOracle.anchorHigh, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAnchorClose'],
        closeTo(anchoredVwapOracle.anchorClose, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapUpperBand2'],
        closeTo(anchoredVwapOracle.upperBand2, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapLowerBand2'],
        closeTo(anchoredVwapOracle.lowerBand2, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapUpperBand3'],
        closeTo(anchoredVwapOracle.upperBand3, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapLowerBand3'],
        closeTo(anchoredVwapOracle.lowerBand3, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapBandTier'],
        anchoredVwapOracle.bandTier,
      );
      expect(
        anchoredVwap.metrics['anchoredVwapNextBandMultiple'],
        anchoredVwapOracle.nextBandMultiple,
      );
      expect(
        anchoredVwap.metrics['anchoredVwapNextBandValue'],
        closeTo(anchoredVwapOracle.nextBandValue, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapNextBandDistance'],
        closeTo(anchoredVwapOracle.nextBandDistance, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapNextBandDistancePct'],
        closeTo(anchoredVwapOracle.nextBandDistancePct, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapBalanceQualityScore'],
        closeTo(oracle.anchoredVwapBalanceQuality(), 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapExtensionRiskScore'],
        closeTo(oracle.anchoredVwapExtensionRisk(), 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAutoPeriodAnchorIndex'],
        autoAnchoredVwapOracle.anchorIndex,
      );
      expect(anchoredVwap.metrics['anchoredVwapAutoPeriod'], 1);
      expect(
        anchoredVwap.metrics['anchoredVwapAutoPeriodVwap'],
        closeTo(autoAnchoredVwapOracle.vwap, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAutoPeriodDistancePct'],
        closeTo(autoAnchoredVwapOracle.distancePct, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAutoPeriodBandDeviation'],
        closeTo(autoAnchoredVwapOracle.bandDeviation, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAutoPeriodDeviation'],
        closeTo(autoAnchoredVwapOracle.deviation, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAutoPeriodUpperBand1'],
        closeTo(autoAnchoredVwapOracle.upperBand1, 1e-10),
      );
      expect(
        anchoredVwap.metrics['anchoredVwapAutoPeriodLowerBand1'],
        closeTo(autoAnchoredVwapOracle.lowerBand1, 1e-10),
      );
      expect(adxDmi.metrics['adxWilder'], closeTo(adxDmiOracle.adx, 1e-10));
      expect(
        adxDmi.metrics['plusDiWilder'],
        closeTo(adxDmiOracle.plusDi, 1e-10),
      );
      expect(
        adxDmi.metrics['minusDiWilder'],
        closeTo(adxDmiOracle.minusDi, 1e-10),
      );
      expect(
        adxDmi.metrics['adxSmoothedTrueRange'],
        closeTo(adxDmiOracle.smoothedTrueRange, 1e-10),
      );
      expect(
        adxDmi.metrics['adxSmoothedPlusDm'],
        closeTo(adxDmiOracle.smoothedPlusDm, 1e-10),
      );
      expect(
        adxDmi.metrics['adxSmoothedMinusDm'],
        closeTo(adxDmiOracle.smoothedMinusDm, 1e-10),
      );
      expect(
        adxDmi.metrics['adxPreviousWilder'],
        closeTo(oracle.adxPreviousWilder(), 1e-10),
      );
      expect(adxDmi.metrics['adxSlope'], closeTo(oracle.adxSlope(), 1e-10));
      expect(adxDmi.metrics['adxRisingState'], oracle.adxRisingState());
      expect(adxDmi.metrics['adxDiCrossState'], oracle.adxDiCrossState());
      expect(
        adxDmi.metrics['adxDominancePersistenceBars'],
        oracle.adxDominancePersistenceBars(),
      );
      expect(
        adxDmi.metrics['adxTrendQualityScore'],
        closeTo(oracle.adxTrendQualityScore(), 1e-10),
      );
      expect(
        adxDmi.metrics['adxTrendFailureRiskScore'],
        closeTo(oracle.adxTrendFailureRiskScore(), 1e-10),
      );
      expect(
        obv.metrics['obvCumulativeFlow'],
        closeTo(obvOracle.cumulativeFlow, 1e-10),
      );
      expect(obv.metrics['obvFlowSlope'], closeTo(obvOracle.flowSlope, 1e-10));
      expect(
        obv.metrics['obvPriceSlope'],
        closeTo(obvOracle.priceSlope, 1e-10),
      );
      expect(obv.metrics['obvPriceConfirmation'], obvOracle.confirmation);
      expect(
        obv.metrics['obvConfirmationQualityScore'],
        closeTo(oracle.obvConfirmationQuality(), 1e-10),
      );
      expect(
        obv.metrics['obvDivergenceRiskScore'],
        closeTo(oracle.obvDivergenceRisk(), 1e-10),
      );
      expect(obv.metrics['obvHigh20'], closeTo(obvOracle.high20, 1e-10));
      expect(obv.metrics['obvLow20'], closeTo(obvOracle.low20, 1e-10));
      expect(
        obv.metrics['obvPreviousHigh20'],
        closeTo(obvOracle.previousHigh20, 1e-10),
      );
      expect(
        obv.metrics['obvPreviousLow20'],
        closeTo(obvOracle.previousLow20, 1e-10),
      );
      expect(
        obv.metrics['obvPosition20Pct'],
        closeTo(obvOracle.position20Pct, 1e-10),
      );
      expect(
        obv.metrics['obvPriceHigh20'],
        closeTo(obvOracle.priceHigh20, 1e-10),
      );
      expect(
        obv.metrics['obvPriceLow20'],
        closeTo(obvOracle.priceLow20, 1e-10),
      );
      expect(
        obv.metrics['obvPricePreviousHigh20'],
        closeTo(obvOracle.pricePreviousHigh20, 1e-10),
      );
      expect(
        obv.metrics['obvPricePreviousLow20'],
        closeTo(obvOracle.pricePreviousLow20, 1e-10),
      );
      expect(obv.metrics['obvNewHigh20'], obvOracle.newHigh20);
      expect(obv.metrics['obvNewLow20'], obvOracle.newLow20);
      expect(obv.metrics['obvPriceNewHigh20'], obvOracle.priceNewHigh20);
      expect(obv.metrics['obvPriceNewLow20'], obvOracle.priceNewLow20);
      expect(
        obv.metrics['obvBreakoutConfirmationState'],
        obvOracle.breakoutConfirmationState,
      );
      expect(obv.metrics['obvDivergenceState'], obvOracle.divergenceState);
      expect(
        volumeProfile.metrics['volumeProfilePoc'],
        closeTo(volumeProfileOracle.poc, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaHigh'],
        closeTo(volumeProfileOracle.valueAreaHigh, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaLow'],
        closeTo(volumeProfileOracle.valueAreaLow, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileHvn'],
        closeTo(volumeProfileOracle.hvn, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileLvn'],
        closeTo(volumeProfileOracle.lvn, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileApproximationQuality'],
        closeTo(volumeProfileOracle.quality, 1e-10),
      );
      expect(volumeProfile.metrics['volumeProfileRangeAllocation'], 1);
      expect(
        volumeProfile.metrics['volumeProfileValueAreaVolumePct'],
        closeTo(volumeProfileOracle.valueAreaVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileApproximationRiskScore'],
        closeTo(oracle.volumeProfileApproximationRisk(), 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileClose'],
        closeTo(volumeProfileOracle.close, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfilePocDistance'],
        closeTo(volumeProfileOracle.pocDistance, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfilePocDistancePct'],
        closeTo(volumeProfileOracle.pocDistancePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaWidth'],
        closeTo(volumeProfileOracle.valueAreaWidth, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaWidthPct'],
        closeTo(volumeProfileOracle.valueAreaWidthPct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaPositionPct'],
        closeTo(volumeProfileOracle.valueAreaPositionPct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileVahDistancePct'],
        closeTo(volumeProfileOracle.vahDistancePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValDistancePct'],
        closeTo(volumeProfileOracle.valDistancePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfilePocVolumePct'],
        closeTo(volumeProfileOracle.pocVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileHvnVolumePct'],
        closeTo(volumeProfileOracle.hvnVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileLvnVolumePct'],
        closeTo(volumeProfileOracle.lvnVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileNodeContrast'],
        closeTo(volumeProfileOracle.nodeContrast, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileUpVolume'],
        closeTo(volumeProfileOracle.upVolume, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileDownVolume'],
        closeTo(volumeProfileOracle.downVolume, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileDeltaVolume'],
        closeTo(volumeProfileOracle.deltaVolume, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileUpVolumePct'],
        closeTo(volumeProfileOracle.upVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileDownVolumePct'],
        closeTo(volumeProfileOracle.downVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileDeltaVolumePct'],
        closeTo(volumeProfileOracle.deltaVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileDominanceState'],
        volumeProfileOracle.dominanceState,
      );
      expect(
        volumeProfile.metrics['volumeProfilePocUpVolumePct'],
        closeTo(volumeProfileOracle.pocUpVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfilePocDownVolumePct'],
        closeTo(volumeProfileOracle.pocDownVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfilePocDeltaVolumePct'],
        closeTo(volumeProfileOracle.pocDeltaVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaUpVolume'],
        closeTo(volumeProfileOracle.valueAreaUpVolume, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaDownVolume'],
        closeTo(volumeProfileOracle.valueAreaDownVolume, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaDeltaVolume'],
        closeTo(volumeProfileOracle.valueAreaDeltaVolume, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaUpVolumePct'],
        closeTo(volumeProfileOracle.valueAreaUpVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaDownVolumePct'],
        closeTo(volumeProfileOracle.valueAreaDownVolumePct, 1e-10),
      );
      expect(
        volumeProfile.metrics['volumeProfileValueAreaDeltaVolumePct'],
        closeTo(volumeProfileOracle.valueAreaDeltaVolumePct, 1e-10),
      );
      expect(
        superTrend.metrics['atr'],
        closeTo(oracle.wilderAtr(period: 10), 1e-10),
      );
      expect(
        superTrend.metrics['superTrendLine'],
        closeTo(oracle.superTrendLine(period: 10, multiplier: 3), 1e-10),
      );
    });

    test('every available indicator exposes quality and risk scores', () {
      final statuses = calculateIndicatorStatuses(
        bars: _qualityBars(),
        benchmarkBars: _benchmarkBars(),
      );
      const scoreKeysByFamily = {
        IndicatorFamily.relativeStrength: (
          quality: 'rsQualityScore',
          risk: 'rsRelativeWeaknessRiskScore',
        ),
        IndicatorFamily.mansfieldRelativeStrength: (
          quality: 'mansfieldLeadershipScore',
          risk: 'mansfieldLeadershipRiskScore',
        ),
        IndicatorFamily.trendTemplate: (
          quality: 'trendTemplateStage2QualityScore',
          risk: 'trendTemplateStage2FailureRiskScore',
        ),
        IndicatorFamily.squeezeMomentum: (
          quality: 'squeezeSetupQualityScore',
          risk: 'squeezeFailureRiskScore',
        ),
        IndicatorFamily.macd: (
          quality: 'macdMomentumQualityScore',
          risk: 'macdFalseSignalRiskScore',
        ),
        IndicatorFamily.rsiStochRsi: (
          quality: 'rsiMomentumQualityScore',
          risk: 'rsiReversalRiskScore',
        ),
        IndicatorFamily.bollingerBands: (
          quality: 'bollingerVolatilityQualityScore',
          risk: 'bollingerMeanReversionRiskScore',
        ),
        IndicatorFamily.ichimokuCloud: (
          quality: 'ichimokuTrendQualityScore',
          risk: 'ichimokuCloudFailureRiskScore',
        ),
        IndicatorFamily.smartMoneyConcept: (
          quality: 'smcConfidenceScore',
          risk: 'smcExecutionRiskScore',
        ),
        IndicatorFamily.overlays: (
          quality: 'overlayQualityScore',
          risk: 'overlayRangeReversalRiskScore',
        ),
        IndicatorFamily.anchoredVwap: (
          quality: 'anchoredVwapBalanceQualityScore',
          risk: 'anchoredVwapExtensionRiskScore',
        ),
        IndicatorFamily.adxDmi: (
          quality: 'adxTrendQualityScore',
          risk: 'adxTrendFailureRiskScore',
        ),
        IndicatorFamily.onBalanceVolume: (
          quality: 'obvConfirmationQualityScore',
          risk: 'obvDivergenceRiskScore',
        ),
        IndicatorFamily.volumeProfile: (
          quality: 'volumeProfileApproximationQuality',
          risk: 'volumeProfileApproximationRiskScore',
        ),
        IndicatorFamily.superTrend: (
          quality: 'superTrendQualityScore',
          risk: 'superTrendFlipRiskScore',
        ),
        IndicatorFamily.trendlineBreaks: (
          quality: 'trendlineBreakoutQualityScore',
          risk: 'trendlineFalseBreakRiskScore',
        ),
        IndicatorFamily.waveTrend: (
          quality: 'waveTrendMomentumQualityScore',
          risk: 'waveTrendReversalRiskScore',
        ),
        IndicatorFamily.moneyFlowIndex: (
          quality: 'mfiMomentumQualityScore',
          risk: 'mfiReversalRiskScore',
        ),
        IndicatorFamily.keltnerChannels: (
          quality: 'keltnerBreakoutQualityScore',
          risk: 'keltnerMeanReversionRiskScore',
        ),
        IndicatorFamily.parabolicSar: (
          quality: 'parabolicSarTrendQualityScore',
          risk: 'parabolicSarFlipRiskScore',
        ),
        IndicatorFamily.hullMovingAverage: (
          quality: 'hullTrendQualityScore',
          risk: 'hullReversalRiskScore',
        ),
        IndicatorFamily.intrabarStrength: (
          quality: 'intrabarStrengthQualityScore',
          risk: 'intrabarStrengthReversalRiskScore',
        ),
        IndicatorFamily.barPositionReversal9: (
          quality: 'barPositionReversalQualityScore',
          risk: 'barPositionReversalRiskScore',
        ),
        IndicatorFamily.barPositionDelta1: (
          quality: 'barPositionDeltaQualityScore',
          risk: 'barPositionDeltaRiskScore',
        ),
        IndicatorFamily.high52wRatio: (
          quality: 'high52wRatioQualityScore',
          risk: 'high52wRatioDrawdownRiskScore',
        ),
        IndicatorFamily.carhartMomentum: (
          quality: 'carhartMomentumQualityScore',
          risk: 'carhartMomentumRiskScore',
        ),
        IndicatorFamily.returnSkew60: (
          quality: 'returnSkewCalmQualityScore',
          risk: 'returnSkewStressRiskScore',
        ),
        IndicatorFamily.rollingBeta252: (
          quality: 'rollingBetaRiskAppetiteQualityScore',
          risk: 'rollingBetaLeverageRiskScore',
        ),
      };

      expect(scoreKeysByFamily.keys, IndicatorFamily.values.toSet());
      for (final status in statuses) {
        expect(
          status.availability,
          IndicatorAvailability.available,
          reason: status.family.name,
        );
        final keys = scoreKeysByFamily[status.family]!;
        for (final key in [keys.quality, keys.risk]) {
          final score = status.metrics[key];
          expect(score, isNotNull, reason: '${status.family.name} $key');
          expect(score!.isFinite, isTrue, reason: '${status.family.name} $key');
          expect(
            score,
            inInclusiveRange(0, 100),
            reason: '${status.family.name} $key',
          );
        }
      }
    });

    test('every available indicator compact card exposes score context', () {
      final statuses = calculateIndicatorStatuses(
        bars: _qualityBars(),
        benchmarkBars: _benchmarkBars(),
      );

      for (final status in statuses) {
        final decision = status.compactDecision;
        final scoreMentions = [
          decision.primaryMetric.value,
          decision.confirmationMetric.value,
          decision.blockerRiskMetric.value,
        ].where((value) => value.contains('점')).length;

        expect(
          scoreMentions,
          greaterThanOrEqualTo(1),
          reason: status.family.name,
        );
      }
    });

    test(
      'windowed indicators stay unavailable until their required data exists',
      () {
        final statuses = calculateIndicatorStatuses(
          bars: _qualityBars().take(19).toList(),
          benchmarkBars: _benchmarkBars().take(19).toList(),
        );

        expect(
          statuses._byFamily(IndicatorFamily.relativeStrength).availability,
          IndicatorAvailability.unavailable,
        );
        expect(
          statuses
              ._byFamily(IndicatorFamily.mansfieldRelativeStrength)
              .availability,
          IndicatorAvailability.unavailable,
        );
        expect(
          statuses._byFamily(IndicatorFamily.squeezeMomentum).availability,
          IndicatorAvailability.unavailable,
        );
        expect(
          statuses._byFamily(IndicatorFamily.trendTemplate).availability,
          IndicatorAvailability.unavailable,
        );
        expect(
          statuses._byFamily(IndicatorFamily.overlays).availability,
          IndicatorAvailability.unavailable,
        );
      },
    );
  });
}

extension on List<IndicatorStatus> {
  IndicatorStatus _byFamily(IndicatorFamily family) {
    return singleWhere((status) => status.family == family);
  }
}

double _sumMetrics(Map<String, double> metrics, List<String> keys) {
  return keys.fold<double>(0, (sum, key) => sum + (metrics[key] ?? 0));
}

final class _Oracle {
  const _Oracle(this.bars, this.benchmark);

  final List<MarketChartBar> bars;
  final List<MarketChartBar> benchmark;

  double relativeStrength() {
    return bars.last.close / benchmark.last.close;
  }

  double relativeStrengthLine() {
    return _relativeStrengthLines().last;
  }

  double relativeStrengthAverageDistance() {
    final lines = _relativeStrengthLines();
    final window = lines.sublist(lines.length - 20);
    final average =
        window.reduce((left, right) => left + right) / window.length;
    return lines.last - average;
  }

  double relativeStrengthAverageDistancePct() {
    final lines = _relativeStrengthLines();
    final window = lines.sublist(lines.length - 20);
    final average =
        window.reduce((left, right) => left + right) / window.length;
    return (relativeStrengthAverageDistance() / average) * 100;
  }

  double relativeStrengthLineHigh() {
    final lines = _relativeStrengthLines();
    final window = lines.sublist(lines.length - 252);
    return window.reduce((left, right) => left > right ? left : right);
  }

  double relativeStrengthLineLow() {
    final lines = _relativeStrengthLines();
    final window = lines.sublist(lines.length - 252);
    return window.reduce((left, right) => left < right ? left : right);
  }

  double relativeStrengthLinePosition() {
    final low = relativeStrengthLineLow();
    final high = relativeStrengthLineHigh();
    return ((relativeStrengthLine() - low) / (high - low)) * 100;
  }

  double relativeStrengthDrawdownFromHigh() {
    return ((relativeStrengthLine() / relativeStrengthLineHigh()) - 1) * 100;
  }

  double relativeStrengthQualityScore() {
    final compositeScore = _relativeStrengthCompositeScore();
    const consistencyScore = 100.0;
    final averageDistancePct = relativeStrengthAverageDistancePct();
    final averageScore = ((averageDistancePct + 5) / 15 * 100).clamp(
      0.0,
      100.0,
    );
    final lines = _relativeStrengthLines();
    final slope = lines.last - lines[lines.length - 2];
    final slopeScore = ((slope + 2) / 4 * 100).clamp(0.0, 100.0);
    final positionScore = relativeStrengthLinePosition().clamp(0.0, 100.0);
    return (compositeScore * 0.35) +
        (consistencyScore * 0.20) +
        (averageScore * 0.15) +
        (slopeScore * 0.15) +
        (positionScore * 0.15);
  }

  double relativeStrengthWeaknessRiskScore() {
    final composite = _relativeStrengthComposite();
    const consistency = 100.0;
    final averageDistancePct = relativeStrengthAverageDistancePct();
    final lines = _relativeStrengthLines();
    final slope = lines.last - lines[lines.length - 2];
    final linePosition = relativeStrengthLinePosition();
    final drawdown = relativeStrengthDrawdownFromHigh();
    final newHigh = relativeStrengthLine() >= relativeStrengthLineHigh()
        ? 1.0
        : 0.0;
    return _relativeStrengthWeaknessRiskScore(
      composite: composite,
      consistency: consistency,
      averageDistancePct: averageDistancePct,
      slope: slope,
      linePosition: linePosition,
      drawdownFromHighPct: drawdown,
      newHigh: newHigh,
    );
  }

  double _relativeStrengthCompositeScore() {
    final composite = _relativeStrengthComposite();
    if (composite >= 1.25) return 100;
    if (composite >= 1.10) return 80;
    if (composite >= 1.00) return 60;
    if (composite >= 0.95) return 45;
    if (composite >= 0.85) return 30;
    if (composite >= 0.75) return 15;
    return 0;
  }

  double _relativeStrengthComposite() {
    final rs63 = _relativePerformanceWindow(63);
    final rs126 = _relativePerformanceWindow(126);
    final rs252 = _relativePerformanceWindow(252);
    final rs21 = _relativePerformanceWindow(21);
    return (rs63 * 0.4) + (rs126 * 0.2) + (rs252 * 0.2) + (rs21 * 0.2);
  }

  double _relativePerformanceWindow(int window) {
    final lines = _relativeStrengthLines();
    final points = lines.sublist(lines.length - window - 1);
    return points.last / points.first;
  }

  List<double> _relativeStrengthLines() {
    final benchmarkByTime = {for (final bar in benchmark) bar.time: bar.close};
    final ratios = <double>[];
    for (final bar in bars) {
      final benchmarkClose = benchmarkByTime[bar.time];
      if (benchmarkClose == null || benchmarkClose == 0) continue;
      ratios.add(bar.close / benchmarkClose);
    }
    final firstRatio = ratios.first;
    return [
      for (final ratio in ratios)
        firstRatio == 0 ? 0.0 : (ratio / firstRatio) * 100,
    ];
  }

  double mansfieldRelativeStrength() {
    final point = _mansfieldPoints().last;
    return point.value;
  }

  double mansfieldLeadershipRiskScore() {
    final points = _mansfieldPoints();
    final latest = points.last;
    final value = latest.value;
    final previous = points.length < 2 ? null : points[points.length - 2];
    final slope = previous == null ? null : value - previous.value;
    final rsLineSlope = previous == null ? null : latest.line - previous.line;
    final rsAverageSlope = previous == null
        ? null
        : latest.average - previous.average;
    var aboveZeroWeeks = 0.0;
    for (var index = points.length - 1; index >= 0; index -= 1) {
      if (points[index].value <= 0) break;
      aboveZeroWeeks += 1;
    }
    double? change(int weeks) {
      if (points.length <= weeks) return null;
      return value - points[points.length - weeks - 1].value;
    }

    final change13 = change(13);
    final change26 = change(26);
    final lookback = points.length <= 52
        ? points
        : points.sublist(points.length - 52);
    final high = lookback
        .map((point) => point.value)
        .reduce((left, right) => left > right ? left : right);
    final low = lookback
        .map((point) => point.value)
        .reduce((left, right) => left < right ? left : right);
    final width = high - low;
    final position = width == 0 ? 50.0 : ((value - low) / width) * 100;
    final zeroCross = previous == null
        ? 0.0
        : previous.value <= 0 && value > 0
        ? 1.0
        : previous.value >= 0 && value < 0
        ? -1.0
        : 0.0;
    return _mansfieldLeadershipRiskScore(
      value: value,
      slope: slope,
      rsLineSlope: rsLineSlope,
      rsAverageSlope: rsAverageSlope,
      aboveZeroWeeks: aboveZeroWeeks,
      change13: change13,
      change26: change26,
      position: position,
      zeroCross: zeroCross,
    );
  }

  List<({double line, double average, double value})> _mansfieldPoints() {
    final targetWeeks = _weeklyCloses(bars);
    final benchmarkWeeks = {
      for (final week in _weeklyCloses(benchmark)) week.weekKey: week.close,
    };
    final ratios = <double>[];
    for (final target in targetWeeks) {
      final benchmarkClose = benchmarkWeeks[target.weekKey];
      if (benchmarkClose == null || benchmarkClose == 0) continue;
      ratios.add(target.close / benchmarkClose);
    }
    final firstRatio = ratios.first;
    final lines = [
      for (final ratio in ratios)
        firstRatio == 0 ? 0.0 : (ratio / firstRatio) * 100,
    ];
    return [
      for (var index = 51; index < lines.length; index += 1)
        (
          line: lines[index],
          average:
              lines
                  .sublist(index - 51, index + 1)
                  .reduce((left, right) => left + right) /
              52,
          value:
              lines
                      .sublist(index - 51, index + 1)
                      .reduce((left, right) => left + right) ==
                  0
              ? 0.0
              : ((lines[index] /
                            (lines
                                    .sublist(index - 51, index + 1)
                                    .reduce((left, right) => left + right) /
                                52)) -
                        1) *
                    100,
        ),
    ];
  }

  double sma(int period) {
    final window = bars.sublist(bars.length - period);
    return window
            .map((bar) => bar.close)
            .reduce((left, right) => left + right) /
        window.length;
  }

  double high52w() {
    return bars
        .sublist(bars.length - 252)
        .map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
  }

  double low52w() {
    return bars
        .sublist(bars.length - 252)
        .map((bar) => bar.low)
        .reduce((left, right) => left < right ? left : right);
  }

  double trendTemplateBaseHigh20() {
    return _high(window: 20);
  }

  double trendTemplateBaseLow20() {
    return _low(window: 20);
  }

  double trendTemplateBaseRange20Pct() {
    return _rangePct(
      high: trendTemplateBaseHigh20(),
      low: trendTemplateBaseLow20(),
    );
  }

  double trendTemplateBaseRange50Pct() {
    return _rangePct(high: _high(window: 50), low: _low(window: 50));
  }

  double trendTemplateBaseContractionPct() {
    return (1 -
            (trendTemplateBaseRange20Pct() / trendTemplateBaseRange50Pct())) *
        100;
  }

  double trendTemplateBasePositionPct() {
    final high = trendTemplateBaseHigh20();
    final low = trendTemplateBaseLow20();
    final width = high - low;
    if (width == 0) return 50;
    return (((bars.last.close - low) / width) * 100).clamp(0.0, 100.0);
  }

  double trendTemplateVolumeDryUpPct() {
    return ((_averageVolume(window: 5) / _averageVolume(window: 50)) - 1) * 100;
  }

  double trendTemplateBreakoutMarginPct() {
    final breakoutHigh = bars
        .sublist(bars.length - 11, bars.length - 1)
        .map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
    return ((bars.last.close / breakoutHigh) - 1) * 100;
  }

  double trendTemplateVolumeAccumulationScore() {
    var upVolume = 0.0;
    var downVolume = 0.0;
    for (var index = bars.length - 20; index < bars.length; index += 1) {
      final current = bars[index];
      final previousClose = bars[index - 1].close;
      if (current.close > previousClose) {
        upVolume += current.volume;
      } else if (current.close < previousClose) {
        downVolume += current.volume;
      }
    }
    final upDownVolumeRatio = downVolume == 0
        ? upVolume > 0
              ? 3.0
              : null
        : upVolume / downVolume;
    final latestVolumeRatio = bars.last.volume / _averageVolume(window: 20);
    final breakout10d = trendTemplateBreakoutMarginPct() > 0 ? 1.0 : 0.0;
    return _trendTemplateVolumeAccumulationScore(
      latestVolumeRatio: latestVolumeRatio,
      upDownVolumeRatio: upDownVolumeRatio,
      dryUpPct: trendTemplateVolumeDryUpPct(),
      breakoutMarginPct: trendTemplateBreakoutMarginPct(),
      breakout10d: breakout10d,
      latestClose: bars.last.close,
      previousClose: bars[bars.length - 2].close,
    );
  }

  double trendTemplateBaseReadinessScore() {
    final high52Position =
        ((bars.last.close - low52w()) / (high52w() - low52w())) * 100;
    final high52DrawdownPct = ((bars.last.close / high52w()) - 1) * 100;
    final closeToSma50Pct = ((bars.last.close / sma(50)) - 1) * 100;
    final breakout10d = trendTemplateBreakoutMarginPct() > 0 ? 1.0 : 0.0;
    return _trendTemplateBaseReadinessScore(
      high52Position: high52Position,
      high52DrawdownPct: high52DrawdownPct,
      closeToSma50Pct: closeToSma50Pct,
      baseRangePct: trendTemplateBaseRange20Pct(),
      contractionPct: trendTemplateBaseContractionPct(),
      dryUpPct: trendTemplateVolumeDryUpPct(),
      breakoutMarginPct: trendTemplateBreakoutMarginPct(),
      breakout10d: breakout10d,
    );
  }

  ({
    ({double high, double low}) daily,
    ({double high, double low}) weekly,
    ({double high, double low}) monthly,
    double state,
    double score,
    double risk,
    double nearestDistancePct,
    double dailyHighSweep,
    double dailyLowSweep,
    double weeklyHighSweep,
    double weeklyLowSweep,
    double monthlyHighSweep,
    double monthlyLowSweep,
  })
  smartMoneyPreviousLevelSweep() {
    final daily = _previousDailyHighLow();
    final weekly = _previousGroupedHighLow(_monthWeekKey);
    final monthly = _previousGroupedHighLow(
      (bar) => DateTime.utc(bar.time.year, bar.time.month).toIso8601String(),
    );
    final latest = bars.last;
    var highSweep = false;
    var lowSweep = false;
    var score = 0.0;
    var risk = 0.0;
    var nearestDistance = double.infinity;

    void inspect(({double high, double low}) level, double weight) {
      nearestDistance = math.min(
        nearestDistance,
        math.min(
          (latest.close - level.high).abs(),
          (latest.close - level.low).abs(),
        ),
      );
      if (latest.high > level.high) {
        highSweep = true;
        score += latest.close < level.high ? weight + 8.0 : weight;
        risk += latest.close > level.high ? weight * 0.35 : weight * 0.20;
      }
      if (latest.low < level.low) {
        lowSweep = true;
        score += latest.close > level.low ? weight + 8.0 : weight;
        risk += latest.close < level.low ? weight * 0.35 : weight * 0.20;
      }
    }

    inspect(daily, 18.0);
    inspect(weekly, 22.0);
    inspect(monthly, 25.0);
    final state = highSweep && lowSweep
        ? 2.0
        : highSweep
        ? 1.0
        : lowSweep
        ? -1.0
        : 0.0;
    return (
      daily: daily,
      weekly: weekly,
      monthly: monthly,
      state: state,
      score: score.clamp(0.0, 80.0),
      risk: risk.clamp(0.0, 35.0),
      nearestDistancePct: nearestDistance / latest.close * 100,
      dailyHighSweep: latest.high > daily.high ? 1.0 : 0.0,
      dailyLowSweep: latest.low < daily.low ? 1.0 : 0.0,
      weeklyHighSweep: latest.high > weekly.high ? 1.0 : 0.0,
      weeklyLowSweep: latest.low < weekly.low ? 1.0 : 0.0,
      monthlyHighSweep: latest.high > monthly.high ? 1.0 : 0.0,
      monthlyLowSweep: latest.low < monthly.low ? 1.0 : 0.0,
    );
  }

  ({double high, double low}) _previousDailyHighLow() {
    final previous = bars[bars.length - 2];
    return (high: previous.high, low: previous.low);
  }

  ({double high, double low}) _previousGroupedHighLow(
    String Function(MarketChartBar bar) keyFor,
  ) {
    final currentKey = keyFor(bars.last);
    String? previousKey;
    for (var index = bars.length - 2; index >= 0; index -= 1) {
      final key = keyFor(bars[index]);
      if (key != currentKey) {
        previousKey = key;
        break;
      }
    }
    if (previousKey == null) return _previousDailyHighLow();
    final previousBars = bars.where((bar) => keyFor(bar) == previousKey);
    return (
      high: previousBars
          .map((bar) => bar.high)
          .reduce((left, right) => left > right ? left : right),
      low: previousBars
          .map((bar) => bar.low)
          .reduce((left, right) => left < right ? left : right),
    );
  }

  String _monthWeekKey(MarketChartBar bar) {
    final utc = DateTime.utc(bar.time.year, bar.time.month, bar.time.day);
    final monday = utc.subtract(Duration(days: utc.weekday - DateTime.monday));
    return monday.toIso8601String();
  }

  double donchianMidpoint() {
    final recent = bars.sublist(bars.length - 20);
    final highest = recent
        .map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
    final lowest = recent
        .map((bar) => bar.low)
        .reduce((left, right) => left < right ? left : right);
    return (highest + lowest) / 2;
  }

  double tetherLine() {
    final recent = bars.sublist(bars.length - 50);
    final highest = recent
        .map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
    final lowest = recent
        .map((bar) => bar.low)
        .reduce((left, right) => left < right ? left : right);
    return (highest + lowest) / 2;
  }

  ({
    int anchorIndex,
    double vwap,
    double distancePct,
    double bandDeviation,
    double deviation,
    double totalVolume,
    double close,
    double anchorLow,
    double anchorHigh,
    double anchorClose,
    double upperBand2,
    double lowerBand2,
    double upperBand3,
    double lowerBand3,
    double bandTier,
    double nextBandMultiple,
    double nextBandValue,
    double nextBandDistance,
    double nextBandDistancePct,
  })
  anchoredVwap() {
    final lookback = bars.length < 60 ? bars.length : 60;
    final start = bars.length - lookback;
    var anchorIndex = start;
    for (var index = start + 1; index < bars.length; index += 1) {
      if (bars[index].low < bars[anchorIndex].low) anchorIndex = index;
    }
    final anchoredBars = bars.sublist(anchorIndex);
    final totalVolume = anchoredBars.fold<double>(
      0,
      (sum, bar) => sum + bar.volume,
    );
    final vwap =
        anchoredBars.fold<double>(
          0,
          (sum, bar) => sum + _typicalPrice(bar) * bar.volume,
        ) /
        totalVolume;
    final variance =
        anchoredBars.fold<double>(0, (sum, bar) {
          final delta = _typicalPrice(bar) - vwap;
          return sum + bar.volume * delta * delta;
        }) /
        totalVolume;
    final deviation = variance <= 0 ? 0.0 : math.sqrt(variance);
    final distance = bars.last.close - vwap;
    final bandDeviation = deviation == 0 ? 0.0 : distance / deviation;
    final absBandDeviation = bandDeviation.abs();
    final bandTier = absBandDeviation >= 3
        ? 3.0
        : absBandDeviation >= 2
        ? 2.0
        : absBandDeviation >= 1
        ? 1.0
        : 0.0;
    final nextBandMultiple = absBandDeviation < 1
        ? 1.0
        : absBandDeviation < 2
        ? 2.0
        : 3.0;
    final direction = distance >= 0 ? 1.0 : -1.0;
    final nextBandValue = vwap + direction * deviation * nextBandMultiple;
    final nextBandDistance = bars.last.close - nextBandValue;
    return (
      anchorIndex: anchorIndex,
      vwap: vwap,
      distancePct: vwap == 0 ? 0.0 : (distance / vwap) * 100,
      bandDeviation: bandDeviation,
      deviation: deviation,
      totalVolume: totalVolume,
      close: bars.last.close,
      anchorLow: bars[anchorIndex].low,
      anchorHigh: bars[anchorIndex].high,
      anchorClose: bars[anchorIndex].close,
      upperBand2: vwap + deviation * 2,
      lowerBand2: vwap - deviation * 2,
      upperBand3: vwap + deviation * 3,
      lowerBand3: vwap - deviation * 3,
      bandTier: bandTier,
      nextBandMultiple: nextBandMultiple,
      nextBandValue: nextBandValue,
      nextBandDistance: nextBandDistance,
      nextBandDistancePct: bars.last.close == 0
          ? 0.0
          : nextBandDistance / bars.last.close * 100,
    );
  }

  double anchoredVwapBalanceQuality() {
    final absoluteDeviation = anchoredVwap().bandDeviation.abs();
    return (100 - (absoluteDeviation / 2 * 100)).clamp(0.0, 100.0);
  }

  double anchoredVwapExtensionRisk() {
    final absoluteDeviation = anchoredVwap().bandDeviation.abs();
    return ((absoluteDeviation - 1) / 2 * 100).clamp(0.0, 100.0);
  }

  ({
    int anchorIndex,
    double vwap,
    double distancePct,
    double bandDeviation,
    double deviation,
    double upperBand1,
    double lowerBand1,
  })
  autoAnchoredVwap() {
    final latest = bars.last.time.toUtc();
    var anchorIndex = bars.length - 1;
    while (anchorIndex > 0) {
      final previous = bars[anchorIndex - 1].time.toUtc();
      if (previous.year != latest.year || previous.month != latest.month) {
        break;
      }
      anchorIndex -= 1;
    }
    final anchoredBars = bars.sublist(anchorIndex);
    final totalVolume = anchoredBars.fold<double>(
      0,
      (sum, bar) => sum + bar.volume,
    );
    final vwap =
        anchoredBars.fold<double>(
          0,
          (sum, bar) => sum + _typicalPrice(bar) * bar.volume,
        ) /
        totalVolume;
    final variance =
        anchoredBars.fold<double>(0, (sum, bar) {
          final delta = _typicalPrice(bar) - vwap;
          return sum + bar.volume * delta * delta;
        }) /
        totalVolume;
    final deviation = variance <= 0 ? 0.0 : math.sqrt(variance);
    final distance = bars.last.close - vwap;
    return (
      anchorIndex: anchorIndex,
      vwap: vwap,
      distancePct: vwap == 0 ? 0.0 : (distance / vwap) * 100,
      bandDeviation: deviation == 0 ? 0.0 : distance / deviation,
      deviation: deviation,
      upperBand1: vwap + deviation,
      lowerBand1: vwap - deviation,
    );
  }

  ({
    double adx,
    double plusDi,
    double minusDi,
    double smoothedTrueRange,
    double smoothedPlusDm,
    double smoothedMinusDm,
  })
  wilderAdxDmi({required int period}) {
    final trueRanges = <double>[];
    final plusDm = <double>[];
    final minusDm = <double>[];
    for (var index = 1; index < bars.length; index += 1) {
      final current = bars[index];
      final previous = bars[index - 1];
      final upMove = current.high - previous.high;
      final downMove = previous.low - current.low;
      trueRanges.add(
        _max(
          current.high - current.low,
          _max(
            (current.high - previous.close).abs(),
            (current.low - previous.close).abs(),
          ),
        ),
      );
      plusDm.add(upMove > downMove && upMove > 0 ? upMove : 0);
      minusDm.add(downMove > upMove && downMove > 0 ? downMove : 0);
    }

    var smoothedTr = trueRanges
        .take(period)
        .fold<double>(0, (sum, value) => sum + value);
    var smoothedPlus = plusDm
        .take(period)
        .fold<double>(0, (sum, value) => sum + value);
    var smoothedMinus = minusDm
        .take(period)
        .fold<double>(0, (sum, value) => sum + value);
    final dxValues = <double>[];

    void addDx() {
      final plusDi = smoothedTr == 0 ? 0.0 : 100 * smoothedPlus / smoothedTr;
      final minusDi = smoothedTr == 0 ? 0.0 : 100 * smoothedMinus / smoothedTr;
      final directionalSum = plusDi + minusDi;
      dxValues.add(
        directionalSum == 0
            ? 0.0
            : 100 * (plusDi - minusDi).abs() / directionalSum,
      );
    }

    addDx();
    for (var index = period; index < trueRanges.length; index += 1) {
      smoothedTr = smoothedTr - smoothedTr / period + trueRanges[index];
      smoothedPlus = smoothedPlus - smoothedPlus / period + plusDm[index];
      smoothedMinus = smoothedMinus - smoothedMinus / period + minusDm[index];
      addDx();
    }

    var adx =
        dxValues.take(period).fold<double>(0, (sum, value) => sum + value) /
        period;
    for (final dx in dxValues.skip(period)) {
      adx = ((adx * (period - 1)) + dx) / period;
    }
    return (
      adx: adx,
      plusDi: smoothedTr == 0 ? 0.0 : 100 * smoothedPlus / smoothedTr,
      minusDi: smoothedTr == 0 ? 0.0 : 100 * smoothedMinus / smoothedTr,
      smoothedTrueRange: smoothedTr,
      smoothedPlusDm: smoothedPlus,
      smoothedMinusDm: smoothedMinus,
    );
  }

  double adxTrendQualityScore() {
    final snapshot = wilderAdxDmi(period: 14);
    final dominance = snapshot.plusDi > snapshot.minusDi
        ? 1.0
        : snapshot.minusDi > snapshot.plusDi
        ? -1.0
        : 0.0;
    final strengthScore = (snapshot.adx / 50 * 100).clamp(0.0, 100.0);
    final directionScore = dominance > 0
        ? 100.0
        : dominance == 0
        ? 45.0
        : 15.0;
    return (strengthScore * 0.70) + (directionScore * 0.30);
  }

  double adxPreviousWilder() {
    return _Oracle(
      bars.sublist(0, bars.length - 1),
      benchmark,
    ).wilderAdxDmi(period: 14).adx;
  }

  double adxSlope() => wilderAdxDmi(period: 14).adx - adxPreviousWilder();

  double adxRisingState() {
    final slope = adxSlope();
    if (slope > 1e-9) return 1;
    if (slope < -1e-9) return -1;
    return 0;
  }

  double adxDiCrossState() {
    final currentDominance = _adxDominance(wilderAdxDmi(period: 14));
    final previousDominance = _adxDominance(
      _Oracle(
        bars.sublist(0, bars.length - 1),
        benchmark,
      ).wilderAdxDmi(period: 14),
    );
    if (previousDominance < 0 && currentDominance > 0) return 1;
    if (previousDominance > 0 && currentDominance < 0) return -1;
    return 0;
  }

  double adxDominancePersistenceBars() {
    final currentDominance = _adxDominance(wilderAdxDmi(period: 14));
    if (currentDominance == 0) return 0;
    var count = 0;
    for (var end = bars.length; end >= 28; end -= 1) {
      final snapshot = _Oracle(
        bars.sublist(0, end),
        benchmark,
      ).wilderAdxDmi(period: 14);
      if (_adxDominance(snapshot) != currentDominance) break;
      count += 1;
    }
    return count.toDouble();
  }

  double adxTrendFailureRiskScore() {
    final snapshot = wilderAdxDmi(period: 14);
    final dominance = snapshot.plusDi > snapshot.minusDi
        ? 1.0
        : snapshot.minusDi > snapshot.plusDi
        ? -1.0
        : 0.0;
    final spread = snapshot.plusDi - snapshot.minusDi;
    final weakTrendRisk = (1 - (snapshot.adx / 25).clamp(0.0, 1.0)) * 40;
    final bearishDominanceRisk = dominance < 0
        ? 35.0
        : dominance == 0
        ? 15.0
        : 0.0;
    final spreadRisk = spread < 0
        ? ((spread.abs() / 20).clamp(0.0, 1.0) * 25)
        : (1 - (spread / 20).clamp(0.0, 1.0)) * 10;
    return (weakTrendRisk + bearishDominanceRisk + spreadRisk).clamp(
      0.0,
      100.0,
    );
  }

  double _adxDominance(
    ({
      double adx,
      double plusDi,
      double minusDi,
      double smoothedTrueRange,
      double smoothedPlusDm,
      double smoothedMinusDm,
    })
    snapshot,
  ) {
    if (snapshot.plusDi > snapshot.minusDi) return 1;
    if (snapshot.minusDi > snapshot.plusDi) return -1;
    return 0;
  }

  ({
    double cumulativeFlow,
    double flowSlope,
    double priceSlope,
    double confirmation,
    double high20,
    double low20,
    double previousHigh20,
    double previousLow20,
    double position20Pct,
    double priceHigh20,
    double priceLow20,
    double pricePreviousHigh20,
    double pricePreviousLow20,
    double newHigh20,
    double newLow20,
    double priceNewHigh20,
    double priceNewLow20,
    double breakoutConfirmationState,
    double divergenceState,
  })
  onBalanceVolume() {
    final values = <double>[0];
    for (var index = 1; index < bars.length; index += 1) {
      final current = bars[index];
      final previous = bars[index - 1];
      final next = current.close > previous.close
          ? values.last + current.volume
          : current.close < previous.close
          ? values.last - current.volume
          : values.last;
      values.add(next);
    }
    final window = values.length < 10 ? values.length : 10;
    final flowSlope = _linearSlope(values.sublist(values.length - window));
    final priceSlope = _linearSlope(
      bars.sublist(bars.length - window).map((bar) => bar.close).toList(),
    );
    final confirmation = priceSlope == 0 || flowSlope == 0
        ? 0.0
        : priceSlope.sign == flowSlope.sign
        ? 1.0
        : -1.0;
    final structureWindow = values.length < 20 ? values.length : 20;
    final obvWindow = values.sublist(values.length - structureWindow);
    final priceWindow = bars
        .sublist(bars.length - structureWindow)
        .map((bar) => bar.close)
        .toList();
    final previousObvWindow = obvWindow.take(obvWindow.length - 1).toList();
    final previousPriceWindow = priceWindow
        .take(priceWindow.length - 1)
        .toList();
    final high20 = obvWindow.reduce(math.max);
    final low20 = obvWindow.reduce(math.min);
    final previousHigh20 = previousObvWindow.reduce(math.max);
    final previousLow20 = previousObvWindow.reduce(math.min);
    final priceHigh20 = priceWindow.reduce(math.max);
    final priceLow20 = priceWindow.reduce(math.min);
    final pricePreviousHigh20 = previousPriceWindow.reduce(math.max);
    final pricePreviousLow20 = previousPriceWindow.reduce(math.min);
    final width = high20 - low20;
    final position20Pct = width == 0
        ? 50.0
        : ((values.last - low20) / width) * 100;
    final newHigh20 = values.last >= previousHigh20 ? 1.0 : 0.0;
    final newLow20 = values.last <= previousLow20 ? 1.0 : 0.0;
    final priceNewHigh20 = bars.last.close >= pricePreviousHigh20 ? 1.0 : 0.0;
    final priceNewLow20 = bars.last.close <= pricePreviousLow20 ? 1.0 : 0.0;
    final breakoutConfirmationState = priceNewHigh20 == 1.0 && newHigh20 == 1.0
        ? 2.0
        : priceNewLow20 == 1.0 && newLow20 == 1.0
        ? -2.0
        : priceNewHigh20 == 1.0 || priceNewLow20 == 1.0
        ? 0.0
        : confirmation;
    final divergenceState = priceNewHigh20 == 1.0 && newHigh20 == 0.0
        ? -1.0
        : priceNewLow20 == 1.0 && newLow20 == 0.0
        ? 1.0
        : 0.0;
    return (
      cumulativeFlow: values.last,
      flowSlope: flowSlope,
      priceSlope: priceSlope,
      confirmation: confirmation,
      high20: high20,
      low20: low20,
      previousHigh20: previousHigh20,
      previousLow20: previousLow20,
      position20Pct: position20Pct,
      priceHigh20: priceHigh20,
      priceLow20: priceLow20,
      pricePreviousHigh20: pricePreviousHigh20,
      pricePreviousLow20: pricePreviousLow20,
      newHigh20: newHigh20,
      newLow20: newLow20,
      priceNewHigh20: priceNewHigh20,
      priceNewLow20: priceNewLow20,
      breakoutConfirmationState: breakoutConfirmationState,
      divergenceState: divergenceState,
    );
  }

  double obvConfirmationQuality() {
    final snapshot = onBalanceVolume();
    final flowSignal = snapshot.flowSlope > 0
        ? 1.0
        : snapshot.flowSlope < 0
        ? -1.0
        : 0.0;
    if (flowSignal > 0 && snapshot.confirmation > 0) return 90;
    if (snapshot.confirmation > 0) return 70;
    if (snapshot.confirmation == 0) return 45;
    return 20;
  }

  double obvDivergenceRisk() {
    final snapshot = onBalanceVolume();
    final flowSignal = snapshot.flowSlope > 0
        ? 1.0
        : snapshot.flowSlope < 0
        ? -1.0
        : 0.0;
    if (snapshot.confirmation < 0 && flowSignal < 0) return 75;
    if (snapshot.confirmation < 0) return 60;
    if (flowSignal < 0) return 45;
    return 15;
  }

  ({
    double poc,
    double valueAreaHigh,
    double valueAreaLow,
    double hvn,
    double lvn,
    double quality,
    double valueAreaVolumePct,
    double close,
    double pocDistance,
    double pocDistancePct,
    double valueAreaWidth,
    double valueAreaWidthPct,
    double valueAreaPositionPct,
    double vahDistancePct,
    double valDistancePct,
    double pocVolumePct,
    double hvnVolumePct,
    double lvnVolumePct,
    double nodeContrast,
    double upVolume,
    double downVolume,
    double deltaVolume,
    double upVolumePct,
    double downVolumePct,
    double deltaVolumePct,
    double dominanceState,
    double pocUpVolumePct,
    double pocDownVolumePct,
    double pocDeltaVolumePct,
    double valueAreaUpVolume,
    double valueAreaDownVolume,
    double valueAreaDeltaVolume,
    double valueAreaUpVolumePct,
    double valueAreaDownVolumePct,
    double valueAreaDeltaVolumePct,
  })
  volumeProfile() {
    final profileBars = bars.length < 60
        ? bars
        : bars.sublist(bars.length - 60);
    final totalVolume = profileBars.fold<double>(
      0,
      (sum, bar) => sum + bar.volume,
    );
    final low = profileBars
        .map((bar) => bar.low)
        .reduce((left, right) => left < right ? left : right);
    final high = profileBars
        .map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
    final binCount = profileBars.length >= 50
        ? 24
        : profileBars.length >= 35
        ? 18
        : 12;
    final binSize = (high - low) / binCount;
    final bins = List<double>.filled(binCount, 0);
    final upBins = List<double>.filled(binCount, 0);
    final downBins = List<double>.filled(binCount, 0);
    for (final bar in profileBars) {
      _addRangeVolume(
        bins: bins,
        upBins: upBins,
        downBins: downBins,
        low: low,
        binSize: binSize,
        bar: bar,
      );
    }

    var pocIndex = 0;
    for (var index = 1; index < bins.length; index += 1) {
      if (bins[index] > bins[pocIndex]) pocIndex = index;
    }

    var selectedVolume = bins[pocIndex];
    final selected = <int>{pocIndex};
    var lowerIndex = pocIndex;
    var upperIndex = pocIndex;
    while (selectedVolume / totalVolume < 0.70 &&
        (lowerIndex > 0 || upperIndex < bins.length - 1)) {
      final lowerCandidate = lowerIndex > 0 ? bins[lowerIndex - 1] : -1.0;
      final upperCandidate = upperIndex < bins.length - 1
          ? bins[upperIndex + 1]
          : -1.0;
      if (upperCandidate > lowerCandidate) {
        upperIndex += 1;
        selected.add(upperIndex);
        selectedVolume += bins[upperIndex];
      } else {
        lowerIndex -= 1;
        selected.add(lowerIndex);
        selectedVolume += bins[lowerIndex];
      }
    }

    final sortedIndexes = [
      for (var index = 0; index < bins.length; index += 1) index,
    ]..sort((left, right) => bins[right].compareTo(bins[left]));
    final lvnIndex = sortedIndexes.reversed.firstWhere(
      (index) => bins[index] > 0,
      orElse: () => sortedIndexes.last,
    );
    final valueAreaLowIndex = selected.reduce(
      (left, right) => left < right ? left : right,
    );
    final valueAreaHighIndex = selected.reduce(
      (left, right) => left > right ? left : right,
    );
    final positiveBins = bins.where((volume) => volume > 0).length;
    final barScore = (profileBars.length / 60 * 55).clamp(0.0, 55.0);
    final binScore = (positiveBins / binCount * 35).clamp(0.0, 35.0);
    final close = bars.last.close;
    final poc = _binMidpoint(low: low, binSize: binSize, index: pocIndex);
    final valueAreaLow = low + valueAreaLowIndex * binSize;
    final valueAreaHigh = low + (valueAreaHighIndex + 1) * binSize;
    final valueAreaWidth = valueAreaHigh - valueAreaLow;
    final pocDistance = close - poc;
    final pocVolumePct = bins[pocIndex] / totalVolume * 100;
    final hvnVolumePct = bins[sortedIndexes.first] / totalVolume * 100;
    final lvnVolumePct = bins[lvnIndex] / totalVolume * 100;
    final upVolume = upBins.fold<double>(0, (sum, volume) => sum + volume);
    final downVolume = downBins.fold<double>(0, (sum, volume) => sum + volume);
    final deltaVolume = upVolume - downVolume;
    final upVolumePct = upVolume / totalVolume * 100;
    final downVolumePct = downVolume / totalVolume * 100;
    final deltaVolumePct = deltaVolume / totalVolume * 100;
    final pocUpVolumePct = bins[pocIndex] == 0
        ? 0.0
        : upBins[pocIndex] / bins[pocIndex] * 100;
    final pocDownVolumePct = bins[pocIndex] == 0
        ? 0.0
        : downBins[pocIndex] / bins[pocIndex] * 100;
    final valueAreaUpVolume = selected.fold<double>(
      0,
      (sum, index) => sum + upBins[index],
    );
    final valueAreaDownVolume = selected.fold<double>(
      0,
      (sum, index) => sum + downBins[index],
    );
    final valueAreaUpVolumePct = selectedVolume == 0
        ? 0.0
        : valueAreaUpVolume / selectedVolume * 100;
    final valueAreaDownVolumePct = selectedVolume == 0
        ? 0.0
        : valueAreaDownVolume / selectedVolume * 100;
    return (
      poc: poc,
      valueAreaHigh: valueAreaHigh,
      valueAreaLow: valueAreaLow,
      hvn: _binMidpoint(low: low, binSize: binSize, index: sortedIndexes.first),
      lvn: _binMidpoint(low: low, binSize: binSize, index: lvnIndex),
      quality: (barScore + binScore - 10).clamp(0.0, 90.0),
      valueAreaVolumePct: selectedVolume / totalVolume * 100,
      close: close,
      pocDistance: pocDistance,
      pocDistancePct: poc == 0 ? 0.0 : pocDistance / poc * 100,
      valueAreaWidth: valueAreaWidth,
      valueAreaWidthPct: close == 0 ? 0.0 : valueAreaWidth / close * 100,
      valueAreaPositionPct: valueAreaWidth == 0
          ? 0.0
          : (close - valueAreaLow) / valueAreaWidth * 100,
      vahDistancePct: close == 0 ? 0.0 : (valueAreaHigh - close) / close * 100,
      valDistancePct: close == 0 ? 0.0 : (close - valueAreaLow) / close * 100,
      pocVolumePct: pocVolumePct,
      hvnVolumePct: hvnVolumePct,
      lvnVolumePct: lvnVolumePct,
      nodeContrast: lvnVolumePct == 0 ? 0.0 : hvnVolumePct / lvnVolumePct,
      upVolume: upVolume,
      downVolume: downVolume,
      deltaVolume: deltaVolume,
      upVolumePct: upVolumePct,
      downVolumePct: downVolumePct,
      deltaVolumePct: deltaVolumePct,
      dominanceState: deltaVolumePct > 5
          ? 1.0
          : deltaVolumePct < -5
          ? -1.0
          : 0.0,
      pocUpVolumePct: pocUpVolumePct,
      pocDownVolumePct: pocDownVolumePct,
      pocDeltaVolumePct: pocUpVolumePct - pocDownVolumePct,
      valueAreaUpVolume: valueAreaUpVolume,
      valueAreaDownVolume: valueAreaDownVolume,
      valueAreaDeltaVolume: valueAreaUpVolume - valueAreaDownVolume,
      valueAreaUpVolumePct: valueAreaUpVolumePct,
      valueAreaDownVolumePct: valueAreaDownVolumePct,
      valueAreaDeltaVolumePct: valueAreaUpVolumePct - valueAreaDownVolumePct,
    );
  }

  double volumeProfileApproximationRisk() {
    final profile = volumeProfile();
    final profileBars = bars.length < 60
        ? bars
        : bars.sublist(bars.length - 60);
    final binCount = profileBars.length >= 50
        ? 24
        : profileBars.length >= 35
        ? 18
        : 12;
    final low = profileBars
        .map((bar) => bar.low)
        .reduce((left, right) => left < right ? left : right);
    final high = profileBars
        .map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
    final binSize = (high - low) / binCount;
    final bins = List<double>.filled(binCount, 0);
    for (final bar in profileBars) {
      _addRangeVolume(bins: bins, low: low, binSize: binSize, bar: bar);
    }
    final positiveBins = bins.where((volume) => volume > 0).length;
    final qualityRisk = 100 - profile.quality.clamp(0.0, 100.0);
    final sparsityRisk = (1 - (positiveBins / binCount).clamp(0.0, 1.0)) * 35.0;
    return ((qualityRisk * 0.75) + (sparsityRisk * 0.25)).clamp(0.0, 100.0);
  }

  double wilderAtr({required int period}) {
    final trueRanges = _trueRanges();
    var atr =
        trueRanges.take(period).reduce((left, right) => left + right) / period;
    for (final range in trueRanges.skip(period)) {
      atr = ((atr * (period - 1)) + range) / period;
    }
    return atr;
  }

  double superTrendLine({required int period, required double multiplier}) {
    final trueRanges = _trueRanges();
    var atr =
        trueRanges.take(period).reduce((left, right) => left + right) / period;
    var bar = bars[period - 1];
    var middle = (bar.high + bar.low) / 2;
    var finalUpper = middle + multiplier * atr;
    var finalLower = middle - multiplier * atr;
    var line = finalUpper;
    var uptrend = false;

    for (var index = period; index < bars.length; index += 1) {
      atr = ((atr * (period - 1)) + trueRanges[index]) / period;
      bar = bars[index];
      middle = (bar.high + bar.low) / 2;
      final basicUpper = middle + multiplier * atr;
      final basicLower = middle - multiplier * atr;
      final previous = bars[index - 1];
      final previousUpper = finalUpper;
      final previousLine = line;
      finalUpper = basicUpper < finalUpper || previous.close > finalUpper
          ? basicUpper
          : finalUpper;
      finalLower = basicLower > finalLower || previous.close < finalLower
          ? basicLower
          : finalLower;

      if (previousLine == previousUpper) {
        uptrend = bar.close > finalUpper;
      } else {
        uptrend = !(bar.close < finalLower);
      }
      line = uptrend ? finalLower : finalUpper;
    }
    return line;
  }

  List<double> _trueRanges() {
    return [
      for (var index = 0; index < bars.length; index += 1)
        index == 0
            ? bars[index].high - bars[index].low
            : _max(
                bars[index].high - bars[index].low,
                _max(
                  (bars[index].high - bars[index - 1].close).abs(),
                  (bars[index].low - bars[index - 1].close).abs(),
                ),
              ),
    ];
  }

  double _max(double left, double right) => left > right ? left : right;

  double _high({required int window}) {
    return bars
        .sublist(bars.length - window)
        .map((bar) => bar.high)
        .reduce((left, right) => left > right ? left : right);
  }

  double _low({required int window}) {
    return bars
        .sublist(bars.length - window)
        .map((bar) => bar.low)
        .reduce((left, right) => left < right ? left : right);
  }

  double _rangePct({required double high, required double low}) {
    return ((high / low) - 1) * 100;
  }

  double _averageVolume({required int window}) {
    final values = bars.sublist(bars.length - window).map((bar) => bar.volume);
    return values.reduce((left, right) => left + right) / window;
  }

  double _typicalPrice(MarketChartBar bar) {
    return (bar.high + bar.low + bar.close) / 3;
  }

  double _linearSlope(List<double> values) {
    if (values.length < 2) return 0;
    final xAverage = (values.length - 1) / 2;
    final yAverage =
        values.reduce((left, right) => left + right) / values.length;
    var numerator = 0.0;
    var denominator = 0.0;
    for (var index = 0; index < values.length; index += 1) {
      final xDelta = index - xAverage;
      numerator += xDelta * (values[index] - yAverage);
      denominator += xDelta * xDelta;
    }
    return denominator == 0 ? 0 : numerator / denominator;
  }

  void _addRangeVolume({
    required List<double> bins,
    List<double>? upBins,
    List<double>? downBins,
    required double low,
    required double binSize,
    required MarketChartBar bar,
  }) {
    void addDirectionalVolume(int index, double volume) {
      bins[index] += volume;
      if (bar.close >= bar.open) {
        upBins?[index] += volume;
      } else {
        downBins?[index] += volume;
      }
    }

    final barRange = bar.high - bar.low;
    if (barRange <= 0) {
      final rawIndex = ((_typicalPrice(bar) - low) / binSize).floor();
      addDirectionalVolume(
        rawIndex.clamp(0, bins.length - 1),
        bar.volume.toDouble(),
      );
      return;
    }

    var allocated = 0.0;
    final firstIndex = ((bar.low - low) / binSize).floor().clamp(
      0,
      bins.length - 1,
    );
    final lastIndex = ((bar.high - low) / binSize).floor().clamp(
      0,
      bins.length - 1,
    );
    for (var index = firstIndex; index <= lastIndex; index += 1) {
      final binLow = low + index * binSize;
      final binHigh = binLow + binSize;
      final overlapLow = math.max(bar.low, binLow);
      final overlapHigh = math.min(bar.high, binHigh);
      final overlap = overlapHigh - overlapLow;
      if (overlap <= 0) continue;
      final volumeShare = bar.volume * (overlap / barRange);
      addDirectionalVolume(index, volumeShare);
      allocated += volumeShare;
    }

    final remainder = bar.volume - allocated;
    if (remainder.abs() > 1e-9) {
      final rawIndex = ((_typicalPrice(bar) - low) / binSize).floor();
      addDirectionalVolume(rawIndex.clamp(0, bins.length - 1), remainder);
    }
  }

  double _binMidpoint({
    required double low,
    required double binSize,
    required int index,
  }) {
    return low + (index + 0.5) * binSize;
  }
}

double _trendTemplateBaseReadinessScore({
  required double high52Position,
  required double high52DrawdownPct,
  required double closeToSma50Pct,
  required double baseRangePct,
  required double contractionPct,
  required double dryUpPct,
  required double breakoutMarginPct,
  required double breakout10d,
}) {
  final highPositionScore = ((high52Position - 75) / 20 * 100).clamp(
    0.0,
    100.0,
  );
  final drawdownScore = ((15 - (-high52DrawdownPct)) / 15 * 100).clamp(
    0.0,
    100.0,
  );
  final sma50SupportScore = closeToSma50Pct < 0
      ? 0.0
      : closeToSma50Pct <= 8
      ? 100.0
      : ((15 - closeToSma50Pct) / 7 * 100).clamp(0.0, 100.0);
  final tightRangeScore = ((18 - baseRangePct) / 12 * 100).clamp(0.0, 100.0);
  final contractionScore = (contractionPct / 45 * 100).clamp(0.0, 100.0);
  final dryUpScore = dryUpPct <= -20
      ? 100.0
      : dryUpPct <= -10
      ? 75.0
      : dryUpPct <= 0
      ? 45.0
      : 15.0;
  final breakoutProximityScore = breakout10d == 1.0
      ? 100.0
      : (((breakoutMarginPct + 5.0) / 5.0) * 100).clamp(0.0, 100.0);
  return (highPositionScore * 0.16) +
      (drawdownScore * 0.12) +
      (sma50SupportScore * 0.14) +
      (tightRangeScore * 0.16) +
      (contractionScore * 0.16) +
      (dryUpScore * 0.12) +
      (breakoutProximityScore * 0.14);
}

double _trendTemplateVolumeAccumulationScore({
  required double latestVolumeRatio,
  required double? upDownVolumeRatio,
  required double dryUpPct,
  required double breakoutMarginPct,
  required double breakout10d,
  required double latestClose,
  required double previousClose,
}) {
  final upDownScore = upDownVolumeRatio == null
      ? 0.0
      : (((upDownVolumeRatio - 0.75) / 1.25) * 100).clamp(0.0, 100.0);
  final expansionScore = (((latestVolumeRatio - 0.9) / 0.9) * 100).clamp(
    0.0,
    100.0,
  );
  final dryUpScore = dryUpPct <= -20
      ? 100.0
      : dryUpPct <= -10
      ? 75.0
      : dryUpPct <= 0
      ? 45.0
      : 15.0;
  final volumeSetupScore = breakout10d == 1.0
      ? expansionScore
      : (dryUpScore * 0.65) + (expansionScore * 0.35);
  final breakoutScore = breakout10d == 1.0
      ? 100.0
      : (((breakoutMarginPct + 5.0) / 5.0) * 100).clamp(0.0, 100.0);
  final priceDirectionScore = latestClose >= previousClose ? 100.0 : 20.0;
  return (upDownScore * 0.35) +
      (volumeSetupScore * 0.30) +
      (breakoutScore * 0.25) +
      (priceDirectionScore * 0.10);
}

List<({String weekKey, double close})> _weeklyCloses(
  List<MarketChartBar> bars,
) {
  final sorted = [...bars]
    ..sort((left, right) => left.time.compareTo(right.time));
  final weeks = <String, MarketChartBar>{};
  for (final bar in sorted) {
    weeks[_weekKey(bar.time)] = bar;
  }
  return [
    for (final entry in weeks.entries)
      (weekKey: entry.key, close: entry.value.close),
  ];
}

double _mansfieldLeadershipRiskScore({
  required double value,
  required double? slope,
  required double? rsLineSlope,
  required double? rsAverageSlope,
  required double aboveZeroWeeks,
  required double? change13,
  required double? change26,
  required double position,
  required double zeroCross,
}) {
  final zeroLineRisk = value < 0
      ? 30.0
      : (1.0 - (value.clamp(0.0, 10.0) / 10.0)) * 20.0;
  final slopeRisk = slope == null
      ? 10.0
      : slope < 0
      ? (slope.abs() / 4.0).clamp(0.0, 1.0) * 20.0
      : (1.0 - (slope.clamp(0.0, 4.0) / 4.0)) * 8.0;
  final rsLineRisk = rsLineSlope == null
      ? 8.0
      : rsLineSlope < 0
      ? (rsLineSlope.abs() / 4.0).clamp(0.0, 1.0) * 15.0
      : (1.0 - (rsLineSlope.clamp(0.0, 4.0) / 4.0)) * 5.0;
  final averageRisk = rsAverageSlope == null
      ? 5.0
      : rsAverageSlope < 0
      ? 8.0
      : 0.0;
  final streakRisk = (1.0 - (aboveZeroWeeks.clamp(0.0, 13.0) / 13.0)) * 15.0;
  final changes = [change13, change26].nonNulls.toList();
  final changeAverage = changes.isEmpty
      ? null
      : changes.reduce((left, right) => left + right) / changes.length;
  final changeRisk = changeAverage == null
      ? 8.0
      : changeAverage < 0
      ? (changeAverage.abs() / 10.0).clamp(0.0, 1.0) * 12.0
      : (1.0 - (changeAverage.clamp(0.0, 10.0) / 10.0)) * 12.0;
  final positionRisk = (1.0 - (position.clamp(0.0, 100.0) / 100.0)) * 12.0;
  final crossRisk = zeroCross < 0
      ? 12.0
      : zeroCross > 0
      ? 0.0
      : 4.0;
  return (zeroLineRisk +
          slopeRisk +
          rsLineRisk +
          averageRisk +
          streakRisk +
          changeRisk +
          positionRisk +
          crossRisk)
      .clamp(0.0, 100.0);
}

double _relativeStrengthWeaknessRiskScore({
  required double? composite,
  required double consistency,
  required double? averageDistancePct,
  required double slope,
  required double? linePosition,
  required double? drawdownFromHighPct,
  required double newHigh,
}) {
  final compositeRisk = composite == null
      ? 18.0
      : composite >= 1.10
      ? 0.0
      : composite >= 1.00
      ? 8.0
      : composite >= 0.95
      ? 14.0
      : composite >= 0.85
      ? 22.0
      : 30.0;
  final consistencyRisk =
      ((100.0 - consistency.clamp(0.0, 100.0)) / 100.0) * 18.0;
  final averageRisk = averageDistancePct == null
      ? 8.0
      : averageDistancePct < 0
      ? (averageDistancePct.abs() / 8.0).clamp(0.0, 1.0) * 16.0
      : (1.0 - (averageDistancePct.clamp(0.0, 8.0) / 8.0)) * 6.0;
  final slopeRisk = slope < 0
      ? (slope.abs() / 3.0).clamp(0.0, 1.0) * 14.0
      : (1.0 - (slope.clamp(0.0, 3.0) / 3.0)) * 5.0;
  final positionRisk = linePosition == null
      ? 8.0
      : (1.0 - (linePosition.clamp(0.0, 100.0) / 100.0)) * 14.0;
  final drawdownRisk = drawdownFromHighPct == null
      ? 6.0
      : (drawdownFromHighPct.abs().clamp(0.0, 12.0) / 12.0) * 12.0;
  final newHighRisk = newHigh == 1 ? 0.0 : 4.0;
  return (compositeRisk +
          consistencyRisk +
          averageRisk +
          slopeRisk +
          positionRisk +
          drawdownRisk +
          newHighRisk)
      .clamp(0.0, 100.0);
}

String _weekKey(DateTime date) {
  final utc = DateTime.utc(date.year, date.month, date.day);
  final monday = utc.subtract(Duration(days: utc.weekday - DateTime.monday));
  return '${monday.year}-${monday.month}-${monday.day}';
}

double _signedRangeDistancePct({
  required double close,
  required double low,
  required double high,
}) {
  final distance = close < low
      ? close - low
      : close > high
      ? close - high
      : 0.0;
  return close <= 0 ? 0.0 : distance / close * 100;
}

double _expectedOrderBlockMitigationState({
  required double close,
  required double low,
  required double high,
  required bool invalidated,
  required double positionPercent,
}) {
  if (invalidated) return -2.0;
  if (close >= low && close <= high) return 2.0;
  if (positionPercent < -50 || positionPercent > 150) return -1.0;
  return 1.0;
}

double _expectedFairValueGapMitigationState({
  required double close,
  required double low,
  required double high,
  required double fillPercent,
}) {
  if (fillPercent >= 80) return -1.0;
  if (close >= low && close <= high) return 2.0;
  return 1.0;
}

List<MarketChartBar> _qualityBars() {
  return [
    for (var index = 0; index < 260; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: 48 + index * 1.7 + (index.isEven ? 0.6 : -0.4),
        high: 51 + index * 1.75 + (index % 5) * 0.8,
        low: 45 + index * 1.58 - (index % 3) * 0.5,
        close: 49 + index * 1.72 + (index % 7 - 3) * 0.35,
        volume: 45000000 + index * 850000,
      ),
  ];
}

List<MarketChartBar> _auditBullishBosBars() {
  return _auditBarsFromOhlc(const [
    (open: 10.0, high: 10.5, low: 9.5, close: 10.0),
    (open: 10.2, high: 11.0, low: 9.8, close: 10.7),
    (open: 10.8, high: 12.0, low: 10.5, close: 11.5),
    (open: 11.5, high: 13.0, low: 11.0, close: 12.5),
    (open: 12.6, high: 13.6, low: 12.0, close: 13.2),
    (open: 13.4, high: 14.0, low: 12.7, close: 13.0),
    (open: 13.0, high: 13.4, low: 11.8, close: 12.1),
    (open: 12.1, high: 12.4, low: 10.5, close: 11.0),
    (open: 11.0, high: 11.4, low: 9.2, close: 9.8),
    (open: 9.8, high: 10.2, low: 8.7, close: 9.1),
    (open: 9.1, high: 9.7, low: 8.3, close: 8.7),
    (open: 8.7, high: 10.1, low: 8.6, close: 9.8),
    (open: 11.2, high: 11.6, low: 9.5, close: 11.0),
    (open: 11.0, high: 13.2, low: 10.7, close: 12.5),
    (open: 12.5, high: 13.8, low: 12.2, close: 13.2),
    (open: 13.2, high: 13.9, low: 12.8, close: 13.5),
    (open: 13.5, high: 13.8, low: 12.9, close: 13.0),
    (open: 13.0, high: 13.7, low: 12.7, close: 13.4),
    (open: 13.4, high: 13.9, low: 13.0, close: 13.8),
    (open: 13.8, high: 13.9, low: 12.0, close: 13.3),
    (open: 13.3, high: 15.0, low: 13.1, close: 14.7),
  ]);
}

List<MarketChartBar> _auditBullishFvgBars() {
  return [
    ..._auditBullishBosBars(),
    ..._auditBarsFromOhlc(const [
      (open: 14.7, high: 15.2, low: 14.4, close: 14.9),
      (open: 14.9, high: 15.4, low: 14.6, close: 15.1),
      (open: 15.1, high: 16.2, low: 15.0, close: 15.9),
      (open: 15.9, high: 16.6, low: 15.7, close: 16.3),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _auditBullishFvgRetestBars() {
  return [
    ..._auditBullishFvgBars(),
    ..._auditBarsFromOhlc(const [
      (open: 16.3, high: 16.4, low: 15.5, close: 15.55),
    ], startIndex: 25),
  ];
}

List<MarketChartBar> _auditMostlyFilledBullishFvgBars() {
  return [
    ..._auditBullishFvgBars(),
    ..._auditBarsFromOhlc(const [
      (open: 16.3, high: 16.4, low: 15.42, close: 15.45),
    ], startIndex: 25),
  ];
}

List<MarketChartBar> _auditBarsFromOhlc(
  List<({double open, double high, double low, double close})> values, {
  int startIndex = 0,
}) {
  return [
    for (var offset = 0; offset < values.length; offset += 1)
      MarketChartBar(
        time: _tradingDate(startIndex + offset),
        open: values[offset].open,
        high: values[offset].high,
        low: values[offset].low,
        close: values[offset].close,
        volume: 1000000 + startIndex + offset,
      ),
  ];
}

List<MarketChartBar> _benchmarkBars() {
  return [
    for (var index = 0; index < 260; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: 610 + index * 1.1,
        high: 614 + index * 1.15 + (index % 4) * 0.35,
        low: 606 + index * 1.05 - (index % 3) * 0.25,
        close: 612 + index * 1.12 + (index % 5 - 2) * 0.18,
        volume: 35000000 + index * 420000,
      ),
  ];
}

DateTime _tradingDate(int index) {
  final firstMonday = DateTime.utc(2025, 1, 6);
  return firstMonday.add(Duration(days: (index ~/ 5) * 7 + index % 5));
}
