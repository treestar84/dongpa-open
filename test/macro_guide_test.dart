import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/macro/macro_calculators.dart';
import 'package:trade_bot/domain/macro/macro_guide.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';

void main() {
  group('registry completeness', () {
    test('covers all 19 macro indicators', () {
      expect(macroGuideRegistry.length, MacroIndicatorId.values.length);
      for (final id in MacroIndicatorId.values) {
        expect(macroGuideRegistry.containsKey(id), isTrue, reason: id.name);
      }
    });

    test('every guide field is non-empty', () {
      macroGuideRegistry.forEach((id, guide) {
        final where = id.name;
        expect(guide.plainTitle, isNotEmpty, reason: where);
        expect(guide.summaryLine, isNotEmpty, reason: where);

        expect(guide.data.source, isNotEmpty, reason: where);
        expect(guide.data.updateCadence, isNotEmpty, reason: where);
        expect(guide.data.history, isNotEmpty, reason: where);
        expect(guide.data.thresholds, isNotEmpty, reason: where);
        for (final band in guide.data.thresholds) {
          expect(band.range, isNotEmpty, reason: where);
          expect(band.meaning, isNotEmpty, reason: where);
        }

        expect(guide.plain.whatItSees, isNotEmpty, reason: where);
        expect(guide.plain.howToRead, isNotEmpty, reason: where);
        expect(guide.plain.caution, isNotEmpty, reason: where);

        expect(guide.technical.definition, isNotEmpty, reason: where);
        expect(guide.technical.formula, isNotEmpty, reason: where);
        expect(guide.technical.sourceDetail, isNotEmpty, reason: where);
        expect(guide.technical.limitations, isNotEmpty, reason: where);
        for (final line in guide.technical.limitations) {
          expect(line, isNotEmpty, reason: where);
        }
        expect(guide.technical.reliabilityNote, isNotEmpty, reason: where);
      });
    });

    test('postureFor resolves every signal state without throwing', () {
      final plain = macroGuideRegistry.values.first.plain;
      for (final state in MacroSignalState.values) {
        expect(plain.postureFor(state), isNotEmpty, reason: state.name);
      }
    });
  });

  // 판정 구간 표가 macro_calculators의 실제 상태 사다리와 일치하는지 대조한다.
  // 순수 단일 FRED 시리즈(레벨 기반) 지표는 평탄한 합성 시계열로 경계를 직접 검증.
  group('threshold table parity with calculators', () {
    void expectParity(
      MacroIndicatorId id,
      String series,
      List<(double value, MacroSignalState state)> probes,
    ) {
      final guide = macroGuideRegistry[id]!;
      final guideStates = guide.data.thresholds
          .map((band) => band.state)
          .toSet();
      final index = MacroIndicatorId.values.indexOf(id);
      for (final (value, expected) in probes) {
        final statuses = calculateMacroStatuses(
          fredSeries: {series: _flatSeries(series, value)},
          etfBars: const {},
        );
        final status = statuses[index];
        expect(
          status.id,
          id,
          reason: 'index mismatch for ${id.name}',
        );
        expect(
          status.state,
          expected,
          reason: '${id.name} @ $value',
        );
        // 계산기가 낸 상태를 가이드 표도 하나의 구간으로 광고해야 한다.
        expect(
          guideStates.contains(expected),
          isTrue,
          reason: '${id.name} guide missing ${expected.name}',
        );
      }
    }

    test('financialConditions (NFCI) ladder', () {
      expectParity(MacroIndicatorId.financialConditions, 'NFCI', const [
        (-0.8, MacroSignalState.verySupportive),
        (-0.5, MacroSignalState.supportive),
        (-0.1, MacroSignalState.stable),
        (0.1, MacroSignalState.neutral),
        (0.5, MacroSignalState.caution),
        (0.9, MacroSignalState.risk),
        (1.5, MacroSignalState.stress),
      ]);
    });

    test('creditRisk (High Yield OAS) ladder', () {
      expectParity(MacroIndicatorId.creditRisk, 'BAMLH0A0HYM2', const [
        (2.5, MacroSignalState.verySupportive),
        (3.4, MacroSignalState.supportive),
        (4.2, MacroSignalState.stable),
        (5.0, MacroSignalState.neutral),
        (6.0, MacroSignalState.caution),
        (8.0, MacroSignalState.risk),
        (9.5, MacroSignalState.stress),
      ]);
    });

    test('realYield (DFII10) ladder', () {
      expectParity(MacroIndicatorId.realYield, 'DFII10', const [
        (0.3, MacroSignalState.verySupportive),
        (0.7, MacroSignalState.supportive),
        (1.3, MacroSignalState.stable),
        (1.8, MacroSignalState.neutral),
        (2.3, MacroSignalState.caution),
        (2.8, MacroSignalState.risk),
        (3.5, MacroSignalState.stress),
      ]);
    });

    test('volatility (VIX) ladder', () {
      expectParity(MacroIndicatorId.volatility, 'VIXCLS', const [
        (10, MacroSignalState.verySupportive),
        (15, MacroSignalState.supportive),
        (19, MacroSignalState.stable),
        (23, MacroSignalState.neutral),
        (29, MacroSignalState.caution),
        (35, MacroSignalState.risk),
        (45, MacroSignalState.stress),
      ]);
    });
  });
}

/// 최신값이 [value]로 고정된 평탄한 일간 시계열. 레벨 기반 상태 판정은 최신값에만
/// 의존하므로 변화율/범위는 0이어도 경계 판정을 검증할 수 있다.
MacroSeries _flatSeries(String id, double value) {
  final end = DateTime.utc(2026, 6, 5);
  return MacroSeries(
    id: id,
    title: id,
    points: [
      for (var i = 119; i >= 0; i -= 1)
        MacroDataPoint(date: end.subtract(Duration(days: i)), value: value),
    ],
  );
}
