import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/regime/regime_store.dart';
import '../../domain/reflection/reflection_models.dart';
import '../../providers/reflection_provider.dart';
import '../../providers/regime_provider.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';

/// 감사 섹션 — 레짐 감사 레코드 최근 목록 + 시즌 회고 리스트(탭 모달 상세).
/// 데이터가 전혀 없으면 아무것도 그리지 않는다.
class RegimeAuditCard extends ConsumerWidget {
  const RegimeAuditCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audits = ref.watch(regimeAuditRecentProvider).valueOrNull ?? const [];
    final reflections =
        ref.watch(seasonReflectionsProvider).valueOrNull ?? const [];
    if (audits.isEmpty && reflections.isEmpty) return const SizedBox.shrink();

    // 최신 순으로.
    final recentAudits = audits.reversed.take(10).toList();
    final recentReflections = reflections.reversed.take(10).toList();

    return SectionCard(
      title: '레짐 감사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AuditSubhead('레짐 조정 이력'),
          const SizedBox(height: 8),
          if (recentAudits.isEmpty)
            const _EmptyText('조정 이력이 없습니다')
          else
            for (var i = 0; i < recentAudits.length; i++) ...[
              _AuditRecordRow(record: recentAudits[i]),
              if (i < recentAudits.length - 1)
                const Divider(height: 14, color: AppColors.border),
            ],
          const Divider(height: 22, color: AppColors.border),
          const _AuditSubhead('시즌 회고'),
          const SizedBox(height: 8),
          if (recentReflections.isEmpty)
            const _EmptyText('종결된 시즌 회고가 없습니다')
          else
            for (final r in recentReflections) _ReflectionRow(reflection: r),
        ],
      ),
    );
  }
}

class _AuditRecordRow extends StatelessWidget {
  const _AuditRecordRow({required this.record});

  final RegimeAuditRecord record;

  @override
  Widget build(BuildContext context) {
    final (label, color) = _verdictLabel(record.verdict);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          padding: const EdgeInsets.symmetric(vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _formatTs(record.ts),
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                record.reason.isEmpty ? '-' : record.reason,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReflectionRow extends StatelessWidget {
  const _ReflectionRow({required this.reflection});

  final SeasonReflection reflection;

  @override
  Widget build(BuildContext context) {
    final alphaColor = reflection.alpha >= 0
        ? AppColors.positive
        : AppColors.negative;
    return InkWell(
      onTap: () => _showReflectionDetail(context, reflection),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '시즌 ${reflection.seasonNo}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              'α ${_money(reflection.alpha)}',
              style: TextStyle(
                color: alphaColor,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, color: AppColors.textMuted, size: 18),
          ],
        ),
      ),
    );
  }
}

Future<void> _showReflectionDetail(
  BuildContext context,
  SeasonReflection reflection,
) {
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
            Text(
              '시즌 ${reflection.seasonNo} 회고',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              reflection.note,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                height: 1.5,
              ),
            ),
            const Divider(height: 24, color: AppColors.border),
            _DetailRow('실현손익', _money(reflection.realizedPnl)),
            _DetailRow('B&H 벤치마크', _money(reflection.benchmarkPnl)),
            _DetailRow('알파', _money(reflection.alpha)),
            _DetailRow('손절', '${reflection.stopLossCount}회'),
            _DetailRow(
              '최대낙폭',
              '${(reflection.worstDrawdown * 100).toStringAsFixed(1)}%',
            ),
          ],
        ),
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          Text(
            value,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _AuditSubhead extends StatelessWidget {
  const _AuditSubhead(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: const TextStyle(
        color: AppColors.accentLight,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _EmptyText extends StatelessWidget {
  const _EmptyText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
    );
  }
}

(String, Color) _verdictLabel(String verdict) => switch (verdict) {
  'approved' => ('승인', AppColors.statusOk),
  'rejected' => ('거부', AppColors.statusError),
  'released' => ('해제', AppColors.warning),
  'proposed' => ('제안', AppColors.info),
  _ => (verdict, AppColors.textMuted),
};

String _money(double v) {
  final sign = v < 0 ? '−' : '+';
  return '$sign\$${v.abs().toStringAsFixed(0)}';
}

String _formatTs(DateTime ts) {
  final local = ts.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
