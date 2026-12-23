import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

void main() {
  group('Overlay Tether Line parity', () {
    test('requires 50 daily bars for the TFS Tether midpoint', () {
      final status = calculateIndicatorStatuses(
        bars: _bars(count: 49),
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.overlays);

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('50개 필요'));
    });

    test('rejects malformed overlay OHLC input before range calculations', () {
      final cases = [
        _replaceLastBar(_bars(count: 55), close: double.nan),
        _replaceLastBar(_bars(count: 55), close: double.infinity),
        _replaceLastBar(_bars(count: 55), close: 0),
        _replaceLastBar(_bars(count: 55), high: 75, low: 80),
        _replaceLastBar(_bars(count: 55), low: double.nan),
        _replaceLastBar(_bars(count: 55), high: 110, close: 111),
        _replaceLastBar(_bars(count: 55), low: 95, open: 94),
      ];

      for (final bars in cases) {
        final status = calculateIndicatorStatuses(
          bars: bars,
          benchmarkBars: const [],
        ).singleWhere((item) => item.family == IndicatorFamily.overlays);

        expect(status.availability, IndicatorAvailability.unavailable);
        expect(status.reason, contains('비정상 차트 데이터 포함'));
      }
    });

    test('uses the 50 day high low midpoint instead of an EMA', () {
      final bars = _bars(count: 55);
      final recent50 = bars.sublist(bars.length - 50);
      final recent20 = bars.sublist(bars.length - 20);
      final signal50 = bars.sublist(bars.length - 51, bars.length - 1);
      final signal20 = bars.sublist(bars.length - 21, bars.length - 1);
      final previousSignal50 = bars.sublist(bars.length - 52, bars.length - 2);
      final previousSignal20 = bars.sublist(bars.length - 22, bars.length - 2);
      final recent50High = recent50.map((bar) => bar.high).reduce(_max);
      final recent50Low = recent50.map((bar) => bar.low).reduce(_min);
      final recent20High = recent20.map((bar) => bar.high).reduce(_max);
      final recent20Low = recent20.map((bar) => bar.low).reduce(_min);
      final signal50High = signal50.map((bar) => bar.high).reduce(_max);
      final signal50Low = signal50.map((bar) => bar.low).reduce(_min);
      final signal20High = signal20.map((bar) => bar.high).reduce(_max);
      final signal20Low = signal20.map((bar) => bar.low).reduce(_min);
      final previousSignal50High = previousSignal50
          .map((bar) => bar.high)
          .reduce(_max);
      final previousSignal50Low = previousSignal50
          .map((bar) => bar.low)
          .reduce(_min);
      final previousSignal20High = previousSignal20
          .map((bar) => bar.high)
          .reduce(_max);
      final previousSignal20Low = previousSignal20
          .map((bar) => bar.low)
          .reduce(_min);
      final expectedTether = (recent50High + recent50Low) / 2;
      final expectedDonchian = (recent20High + recent20Low) / 2;
      final expectedTetherWidth = recent50High - recent50Low;
      final expectedDonchianWidth = recent20High - recent20Low;
      final latest = bars.last.close;
      final previous = bars[bars.length - 2].close;
      final expectedDonchianPosition = _rangePosition(
        latest,
        high: signal20High,
        low: signal20Low,
      );
      final expectedTetherPosition = _rangePosition(
        latest,
        high: signal50High,
        low: signal50Low,
      );
      final expectedPreviousDonchianPosition = _rangePosition(
        previous,
        high: previousSignal20High,
        low: previousSignal20Low,
      );
      final expectedPreviousTetherPosition = _rangePosition(
        previous,
        high: previousSignal50High,
        low: previousSignal50Low,
      );
      final expectedDonchianDelta =
          expectedDonchianPosition - expectedPreviousDonchianPosition;
      final expectedTetherDelta =
          expectedTetherPosition - expectedPreviousTetherPosition;
      final expectedCompression = expectedDonchianWidth / expectedTetherWidth;

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.overlays);

      expect(status.availability, IndicatorAvailability.available);
      expect(status.metrics['tetherPeriod'], 50);
      expect(status.metrics['donchianPeriod'], 20);
      expect(status.metrics['tetherLine'], closeTo(expectedTether, 1e-12));
      expect(
        status.metrics['donchianMidpoint'],
        closeTo(expectedDonchian, 1e-12),
      );
      expect(status.metrics['tetherHigh'], closeTo(recent50High, 1e-12));
      expect(status.metrics['tetherLow'], closeTo(recent50Low, 1e-12));
      expect(
        status.metrics['tetherWidth'],
        closeTo(expectedTetherWidth, 1e-12),
      );
      expect(
        status.metrics['tetherPosition'],
        closeTo(expectedTetherPosition, 1e-12),
      );
      expect(
        status.metrics['previousTetherPosition'],
        closeTo(expectedPreviousTetherPosition, 1e-12),
      );
      expect(
        status.metrics['tetherPositionDelta'],
        closeTo(expectedTetherDelta, 1e-12),
      );
      expect(
        status.metrics['tetherDistance'],
        closeTo(latest - expectedTether, 1e-12),
      );
      expect(
        status.metrics['tetherUpperDistance'],
        closeTo(signal50High - latest, 1e-12),
      );
      expect(
        status.metrics['tetherLowerDistance'],
        closeTo(latest - signal50Low, 1e-12),
      );
      expect(
        status.metrics['tetherUpperDistancePct'],
        closeTo(
          ((signal50High - latest) / (signal50High - signal50Low)) * 100,
          1e-12,
        ),
      );
      expect(
        status.metrics['tetherLowerDistancePct'],
        closeTo(
          ((latest - signal50Low) / (signal50High - signal50Low)) * 100,
          1e-12,
        ),
      );
      expect(status.metrics['tetherBreakout'], 0);
      expect(status.metrics['donchianHigh'], closeTo(recent20High, 1e-12));
      expect(status.metrics['donchianLow'], closeTo(recent20Low, 1e-12));
      expect(
        status.metrics['donchianWidth'],
        closeTo(expectedDonchianWidth, 1e-12),
      );
      expect(
        status.metrics['donchianPosition'],
        closeTo(expectedDonchianPosition, 1e-12),
      );
      expect(
        status.metrics['previousDonchianPosition'],
        closeTo(expectedPreviousDonchianPosition, 1e-12),
      );
      expect(
        status.metrics['donchianPositionDelta'],
        closeTo(expectedDonchianDelta, 1e-12),
      );
      expect(
        status.metrics['donchianDistance'],
        closeTo(latest - expectedDonchian, 1e-12),
      );
      expect(
        status.metrics['donchianUpperDistance'],
        closeTo(signal20High - latest, 1e-12),
      );
      expect(
        status.metrics['donchianLowerDistance'],
        closeTo(latest - signal20Low, 1e-12),
      );
      expect(
        status.metrics['donchianUpperDistancePct'],
        closeTo(
          ((signal20High - latest) / (signal20High - signal20Low)) * 100,
          1e-12,
        ),
      );
      expect(
        status.metrics['donchianLowerDistancePct'],
        closeTo(
          ((latest - signal20Low) / (signal20High - signal20Low)) * 100,
          1e-12,
        ),
      );
      expect(status.metrics['donchianBreakout'], 0);
      expect(
        status.metrics['donchianTetherCompression'],
        closeTo(expectedCompression, 1e-12),
      );
      expect(
        status.metrics['overlayQualityScore'],
        closeTo(
          _overlayQualityScore(
            donchianPosition: expectedDonchianPosition,
            tetherPosition: expectedTetherPosition,
            donchianBreakout: 0,
            tetherBreakout: 0,
            donchianDelta: expectedDonchianDelta,
            tetherDelta: expectedTetherDelta,
            compressionRatio: expectedCompression,
          ),
          1e-12,
        ),
      );
      final expectedPositionScore =
          ((expectedDonchianPosition + expectedTetherPosition) / 2).clamp(
            0.0,
            100.0,
          );
      final expectedSupportScore =
          (expectedDonchianPosition >= 50 ? 50.0 : 0.0) +
          (expectedTetherPosition >= 50 ? 50.0 : 0.0);
      final expectedBreakoutScore = 55.0;
      final expectedMomentumScore =
          ((((expectedDonchianDelta + expectedTetherDelta) / 2) + 12) /
                  24 *
                  100)
              .clamp(0.0, 100.0);
      final expectedCompressionScore =
          ((1.25 - expectedCompression) / 0.75 * 100).clamp(0.0, 100.0);
      expect(
        status.metrics['overlayPositionScore'],
        closeTo(expectedPositionScore, 1e-12),
      );
      expect(
        status.metrics['overlaySupportScore'],
        closeTo(expectedSupportScore, 1e-12),
      );
      expect(
        status.metrics['overlayBreakoutScore'],
        closeTo(expectedBreakoutScore, 1e-12),
      );
      expect(
        status.metrics['overlayMomentumScore'],
        closeTo(expectedMomentumScore, 1e-12),
      );
      expect(
        status.metrics['overlayCompressionScore'],
        closeTo(expectedCompressionScore, 1e-12),
      );
      expect(
        status.metrics['overlayQualityScore'],
        closeTo(
          expectedPositionScore * 0.30 +
              expectedSupportScore * 0.25 +
              expectedBreakoutScore * 0.20 +
              expectedMomentumScore * 0.15 +
              expectedCompressionScore * 0.10,
          1e-12,
        ),
      );
      expect(
        status.metrics['overlayRangeReversalRiskScore'],
        closeTo(
          _overlayRangeReversalRiskScore(
            donchianPosition: expectedDonchianPosition,
            tetherPosition: expectedTetherPosition,
            donchianBreakout: 0,
            tetherBreakout: 0,
            donchianDelta: expectedDonchianDelta,
            tetherDelta: expectedTetherDelta,
            donchianUpperDistancePct:
                ((signal20High - latest) / (signal20High - signal20Low)) * 100,
            donchianLowerDistancePct:
                ((latest - signal20Low) / (signal20High - signal20Low)) * 100,
            tetherUpperDistancePct:
                ((signal50High - latest) / (signal50High - signal50Low)) * 100,
            tetherLowerDistancePct:
                ((latest - signal50Low) / (signal50High - signal50Low)) * 100,
            compressionRatio: expectedCompression,
          ),
          1e-12,
        ),
      );
      final expectedBoundaryRisk =
          (1.0 -
              (_minAbs(
                    ((signal20High - latest) / (signal20High - signal20Low)) *
                        100,
                    ((signal50High - latest) / (signal50High - signal50Low)) *
                        100,
                  ).clamp(0.0, 30.0) /
                  30.0)) *
          35.0;
      final expectedSupportRisk =
          ((100.0 - expectedSupportScore) / 100.0) * 15.0;
      final expectedMomentumRisk =
          ((4.0 - ((expectedDonchianDelta + expectedTetherDelta) / 2)) /
                  16.0 *
                  20.0)
              .clamp(0.0, 20.0);
      final expectedCompressionRisk =
          ((1.20 - expectedCompression) / 0.80 * 15.0).clamp(0.0, 15.0);
      const expectedBreakoutRisk = 8.0;
      expect(
        status.metrics['overlayBoundaryRisk'],
        closeTo(expectedBoundaryRisk, 1e-12),
      );
      expect(
        status.metrics['overlaySupportRisk'],
        closeTo(expectedSupportRisk, 1e-12),
      );
      expect(
        status.metrics['overlayMomentumRisk'],
        closeTo(expectedMomentumRisk, 1e-12),
      );
      expect(
        status.metrics['overlayCompressionRisk'],
        closeTo(expectedCompressionRisk, 1e-12),
      );
      expect(
        status.metrics['overlayBreakoutRisk'],
        closeTo(expectedBreakoutRisk, 1e-12),
      );
      expect(
        status.metrics['overlayRangeReversalRiskScore'],
        closeTo(
          expectedBoundaryRisk +
              expectedSupportRisk +
              expectedMomentumRisk +
              expectedCompressionRisk +
              expectedBreakoutRisk,
          1e-12,
        ),
      );
      expect(
        status.metrics['previousClose'],
        closeTo(bars[bars.length - 2].close, 1e-12),
      );
      expect(status.reason, contains('Tether 50일'));
      expect(status.reason, contains('Overlay 품질'));
      expect(status.reason, contains('반전위험'));
    });

    test('treats a close on both midpoint lines as supported', () {
      final bars = _flatRangeBars(latestClose: 100, previousClose: 99);

      final status = calculateIndicatorStatuses(
        bars: bars,
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.overlays);

      expect(status.metrics['donchianMidpoint'], 100);
      expect(status.metrics['tetherLine'], 100);
      expect(status.state, IndicatorSignalState.buy);
    });

    test(
      'treats one-line midpoint contact as supported when both lines are held',
      () {
        final equalDonchianOnly = _flatRangeBars(
          latestClose: 100,
          previousClose: 99,
          first30High: 120,
          first30Low: 60,
          last20High: 120,
          last20Low: 80,
        );
        final equalTetherOnly = _flatRangeBars(
          latestClose: 100,
          previousClose: 99,
          first30High: 120,
          first30Low: 80,
          last20High: 100,
          last20Low: 80,
        );

        final cases = [
          (bars: equalDonchianOnly, expectedDonchian: 100, expectedTether: 90),
          (bars: equalTetherOnly, expectedDonchian: 90, expectedTether: 100),
        ];

        for (final item in cases) {
          final status = calculateIndicatorStatuses(
            bars: item.bars,
            benchmarkBars: const [],
          ).singleWhere((item) => item.family == IndicatorFamily.overlays);

          expect(status.metrics['donchianMidpoint'], item.expectedDonchian);
          expect(status.metrics['tetherLine'], item.expectedTether);
          expect(status.state, IndicatorSignalState.buy);
        }
      },
    );

    test('exposes upper and lower range breakout state separately', () {
      final upperBreak = calculateIndicatorStatuses(
        bars: _flatRangeBars(count: 55, latestClose: 121, previousClose: 99),
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.overlays);
      final lowerBreak = calculateIndicatorStatuses(
        bars: _flatRangeBars(count: 55, latestClose: 79, previousClose: 99),
        benchmarkBars: const [],
      ).singleWhere((item) => item.family == IndicatorFamily.overlays);

      expect(upperBreak.metrics['donchianPosition'], 155);
      expect(upperBreak.metrics['tetherPosition'], 155);
      expect(upperBreak.metrics['donchianBreakout'], 1);
      expect(upperBreak.metrics['tetherBreakout'], 1);
      expect(
        upperBreak.metrics['overlayRangeReversalRiskScore'],
        greaterThan(0),
      );
      expect(lowerBreak.metrics['donchianPosition'], closeTo(-55, 1e-9));
      expect(lowerBreak.metrics['tetherPosition'], closeTo(-55, 1e-9));
      expect(lowerBreak.metrics['donchianBreakout'], -1);
      expect(lowerBreak.metrics['tetherBreakout'], -1);
      expect(
        lowerBreak.metrics['overlayRangeReversalRiskScore'],
        greaterThan(0),
      );
    });
  });
}

