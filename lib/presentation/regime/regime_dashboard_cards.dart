import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/regime/regime_models.dart';
import '../../providers/regime_provider.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import 'regime_ui_common.dart';

/// 대시보드 레짐 카드. 카드에는 상태만(레벨 배지·강세/약세 바·확정 여부),
/// 논거 설명은 탭 → 모달로만 노출한다(ADR-0001: 개요→드릴다운).
///
/// 레짐 데이터 미가용(로딩/에러/정책 데이터 없음) 시 아무것도 그리지 않아
/// 기존 화면을 침범하지 않는다.
class RegimeStatusCard extends ConsumerWidget {
  const RegimeStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final decisionAsync = ref.watch(regimeDecisionProvider);
    final confirmation = ref.watch(regimeConfirmationProvider).valueOrNull;
    final decision = decisionAsync.valueOrNull;
    if (decision == null) return const SizedBox.shrink();

    return SectionCard(
      title: '레짐 판단',
      padding: EdgeInsets.zero,
      child: InkWell(
        key: const ValueKey('regime-status-card-tap'),
        onTap: () => _showRegimeDetail(context, decision),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  RegimeLevelBadge(level: decision.level),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ConfirmationLine(confirmation: confirmation),
                  ),
                  const Icon(
                    Icons.chevron_right,
                    color: AppColors.textMuted,
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              RegimeScoreBar(
                bullScore: decision.bullScore,
                bearScore: decision.bearScore,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConfirmationLine extends StatelessWidget {
  const _ConfirmationLine({required this.confirmation});

  final RegimeConfirmation? confirmation;

  @override
  Widget build(BuildContext context) {
    if (confirmation == null) return const SizedBox.shrink();
    if (confirmation!.isConfirmed) {
      return const Text(
        '확정',
        style: TextStyle(
          color: AppColors.textSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      );
    }
    final progress = confirmation!.progressDays.clamp(0, confirmation!.confirmDays);
    return Text(
      '미확정 · ${regimeLevelLabel(confirmation!.rawLevel)}로 전환 관망 '
      '($progress/${confirmation!.confirmDays}일)',
      style: const TextStyle(color: AppColors.warning, fontSize: 12),
    );
  }
}

/// 압축 핵심 신호 요약. 레짐에 기여한 상위 가중 증거를 강세/약세 열로 나눠
/// 지표명 + 방향 색 점만 표시(grid). 탭 → 해당 증거의 출처(거시/종목) 안내 모달.
/// 거시 탭 그리드와 역할이 겹치지 않게 "레짐 기여 관점"으로만 구성한다.
class RegimeSignalSummaryCard extends ConsumerWidget {
  const RegimeSignalSummaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final decision = ref.watch(regimeDecisionProvider).valueOrNull;
    if (decision == null) return const SizedBox.shrink();
    if (decision.topBull.isEmpty && decision.topBear.isEmpty) {
      return const SizedBox.shrink();
    }

    return SectionCard(
      title: '핵심 신호 요약',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _SignalColumn(
              heading: '강세 기여',
              color: AppColors.positive,
              evidence: decision.topBull,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _SignalColumn(
              heading: '약세 기여',
              color: AppColors.negative,
              evidence: decision.topBear,
            ),
          ),
        ],
      ),
    );
  }
}

class _SignalColumn extends StatelessWidget {
  const _SignalColumn({
    required this.heading,
    required this.color,
    required this.evidence,
  });

  final String heading;
  final Color color;
  final List<RegimeEvidence> evidence;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          heading,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        if (evidence.isEmpty)
          const Text(
            '기여 없음',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          )
        else
          for (final e in evidence) _SignalDot(color: color, evidence: e),
      ],
    );
  }
}

class _SignalDot extends StatelessWidget {
  const _SignalDot({required this.color, required this.evidence});

  final Color color;
  final RegimeEvidence evidence;

  @override
  Widget build(BuildContext context) {
    // rationale는 'title · label' — 지표명만 뽑아 압축 표시.
    final name = evidence.rationale.split(' · ').first;
    return InkWell(
      onTap: () => _showSignalSource(context, evidence),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showRegimeDetail(BuildContext context, RegimeDecision decision) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) => _RegimeDetailSheet(decision: decision),
  );
}

class _RegimeDetailSheet extends StatelessWidget {
  const _RegimeDetailSheet({required this.decision});

  final RegimeDecision decision;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                RegimeLevelBadge(level: decision.level),
                const SizedBox(width: 10),
                Text(
                  '순점수 ${decision.netScore.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _SheetHeading(label: '강세 논거', color: AppColors.positive),
            if (decision.topBull.isEmpty)
              const _SheetEmpty()
            else
              for (final e in decision.topBull) RegimeEvidenceTile(evidence: e),
            const SizedBox(height: 14),
            _SheetHeading(label: '약세 논거', color: AppColors.negative),
            if (decision.topBear.isEmpty)
              const _SheetEmpty()
            else
              for (final e in decision.topBear) RegimeEvidenceTile(evidence: e),
            const Divider(height: 26, color: AppColors.border),
            Text(
              '데이터 기준 ${_formatTs(decision.dataAsOf)}',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetHeading extends StatelessWidget {
  const _SheetHeading({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _SheetEmpty extends StatelessWidget {
  const _SheetEmpty();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Text(
        '해당 방향 논거 없음',
        style: TextStyle(color: AppColors.textMuted, fontSize: 12),
      ),
    );
  }
}

Future<void> _showSignalSource(BuildContext context, RegimeEvidence evidence) {
  final source = regimeSourceLabel(evidence.sourceId);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: regimeStanceColor(evidence.stance),
                    shape: BoxShape.circle,
                  ),
                ),
                Text(
                  '${regimeStanceLabel(evidence.stance)} 기여',
                  style: TextStyle(
                    color: regimeStanceColor(evidence.stance),
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              evidence.rationale,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '$source 지표 · 가중 ${(evidence.weight * 100).round()}',
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Text(
              '$source 탭에서 상세를 확인하세요.',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );
}

String _formatTs(DateTime ts) {
  final local = ts.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
