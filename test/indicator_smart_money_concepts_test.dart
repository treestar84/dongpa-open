import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/indicators/indicator_structure_calculators.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('Smart Money Concepts', () {
    test('requires enough bars to confirm swing structure', () {
      final status = smartMoneyConceptStatus(_barsFromCloses([10, 11, 12]));

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('21개 필요'));
    });

    test('marks a close through confirmed swing high as bullish BOS', () {
      final status = smartMoneyConceptStatus(_bullishBosBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.buy);
      expect(status.reason, contains('Swing BOS 상방'));
      expect(status.metrics['smcEvent'], 1);
      expect(status.metrics['smcDirection'], 1);
      expect(status.metrics['smcSwingHigh'], 14.0);
      expect(status.metrics['smcInternalLength'], 2);
      expect(status.metrics['smcInternalDirection'], 1);
      expect(status.metrics['orderBlockDirection'], 1);
      expect(status.metrics['orderBlockLow'], 12.0);
      expect(status.metrics['orderBlockHigh'], 13.9);
      expect(status.metrics['orderBlockInvalidated'], 0);
      expect(status.metrics['premiumDiscountZone'], 1);
      expect(status.metrics['smcSwingBreakLevel'], 14.0);
      expect(status.metrics['smcSwingBreakDistance'], closeTo(0.7, 0.01));
      expect(status.metrics['orderBlockWidth'], closeTo(1.9, 0.01));
      expect(status.metrics['orderBlockMidpoint'], closeTo(12.95, 0.01));
      expect(status.metrics['orderBlockDistance'], closeTo(0.8, 0.01));
      expect(status.metrics['orderBlockDistancePct'], closeTo(5.442, 0.001));
      expect(status.metrics['orderBlockPositionPercent'], closeTo(142.1, 0.1));
      expect(status.metrics['orderBlockMitigationState'], 1);
      expect(status.metrics['smcStructureAlignment'], 1);
      expect(status.metrics['smcSwingStructureState'], 1);
      expect(status.metrics['smcBosChochState'], 1);
      expect(status.metrics['smcLiquiditySweepState'], 0);
      expect(status.metrics['smcFairValueGapState'], 1);
      expect(status.metrics['smcOrderBlockProxyState'], 1);
      expect(status.metrics['smcInvalidationLevel'], 12.0);
      expect(status.metrics['smcPreviousLevelSweepState'], 1);
      expect(status.metrics['previousDailyHighSweep'], 1);
      expect(status.metrics['previousWeeklyHighSweep'], 1);
      expect(status.metrics['previousMonthlyHighSweep'], 1);
      expect(status.metrics['previousDailyLowSweep'], 0);
      expect(status.metrics['smcPreviousLevelSweepScore'], 65);
      expect(status.metrics['smcPreviousLevelSweepRisk'], closeTo(22.75, 0.01));
      expect(
        status.metrics['smcPreviousLevelNearestDistancePct'],
        closeTo(4.762, 0.001),
      );
      expect(status.metrics['smcConfidenceScore'], closeTo(68.10, 0.01));
      expect(status.compactDecision.primaryMetric.value, '구조 상승 / BOS 상방');
      expect(
        status.compactDecision.confirmationMetric.value,
        'EQ Sweep 없음 / PD/PW/PM 상단 / FVG 상승 / OB 상승',
      );
      expect(
        status.compactDecision.blockerRiskMetric.value,
        contains('신뢰 68.1점'),
      );
      expect(
        status.compactDecision.blockerRiskMetric.value,
        contains('위험 50.5점'),
      );
      expect(
        status.metrics['smcConfidenceScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'smcConfidenceConfluenceComponent',
            'smcConfidenceRiskComponent',
            'smcConfidenceLiquidityComponent',
          ]),
          1e-12,
        ),
      );
      expect(status.metrics['smcConfluenceScore'], greaterThan(40));
      expect(
        status.metrics['smcConfluenceScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'smcConfluenceSwingEventScore',
            'smcConfluenceInternalEventScore',
            'smcConfluenceAlignmentScore',
            'smcConfluenceOrderBlockScore',
            'smcConfluenceFairValueGapScore',
            'smcConfluenceZoneScore',
            'smcConfluenceEqualLiquidityScore',
            'smcConfluencePreviousLevelSweepScore',
          ]),
          1e-12,
        ),
      );
      expect(status.metrics['smcConfluenceSwingEventScore'], 25);
      expect(status.metrics['smcConfluenceOrderBlockScore'], 15);
      expect(status.metrics['smcExecutionRiskScore'], closeTo(50.49, 0.1));
      expect(
        status.metrics['smcExecutionRiskScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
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
      expect(status.metrics['smcLiquiditySweepScore'], 0);
      expect(status.metrics['smcLiquidityDistanceScore'], 0);
      expect(status.metrics['smcLiquidityEventScore'], 0);
      expect(status.metrics['smcNearestLiquiditySide'], isNull);
      expect(status.metrics['equalLiquidityDistancePct'], isNull);
      expect(
        status.metrics['premiumDiscountPosition'],
        greaterThanOrEqualTo(1),
      );
      expect(RegExp('Premium zone').allMatches(status.reason), hasLength(1));
    });

    test('marks a bullish structure failure as bearish CHOCH', () {
      final status = smartMoneyConceptStatus(_bearishChochBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.danger);
      expect(status.reason, contains('Swing CHOCH 하방'));
      expect(status.metrics['smcEvent'], -2);
      expect(status.metrics['smcDirection'], -1);
      expect(status.metrics['smcSwingStructureState'], -1);
      expect(status.metrics['smcBosChochState'], -2);
      expect(status.metrics['smcOrderBlockProxyState'], -1);
      expect(status.metrics['smcInvalidationLevel'], 15.5);
      expect(status.metrics['smcConfidenceScore'], greaterThan(50));
      expect(status.compactDecision.primaryMetric.value, '구조 하락 / CHOCH 하방');
      expect(
        status.compactDecision.confirmationMetric.value,
        contains('OB 하락'),
      );
      expect(status.compactDecision.blockerRiskMetric.value, contains('신뢰'));
      expect(status.compactDecision.blockerRiskMetric.value, contains('위험'));
      expect(status.metrics['orderBlockDirection'], -1);
      expect(status.metrics['orderBlockLow'], 14.2);
      expect(status.metrics['orderBlockHigh'], 15.5);
    });

    test('downgrades a broken bullish order block as invalidated', () {
      final status = smartMoneyConceptStatus(_invalidatedBullishOrderBlock());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.danger);
      expect(status.reason, contains('Bullish OB 무효화'));
      expect(status.metrics['orderBlockDirection'], 1);
      expect(status.metrics['orderBlockInvalidated'], 1);
      expect(status.metrics['orderBlockMitigationState'], -2);
      expect(status.metrics['smcOrderBlockProxyState'], 0);
      expect(status.metrics['smcInvalidationLevel'], 12.0);
      expect(status.metrics['smcExecutionRiskScore'], greaterThanOrEqualTo(50));
    });

    test('detects unfilled bullish FVG as a visible imbalance zone', () {
      final status = smartMoneyConceptStatus(_bullishFvgBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['fairValueGapDirection'], 1);
      expect(status.metrics['smcFairValueGapState'], 1);
      expect(status.metrics['fairValueGapLow'], 15.4);
      expect(status.metrics['fairValueGapHigh'], 15.7);
      expect(status.metrics['fairValueGapWidth'], closeTo(0.3, 0.01));
      expect(status.metrics['fairValueGapMidpoint'], closeTo(15.55, 0.01));
      expect(status.metrics['fairValueGapDistance'], closeTo(0.6, 0.01));
      expect(status.metrics['fairValueGapDistancePct'], closeTo(3.681, 0.001));
      expect(status.metrics['fairValueGapFillPercent'], 0);
      expect(status.metrics['fairValueGapMitigationState'], 1);
      expect(status.reason, contains('Bullish FVG'));
    });

    test('marks an FVG close inside the zone as a mitigation retest', () {
      final status = smartMoneyConceptStatus(_bullishFvgRetestBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['fairValueGapLow'], 15.4);
      expect(status.metrics['fairValueGapHigh'], 15.7);
      expect(status.metrics['fairValueGapDistance'], 0);
      expect(status.metrics['fairValueGapDistancePct'], 0);
      expect(status.metrics['fairValueGapFillPercent'], closeTo(50, 0.01));
      expect(status.metrics['fairValueGapMitigationState'], 2);
    });

    test('marks a mostly filled open FVG as extended before retest', () {
      final status = smartMoneyConceptStatus(_mostlyFilledBullishFvgBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['fairValueGapLow'], 15.4);
      expect(status.metrics['fairValueGapHigh'], 15.7);
      expect(status.metrics['fairValueGapDistance'], 0);
      expect(status.metrics['fairValueGapDistancePct'], 0);
      expect(status.metrics['fairValueGapFillPercent'], closeTo(83.333, 0.001));
      expect(status.metrics['fairValueGapMitigationState'], -1);
    });

    test(
      'marks an order block close inside the zone as a mitigation retest',
      () {
        final status = smartMoneyConceptStatus(_bullishOrderBlockRetestBars());

        expect(status.availability, IndicatorAvailability.available);
        expect(status.metrics['orderBlockLow'], 12.0);
        expect(status.metrics['orderBlockHigh'], 13.9);
        expect(status.metrics['orderBlockDistance'], 0);
        expect(status.metrics['orderBlockDistancePct'], 0);
        expect(status.metrics['orderBlockMitigationState'], 2);
      },
    );

    test('marks an overextended order block as stale risk', () {
      final status = smartMoneyConceptStatus(_overextendedBullishOrderBlock());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['orderBlockLow'], 12.0);
      expect(status.metrics['orderBlockHigh'], 13.9);
      expect(status.metrics['orderBlockPositionPercent'], greaterThan(150));
      expect(status.metrics['orderBlockMitigationState'], -1);
    });

    test('keeps an older open FVG when a newer gap is filled', () {
      final status = smartMoneyConceptStatus(_olderFvgSurvivesBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['fairValueGapDirection'], 1);
      expect(status.metrics['fairValueGapLow'], 13.9);
      expect(status.metrics['fairValueGapHigh'], 14.4);
    });

    test('detects equal highs and equal lows within ATR tolerance', () {
      final status = smartMoneyConceptStatus(_equalHighLowBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['equalHighActive'], 1);
      expect(status.metrics['equalLowActive'], 1);
      expect(status.metrics['equalHighLevel'], closeTo(14.05, 0.02));
      expect(status.metrics['equalLowLevel'], closeTo(8.35, 0.02));
      expect(status.metrics['equalLiquidityDistance'], isNotNull);
      expect(
        status.metrics['equalLiquidityDistancePct'],
        closeTo(4.074, 0.001),
      );
      expect(status.metrics['smcNearestLiquiditySide'], 1);
      expect(status.metrics['smcLiquiditySweepState'], 1);
      expect(status.metrics['smcLiquiditySweepScore'], closeTo(14, 0.01));
    });

    test('raises sweep pressure near equal highs on a bullish break', () {
      final status = smartMoneyConceptStatus(_equalHighSweepBreakBars());

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['smcNearestLiquiditySide'], 1);
      expect(
        status.metrics['equalLiquidityDistancePct'],
        lessThanOrEqualTo(1.5),
      );
      expect(
        status.metrics['smcLiquiditySweepScore'],
        greaterThanOrEqualTo(70),
      );
      expect(status.metrics['smcLiquiditySweepState'], 2);
      expect(
        status.compactDecision.confirmationMetric.value,
        contains('Sweep 강함'),
      );
      expect(
        status.metrics['smcLiquiditySweepScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'smcLiquidityDistanceScore',
            'smcLiquidityEventScore',
            'smcLiquiditySideScore',
            'smcLiquidityZoneScore',
            'smcLiquidityConflictScore',
          ]),
          1e-12,
        ),
      );
      expect(status.metrics['smcLiquidityDistanceScore'], greaterThan(0));
      expect(status.metrics['smcLiquidityEventScore'], greaterThan(0));
    });

    test(
      'uses internal CHOCH as early caution while swing trend is intact',
      () {
        final status = smartMoneyConceptStatus(_internalBearishChochBars());

        expect(status.availability, IndicatorAvailability.available);
        expect(status.state, IndicatorSignalState.caution);
        expect(status.reason, contains('Internal CHOCH 하방'));
        expect(status.reason, contains('Swing 상승 구조 유지'));
        expect(status.metrics['smcEvent'], 0);
        expect(status.metrics['smcDirection'], 1);
        expect(status.metrics['smcSwingStructureState'], 1);
        expect(status.metrics['smcBosChochState'], -2);
        expect(status.metrics['smcInternalEvent'], -2);
        expect(status.metrics['smcInternalDirection'], -1);
        expect(status.metrics['internalOrderBlockDirection'], -1);
      },
    );

    test('waits without forcing a signal when no swing is confirmed', () {
      final status = smartMoneyConceptStatus(
        _barsFromCloses(List.generate(24, (index) => 10 + index.toDouble())),
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.neutral);
      expect(status.reason, contains('스윙 구조 대기'));
      expect(status.metrics['smcEvent'], 0);
      expect(status.metrics['smcSwingStructureState'], 0);
      expect(status.metrics['smcBosChochState'], 0);
      expect(status.metrics['smcLiquiditySweepState'], 0);
      expect(status.metrics['smcFairValueGapState'], 1);
      expect(status.metrics['smcOrderBlockProxyState'], 0);
      expect(status.metrics['smcInvalidationLevel'], isNull);
      expect(status.metrics['smcConfidenceScore'], greaterThanOrEqualTo(0));
      expect(status.compactDecision.primaryMetric.value, '구조 대기 / 이벤트 없음');
      expect(
        status.compactDecision.confirmationMetric.value,
        'EQ Sweep 없음 / PD/PW/PM 상단 / FVG 상승 / OB 없음',
      );
      expect(
        status.compactDecision.blockerRiskMetric.value,
        '신뢰 0.0점 / 위험 67.8점',
      );
      expect(status.metrics['smcPreviousLevelSweepState'], 1);
      expect(status.metrics['smcPreviousLevelSweepScore'], greaterThan(0));
    });

    test('rejects malformed OHLC bars before structure calculations', () {
      final bars = _bullishBosBars();
      final malformed = [
        ...bars.take(bars.length - 1),
        MarketChartBar(
          time: bars.last.time,
          open: 14.7,
          high: 14.0,
          low: 15.0,
          close: 14.7,
          volume: bars.last.volume,
        ),
      ];

      final status = smartMoneyConceptStatus(malformed);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('비정상 차트 데이터'));
      expect(status.metrics, isEmpty);
    });

    test('rejects non-finite OHLC bars without crashing', () {
      final bars = _bullishBosBars();
      final malformed = [
        ...bars.take(bars.length - 1),
        MarketChartBar(
          time: bars.last.time,
          open: double.nan,
          high: 15.0,
          low: 14.0,
          close: 14.7,
          volume: bars.last.volume,
        ),
      ];

      final status = smartMoneyConceptStatus(malformed);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('비정상 차트 데이터'));
      expect(status.metrics, isEmpty);
    });
  });
}

