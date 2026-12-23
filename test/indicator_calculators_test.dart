import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('indicator calculators', () {
    test('bullish OHLCV fixture produces buy-side indicator states', () {
      final bars = _trendBars(count: 260, startClose: 20, step: 0.7);
      final benchmark = _trendBars(count: 260, startClose: 100, step: 0.15);

      final statuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmark,
      );

      expect(statuses, hasLength(IndicatorFamily.values.length));
      expect(statuses.map((status) => status.family), IndicatorFamily.values);
      final redStates = {
        IndicatorSignalState.caution,
        IndicatorSignalState.danger,
        IndicatorSignalState.avoid,
      };
      for (final family in [
        IndicatorFamily.relativeStrength,
        IndicatorFamily.mansfieldRelativeStrength,
        IndicatorFamily.trendTemplate,
        IndicatorFamily.overlays,
        IndicatorFamily.superTrend,
        IndicatorFamily.trendlineBreaks,
      ]) {
        final status = statuses.singleWhere((item) => item.family == family);
        expect(status.availability, IndicatorAvailability.available);
        expect(redStates, isNot(contains(status.state)));
      }
      final relativeStrength = statuses.singleWhere(
        (status) => status.family == IndicatorFamily.relativeStrength,
      );
      expect(relativeStrength.title, 'RS');
      expect(relativeStrength.displayLabel, isNot('데이터 없음'));
      expect(relativeStrength.reason, isNotEmpty);
      expect(relativeStrength.compactDecision.stateOrScore, isNotEmpty);
      expect(relativeStrength.compactDecision.primaryMetric.label, '주요');
      expect(relativeStrength.compactDecision.primaryMetric.value, isNotEmpty);
      expect(
        relativeStrength.compactDecision.confirmationMetric.value,
        isNotEmpty,
      );
      expect(
        relativeStrength.compactDecision.blockerRiskMetric.value,
        isNotEmpty,
      );
      expect(
        relativeStrength.compactDecision.freshnessAvailabilityLabel,
        '사용 가능',
      );
    });

    test('insufficient bars produce unavailable statuses with reasons', () {
      final statuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 5, startClose: 20, step: 0.2),
        benchmarkBars: const [],
      );

      expect(statuses, hasLength(IndicatorFamily.values.length));
      for (final status in statuses) {
        expect(status.availability, IndicatorAvailability.unavailable);
        expect(status.state, isNull);
        expect(status.reason, isNotEmpty);
        expect(status.compactDecision.primaryMetric.value, '데이터 없음');
        expect(status.compactDecision.blockerRiskMetric.value, status.reason);
      }
    });

    test(
      'missing benchmark marks relative strength indicators unavailable',
      () {
        final statuses = calculateIndicatorStatuses(
          bars: _trendBars(count: 260, startClose: 20, step: 0.7),
          benchmarkBars: const [],
        );

        expect(
          statuses
              .where(
                (status) =>
                    status.family == IndicatorFamily.relativeStrength ||
                    status.family ==
                        IndicatorFamily.mansfieldRelativeStrength ||
                    status.family == IndicatorFamily.trendTemplate,
              )
              .every(
                (status) =>
                    status.availability == IndicatorAvailability.unavailable &&
                    status.reason.contains('벤치마크'),
              ),
          isTrue,
        );
        expect(
          statuses
              .singleWhere(
                (status) => status.family == IndicatorFamily.superTrend,
              )
              .availability,
          IndicatorAvailability.available,
        );
      },
    );

    test('relative strength rejects malformed target or benchmark closes', () {
      final bars = _trendBars(count: 260, startClose: 20, step: 0.7);
      final benchmark = _trendBars(count: 260, startClose: 100, step: 0.15);
      final badTarget = [
        ...bars.take(259),
        MarketChartBar(
          time: bars.last.time,
          open: bars.last.open,
          high: bars.last.high,
          low: bars.last.low,
          close: double.nan,
          volume: bars.last.volume,
        ),
      ];
      final badBenchmark = [
        ...benchmark.take(259),
        MarketChartBar(
          time: benchmark.last.time,
          open: benchmark.last.open,
          high: benchmark.last.high,
          low: benchmark.last.low,
          close: 0,
          volume: benchmark.last.volume,
        ),
      ];

      final badTargetStatuses = calculateIndicatorStatuses(
        bars: badTarget,
        benchmarkBars: benchmark,
      );
      final badBenchmarkStatuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: badBenchmark,
      );

      expect(
        badTargetStatuses
            .singleWhere(
              (status) => status.family == IndicatorFamily.relativeStrength,
            )
            .reason,
        '비정상 차트 데이터 포함',
      );
      expect(
        badBenchmarkStatuses
            .singleWhere(
              (status) => status.family == IndicatorFamily.relativeStrength,
            )
            .reason,
        '비정상 벤치마크 데이터 포함',
      );
    });

    test('MACD exposes TradingView-style line signal and histogram', () {
      final bars = _macdCrossUpBars();
      final statuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: _trendBars(count: bars.length, startClose: 100, step: 0),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.macd,
      );

      final closes = bars.map((bar) => bar.close).toList();
      final fast = _emaForTest(closes, 12);
      final slow = _emaForTest(closes, 26);
      final macdSeries = [
        for (var index = 0; index < closes.length; index += 1)
          fast[index] - slow[index],
      ];
      final signal = _emaForTest(macdSeries, 9);
      final histogram = macdSeries.last - signal.last;

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['macdFastPeriod'], 12);
      expect(status.metrics['macdSlowPeriod'], 26);
      expect(status.metrics['macdSignalPeriod'], 9);
      expect(status.metrics['macdFastEma'], closeTo(fast.last, 1e-12));
      expect(status.metrics['macdSlowEma'], closeTo(slow.last, 1e-12));
      expect(status.metrics['macdLine'], closeTo(macdSeries.last, 1e-12));
      expect(status.metrics['macdSignalLine'], closeTo(signal.last, 1e-12));
      expect(status.metrics['macdHistogram'], closeTo(histogram, 1e-12));
      expect(status.metrics['macdCrossoverState'], 1);
      expect(status.metrics['macdZeroLineState'], 1);
      expect(status.metrics['macdMomentumQualityScore'], greaterThan(70));
      expect(status.compactDecision.primaryMetric.value, contains('MACD'));
      expect(status.compactDecision.confirmationMetric.value, contains('품질'));
      expect(status.compactDecision.blockerRiskMetric.value, contains('위험'));
      expect(status.reason, contains('MACD(12,26,9)'));
      expect(status.detailLines.join(' '), contains('EMA12 - EMA26'));
    });

    test('MACD rejects insufficient and malformed close data', () {
      final shortStatuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 34, startClose: 20, step: 0.1),
        benchmarkBars: const [],
      );
      final malformed = _trendBars(count: 35, startClose: 20, step: 0.1);
      final malformedStatuses = calculateIndicatorStatuses(
        bars: [
          ...malformed.take(34),
          MarketChartBar(
            time: malformed.last.time,
            open: malformed.last.open,
            high: malformed.last.high,
            low: malformed.last.low,
            close: double.nan,
            volume: malformed.last.volume,
          ),
        ],
        benchmarkBars: const [],
      );

      expect(
        shortStatuses
            .singleWhere((item) => item.family == IndicatorFamily.macd)
            .reason,
        'MACD 차트 데이터 부족: 35개 필요',
      );
      expect(
        malformedStatuses
            .singleWhere((item) => item.family == IndicatorFamily.macd)
            .reason,
        '비정상 차트 데이터 포함',
      );
    });

    test('RSI/Stoch RSI exposes Wilder RSI and TradingView-style K/D', () {
      final bars = _rsiMomentumBars();
      final statuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: _trendBars(count: bars.length, startClose: 100, step: 0),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.rsiStochRsi,
      );

      final closes = bars.map((bar) => bar.close).toList();
      final rsi = _rsiForTest(closes, 14);
      final raw = _stochRsiForTest(rsi.values, 14);
      final k = _smaNullableForTest(raw, 3);
      final d = _smaNullableForTest(k, 3);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['rsiPeriod'], 14);
      expect(status.metrics['stochRsiPeriod'], 14);
      expect(status.metrics['stochRsiSmoothK'], 3);
      expect(status.metrics['stochRsiSmoothD'], 3);
      expect(status.metrics['rsi'], closeTo(rsi.values.last, 1e-12));
      expect(
        status.metrics['rsiPrevious'],
        closeTo(rsi.values[rsi.values.length - 2], 1e-12),
      );
      expect(status.metrics['rsiAverageGain'], closeTo(rsi.averageGain, 1e-12));
      expect(status.metrics['rsiAverageLoss'], closeTo(rsi.averageLoss, 1e-12));
      expect(status.metrics['stochRsiRaw'], closeTo(raw.last, 1e-12));
      expect(status.metrics['stochRsiK'], closeTo(k.last, 1e-12));
      expect(status.metrics['stochRsiD'], closeTo(d.last, 1e-12));
      expect(
        status.metrics['stochRsiPreviousK'],
        closeTo(k[k.length - 2], 1e-12),
      );
      expect(
        status.metrics['stochRsiPreviousD'],
        closeTo(d[d.length - 2], 1e-12),
      );
      expect(status.metrics['rsiMomentumQualityScore'], greaterThan(0));
      expect(status.metrics['rsiReversalRiskScore'], greaterThanOrEqualTo(0));
      expect(status.compactDecision.primaryMetric.value, contains('RSI'));
      expect(status.compactDecision.confirmationMetric.value, contains('품질'));
      expect(status.compactDecision.blockerRiskMetric.value, contains('위험'));
      expect(status.reason, contains('RSI(14)'));
      expect(status.detailLines.join(' '), contains('Wilder RMA'));
    });

    test('RSI/Stoch RSI rejects insufficient and malformed close data', () {
      final shortStatuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 31, startClose: 20, step: 0.1),
        benchmarkBars: const [],
      );
      final malformed = _trendBars(count: 32, startClose: 20, step: 0.1);
      final malformedStatuses = calculateIndicatorStatuses(
        bars: [
          ...malformed.take(31),
          MarketChartBar(
            time: malformed.last.time,
            open: malformed.last.open,
            high: malformed.last.high,
            low: malformed.last.low,
            close: double.nan,
            volume: malformed.last.volume,
          ),
        ],
        benchmarkBars: const [],
      );

      expect(
        shortStatuses
            .singleWhere((item) => item.family == IndicatorFamily.rsiStochRsi)
            .reason,
        'RSI/Stoch RSI 차트 데이터 부족: 32개 필요',
      );
      expect(
        malformedStatuses
            .singleWhere((item) => item.family == IndicatorFamily.rsiStochRsi)
            .reason,
        '비정상 차트 데이터 포함',
      );
    });

    test('Bollinger Bands exposes TradingView-style 20 SMA bands and %B', () {
      final bars = _bollingerExpansionBars();
      final statuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: _trendBars(count: bars.length, startClose: 100, step: 0),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.bollingerBands,
      );

      final closes = bars.map((bar) => bar.close).toList();
      final latest = _bollingerForTest(closes, latestIndex: closes.length - 1);
      final previous = _bollingerForTest(
        closes,
        latestIndex: closes.length - 2,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['bollingerPeriod'], 20);
      expect(status.metrics['bollingerMultiplier'], 2);
      expect(status.metrics['bollingerBasis'], closeTo(latest.basis, 1e-12));
      expect(status.metrics['bollingerUpper'], closeTo(latest.upper, 1e-12));
      expect(status.metrics['bollingerLower'], closeTo(latest.lower, 1e-12));
      expect(
        status.metrics['bollingerStdDev'],
        closeTo(latest.deviation, 1e-12),
      );
      expect(
        status.metrics['bollingerBandwidthPct'],
        closeTo(latest.bandwidthPct, 1e-12),
      );
      expect(
        status.metrics['bollingerPercentB'],
        closeTo(latest.percentB, 1e-12),
      );
      expect(
        status.metrics['bollingerBandwidthSlope'],
        closeTo(latest.bandwidthPct - previous.bandwidthPct, 1e-12),
      );
      expect(
        status.metrics['bollingerPercentBSlope'],
        closeTo(latest.percentB - previous.percentB, 1e-12),
      );
      expect(status.metrics['bollingerVolatilityQualityScore'], greaterThan(0));
      expect(
        status.metrics['bollingerMeanReversionRiskScore'],
        greaterThanOrEqualTo(0),
      );
      expect(status.compactDecision.primaryMetric.value, contains('%B'));
      expect(status.reason, contains('BB(20,2)'));
      expect(status.detailLines.join(' '), contains('SMA20 ± 2σ'));
    });

    test('Bollinger Bands rejects insufficient and malformed close data', () {
      final shortStatuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 20, startClose: 20, step: 0.1),
        benchmarkBars: const [],
      );
      final malformed = _trendBars(count: 21, startClose: 20, step: 0.1);
      final malformedStatuses = calculateIndicatorStatuses(
        bars: [
          ...malformed.take(20),
          MarketChartBar(
            time: malformed.last.time,
            open: malformed.last.open,
            high: malformed.last.high,
            low: malformed.last.low,
            close: double.nan,
            volume: malformed.last.volume,
          ),
        ],
        benchmarkBars: const [],
      );

      expect(
        shortStatuses
            .singleWhere(
              (item) => item.family == IndicatorFamily.bollingerBands,
            )
            .reason,
        'Bollinger Bands 차트 데이터 부족: 21개 필요',
      );
      expect(
        malformedStatuses
            .singleWhere(
              (item) => item.family == IndicatorFamily.bollingerBands,
            )
            .reason,
        '비정상 차트 데이터 포함',
      );
    });

    test('Ichimoku Cloud exposes TradingView-style 9/26/52 cloud lines', () {
      final bars = _ichimokuBullishBars();
      final statuses = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: _trendBars(count: bars.length, startClose: 100, step: 0),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.ichimokuCloud,
      );

      final latest = _ichimokuForTest(bars, latestIndex: bars.length - 1);
      final previous = _ichimokuForTest(bars, latestIndex: bars.length - 2);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['ichimokuConversionPeriod'], 9);
      expect(status.metrics['ichimokuBasePeriod'], 26);
      expect(status.metrics['ichimokuSpanBPeriod'], 52);
      expect(status.metrics['ichimokuDisplacement'], 26);
      expect(
        status.metrics['ichimokuConversionLine'],
        closeTo(latest.conversion, 1e-12),
      );
      expect(status.metrics['ichimokuBaseLine'], closeTo(latest.base, 1e-12));
      expect(
        status.metrics['ichimokuLeadingSpanAProjected'],
        closeTo(latest.leadingSpanA, 1e-12),
      );
      expect(
        status.metrics['ichimokuLeadingSpanBProjected'],
        closeTo(latest.leadingSpanB, 1e-12),
      );
      expect(
        status.metrics['ichimokuVisibleSpanA'],
        closeTo(latest.visibleSpanA, 1e-12),
      );
      expect(
        status.metrics['ichimokuVisibleSpanB'],
        closeTo(latest.visibleSpanB, 1e-12),
      );
      expect(
        status.metrics['ichimokuCloudTop'],
        closeTo(latest.cloudTop, 1e-12),
      );
      expect(
        status.metrics['ichimokuCloudBottom'],
        closeTo(latest.cloudBottom, 1e-12),
      );
      expect(
        status.metrics['ichimokuLaggingComparisonClose'],
        closeTo(latest.laggingComparisonClose, 1e-12),
      );
      expect(
        status.metrics['ichimokuCloudSlope'],
        closeTo(latest.cloudTop - previous.cloudTop, 1e-12),
      );
      expect(status.metrics['ichimokuCloudPositionState'], 1);
      expect(status.metrics['ichimokuProjectedCloudState'], 1);
      expect(status.metrics['ichimokuChikouState'], 1);
      expect(status.metrics['ichimokuTrendQualityScore'], greaterThan(70));
      expect(
        status.metrics['ichimokuCloudFailureRiskScore'],
        greaterThanOrEqualTo(0),
      );
      expect(status.compactDecision.primaryMetric.value, contains('구름'));
      expect(status.reason, contains('Ichimoku(9,26,52)'));
      expect(status.detailLines.join(' '), contains('Displacement 26'));
    });

    test('Ichimoku Cloud rejects insufficient and malformed OHLC data', () {
      final shortStatuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 78, startClose: 20, step: 0.1),
        benchmarkBars: const [],
      );
      final malformed = _trendBars(count: 79, startClose: 20, step: 0.1);
      final malformedStatuses = calculateIndicatorStatuses(
        bars: [
          ...malformed.take(78),
          MarketChartBar(
            time: malformed.last.time,
            open: malformed.last.open,
            high: malformed.last.high,
            low: malformed.last.high + 1,
            close: malformed.last.close,
            volume: malformed.last.volume,
          ),
        ],
        benchmarkBars: const [],
      );

      expect(
        shortStatuses
            .singleWhere((item) => item.family == IndicatorFamily.ichimokuCloud)
            .reason,
        'Ichimoku Cloud 차트 데이터 부족: 79개 필요',
      );
      expect(
        malformedStatuses
            .singleWhere((item) => item.family == IndicatorFamily.ichimokuCloud)
            .reason,
        '비정상 차트 데이터 포함',
      );
    });

    test('P0 indicator families are registered and dispatched', () {
      final statuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 260, startClose: 10, step: 0.45),
        benchmarkBars: _trendBars(count: 260, startClose: 100, step: 0.1),
      );

      for (final family in [
        IndicatorFamily.macd,
        IndicatorFamily.rsiStochRsi,
        IndicatorFamily.bollingerBands,
        IndicatorFamily.ichimokuCloud,
        IndicatorFamily.anchoredVwap,
        IndicatorFamily.adxDmi,
        IndicatorFamily.onBalanceVolume,
        IndicatorFamily.volumeProfile,
      ]) {
        expect(
          defaultIndicatorRegistry.map((entry) => entry.family),
          contains(family),
        );
        final status = statuses.singleWhere((item) => item.family == family);
        expect(status.availability, IndicatorAvailability.available);
        expect(status.reason, isNotEmpty);
        expect(status.detailLines, isNotEmpty);
        expect(status.compactDecision.stateOrScore, isNotEmpty);
        expect(status.compactDecision.primaryMetric.value, isNotEmpty);
        expect(status.compactDecision.confirmationMetric.value, isNotEmpty);
        expect(status.compactDecision.blockerRiskMetric.value, isNotEmpty);
      }
    });

    test('anchored VWAP exposes anchor, band, and fair value metrics', () {
      final statuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 30, startClose: 10, step: 1, volume: 1000),
        benchmarkBars: _trendBars(count: 30, startClose: 100, step: 0.1),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.anchoredVwap,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['anchoredVwapAnchorIndex'], 0);
      expect(status.metrics['anchoredVwapAnchorDateEpochMs'], isPositive);
      expect(status.metrics['anchoredVwap'], closeTo(24.53, 0.02));
      expect(status.metrics['anchoredVwapDistancePct'], closeTo(58.96, 0.2));
      expect(status.metrics['anchoredVwapDeviation'], closeTo(8.66, 0.05));
      expect(status.metrics['anchoredVwapBandDeviation'], closeTo(1.67, 0.05));
      expect(status.metrics['anchoredVwapFairValueState'], 1);
      expect(status.metrics['anchoredVwapClose'], isNotNull);
      expect(status.metrics['anchoredVwapAnchorLow'], isNotNull);
      expect(status.metrics['anchoredVwapAnchorHigh'], isNotNull);
      expect(status.metrics['anchoredVwapAnchorClose'], isNotNull);
      expect(status.metrics['anchoredVwapUpperBand2'], isNotNull);
      expect(status.metrics['anchoredVwapLowerBand2'], isNotNull);
      expect(status.metrics['anchoredVwapUpperBand3'], isNotNull);
      expect(status.metrics['anchoredVwapLowerBand3'], isNotNull);
      expect(status.metrics['anchoredVwapBandTier'], isNotNull);
      expect(status.metrics['anchoredVwapNextBandMultiple'], isNotNull);
      expect(status.metrics['anchoredVwapNextBandValue'], isNotNull);
      expect(status.metrics['anchoredVwapNextBandDistance'], isNotNull);
      expect(status.metrics['anchoredVwapNextBandDistancePct'], isNotNull);
      expect(status.compactDecision.primaryMetric.value, contains('VWAP'));
    });

    test('Anchored VWAP deviation band is volume-weighted', () {
      final statuses = calculateIndicatorStatuses(
        bars: _variableVolumeAnchoredVwapBars(),
        benchmarkBars: const [],
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.anchoredVwap,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['anchoredVwap'], closeTo(116.8067, 0.0001));
      expect(status.metrics['anchoredVwapDeviation'], closeTo(7.3259, 0.0001));
      expect(
        status.metrics['anchoredVwapDeviation'],
        isNot(closeTo(16.3967, 0.0001)),
        reason: 'Unweighted deviation would ignore the high-volume bar.',
      );
      expect(
        status.metrics['anchoredVwapBandDeviation'],
        closeTo(0.4359, 0.0001),
      );
    });

    test('Anchored VWAP Auto 1D anchor resets at latest month boundary', () {
      final statuses = calculateIndicatorStatuses(
        bars: _monthlyAutoAnchoredVwapBars(),
        benchmarkBars: const [],
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.anchoredVwap,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['anchoredVwapAutoPeriodAnchorIndex'], 15);
      expect(status.metrics['anchoredVwapAutoPeriod'], 1);
      expect(status.metrics['anchoredVwapAutoPeriodVwap'], closeTo(30, 1e-10));
      expect(
        status.metrics['anchoredVwapAutoPeriodDistancePct'],
        closeTo(66.6666666667, 1e-9),
      );
      expect(
        status.metrics['anchoredVwapAutoPeriodBandDeviation'],
        closeTo(1.4142135624, 1e-9),
      );
      expect(status.metrics['anchoredVwapAutoPeriodDeviation'], isNotNull);
      expect(status.metrics['anchoredVwapAutoPeriodUpperBand1'], isNotNull);
      expect(status.metrics['anchoredVwapAutoPeriodLowerBand1'], isNotNull);
      expect(status.metrics['anchoredVwapAutoPeriodBars'], 5);
    });

    test('Anchored VWAP reports no-volume reason for all-zero volume', () {
      final statuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 30, startClose: 10, step: 0.2, volume: 0),
        benchmarkBars: const [],
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.anchoredVwap,
      );

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, 'VWAP 계산용 거래량 없음');
      expect(status.compactDecision.stateOrScore, isNotEmpty);
      expect(status.compactDecision.primaryMetric.value, isNotEmpty);
      expect(status.compactDecision.confirmationMetric.value, isNotEmpty);
      expect(status.compactDecision.blockerRiskMetric.value, status.reason);
    });

    test('Anchored VWAP rejects negative volume as malformed OHLCV', () {
      final statuses = calculateIndicatorStatuses(
        bars: _negativeVolumeBars(),
        benchmarkBars: const [],
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.anchoredVwap,
      );

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, '비정상 OHLCV 데이터 포함');
      expect(status.compactDecision.blockerRiskMetric.value, status.reason);
    });

    test('ADX/DMI uses Wilder smoothing metrics and dominance', () {
      final statuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 40, startClose: 10, step: 1),
        benchmarkBars: _trendBars(count: 40, startClose: 100, step: 0.1),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.adxDmi,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['adxWilderPeriod'], 14);
      expect(status.metrics['adxWilder'], closeTo(100, 0.01));
      expect(status.metrics['plusDiWilder'], greaterThan(40));
      expect(status.metrics['minusDiWilder'], 0);
      expect(status.metrics['adxTrendStrengthBucket'], 4);
      expect(status.metrics['adxDirectionalDominance'], 1);
      expect(status.metrics['adxPreviousWilder'], closeTo(100, 0.01));
      expect(status.metrics['adxSlope'], closeTo(0, 0.01));
      expect(status.metrics['adxRisingState'], 0);
      expect(status.metrics['adxDiCrossState'], 0);
      expect(status.metrics['adxDominancePersistenceBars'], greaterThan(5));
      expect(status.reason, contains('Wilder'));
      expect(status.compactDecision.primaryMetric.value, contains('ADX'));
    });

    test('OBV exposes cumulative flow, slope, and price confirmation', () {
      final statuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 30, startClose: 10, step: 1),
        benchmarkBars: _trendBars(count: 30, startClose: 100, step: 0.1),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.onBalanceVolume,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['obvCumulativeFlow'], 14935000);
      expect(status.metrics['obvFlowSlope'], greaterThan(500000));
      expect(status.metrics['obvPriceSlope'], closeTo(1, 0.001));
      expect(status.metrics['obvFlowSignal'], 1);
      expect(status.metrics['obvPriceConfirmation'], 1);
      expect(status.metrics['obvHigh20'], status.metrics['obvCumulativeFlow']);
      expect(status.metrics['obvPreviousHigh20'], 14406000);
      expect(status.metrics['obvNewHigh20'], 1);
      expect(status.metrics['obvNewLow20'], 0);
      expect(status.metrics['obvPosition20Pct'], 100);
      expect(status.metrics['obvPriceHigh20'], 39);
      expect(status.metrics['obvPricePreviousHigh20'], 38);
      expect(status.metrics['obvPriceNewHigh20'], 1);
      expect(status.metrics['obvBreakoutConfirmationState'], 2);
      expect(status.metrics['obvDivergenceState'], 0);
      expect(status.compactDecision.primaryMetric.value, contains('OBV'));
    });

    test('OBV flags price divergence when price rises against outflow', () {
      final statuses = calculateIndicatorStatuses(
        bars: _obvDivergenceBars(),
        benchmarkBars: const [],
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.onBalanceVolume,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['obvFlowSignal'], -1);
      expect(status.metrics['obvPriceSlope'], greaterThan(0));
      expect(status.metrics['obvPriceConfirmation'], -1);
      expect(status.metrics['obvPriceNewHigh20'], 1);
      expect(status.metrics['obvNewHigh20'], 0);
      expect(status.metrics['obvBreakoutConfirmationState'], 0);
      expect(status.metrics['obvDivergenceState'], -1);
      expect(status.compactDecision.confirmationMetric.value, contains('가격'));
    });

    test('OBV rejects all-zero volume as unavailable', () {
      final statuses = calculateIndicatorStatuses(
        bars: _trendBars(count: 30, startClose: 10, step: 0.2, volume: 0),
        benchmarkBars: const [],
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.onBalanceVolume,
      );

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, 'OBV 계산용 거래량 없음');
      expect(status.compactDecision.blockerRiskMetric.value, status.reason);
    });

    test('Volume Profile reports daily-bar approximation metrics and copy', () {
      final statuses = calculateIndicatorStatuses(
        bars: _profileBars(),
        benchmarkBars: _trendBars(count: 30, startClose: 100, step: 0.1),
      );

      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.volumeProfile,
      );

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['volumeProfileApproximation'], 1);
      expect(status.metrics['volumeProfileRangeAllocation'], 1);
      expect(
        status.metrics['volumeProfileApproximationQuality'],
        greaterThan(0),
      );
      expect(status.metrics['volumeProfilePoc'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaHigh'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaLow'], isNotNull);
      expect(status.metrics['volumeProfileHvn'], isNotNull);
      expect(status.metrics['volumeProfileLvn'], isNotNull);
      expect(status.metrics['volumeProfileCurrentValueAreaState'], isNotNull);
      expect(status.metrics['volumeProfileClose'], isNotNull);
      expect(status.metrics['volumeProfilePocDistance'], isNotNull);
      expect(status.metrics['volumeProfilePocDistancePct'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaWidth'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaWidthPct'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaPositionPct'], isNotNull);
      expect(status.metrics['volumeProfileVahDistancePct'], isNotNull);
      expect(status.metrics['volumeProfileValDistancePct'], isNotNull);
      expect(status.metrics['volumeProfilePocVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileUpVolume'], isNotNull);
      expect(status.metrics['volumeProfileDownVolume'], isNotNull);
      expect(status.metrics['volumeProfileDeltaVolume'], isNotNull);
      expect(status.metrics['volumeProfileUpVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileDownVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileDeltaVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileDominanceState'], isNotNull);
      expect(status.metrics['volumeProfilePocUpVolumePct'], isNotNull);
      expect(status.metrics['volumeProfilePocDownVolumePct'], isNotNull);
      expect(status.metrics['volumeProfilePocDeltaVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaUpVolume'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaDownVolume'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaDeltaVolume'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaUpVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaDownVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileValueAreaDeltaVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileHvnVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileLvnVolumePct'], isNotNull);
      expect(status.metrics['volumeProfileNodeContrast'], isNotNull);
      expect(
        status.metrics['volumeProfileValueAreaVolumePct'],
        greaterThan(70),
      );
      expect(
        status.metrics['volumeProfileApproximationQuality'],
        lessThanOrEqualTo(90),
      );
      expect(status.reason, contains('일봉'));
      expect(status.reason, contains('근사'));
      expect(status.detailLines.join(' '), contains('일봉 Volume Profile 근사'));
      expect(status.detailLines.join(' '), contains('가격 bin에 분산 배정'));
      expect(status.detailLines.join(' '), contains('Up/Down volume'));
      expect(status.detailLines.join(' '), contains('delta'));
      expect(status.compactDecision.primaryMetric.value, contains('근사 POC'));
      expect(status.compactDecision.confirmationMetric.value, contains('품질'));
      expect(status.compactDecision.confirmationMetric.value, contains('점'));
    });

    test(
      'Volume Profile value area expands contiguously from POC on split nodes',
      () {
        final statuses = calculateIndicatorStatuses(
          bars: _splitNodeProfileBars(),
          benchmarkBars: const [],
        );

        final status = statuses.singleWhere(
          (item) => item.family == IndicatorFamily.volumeProfile,
        );

        expect(status.availability, IndicatorAvailability.available);
        expect(status.metrics['volumeProfilePoc'], lessThan(20));
        expect(
          status.metrics['volumeProfileValueAreaHigh'],
          lessThan(100),
          reason:
              'A standard value area should not jump from a low-volume node to a disjoint high-volume node and label the empty middle as value.',
        );
        expect(
          status.metrics['volumeProfileValueAreaVolumePct'],
          greaterThan(70),
        );
      },
    );

    test(
      'Volume Profile allocates a bar across every overlapped price bin',
      () {
        final statuses = calculateIndicatorStatuses(
          bars: _handAllocatedProfileBars(),
          benchmarkBars: const [],
        );

        final profile = statuses.singleWhere(
          (item) => item.family == IndicatorFamily.volumeProfile,
        );

        expect(profile.availability, IndicatorAvailability.available);
        expect(profile.metrics['volumeProfileRangeAllocation'], 1);
        expect(profile.metrics['volumeProfilePoc'], closeTo(5.5, 1e-10));
        expect(profile.metrics['volumeProfileHvn'], closeTo(5.5, 1e-10));
        expect(profile.metrics['volumeProfileValueAreaLow'], closeTo(1, 1e-10));
        expect(
          profile.metrics['volumeProfileValueAreaHigh'],
          closeTo(8, 1e-10),
        );
        expect(
          profile.metrics['volumeProfileValueAreaVolumePct'],
          closeTo(72.7011494253, 1e-9),
        );
        expect(
          profile.metrics['volumeProfileTotalVolume'],
          closeTo(348, 1e-10),
        );
        expect(profile.metrics['volumeProfileClose'], closeTo(5.5, 1e-10));
        expect(profile.metrics['volumeProfilePocDistance'], closeTo(0, 1e-10));
        expect(
          profile.metrics['volumeProfilePocDistancePct'],
          closeTo(0, 1e-10),
        );
        expect(
          profile.metrics['volumeProfileValueAreaWidth'],
          closeTo(7, 1e-10),
        );
        expect(
          profile.metrics['volumeProfileValueAreaPositionPct'],
          closeTo(64.2857142857, 1e-9),
        );
        expect(
          profile.metrics['volumeProfilePocVolumePct'],
          closeTo(39.9425287356, 1e-9),
        );
        expect(profile.metrics['volumeProfileUpVolume'], closeTo(120, 1e-10));
        expect(profile.metrics['volumeProfileDownVolume'], closeTo(228, 1e-10));
        expect(
          profile.metrics['volumeProfileDeltaVolume'],
          closeTo(-108, 1e-10),
        );
        expect(
          profile.metrics['volumeProfileUpVolumePct'],
          closeTo(34.4827586207, 1e-9),
        );
        expect(
          profile.metrics['volumeProfileDownVolumePct'],
          closeTo(65.5172413793, 1e-9),
        );
        expect(
          profile.metrics['volumeProfileDeltaVolumePct'],
          closeTo(-31.0344827586, 1e-9),
        );
        expect(profile.metrics['volumeProfileDominanceState'], -1);
        expect(
          profile.metrics['volumeProfilePocUpVolumePct'],
          closeTo(86.3309352518, 1e-9),
        );
        expect(
          profile.metrics['volumeProfilePocDownVolumePct'],
          closeTo(13.6690647482, 1e-9),
        );
        expect(
          profile.metrics['volumeProfilePocDeltaVolumePct'],
          closeTo(72.6618705036, 1e-9),
        );
        expect(
          profile.metrics['volumeProfileValueAreaUpVolume'],
          closeTo(120, 1e-10),
        );
        expect(
          profile.metrics['volumeProfileValueAreaDownVolume'],
          closeTo(133, 1e-10),
        );
        expect(
          profile.metrics['volumeProfileValueAreaDeltaVolume'],
          closeTo(-13, 1e-10),
        );
        expect(
          profile.metrics['volumeProfileValueAreaUpVolumePct'],
          closeTo(47.4308300395, 1e-9),
        );
        expect(
          profile.metrics['volumeProfileValueAreaDownVolumePct'],
          closeTo(52.5691699605, 1e-9),
        );
        expect(
          profile.metrics['volumeProfileValueAreaDeltaVolumePct'],
          closeTo(-5.1383399209, 1e-9),
        );
      },
    );

    test('P0 indicators reject malformed OHLC paths', () {
      final statuses = calculateIndicatorStatuses(
        bars: _malformedOhlcBars(),
        benchmarkBars: const [],
      );

      final anchoredVwap = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.anchoredVwap,
      );
      expect(anchoredVwap.availability, IndicatorAvailability.unavailable);
      expect(anchoredVwap.reason, '비정상 OHLCV 데이터 포함');

      final adxDmi = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.adxDmi,
      );
      expect(adxDmi.availability, IndicatorAvailability.unavailable);
      expect(adxDmi.reason, '비정상 OHLC 데이터 포함');

      final obv = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.onBalanceVolume,
      );
      expect(obv.availability, IndicatorAvailability.unavailable);
      expect(obv.reason, '비정상 OHLCV 데이터 포함');

      final volumeProfile = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.volumeProfile,
      );
      expect(volumeProfile.availability, IndicatorAvailability.unavailable);
      expect(volumeProfile.reason, '비정상 OHLCV 데이터 포함');
    });

    test('Volume Profile rejects negative volume as malformed OHLCV', () {
      final statuses = calculateIndicatorStatuses(
        bars: _negativeVolumeBars(),
        benchmarkBars: const [],
      );

      final volumeProfile = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.volumeProfile,
      );

      expect(volumeProfile.availability, IndicatorAvailability.unavailable);
      expect(volumeProfile.reason, '비정상 OHLCV 데이터 포함');
    });

    test('P0 indicators expose explicit unavailable states', () {
      final tooShort = calculateIndicatorStatuses(
        bars: _trendBars(count: 19, startClose: 10, step: 0.2),
        benchmarkBars: const [],
      );
      for (final family in [
        IndicatorFamily.anchoredVwap,
        IndicatorFamily.onBalanceVolume,
        IndicatorFamily.volumeProfile,
      ]) {
        final status = tooShort.singleWhere((item) => item.family == family);
        expect(status.availability, IndicatorAvailability.unavailable);
        expect(status.reason, contains('20개 필요'));
        expect(status.compactDecision.blockerRiskMetric.value, status.reason);
      }

      final adxShort = calculateIndicatorStatuses(
        bars: _trendBars(count: 27, startClose: 10, step: 0.2),
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.adxDmi);
      expect(adxShort.availability, IndicatorAvailability.unavailable);
      expect(adxShort.reason, contains('28개 필요'));

      final zeroVolume = _trendBars(
        count: 30,
        startClose: 10,
        step: 0.2,
        volume: 0,
      );
      final zeroVolumeStatuses = calculateIndicatorStatuses(
        bars: zeroVolume,
        benchmarkBars: const [],
      );
      expect(
        zeroVolumeStatuses
            .singleWhere((item) => item.family == IndicatorFamily.anchoredVwap)
            .availability,
        IndicatorAvailability.unavailable,
      );
      final profile = zeroVolumeStatuses.singleWhere(
        (item) => item.family == IndicatorFamily.volumeProfile,
      );
      expect(profile.availability, IndicatorAvailability.unavailable);
      expect(profile.reason, contains('일봉 Volume Profile 근사용 거래량 없음'));

      final negativeVolume = _trendBars(
        count: 30,
        startClose: 10,
        step: 0.2,
        volume: -1,
      );
      final obv = calculateIndicatorStatuses(
        bars: negativeVolume,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.onBalanceVolume);
      expect(obv.availability, IndicatorAvailability.unavailable);
      expect(obv.reason, '비정상 OHLCV 데이터 포함');
    });
  });
}