List<MarketChartBar> _bars({required int count}) {
  return [
    for (var index = 0; index < count; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 1, 5).add(Duration(days: index)),
        open: 80 + index * 0.9,
        high: 83 + index * 1.2 + (index % 6),
        low: 77 + index * 0.55 - (index % 5),
        close: 80.0 + index,
        volume: 1000000 + index,
      ),
  ];
}

List<MarketChartBar> _replaceLastBar(
  List<MarketChartBar> bars, {
  double? open,
  double? high,
  double? low,
  double? close,
}) {
  final updated = [...bars];
  final last = updated.last;
  updated[updated.length - 1] = MarketChartBar(
    time: last.time,
    open: open ?? last.open,
    high: high ?? last.high,
    low: low ?? last.low,
    close: close ?? last.close,
    volume: last.volume,
  );
  return updated;
}

double _max(double left, double right) => left > right ? left : right;

double _min(double left, double right) => left < right ? left : right;

double _rangePosition(
  double close, {
  required double high,
  required double low,
}) {
  return ((close - low) / (high - low)) * 100;
}

double _overlayQualityScore({
  required double donchianPosition,
  required double tetherPosition,
  required int donchianBreakout,
  required int tetherBreakout,
  required double donchianDelta,
  required double tetherDelta,
  required double compressionRatio,
}) {
  final positionAverage = ((donchianPosition + tetherPosition) / 2).clamp(
    0.0,
    100.0,
  );
  final supportScore =
      (donchianPosition >= 50 ? 50.0 : 0.0) +
      (tetherPosition >= 50 ? 50.0 : 0.0);
  final breakoutScore = donchianBreakout == 1 && tetherBreakout == 1
      ? 100.0
      : donchianBreakout == 1 || tetherBreakout == 1
      ? 82.0
      : donchianBreakout == -1 && tetherBreakout == -1
      ? 0.0
      : donchianBreakout == -1 || tetherBreakout == -1
      ? 18.0
      : 55.0;
  final momentumScore = ((((donchianDelta + tetherDelta) / 2) + 12) / 24 * 100)
      .clamp(0.0, 100.0);
  final compressionScore = ((1.25 - compressionRatio) / 0.75 * 100).clamp(
    0.0,
    100.0,
  );
  return (positionAverage * 0.30) +
      (supportScore * 0.25) +
      (breakoutScore * 0.20) +
      (momentumScore * 0.15) +
      (compressionScore * 0.10);
}

