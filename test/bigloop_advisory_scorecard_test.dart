// 어드바이저리 스코어카드(§7, REQ-040~044) 골든 테스트. 수치는 §7.1 공식을
// 손으로 계산해 리터럴로 고정한다.
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/advisory_scorecard.dart';

AdvisoryInput _i(
  String id,
  AdvisoryCategory c,
  int stance, {
  bool valid = true,
}) => AdvisoryInput(sourceId: id, category: c, stance: stance, isValid: valid);

final _asOf = DateTime.utc(2026, 7, 25);

AdvisoryOpinion _compute(
  List<AdvisoryInput> inputs, {
  String regime = 'neutral',
}) => computeAdvisoryOpinion(inputs: inputs, regimeLevel: regime, asOf: _asOf);

/// 4개 카테고리 × 2지표, 전부 유효한 기본 픽스처.
List<AdvisoryInput> _fixture({
  int trend1 = 1,
  int trend2 = 1,
  int mom1 = 0,
  int mom2 = -1,
  int vol1 = 0,
  int vol2 = 0,
  int macro1 = 1,
  int macro2 = 1,
}) => [
  _i('t1', AdvisoryCategory.trend, trend1),
  _i('t2', AdvisoryCategory.trend, trend2),
  _i('m1', AdvisoryCategory.momentum, mom1),
  _i('m2', AdvisoryCategory.momentum, mom2),
  _i('v1', AdvisoryCategory.volatility, vol1),
  _i('v2', AdvisoryCategory.volatility, vol2),
  _i('g1', AdvisoryCategory.macro, macro1),
  _i('g2', AdvisoryCategory.macro, macro2),
];