List<MarketChartBar> _trendBars({
  required int count,
  required double startClose,
  required double step,
  int? volume,
}) {
  return [
    for (var index = 0; index < count; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: startClose + index * step - 0.15,
        high: startClose + index * step + 0.55,
        low: startClose + index * step - 0.45,
        close: startClose + index * step,
        volume: volume ?? 500000 + index * 1000,
      ),
  ];
}

List<MarketChartBar> _macdCrossUpBars() {
  final closes = <double>[
    for (var index = 0; index < 40; index += 1) 100 - index * 0.7,
    130,
  ];
  return [
    for (var index = 0; index < closes.length; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: closes[index] - 0.2,
        high: closes[index] + 0.6,
        low: closes[index] - 0.6,
        close: closes[index],
        volume: 500000 + index * 1000,
      ),
  ];
}

List<MarketChartBar> _rsiMomentumBars() {
  final closes = <double>[
    100,
    101.2,
    100.6,
    102.0,
    101.4,
    103.1,
    102.3,
    104.4,
    103.2,
    105.6,
    104.9,
    106.3,
    105.7,
    107.1,
    106.2,
    108.0,
    107.4,
    109.3,
    108.2,
    110.0,
    109.1,
    111.4,
    110.7,
    112.6,
    111.8,
    113.9,
    112.7,
    114.8,
    113.6,
    115.7,
    116.4,
    117.6,
    116.9,
    118.8,
    120.2,
    119.4,
  ];
  return [
    for (var index = 0; index < closes.length; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: closes[index] - 0.25,
        high: closes[index] + 0.65,
        low: closes[index] - 0.65,
        close: closes[index],
        volume: 500000 + index * 1000,
      ),
  ];
}

