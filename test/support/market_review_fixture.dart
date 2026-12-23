import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/data/market/market_model_client.dart';
import 'package:trade_bot/domain/bigloop/market_assessment.dart';
import 'package:trade_bot/domain/bigloop/market_evidence.dart';

final modelFixture = MarketModelConnection(
  'https://model.example/v1/chat/completions',
  'review-model',
  'fake-token',
);
MarketEvidence evidenceFixture(
  DateTime now, {
  List<String> ids = const ['dongpa_soxl', 'breakout_soxl'],
  double vix = 22,
}) {
  final policy = MarketPolicy.fromJson({
    'version': 'fixture',
    'lookbackSessions': 2,
    'reviewMinutes': 60,
    'maxObservationAgeDays': 5,
    'references': {'SOXL': '반도체'},
    'strategies': [
      for (final id in ids)
        {'id': id, 'label': id, 'symbol': 'SOXL', 'principle': '검증된 시험 원칙'},
    ],
  });
  final day = dateDash(completedMarketSession(now));
  return MarketEvidence(policy, now, [
    MarketFact(
      'price.SOXL',
      '시험 종가',
      day,
      {'return': .03},
      marketDigest([.03]),
      MarketFactKind.price,
    ),
    MarketFact(
      'vix',
      '시험 VIX',
      day,
      {'indexPoints': vix},
      marketDigest([vix]),
      MarketFactKind.macro,
    ),
  ]);
}

Map<String, dynamic> modelResponse(MarketEvidence e) => {
  'action': 'allocate',
  'evidenceHash': e.hash,
  'riskScale': .5,
  'scores': {for (final s in e.policy.sleeves) s.id: 1.0},
  'evidenceIds': ['price.SOXL', 'vix'],
  'thesis': '추세와 변동성을 함께 확인했습니다.',
  'invalidation': '변동성이 높아지면 다시 봅니다.',
};
MarketAssessment assessmentFixture(
  MarketEvidence e, [
  Map<String, dynamic> changes = const {},
]) => MarketAssessment.parse(
  evidence: e,
  model: 'review-model',
  connection: modelFixture.identity,
  requestedModel: modelFixture.model,
  instructionHash: marketDigest(marketModelInstructions),
  body: {...modelResponse(e), ...changes},
);
