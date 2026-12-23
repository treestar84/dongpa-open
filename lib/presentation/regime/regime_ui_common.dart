import 'package:flutter/material.dart';

import '../../domain/regime/regime_models.dart';
import '../theme/colors.dart';

/// 큰 루프 UI 공용: 레짐 레벨/논거 방향의 한국어 라벨·색 매핑과 소형 위젯.
/// 라벨은 사용자 노출 텍스트라 한국어(ADR-0001), 색은 방어(빨강)→위험선호(초록)
/// 그라디언트로 자명하게 전달한다.

const Color _constructiveColor = Color(0xFF7FB800);

String regimeLevelLabel(RegimeLevel level) => switch (level) {
  RegimeLevel.riskOff => '위험회피',
  RegimeLevel.defensive => '방어',
  RegimeLevel.neutral => '중립',
  RegimeLevel.constructive => '건설적',
  RegimeLevel.riskOn => '위험선호',
};

Color regimeLevelColor(RegimeLevel level) => switch (level) {
  RegimeLevel.riskOff => AppColors.negative,
  RegimeLevel.defensive => AppColors.warning,
  RegimeLevel.neutral => AppColors.info,
  RegimeLevel.constructive => _constructiveColor,
  RegimeLevel.riskOn => AppColors.positive,
};

String regimeStanceLabel(RegimeStance stance) => switch (stance) {
  RegimeStance.bull => '강세',
  RegimeStance.bear => '약세',
  RegimeStance.neutral => '중립',
};

Color regimeStanceColor(RegimeStance stance) => switch (stance) {
  RegimeStance.bull => AppColors.positive,
  RegimeStance.bear => AppColors.negative,
  RegimeStance.neutral => AppColors.textMuted,
};

/// 증거 sourceId('macro.x' / 'indicator.y')를 사용자용 출처 라벨로.
String regimeSourceLabel(String sourceId) {
  if (sourceId.startsWith('macro.')) return '거시';
  if (sourceId.startsWith('indicator.')) return '종목';
  return '기타';
}

/// 레벨 색 배지(라벨만, 설명 없음 — ADR-0001).
class RegimeLevelBadge extends StatelessWidget {
  const RegimeLevelBadge({super.key, required this.level, this.dense = false});

  final RegimeLevel level;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final color = regimeLevelColor(level);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 3 : 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        regimeLevelLabel(level),
        style: TextStyle(
          color: color,
          fontSize: dense ? 11 : 13,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// 강세/약세 점수 대비 바(가로). bull=초록 왼쪽, bear=빨강 오른쪽.
class RegimeScoreBar extends StatelessWidget {
  const RegimeScoreBar({
    super.key,
    required this.bullScore,
    required this.bearScore,
  });

  final double bullScore;
  final double bearScore;

  @override
  Widget build(BuildContext context) {
    final total = bullScore + bearScore;
    final bullFraction = total <= 0 ? 0.5 : bullScore / total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '강세 ${bullScore.toStringAsFixed(1)}',
              style: const TextStyle(
                color: AppColors.positive,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '약세 ${bearScore.toStringAsFixed(1)}',
              style: const TextStyle(
                color: AppColors.negative,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Row(
            children: [
              Expanded(
                flex: (bullFraction * 1000).round().clamp(1, 1000),
                child: Container(height: 6, color: AppColors.positive),
              ),
              Expanded(
                flex: ((1 - bullFraction) * 1000).round().clamp(1, 1000),
                child: Container(height: 6, color: AppColors.negative),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 논거 1건 표시(방향 색 점 + rationale). 모달 드릴다운에서 사용.
class RegimeEvidenceTile extends StatelessWidget {
  const RegimeEvidenceTile({super.key, required this.evidence});

  final RegimeEvidence evidence;

  @override
  Widget build(BuildContext context) {
    final color = regimeStanceColor(evidence.stance);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(top: 5, right: 8),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          Expanded(
            child: Text(
              evidence.rationale,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${regimeSourceLabel(evidence.sourceId)} · ${(evidence.weight * 100).round()}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