List<MarketChartBar> _bollingerExpansionBars() {
  final closes = <double>[
    100,
    100.3,
    100.1,
    100.5,
    100.2,
    100.7,
    100.4,
    100.9,
    100.6,
    101.0,
    101.2,
    101.1,
    101.4,
    101.6,
    101.7,
    101.9,
    102.1,
    102.4,
    102.7,
    103.0,
    104.6,
    106.8,
    109.4,
  ];
  return [
    for (var index = 0; index < closes.length; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: closes[index] - 0.25,
        high: closes[index] + 0.7,
        low: closes[index] - 0.7,
        close: closes[index],
        volume: 500000 + index * 1000,
      ),
  ];
}

List<MarketChartBar> _ichimokuBullishBars() {
  return [
    for (var index = 0; index < 90; index += 1)
      () {
        final close = 40.0 + index * 0.72 + (index % 5) * 0.08;
        return MarketChartBar(
          time: _tradingDate(index),
          open: close - 0.28,
          high: close + 0.9 + (index % 3) * 0.05,
          low: close - 0.85 - (index % 4) * 0.04,
          close: close,
          volume: 600000 + index * 1200,
        );
      }(),
  ];
}

List<double> _emaForTest(List<double> values, int period) {
  final multiplier = 2 / (period + 1);
  var current = values.first;
  final series = <double>[];
  for (final value in values) {
    current = (value - current) * multiplier + current;
    series.add(current);
  }
  return series;
}