void main() {
  group('골든(REQ-040/041)', () {
    test('전 지표 강세 → 종합 1.0, 추천 90(상한)', () {
      final all = [
        for (final c in AdvisoryCategory.values) ...[
          _i('${c.name}-a', c, 1),
          _i('${c.name}-b', c, 1),
        ],
      ];
      final o = _compute(all);
      expect(o.compositeScore, closeTo(1.0, 1e-12));
      expect(o.recommendedDial, 90);
      expect(o.confidenceBand, 'high');
      expect(o.isOnHold, isFalse);
    });

    test('전 지표 약세 → 종합 −1.0, 추천 10(하한)', () {
      final all = [
        for (final c in AdvisoryCategory.values) ...[
          _i('${c.name}-a', c, -1),
          _i('${c.name}-b', c, -1),
        ],
      ];
      final o = _compute(all);
      expect(o.compositeScore, closeTo(-1.0, 1e-12));
      expect(o.recommendedDial, 10);
    });

    test('혼합 픽스처 골든 수치', () {
      // 추세 (1+1)/2=1.0, 모멘텀 (0−1)/2=−0.5, 변동성 0, 거시 1.0
      // 종합 = 0.30×1.0 + 0.25×(−0.5) + 0.25×0 + 0.20×1.0 = 0.375
      // 추천 = round(50 + 0.375×40) = round(65) = 65
      final o = _compute(_fixture());
      expect(o.compositeScore, closeTo(0.375, 1e-12));
      expect(o.recommendedDial, 65);
      expect(o.categoryScores[AdvisoryCategory.trend], closeTo(1.0, 1e-12));
      expect(o.categoryScores[AdvisoryCategory.momentum], closeTo(-0.5, 1e-12));
    });

    test('중립 전체 → 추천 50', () {
      final all = [
        for (final c in AdvisoryCategory.values) _i('${c.name}-a', c, 0),
      ];
      expect(_compute(all).recommendedDial, 50);
    });
  });

  group('레짐 캡(REQ-042)', () {
    test('riskOff는 30으로 캡되고 caveat이 남는다', () {
      final o = _compute(_fixture(), regime: 'riskOff');
      expect(o.recommendedDial, 30);
      expect(o.caveats.any((c) => c.contains('레짐(riskOff) 상한')), isTrue);
    });

    test('defensive는 50으로 캡', () {
      final o = _compute(_fixture(), regime: 'defensive');
      expect(o.recommendedDial, 50);
    });

    test('캡보다 낮은 추천은 그대로 둔다', () {
      // 전 지표 약세 → 10. riskOff 캡(30)보다 낮으므로 캡 미적용.
      final all = [
        for (final c in AdvisoryCategory.values) _i('${c.name}-a', c, -1),
      ];
      final o = _compute(all, regime: 'riskOff');
      expect(o.recommendedDial, 10);
      expect(o.caveats.any((c) => c.contains('상한')), isFalse);
    });
  });

  group('결측 처리(REQ-043/044)', () {
    test('카테고리 유효율 50% 미만이면 카테고리 무효 + 가중치 재정규화', () {
      // 모멘텀 2개 중 2개 무효 → 카테고리 제외. 남은 가중치 0.30+0.25+0.20=0.75
      // 재정규화: 추세 1.0×(0.30/0.75) + 변동성 0×(0.25/0.75) + 거시 1.0×(0.20/0.75)
      //         = 0.4 + 0 + 0.266666... = 0.666666...
      final inputs = _fixture()
          .map(
            (i) => i.category == AdvisoryCategory.momentum
                ? _i(i.sourceId, i.category, i.stance, valid: false)
                : i,
          )
          .toList();
      final o = _compute(inputs);
      expect(o.categoryScores.containsKey(AdvisoryCategory.momentum), isFalse);
      expect(o.compositeScore, closeTo(2 / 3, 1e-12));
      expect(o.recommendedDial, (50 + (2 / 3) * 40).round());
      expect(o.caveats.any((c) => c.contains('모멘텀 카테고리 무효')), isTrue);
    });

    test('전체 유효율 60% 미만이면 판단 보류(숫자 미제시)', () {
      // 8개 중 4개 무효 = 유효율 50% < 60%.
      final inputs = _fixture();
      final degraded = [
        for (var k = 0; k < inputs.length; k++)
          k < 4
              ? _i(
                  inputs[k].sourceId,
                  inputs[k].category,
                  inputs[k].stance,
                  valid: false,
                )
              : inputs[k],
      ];
      final o = _compute(degraded);
      expect(o.recommendedDial, isNull);
      expect(o.isOnHold, isTrue);
      expect(o.confidenceBand, 'low');
      expect(o.caveats.any((c) => c.contains('판단 보류')), isTrue);
    });

    test('무효 지표는 caveat에 나열된다', () {
      final inputs = [
        ..._fixture(),
        _i('bad1', AdvisoryCategory.trend, 1, valid: false),
      ];
      final o = _compute(inputs);
      expect(o.caveats.any((c) => c.contains('bad1')), isTrue);
    });

    test('입력이 없으면 판단 보류', () {
      final o = _compute(const []);
      expect(o.isOnHold, isTrue);
    });
  });

  group('confidence band', () {
    test('유효율 90%↑ + 4카테고리 유효 → high', () {
      expect(_compute(_fixture()).confidenceBand, 'high');
    });

    test('유효율 75%↑ + 3카테고리 → medium', () {
      // 8개 중 2개 무효(변동성 전멸 → 카테고리 3개, 유효율 75%).
      final inputs = _fixture()
          .map(
            (i) => i.category == AdvisoryCategory.volatility
                ? _i(i.sourceId, i.category, i.stance, valid: false)
                : i,
          )
          .toList();
      final o = _compute(inputs);
      expect(o.confidenceBand, 'medium');
    });
  });

  group('근거(topEvidence)', () {
    test('유효·비중립 지표를 카테고리 가중 순으로 최대 5개', () {
      final o = _compute(_fixture());
      // 비중립: t1,t2(추세 0.30), m2(모멘텀 0.25), g1,g2(거시 0.20) = 5개.
      expect(o.topEvidence, hasLength(5));
      expect(o.topEvidence.first.category, AdvisoryCategory.trend);
      expect(o.topEvidence.last.category, AdvisoryCategory.macro);
      expect(o.topEvidence.every((e) => e.stance != 0), isTrue);
    });
  });

  group('결정론', () {
    test('같은 입력 → 동일 산출', () {
      final a = _compute(_fixture());
      final b = _compute(_fixture());
      expect(a.recommendedDial, b.recommendedDial);
      expect(a.compositeScore, b.compositeScore);
      expect(a.caveats, b.caveats);
      expect(
        a.topEvidence.map((e) => e.sourceId).toList(),
        b.topEvidence.map((e) => e.sourceId).toList(),
      );
    });
  });
}
