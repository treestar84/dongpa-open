import 'dart:collection';
import 'dart:convert';

import 'market_evidence.dart';

/// A model can rank registered sleeves, use a fraction of the operator's risk
/// limit, or abstain. Execution settings and order fields are outside the schema.
class MarketAssessment {
  MarketAssessment._(
    this.evidence,
    this.model,
    this.connection,
    this.requestedModel,
    this.instructionHash,
    this.abstained,
    this.riskScale,
    this.scores,
    this.citations,
    this.thesis,
    this.invalidation,
  );

  factory MarketAssessment.parse({
    required MarketEvidence evidence,
    required String model,
    required String connection,
    required String requestedModel,
    required String instructionHash,
    required Object? body,
  }) {
    const keys = {
      'action',
      'evidenceHash',
      'riskScale',
      'scores',
      'evidenceIds',
      'thesis',
      'invalidation',
    };
    if (body is! Map<String, dynamic> ||
        body.length != keys.length ||
        !keys.containsAll(body.keys) ||
        body['evidenceHash'] != evidence.hash ||
        !{'allocate', 'abstain'}.contains(body['action'])) {
      throw const FormatException('AI 응답의 형식 또는 근거 지문이 일치하지 않습니다.');
    }
    String explanation(String field) {
      final s = body[field];
      if (s is! String || s.trim().isEmpty || s.length > 900) {
        throw const FormatException('AI 판단 근거와 재검토 조건을 확인할 수 없습니다.');
      }
      return s.trim();
    }

    double fraction(Object? value) {
      if (value is! num || !value.isFinite || value < 0 || value > 1) {
        throw const FormatException('AI 비중은 0에서 1 사이의 유한한 수여야 합니다.');
      }
      return value.toDouble();
    }

    final abstained = body['action'] == 'abstain';
    final risk = fraction(body['riskScale']);
    final raw = body['scores'];
    final ids = evidence.policy.sleeves.map((s) => s.id).toSet();
    if (raw is! Map<String, dynamic> ||
        (abstained
            ? raw.isNotEmpty || risk != 0
            : raw.length != ids.length || !ids.containsAll(raw.keys))) {
      throw const FormatException('AI 전략 목록이 등록된 운용 원칙과 다릅니다.');
    }
    final scores = SplayTreeMap<String, double>.from({
      for (final e in raw.entries) e.key: fraction(e.value),
    });
    final citations = body['evidenceIds'];
    final known = evidence.facts.map((f) => f.id).toSet();
    if (citations is! List ||
        citations.isEmpty ||
        citations.toSet().length != citations.length ||
        citations.any((id) => id is! String || !known.contains(id))) {
      throw const FormatException('AI가 인용한 시장 자료를 확인할 수 없습니다.');
    }
    if (!abstained) {
      final kinds = evidence.facts
          .where((f) => citations.contains(f.id))
          .map((f) => f.kind)
          .toSet();
      if (!kinds.contains(MarketFactKind.price) ||
          !kinds.contains(MarketFactKind.macro)) {
        throw const FormatException('가격과 거시 자료 양쪽의 근거가 필요합니다.');
      }
    }
    return MarketAssessment._(
      evidence,
      model,
      connection,
      requestedModel,
      instructionHash,
      abstained,
      risk,
      Map.unmodifiable(scores),
      List.unmodifiable(citations.cast<String>()),
      explanation('thesis'),
      explanation('invalidation'),
    );
  }

  final MarketEvidence evidence;
  final String model,
      requestedModel,
      instructionHash,
      connection,
      thesis,
      invalidation;
  final bool abstained;
  final double riskScale;
  final Map<String, double> scores;
  final List<String> citations;

  Map<String, Object> get record => {
    'allocationRule': 'relative-risk-v1',
    'connectionId': connection,
    'requestedModel': requestedModel,
    'returnedModel': model,
    'instructionsHash': instructionHash,
    'capturedAt': evidence.capturedAt.toUtc().toIso8601String(),
    'expiresAt': evidence.expiresAt.toUtc().toIso8601String(),
    'evidenceHash': evidence.hash,
    'inputs': evidence.toJson(),
    'action': abstained ? 'abstain' : 'allocate',
    'riskScale': riskScale,
    'scores': scores,
    'evidenceIds': citations,
    'thesis': thesis,
    'invalidation': invalidation,
  };
  late final String decisionHash = marketDigest(record);
  late final String archivedDecision = jsonEncode(record);

  List<String> get audit => [
    'AI 시황 배분 · $model · ${evidence.policy.version} · 자료 ${evidence.hash}',
    '판단 $thesis',
    '다시 볼 조건 $invalidation',
    '위험 사용률 ${(riskScale * 100).toStringAsFixed(1)}% · 전략별 상대점수 ${scores.entries.map((e) => "${e.key} ${e.value}").join(", ")}',
    for (final f in evidence.facts.where((f) => citations.contains(f.id)))
      '근거 ${f.id} · ${f.source} · ${f.day} · ${f.values.entries.map((v) => "${v.key} ${v.value.toStringAsPrecision(5)}").join(", ")} · ${f.digest}',
  ];
}