_BollingerOracle _bollingerForTest(
  List<double> closes, {
  required int latestIndex,
}) {
  const period = 20;
  const multiplier = 2.0;
  final window = closes.sublist(latestIndex - period + 1, latestIndex + 1);
  final basis = window.reduce((sum, value) => sum + value) / period;
  final variance =
      window
          .map((value) {
            final delta = value - basis;
            return delta * delta;
          })
          .reduce((sum, value) => sum + value) /
      period;
  final deviation = math.sqrt(variance);
  final upper = basis + deviation * multiplier;
  final lower = basis - deviation * multiplier;
  final width = upper - lower;
  final percentB = width == 0 ? 0.5 : (closes[latestIndex] - lower) / width;
  final bandwidthPct = basis == 0 ? 0.0 : width / basis * 100;
  return _BollingerOracle(
    basis: basis,
    upper: upper,
    lower: lower,
    deviation: deviation,
    bandwidthPct: bandwidthPct,
    percentB: percentB,
  );
}

_IchimokuOracle _ichimokuForTest(
  List<MarketChartBar> bars, {
  required int latestIndex,
}) {
  const displacement = 26;
  final visibleIndex = latestIndex - displacement;
  final conversion = _midpointForTest(
    bars,
    latestIndex: latestIndex,
    period: 9,
  );
  final base = _midpointForTest(bars, latestIndex: latestIndex, period: 26);
  final leadingSpanA = (conversion + base) / 2;
  final leadingSpanB = _midpointForTest(
    bars,
    latestIndex: latestIndex,
    period: 52,
  );
  final visibleConversion = _midpointForTest(
    bars,
    latestIndex: visibleIndex,
    period: 9,
  );
  final visibleBase = _midpointForTest(
    bars,
    latestIndex: visibleIndex,
    period: 26,
  );
  final visibleSpanA = (visibleConversion + visibleBase) / 2;
  final visibleSpanB = _midpointForTest(
    bars,
    latestIndex: visibleIndex,
    period: 52,
  );
  return _IchimokuOracle(
    conversion: conversion,
    base: base,
    leadingSpanA: leadingSpanA,
    leadingSpanB: leadingSpanB,
    visibleSpanA: visibleSpanA,
    visibleSpanB: visibleSpanB,
    cloudTop: math.max(visibleSpanA, visibleSpanB),
    cloudBottom: math.min(visibleSpanA, visibleSpanB),
    laggingComparisonClose: bars[latestIndex - displacement].close,
  );
}

