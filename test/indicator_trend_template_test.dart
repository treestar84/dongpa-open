import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('Trend Template indicator', () {
    test('reports a buy-side status when Minervini-style criteria pass', () {
      final bars = _trendTemplateBars();
      final benchmarkBars = _benchmarkBars(count: bars.length);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmarkBars,
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.strongBuy);
      expect(status.metrics['trendTemplatePassed'], 8);
      expect(status.metrics['trendTemplateTotal'], 8);
      expect(status.metrics['trendTemplateFailed'], 0);
      expect(status.metrics['trendTemplatePrimaryBlocker'], 0);
      for (var index = 1; index <= 8; index += 1) {
        expect(
          status.metrics['trendTemplateCondition$index'],
          1,
          reason: 'condition $index should pass',
        );
      }
      expect(status.metrics['trendTemplatePriceAboveSma50'], 1);
      expect(status.metrics['trendTemplatePriceAboveSma150'], 1);
      expect(status.metrics['trendTemplatePriceAboveSma200'], 1);
      expect(status.metrics['trendTemplateSma150AboveSma200'], 1);
      expect(status.metrics['trendTemplateSma200Rising'], 1);
      expect(status.metrics['trendTemplateNear52wHigh'], 1);
      expect(status.metrics['trendTemplateWithin25PercentHigh'], 1);
      expect(status.metrics['trendTemplateAbove52wLow30'], 1);
      expect(status.metrics['trendTemplateRsConfirmed'], 1);
      expect(status.metrics['close'], closeTo(bars.last.close, 1e-12));
      expect(status.metrics['sma50'], closeTo(_sma(bars, 50), 1e-12));
      expect(status.metrics['sma150'], closeTo(_sma(bars, 150), 1e-12));
      expect(status.metrics['sma200'], closeTo(_sma(bars, 200), 1e-12));
      expect(status.metrics['high52w'], closeTo(_high(bars, 252), 1e-12));
      expect(status.metrics['low52w'], closeTo(_low(bars, 252), 1e-12));
      expect(status.metrics['trendTemplateLowPlus30'], closeTo(55.38, 1e-12));
      expect(status.metrics['trendTemplateHigh75'], closeTo(118.1625, 1e-12));
      expect(status.metrics['trendTemplateRsLine'], isNotNull);
      expect(status.metrics['trendTemplateRsAverage'], isNotNull);
      expect(status.metrics['trendTemplateRsSlope'], greaterThan(0));
      expect(
        status.metrics['trendTemplateSma200Slope'],
        closeTo(_sma(bars, 200) - _priorSma200(bars), 1e-12),
      );
      expect(
        status.metrics['trendTemplateSma200SlopePct'],
        closeTo(((_sma(bars, 200) / _priorSma200(bars)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplateMaStackSpreadPct'],
        closeTo(((_sma(bars, 50) / _sma(bars, 200)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplateCloseToSma50Pct'],
        closeTo(((bars.last.close / _sma(bars, 50)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplateCloseToSma150Pct'],
        closeTo(((bars.last.close / _sma(bars, 150)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplateCloseToSma200Pct'],
        closeTo(((bars.last.close / _sma(bars, 200)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplateSma150ToSma200Pct'],
        closeTo(((_sma(bars, 150) / _sma(bars, 200)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplate52wPositionPercent'],
        closeTo(
          _rangePosition(
            value: bars.last.close,
            low: _low(bars, 252),
            high: _high(bars, 252),
          ),
          1e-12,
        ),
      );
      expect(
        status.metrics['trendTemplate52wDrawdownPct'],
        closeTo(((bars.last.close / _high(bars, 252)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplate52wHighDistancePct'],
        closeTo(((_high(bars, 252) / bars.last.close) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics['trendTemplateLow52AdvancePct'],
        closeTo(((bars.last.close / _low(bars, 252)) - 1) * 100, 1e-12),
      );
      expect(
        status.metrics.containsKey('trendTemplate52wLowDistancePct'),
        isFalse,
      );
      expect(status.metrics['trendTemplateRsDistance'], isNotNull);
      expect(status.metrics['trendTemplateRsDistancePct'], isNotNull);
      expect(
        status.metrics['trendTemplateStage2QualityScore'],
        greaterThan(80),
      );
      expect(
        status.metrics['trendTemplateStage2QualityScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'trendTemplateStage2ConditionScore',
            'trendTemplateStage2Sma200SlopeScore',
            'trendTemplateStage2MaStackScore',
            'trendTemplateStage2CloseMaScore',
            'trendTemplateStage2RangeScore',
            'trendTemplateStage2RsScore',
          ]),
          1e-12,
        ),
      );
      expect(
        status.metrics['trendTemplateStage2FailureRiskScore'],
        lessThan(20),
      );
      expect(
        status.metrics['trendTemplateStage2FailureRiskScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'trendTemplateFailureConditionRisk',
            'trendTemplateFailureSma200SlopeRisk',
            'trendTemplateFailureCloseSma50Risk',
            'trendTemplateFailureCloseSma200Risk',
            'trendTemplateFailureHigh52DrawdownRisk',
            'trendTemplateFailureLowPlus30Risk',
            'trendTemplateFailureHigh75Risk',
            'trendTemplateFailureRsDistanceRisk',
            'trendTemplateFailureRsSlopeRisk',
          ]),
          1e-12,
        ),
      );
      expect(
        status.metrics['trendTemplateBaseHigh20'],
        closeTo(_high(bars, 20), 1e-12),
      );
      expect(
        status.metrics['trendTemplateBaseLow20'],
        closeTo(_low(bars, 20), 1e-12),
      );
      expect(
        status.metrics['trendTemplateBaseRange20Pct'],
        closeTo(_rangePct(high: _high(bars, 20), low: _low(bars, 20)), 1e-12),
      );
      expect(
        status.metrics['trendTemplateBaseRange50Pct'],
        closeTo(_rangePct(high: _high(bars, 50), low: _low(bars, 50)), 1e-12),
      );
      expect(
        status.metrics['trendTemplateBaseContractionPct'],
        closeTo(_baseContractionPct(bars), 1e-12),
      );
      expect(
        status.metrics['trendTemplateBasePositionPct'],
        closeTo(
          _rangePosition(
            value: bars.last.close,
            low: _low(bars, 20),
            high: _high(bars, 20),
          ),
          1e-12,
        ),
      );
      expect(
        status.metrics['trendTemplateVolumeAverage20'],
        closeTo(_averageVolume(bars, 20), 1e-12),
      );
      expect(
        status.metrics['trendTemplateVolumeAverage50'],
        closeTo(_averageVolume(bars, 50), 1e-12),
      );
      expect(
        status.metrics['trendTemplateLatestVolumeRatio'],
        closeTo(bars.last.volume / _averageVolume(bars, 20), 1e-12),
      );
      expect(status.metrics['trendTemplateUpDownVolumeRatio'], 3);
      expect(
        status.metrics['trendTemplateVolumeDryUpPct'],
        closeTo(
          ((_averageVolume(bars, 5) / _averageVolume(bars, 50)) - 1) * 100,
          1e-12,
        ),
      );
      expect(
        status.metrics['trendTemplateBreakoutHigh10'],
        closeTo(_priorHigh(bars, 10), 1e-12),
      );
      expect(
        status.metrics['trendTemplateBreakoutMarginPct'],
        closeTo(((bars.last.close / _priorHigh(bars, 10)) - 1) * 100, 1e-12),
      );
      expect(status.metrics['trendTemplateBreakout10d'], 0);
      expect(
        status.metrics['trendTemplateVolumeAccumulationScore'],
        greaterThan(70),
      );
      expect(
        status.metrics['trendTemplateVolumeAccumulationScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'trendTemplateVolumeUpDownScore',
            'trendTemplateVolumeSetupScore',
            'trendTemplateVolumeBreakoutScore',
            'trendTemplateVolumePriceDirectionScore',
          ]),
          1e-12,
        ),
      );
      expect(
        status.metrics['trendTemplateBaseReadinessScore'],
        closeTo(_baseReadinessScore(status.metrics), 1e-12),
      );
      expect(
        status.metrics['trendTemplateBaseReadinessScore'],
        closeTo(
          _sumMetrics(status.metrics, const [
            'trendTemplateBaseHighPositionScore',
            'trendTemplateBaseDrawdownScore',
            'trendTemplateBaseSma50SupportScore',
            'trendTemplateBaseTightRangeScore',
            'trendTemplateBaseContractionScore',
            'trendTemplateBaseDryUpScore',
            'trendTemplateBaseBreakoutProximityScore',
          ]),
          1e-12,
        ),
      );
      expect(
        status.metrics['trendTemplateBaseReadinessScore'],
        greaterThan(40),
      );
      expect(status.reason, contains('Stage 2 품질'));
      expect(status.reason, contains('실패위험'));
      expect(status.reason, contains('8/8'));
      expect(status.reason, contains('모든 조건 통과'));
      expect(status.compactDecision.stateOrScore, isNotEmpty);
      expect(status.compactDecision.primaryMetric.value, contains('8/8'));
      expect(status.compactDecision.confirmationMetric.value, contains('RS'));
      expect(
        status.compactDecision.blockerRiskMetric.value,
        contains('모든 조건 통과'),
      );
    });

    test('reports unavailable until the 52-week window is available', () {
      final bars = _trendTemplateBars().take(251).toList();
      final benchmarkBars = _benchmarkBars(count: bars.length);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmarkBars,
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('252개 필요'));
    });

    test('reports unavailable when benchmark data is missing', () {
      final bars = _trendTemplateBars();

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('벤치마크 데이터 없음'));
    });

    test('reports unavailable when benchmark dates do not align', () {
      final bars = _trendTemplateBars();
      final benchmarkBars = [
        for (final bar in _benchmarkBars(count: bars.length))
          MarketChartBar(
            time: bar.time.add(const Duration(hours: 12)),
            open: bar.open,
            high: bar.high,
            low: bar.low,
            close: bar.close,
            volume: bar.volume,
          ),
      ];

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmarkBars,
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('정렬된 벤치마크 데이터 부족'));
      expect(status.reason, contains('50개 필요'));
    });

    test('reports unavailable when target chart data is non-finite', () {
      final bars = [..._trendTemplateBars()];
      final badBar = bars.last;
      bars[bars.length - 1] = MarketChartBar(
        time: badBar.time,
        open: badBar.open,
        high: badBar.high,
        low: badBar.low,
        close: double.nan,
        volume: badBar.volume,
      );

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: _benchmarkBars(count: bars.length),
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('비정상 차트 데이터 포함'));
    });

    test(
      'reports unavailable when benchmark close is non-finite or non-positive',
      () {
        final bars = _trendTemplateBars();
        for (final badClose in [double.infinity, 0.0]) {
          final benchmarkBars = [..._benchmarkBars(count: bars.length)];
          final badBenchmark = benchmarkBars.last;
          benchmarkBars[benchmarkBars.length - 1] = MarketChartBar(
            time: badBenchmark.time,
            open: badBenchmark.open,
            high: badBenchmark.high,
            low: badBenchmark.low,
            close: badClose,
            volume: badBenchmark.volume,
          );

          final status = calculateIndicatorStatuses(
            bars: bars,
            benchmarkBars: benchmarkBars,
          ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

          expect(status.availability, IndicatorAvailability.unavailable);
          expect(status.reason, contains('비정상 벤치마크 데이터 포함'));
        }
      },
    );

    test('downgrades when the 200-day average is not rising', () {
      final bars = _flatLongTermBars();
      final benchmarkBars = _benchmarkBars(count: bars.length);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmarkBars,
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['trendTemplatePassed'], lessThan(8));
      expect(status.metrics['trendTemplateFailed'], greaterThan(0));
      expect(status.metrics['trendTemplateSma200Rising'], 0);
      expect(status.metrics['trendTemplatePrimaryBlocker'], 3);
      expect(status.state, isNot(IndicatorSignalState.strongBuy));
      expect(status.reason, contains('200일선 상승'));
      expect(
        status.compactDecision.blockerRiskMetric.value,
        contains('200일선 상승'),
      );
    });

    test('requires the close to be at least 30 percent above 52-week low', () {
      final bars = _nearLowTrendTemplateBars();
      final benchmarkBars = _benchmarkBars(count: bars.length);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmarkBars,
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['trendTemplatePassed'], 7);
      expect(status.metrics['trendTemplateFailed'], 1);
      expect(status.metrics['trendTemplateCondition6'], 0);
      expect(status.metrics['trendTemplateAbove52wLow30'], 0);
      expect(status.metrics['trendTemplatePrimaryBlocker'], 6);
      expect(status.metrics['trendTemplateCondition7'], 1);
      expect(status.metrics['trendTemplateNear52wHigh'], 1);
      expect(status.state, IndicatorSignalState.buy);
      expect(status.reason, contains('52주 위치'));
    });

    test('requires RS line to be above average and rising', () {
      final bars = _trendTemplateBars();
      final benchmarkBars = _benchmarkBars(count: bars.length, step: 1.2);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: benchmarkBars,
      ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['trendTemplateCondition8'], 0);
      expect(status.metrics['trendTemplatePassed'], 7);
      expect(status.metrics['trendTemplateFailed'], 1);
      expect(status.metrics['trendTemplateRsConfirmed'], 0);
      expect(status.metrics['trendTemplatePrimaryBlocker'], 8);
      expect(status.metrics['trendTemplateRsLine'], isNotNull);
      expect(status.metrics['trendTemplateRsAverage'], isNotNull);
      expect(status.state, IndicatorSignalState.buy);
      expect(status.reason, contains('RS 상대강도'));
      expect(status.metrics['trendTemplateRsSlope'], lessThan(0));
      expect(
        status.metrics['trendTemplateStage2FailureRiskScore'],
        greaterThan(0),
      );
    });

    test(
      'keeps volume profile when stale zero volume is outside recent window',
      () {
        final bars = [..._trendTemplateBars()];
        final stale = bars.first;
        bars[0] = MarketChartBar(
          time: stale.time,
          open: stale.open,
          high: stale.high,
          low: stale.low,
          close: stale.close,
          volume: 0,
        );

        final status = calculateIndicatorStatuses(
          bars: bars,
          benchmarkBars: _benchmarkBars(count: bars.length),
        ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

        expect(status.availability, IndicatorAvailability.available);
        expect(status.metrics['trendTemplateVolumeAverage20'], isNotNull);
        expect(
          status.metrics['trendTemplateVolumeAccumulationScore'],
          isNotNull,
        );
      },
    );

    test('keeps breakout profile when recent volume is unusable', () {
      for (final badVolume in [0, -1]) {
        final bars = [..._trendTemplateBars()];
        final recent = bars.last;
        bars[bars.length - 1] = MarketChartBar(
          time: recent.time,
          open: recent.open,
          high: recent.high,
          low: recent.low,
          close: recent.close,
          volume: badVolume,
        );

        final status = calculateIndicatorStatuses(
          bars: bars,
          benchmarkBars: _benchmarkBars(count: bars.length),
        ).singleWhere((item) => item.family == IndicatorFamily.trendTemplate);

        expect(status.availability, IndicatorAvailability.available);
        expect(status.metrics['trendTemplateVolumeAverage20'], isNull);
        expect(status.metrics['trendTemplateVolumeAverage50'], isNull);
        expect(status.metrics['trendTemplateLatestVolumeRatio'], isNull);
        expect(status.metrics['trendTemplateVolumeDryUpPct'], isNull);
        expect(
          status.metrics['trendTemplateBreakoutHigh10'],
          closeTo(_priorHigh(bars, 10), 1e-12),
        );
        expect(
          status.metrics['trendTemplateBreakoutMarginPct'],
          closeTo(((bars.last.close / _priorHigh(bars, 10)) - 1) * 100, 1e-12),
        );
        expect(status.metrics['trendTemplateBreakout10d'], 0);
        expect(status.metrics['trendTemplateVolumeAccumulationScore'], isNull);
        expect(
          status.metrics['trendTemplateBaseReadinessScore'],
          isA<double>().having((value) => value.isFinite, 'isFinite', isTrue),
        );
      }
    });
  });
}

List<MarketChartBar> _trendTemplateBars() {
  return [
    for (var index = 0; index < 260; index += 1)
      _bar(
        index,
        close: 40 + index * 0.45,
        high: 41 + index * 0.45,
        low: 39 + index * 0.45,
      ),
  ];
}

List<MarketChartBar> _flatLongTermBars() {
  return [
    for (var index = 0; index < 260; index += 1)
      _bar(index, close: 100, high: 130, low: 80),
  ];
}

List<MarketChartBar> _nearLowTrendTemplateBars() {
  return [
    for (var index = 0; index < 260; index += 1)
      _bar(
        index,
        close: index == 259 ? 128 : 100 + index * 0.10,
        high: index == 259 ? 160 : 101 + index * 0.10,
        low: index == 0 ? 100 : 100 + index * 0.08,
      ),
  ];
}

List<MarketChartBar> _benchmarkBars({required int count, double step = 0.05}) {
  return [
    for (var index = 0; index < count; index += 1)
      _bar(
        index,
        close: 100 + index * step,
        high: 101 + index * step,
        low: 99 + index * step,
      ),
  ];
}

MarketChartBar _bar(
  int index, {
  required double close,
  required double high,
  required double low,
}) {
  return MarketChartBar(
    time: DateTime.utc(2025, 1, 2).add(Duration(days: index)),
    open: close - 0.2,
    high: high,
    low: low,
    close: close,
    volume: 1000000 + index * 1000,
  );
}

double _sma(List<MarketChartBar> bars, int period) {
  final window = bars.sublist(bars.length - period);
  return window.map((bar) => bar.close).reduce((left, right) => left + right) /
      window.length;
}

double _priorSma200(List<MarketChartBar> bars) {
  return _sma(bars.sublist(0, bars.length - 20), 200);
}

double _averageVolume(List<MarketChartBar> bars, int period) {
  final window = bars.sublist(bars.length - period);
  return window.map((bar) => bar.volume).reduce((left, right) => left + right) /
      period;
}

double _priorHigh(List<MarketChartBar> bars, int period) {
  final window = bars.sublist(bars.length - period - 1, bars.length - 1);
  return window
      .map((bar) => bar.high)
      .reduce((left, right) => left > right ? left : right);
}

double _high(List<MarketChartBar> bars, int period) {
  return bars
      .sublist(bars.length - period)
      .map((bar) => bar.high)
      .reduce((left, right) => left > right ? left : right);
}

double _low(List<MarketChartBar> bars, int period) {
  return bars
      .sublist(bars.length - period)
      .map((bar) => bar.low)
      .reduce((left, right) => left < right ? left : right);
}

double _rangePosition({
  required double value,
  required double low,
  required double high,
}) {
  return ((value - low) / (high - low)) * 100;
}

double _rangePct({required double high, required double low}) {
  return ((high / low) - 1) * 100;
}

double _baseContractionPct(List<MarketChartBar> bars) {
  final range20 = _rangePct(high: _high(bars, 20), low: _low(bars, 20));
  final range50 = _rangePct(high: _high(bars, 50), low: _low(bars, 50));
  return (1 - (range20 / range50)) * 100;
}

double _baseReadinessScore(Map<String, double> metrics) {
  final high52Position = metrics['trendTemplate52wPositionPercent'];
  final high52Drawdown = metrics['trendTemplate52wDrawdownPct'];
  final closeToSma50 = metrics['trendTemplateCloseToSma50Pct'];
  final baseRange = metrics['trendTemplateBaseRange20Pct'];
  final contraction = metrics['trendTemplateBaseContractionPct'];
  final dryUp = metrics['trendTemplateVolumeDryUpPct'];
  final breakoutMargin = metrics['trendTemplateBreakoutMarginPct'];
  final breakout10d = metrics['trendTemplateBreakout10d'];
  final highPositionScore = (((high52Position ?? 0) - 75) / 20 * 100).clamp(
    0.0,
    100.0,
  );
  final drawdownScore = high52Drawdown == null
      ? 0.0
      : ((15 - (-high52Drawdown)) / 15 * 100).clamp(0.0, 100.0);
  final sma50SupportScore = closeToSma50 == null
      ? 0.0
      : closeToSma50 < 0
      ? 0.0
      : closeToSma50 <= 8
      ? 100.0
      : closeToSma50 <= 15
      ? ((15 - closeToSma50) / 7 * 100).clamp(0.0, 100.0)
      : 0.0;
  final tightRangeScore = baseRange == null
      ? 0.0
      : ((18 - baseRange) / 12 * 100).clamp(0.0, 100.0);
  final contractionScore = ((contraction ?? 0) / 45 * 100).clamp(0.0, 100.0);
  final dryUpScore = dryUp == null
      ? 0.0
      : dryUp <= -20
      ? 100.0
      : dryUp <= -10
      ? 75.0
      : dryUp <= 0
      ? 45.0
      : 15.0;
  final breakoutProximityScore = breakout10d == 1.0
      ? 100.0
      : ((((breakoutMargin ?? -8.0) + 5.0) / 5.0) * 100).clamp(0.0, 100.0);
  return (highPositionScore * 0.16) +
      (drawdownScore * 0.12) +
      (sma50SupportScore * 0.14) +
      (tightRangeScore * 0.16) +
      (contractionScore * 0.16) +
      (dryUpScore * 0.12) +
      (breakoutProximityScore * 0.14);
}

double _sumMetrics(Map<String, double> metrics, List<String> keys) {
  return keys.fold(0.0, (sum, key) => sum + metrics[key]!);
}
