import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_guide.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';

void main() {
  group('indicatorGuideRegistry', () {
    test('covers every IndicatorFamily exactly once', () {
      expect(
        indicatorGuideRegistry.keys.toSet(),
        IndicatorFamily.values.toSet(),
      );
      expect(indicatorGuideRegistry, hasLength(IndicatorFamily.values.length));
    });

    test('indicatorGuideFor returns a guide for every family', () {
      for (final family in IndicatorFamily.values) {
        expect(() => indicatorGuideFor(family), returnsNormally);
      }
    });

    for (final family in IndicatorFamily.values) {
      group(family.name, () {
        final guide = indicatorGuideFor(family);

        test('chart guide has a non-empty summary and at least one element', () {
          expect(guide.chartGuide.summary.trim(), isNotEmpty);
          expect(guide.chartGuide.elements, isNotEmpty);
          for (final element in guide.chartGuide.elements) {
            expect(element.name.trim(), isNotEmpty);
            expect(element.meaning.trim(), isNotEmpty);
          }
        });

        test('chart guide thresholds and settings are labelled', () {
          for (final threshold in guide.chartGuide.thresholds) {
            expect(threshold.value.trim(), isNotEmpty);
            expect(threshold.label.trim(), isNotEmpty);
          }
          for (final setting in guide.chartGuide.settings) {
            expect(setting.name.trim(), isNotEmpty);
            expect(setting.value.trim(), isNotEmpty);
          }
        });

        test('plain guide has all three sections filled', () {
          expect(guide.plainGuide.whatItSees.trim(), isNotEmpty);
          expect(guide.plainGuide.howToRead.trim(), isNotEmpty);
          expect(guide.plainGuide.caution.trim(), isNotEmpty);
        });

        test('plain guide posture covers every signal state', () {
          for (final state in IndicatorSignalState.values) {
            expect(
              guide.plainGuide.postureFor(state).trim(),
              isNotEmpty,
              reason: '${family.name} / ${state.name}',
            );
          }
        });

        test('technical guide is complete', () {
          expect(guide.technicalGuide.formula.trim(), isNotEmpty);
          expect(guide.technicalGuide.params, isNotEmpty);
          for (final param in guide.technicalGuide.params) {
            expect(param.name.trim(), isNotEmpty);
            expect(param.value.trim(), isNotEmpty);
          }
          expect(guide.technicalGuide.source.trim(), isNotEmpty);
          expect(guide.technicalGuide.limitations, isNotEmpty);
          for (final limitation in guide.technicalGuide.limitations) {
            expect(limitation.trim(), isNotEmpty);
          }
          expect(guide.technicalGuide.reliabilityNote.trim(), isNotEmpty);
        });
      });
    }

    test('chart modes match the market tab classification', () {
      const panelFamilies = {
        IndicatorFamily.relativeStrength,
        IndicatorFamily.mansfieldRelativeStrength,
        IndicatorFamily.squeezeMomentum,
        IndicatorFamily.macd,
        IndicatorFamily.rsiStochRsi,
        IndicatorFamily.adxDmi,
        IndicatorFamily.onBalanceVolume,
        IndicatorFamily.waveTrend,
        IndicatorFamily.moneyFlowIndex,
      };
      // 페이즈 4 봉형태·미시구조 실험 지표는 report-only 카드 전용이라 차트에
      // 페인터가 없다(차트 미지원). 시세 탭에 라인을 그리지 않는다.
      const noneFamilies = {
        IndicatorFamily.intrabarStrength,
        IndicatorFamily.barPositionReversal9,
        IndicatorFamily.barPositionDelta1,
        IndicatorFamily.high52wRatio,
        IndicatorFamily.carhartMomentum,
        IndicatorFamily.returnSkew60,
        IndicatorFamily.rollingBeta252,
      };
      for (final entry in indicatorGuideRegistry.entries) {
        final expected = noneFamilies.contains(entry.key)
            ? ChartGuideMode.none
            : panelFamilies.contains(entry.key)
            ? ChartGuideMode.panel
            : ChartGuideMode.overlay;
        expect(
          entry.value.chartGuide.mode,
          expected,
          reason: entry.key.name,
        );
      }
    });

    test('standardIndicatorPosture returns a distinct phrase per grade', () {
      final phrases = {
        for (final state in IndicatorSignalState.values)
          standardIndicatorPosture(state),
      };
      // Five posture grades (buy / healthy / neutral / caution / danger).
      expect(phrases.length, greaterThanOrEqualTo(5));
    });
  });
}