double _midpointForTest(
  List<MarketChartBar> bars, {
  required int latestIndex,
  required int period,
}) {
  final window = bars.sublist(latestIndex - period + 1, latestIndex + 1);
  final high = window
      .map((bar) => bar.high)
      .reduce((left, right) => left > right ? left : right);
  final low = window
      .map((bar) => bar.low)
      .reduce((left, right) => left < right ? left : right);
  return (high + low) / 2;
}

_RsiOracle _rsiForTest(List<double> closes, int period) {
  final values = List<double>.filled(closes.length, double.nan);
  final gains = <double>[];
  final losses = <double>[];
  for (var index = 1; index < closes.length; index += 1) {
    final change = closes[index] - closes[index - 1];
    gains.add(change > 0 ? change : 0);
    losses.add(change < 0 ? -change : 0);
  }
  var averageGain =
      gains.take(period).reduce((sum, value) => sum + value) / period;
  var averageLoss =
      losses.take(period).reduce((sum, value) => sum + value) / period;
  values[period] = _rsiFromAverageForTest(averageGain, averageLoss);
  for (var index = period; index < gains.length; index += 1) {
    averageGain = ((averageGain * (period - 1)) + gains[index]) / period;
    averageLoss = ((averageLoss * (period - 1)) + losses[index]) / period;
    values[index + 1] = _rsiFromAverageForTest(averageGain, averageLoss);
  }
  return _RsiOracle(
    values: values,
    averageGain: averageGain,
    averageLoss: averageLoss,
  );
}

