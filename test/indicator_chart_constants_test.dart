import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_chart_constants.dart';
import 'package:trade_bot/domain/indicators/indicator_guide.dart';

void main() {
  group('panelChartSpecs', () {
    test('임계 수치가 지표 가이드의 표시 임계값과 일치한다', () {
      // 페인터가 소비하는 수치 임계값이 모달에 문구로 노출되는 값과
      // 어긋나지 않도록 지표별로 대조한다(이중 관리 방지).
      panelChartSpecs.forEach((family, spec) {
        if (spec.thresholds.isEmpty) return;
        final guideText = indicatorGuideFor(family)
            .chartGuide
            .thresholds
            .map((threshold) => threshold.value)
            .join(' ');
        for (final threshold in spec.thresholds) {
          final numeric = threshold.value.abs().toStringAsFixed(0);
          expect(
            guideText.contains(numeric),
            isTrue,
            reason:
                '${family.name} 패널 임계값 $numeric 이(가) 가이드 임계값 문구 "$guideText"에 없습니다.',
          );
        }
      });
    });

    test('음영 구간의 종류가 경계와 일관된다', () {
      panelChartSpecs.forEach((family, spec) {
        for (final zone in spec.zones) {
          expect(
            zone.to > zone.from,
            isTrue,
            reason: '${family.name} 음영 구간 경계가 뒤집혀 있습니다.',
          );
        }
      });
    });

    test('고정 범위 지표는 min < max 를 만족한다', () {
      panelChartSpecs.forEach((family, spec) {
        final range = spec.fixedRange;
        if (range == null) return;
        expect(range.min < range.max, isTrue, reason: family.name);
      });
    });

    test('밴드 채움 투명도 상수는 0과 1 사이다', () {
      expect(kIndicatorBandFillAlpha, greaterThan(0));
      expect(kIndicatorBandFillAlpha, lessThan(1));
    });
  });
}