double _overlayRangeReversalRiskScore({
  required double donchianPosition,
  required double tetherPosition,
  required int donchianBreakout,
  required int tetherBreakout,
  required double donchianDelta,
  required double tetherDelta,
  required double donchianUpperDistancePct,
  required double donchianLowerDistancePct,
  required double tetherUpperDistancePct,
  required double tetherLowerDistancePct,
  required double compressionRatio,
}) {
  final averagePosition = (donchianPosition + tetherPosition) / 2;
  final upperBreak = donchianBreakout == 1 || tetherBreakout == 1;
  final lowerBreak = donchianBreakout == -1 || tetherBreakout == -1;
  final direction = upperBreak
      ? 1
      : lowerBreak
      ? -1
      : averagePosition >= 50
      ? 1
      : -1;
  final activeBoundaryDistancePct = direction > 0
      ? _minAbs(donchianUpperDistancePct, tetherUpperDistancePct)
      : _minAbs(donchianLowerDistancePct, tetherLowerDistancePct);
  final boundaryRisk =
      (1.0 - (activeBoundaryDistancePct.clamp(0.0, 30.0) / 30.0)) * 35.0;
  final supportScore =
      (donchianPosition >= 50 ? 50.0 : 0.0) +
      (tetherPosition >= 50 ? 50.0 : 0.0);
  final supportRisk = ((100.0 - supportScore) / 100.0) * 15.0;
  final deltaAverage = (donchianDelta + tetherDelta) / 2;
  final momentumRisk = direction > 0
      ? ((4.0 - deltaAverage) / 16.0 * 20.0).clamp(0.0, 20.0)
      : ((deltaAverage + 4.0) / 16.0 * 20.0).clamp(0.0, 20.0);
  final compressionRisk = ((1.20 - compressionRatio) / 0.80 * 15.0).clamp(
    0.0,
    15.0,
  );
  final breakoutRisk =
      donchianBreakout == tetherBreakout &&
          (donchianBreakout == 1 || donchianBreakout == -1)
      ? 4.0
      : donchianBreakout != 0 || tetherBreakout != 0
      ? 10.0
      : 8.0;
  return (boundaryRisk +
          supportRisk +
          momentumRisk +
          compressionRisk +
          breakoutRisk)
      .clamp(0.0, 100.0);
}

double _minAbs(double left, double right) {
  return left.abs() < right.abs() ? left.abs() : right.abs();
}

List<MarketChartBar> _flatRangeBars({
  int count = 50,
  required double latestClose,
  required double previousClose,
  double first30High = 110,
  double first30Low = 90,
  double last20High = 110,
  double last20Low = 90,
}) {
  return [
    for (var index = 0; index < count; index += 1)
      MarketChartBar(
        time: DateTime.utc(2026, 3, 1).add(Duration(days: index)),
        open: 100,
        high: index == count - 1
            ? _max(index < 30 ? first30High : last20High, latestClose)
            : index < 30
            ? first30High
            : last20High,
        low: index == count - 1
            ? _min(index < 30 ? first30Low : last20Low, latestClose)
            : index < 30
            ? first30Low
            : last20Low,
        close: index == count - 1
            ? latestClose
            : index == count - 2
            ? previousClose
            : 100,
        volume: 1000000 + index,
      ),
  ];
}