double _rsiFromAverageForTest(double averageGain, double averageLoss) {
  if (averageGain == 0 && averageLoss == 0) return 50;
  if (averageLoss == 0) return 100;
  if (averageGain == 0) return 0;
  final rs = averageGain / averageLoss;
  return 100 - (100 / (1 + rs));
}

List<double> _stochRsiForTest(List<double> rsiSeries, int period) {
  return [
    for (var index = 0; index < rsiSeries.length; index += 1)
      if (index < period - 1)
        double.nan
      else
        () {
          final window = rsiSeries
              .sublist(index - period + 1, index + 1)
              .where((value) => value.isFinite && !value.isNaN)
              .toList();
          if (window.length < period) return double.nan;
          final low = window.reduce(
            (left, right) => left < right ? left : right,
          );
          final high = window.reduce(
            (left, right) => left > right ? left : right,
          );
          if (high == low) return 50.0;
          return ((rsiSeries[index] - low) / (high - low) * 100).clamp(
            0.0,
            100.0,
          );
        }(),
  ];
}

List<double> _smaNullableForTest(List<double> values, int period) {
  return [
    for (var index = 0; index < values.length; index += 1)
      if (index < period - 1)
        double.nan
      else
        () {
          final window = values
              .sublist(index - period + 1, index + 1)
              .where((value) => value.isFinite && !value.isNaN)
              .toList();
          if (window.length < period) return double.nan;
          return window.reduce((sum, value) => sum + value) / period;
        }(),
  ];
}