double _sumMetrics(Map<String, double> metrics, List<String> keys) {
  return keys.fold(0.0, (sum, key) => sum + metrics[key]!);
}

List<MarketChartBar> _bullishBosBars() {
  return _barsFromOhlc(const [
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

List<MarketChartBar> _bearishChochBars() {
  return [
    ..._bullishBosBars(),
    ..._barsFromOhlc(const [
      (open: 14.7, high: 15.5, low: 14.2, close: 15.2),
      (open: 15.2, high: 15.3, low: 13.8, close: 14.1),
      (open: 14.1, high: 14.2, low: 12.3, close: 12.8),
      (open: 12.8, high: 13.1, low: 10.8, close: 11.0),
      (open: 11.0, high: 11.2, low: 8.0, close: 8.1),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _internalBearishChochBars() {
  return [
    ..._bullishBosBars(),
    ..._barsFromOhlc(const [
      (open: 14.7, high: 15.5, low: 14.2, close: 15.2),
      (open: 15.2, high: 15.3, low: 14.1, close: 14.8),
      (open: 14.8, high: 15.0, low: 13.4, close: 13.6),
      (open: 13.9, high: 14.4, low: 13.8, close: 14.2),
      (open: 14.2, high: 14.6, low: 13.9, close: 14.4),
      (open: 14.4, high: 14.5, low: 13.0, close: 13.2),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _bullishFvgBars() {
  return [
    ..._bullishBosBars(),
    ..._barsFromOhlc(const [
      (open: 14.7, high: 15.2, low: 14.4, close: 14.9),
      (open: 14.9, high: 15.4, low: 14.6, close: 15.1),
      (open: 15.1, high: 16.2, low: 15.0, close: 15.9),
      (open: 15.9, high: 16.6, low: 15.7, close: 16.3),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _bullishFvgRetestBars() {
  return [
    ..._bullishFvgBars(),
    ..._barsFromOhlc(const [
      (open: 16.3, high: 16.4, low: 15.5, close: 15.55),
    ], startIndex: 25),
  ];
}

List<MarketChartBar> _mostlyFilledBullishFvgBars() {
  return [
    ..._bullishFvgBars(),
    ..._barsFromOhlc(const [
      (open: 16.3, high: 16.4, low: 15.42, close: 15.45),
    ], startIndex: 25),
  ];
}

List<MarketChartBar> _olderFvgSurvivesBars() {
  return [
    ..._bullishBosBars(),
    ..._barsFromOhlc(const [
      (open: 14.7, high: 15.0, low: 14.4, close: 14.8),
      (open: 14.8, high: 15.2, low: 14.5, close: 15.0),
      (open: 15.8, high: 16.0, low: 15.7, close: 15.9),
      (open: 15.9, high: 16.2, low: 14.8, close: 15.1),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _bullishOrderBlockRetestBars() {
  return [
    ..._bullishBosBars(),
    ..._barsFromOhlc(const [
      (open: 14.7, high: 14.9, low: 12.5, close: 13.2),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _overextendedBullishOrderBlock() {
  return [
    ..._bullishBosBars(),
    ..._barsFromOhlc(const [
      (open: 14.7, high: 15.4, low: 14.5, close: 15.2),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _equalHighLowBars() {
  return _barsFromOhlc(const [
    (open: 10.0, high: 10.4, low: 9.8, close: 10.1),
    (open: 10.1, high: 11.0, low: 9.9, close: 10.6),
    (open: 10.6, high: 12.2, low: 10.4, close: 11.9),
    (open: 11.9, high: 13.4, low: 11.5, close: 12.9),
    (open: 12.9, high: 13.9, low: 12.2, close: 13.2),
    (open: 13.2, high: 14.0, low: 12.7, close: 13.0),
    (open: 13.0, high: 13.6, low: 11.9, close: 12.1),
    (open: 12.1, high: 12.4, low: 10.7, close: 11.1),
    (open: 11.1, high: 11.5, low: 9.4, close: 9.9),
    (open: 9.9, high: 10.2, low: 8.7, close: 9.2),
    (open: 9.2, high: 9.8, low: 8.3, close: 8.8),
    (open: 8.8, high: 10.0, low: 8.6, close: 9.7),
    (open: 9.7, high: 11.4, low: 9.5, close: 10.8),
    (open: 10.8, high: 12.8, low: 10.5, close: 12.2),
    (open: 12.2, high: 13.7, low: 11.9, close: 13.0),
    (open: 13.0, high: 14.1, low: 12.5, close: 13.2),
    (open: 13.2, high: 13.7, low: 12.1, close: 12.4),
    (open: 12.4, high: 12.8, low: 10.8, close: 11.2),
    (open: 11.2, high: 11.6, low: 9.3, close: 9.9),
    (open: 9.9, high: 10.2, low: 8.8, close: 9.4),
    (open: 9.4, high: 10.0, low: 8.4, close: 9.0),
    (open: 9.0, high: 10.2, low: 8.7, close: 9.8),
    (open: 9.8, high: 11.8, low: 9.6, close: 11.0),
    (open: 11.0, high: 12.9, low: 10.8, close: 12.3),
    (open: 12.3, high: 13.5, low: 12.0, close: 13.1),
    (open: 13.1, high: 13.9, low: 12.8, close: 13.5),
  ]);
}

List<MarketChartBar> _invalidatedBullishOrderBlock() {
  return [
    ..._bullishBosBars(),
    ..._barsFromOhlc(const [
      (open: 14.7, high: 15.1, low: 11.7, close: 11.8),
      (open: 11.8, high: 13.6, low: 11.8, close: 12.4),
    ], startIndex: 21),
  ];
}

List<MarketChartBar> _equalHighSweepBreakBars() {
  return [
    ..._equalHighLowBars(),
    ..._barsFromOhlc(const [
      (open: 13.5, high: 14.4, low: 13.2, close: 14.2),
    ], startIndex: 26),
  ];
}

List<MarketChartBar> _barsFromCloses(List<double> closes) {
  return [
    for (var index = 0; index < closes.length; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: closes[index],
        high: closes[index] + 0.5,
        low: closes[index] - 0.5,
        close: closes[index],
        volume: 1000000 + index,
      ),
  ];
}

List<MarketChartBar> _barsFromOhlc(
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

DateTime _tradingDate(int index) {
  final firstMonday = DateTime.utc(2026, 1, 5);
  return firstMonday.add(Duration(days: (index ~/ 5) * 7 + index % 5));
}