final class _RsiOracle {
  const _RsiOracle({
    required this.values,
    required this.averageGain,
    required this.averageLoss,
  });

  final List<double> values;
  final double averageGain;
  final double averageLoss;
}

final class _BollingerOracle {
  const _BollingerOracle({
    required this.basis,
    required this.upper,
    required this.lower,
    required this.deviation,
    required this.bandwidthPct,
    required this.percentB,
  });

  final double basis;
  final double upper;
  final double lower;
  final double deviation;
  final double bandwidthPct;
  final double percentB;
}

final class _IchimokuOracle {
  const _IchimokuOracle({
    required this.conversion,
    required this.base,
    required this.leadingSpanA,
    required this.leadingSpanB,
    required this.visibleSpanA,
    required this.visibleSpanB,
    required this.cloudTop,
    required this.cloudBottom,
    required this.laggingComparisonClose,
  });

  final double conversion;
  final double base;
  final double leadingSpanA;
  final double leadingSpanB;
  final double visibleSpanA;
  final double visibleSpanB;
  final double cloudTop;
  final double cloudBottom;
  final double laggingComparisonClose;
}

List<MarketChartBar> _variableVolumeAnchoredVwapBars() {
  return [
    for (var index = 0; index < 20; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: index == 19 ? 120 : 100,
        high: index == 19 ? 120 : 100,
        low: index == 19 ? 120 : 100,
        close: index == 19 ? 120 : 100,
        volume: index == 19 ? 10000 : 100,
      ),
  ];
}

List<MarketChartBar> _monthlyAutoAnchoredVwapBars() {
  return [
    for (var index = 0; index < 15; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 1, 5 + index),
        open: 100,
        high: 100,
        low: 100,
        close: 100,
        volume: 100,
      ),
    for (var index = 0; index < 5; index += 1)
      () {
        final price = 10.0 + index * 10;
        return MarketChartBar(
          time: DateTime.utc(2026, 2, 2 + index),
          open: price,
          high: price,
          low: price,
          close: price,
          volume: 100,
        );
      }(),
  ];
}

List<MarketChartBar> _profileBars() {
  return [
    for (var index = 0; index < 30; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: 20 + (index % 10) * 0.4,
        high: 20.8 + (index % 10) * 0.4,
        low: 19.6 + (index % 10) * 0.4,
        close: 20.2 + (index % 10) * 0.4,
        volume: index % 10 == 4 ? 2000000 : 500000 + index * 1000,
      ),
  ];
}

List<MarketChartBar> _splitNodeProfileBars() {
  final bars = <MarketChartBar>[];
  for (var index = 0; index < 4; index += 1) {
    bars.add(
      MarketChartBar(
        time: _tradingDate(index),
        open: 10,
        high: 10.4,
        low: 9.6,
        close: 10,
        volume: 1000,
      ),
    );
  }
  for (var index = 4; index < 24; index += 1) {
    final price = 25 + (index - 4) * 2.6;
    bars.add(
      MarketChartBar(
        time: _tradingDate(index),
        open: price,
        high: price + 0.4,
        low: price - 0.4,
        close: price,
        volume: 300,
      ),
    );
  }
  for (var index = 24; index < 28; index += 1) {
    bars.add(
      MarketChartBar(
        time: _tradingDate(index),
        open: 110,
        high: 110.4,
        low: 109.6,
        close: 110,
        volume: 1000,
      ),
    );
  }
  return bars;
}

List<MarketChartBar> _handAllocatedProfileBars() {
  return [
    for (var index = 0; index < 19; index += 1)
      MarketChartBar(
        time: _tradingDate(index),
        open: 7,
        high: 13,
        low: 1,
        close: 5,
        volume: 12,
      ),
    MarketChartBar(
      time: _tradingDate(19),
      open: 5.5,
      high: 5.500001,
      low: 5.499999,
      close: 5.5,
      volume: 120,
    ),
  ];
}

List<MarketChartBar> _obvDivergenceBars() {
  var close = 20.0;
  return [
    for (var index = 0; index < 30; index += 1)
      () {
        final isFinalBreakout = index == 29;
        final isHeavyDownDay = index.isOdd && !isFinalBreakout;
        close += isFinalBreakout
            ? 2.0
            : isHeavyDownDay
            ? -0.2
            : 1.0;
        return MarketChartBar(
          time: _tradingDate(index),
          open: close - 0.1,
          high: close + 0.5,
          low: close - 0.5,
          close: close,
          volume: isHeavyDownDay ? 10000 : 100,
        );
      }(),
  ];
}

List<MarketChartBar> _malformedOhlcBars() {
  final bars = _trendBars(count: 30, startClose: 10, step: 0.2);
  return [
    ...bars.take(29),
    MarketChartBar(
      time: bars.last.time,
      open: bars.last.open,
      high: bars.last.low - 0.1,
      low: bars.last.low,
      close: bars.last.close,
      volume: bars.last.volume,
    ),
  ];
}

List<MarketChartBar> _negativeVolumeBars() {
  final bars = _trendBars(count: 30, startClose: 10, step: 0.2);
  return [
    ...bars.take(29),
    MarketChartBar(
      time: bars.last.time,
      open: bars.last.open,
      high: bars.last.high,
      low: bars.last.low,
      close: bars.last.close,
      volume: -1,
    ),
  ];
}

DateTime _tradingDate(int index) {
  final firstMonday = DateTime.utc(2026, 1, 5);
  return firstMonday.add(Duration(days: (index ~/ 5) * 7 + index % 5));
}
