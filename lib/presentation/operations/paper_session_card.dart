import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/paper/paper_deviation.dart';
import '../../data/paper/paper_session_models.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/paper_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/section_card.dart';

/// 페이퍼(dry-run) 세션 요약 카드. 동파 전략 run mode가 `paper_enabled`일 때만
/// 표시되고, 그 외 모드에서는 [SizedBox.shrink]로 접혀 기존 화면이 불변이다.
/// 지갑 요약(현금·보유·평가)·미체결 큐 수·최근 체결을 보여주고, 탭하면 체결
/// 이력과 편차 리포트를 담은 모달을 연다.
class PaperSessionCard extends ConsumerWidget {
  const PaperSessionCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runStates = ref
        .watch(strategyRunStatesProvider)
        .maybeWhen(data: (v) => v, orElse: () => const []);
    final dongpaMode = runStates
        .where((s) => s.strategyId == 'dongpa_soxl')
        .map((s) => s.mode)
        .followedBy(const ['preview_only'])
        .first;
    if (dongpaMode != 'paper_enabled') return const SizedBox.shrink();

    final wallet = ref
        .watch(paperWalletProvider)
        .maybeWhen(data: (v) => v, orElse: () => null);
    final queue = ref
        .watch(paperQueueProvider)
        .maybeWhen(data: (v) => v, orElse: () => const <PaperOrder>[]);
    final fills = ref
        .watch(paperFillHistoryProvider)
        .maybeWhen(data: (v) => v, orElse: () => const <PaperFillReport>[]);
    if (wallet == null) return const SizedBox.shrink();

    final lastClose = _latestClose(ref);
    final holdingQty = wallet.holdings.values.fold<int>(0, (a, h) => a + h.qty);
    final evalUsd = wallet.holdings.entries.fold<double>(
      0,
      (sum, e) =>
          sum +
          e.value.qty *
              (e.key == 'SOXL'
                  ? lastClose ?? e.value.avgPrice
                  : e.value.avgPrice),
    );
    final recentFills = fills.reversed.take(3).toList();
    final pendingCount = queue
        .where((o) => o.status == PaperOrderStatus.pending)
        .length;

    return SectionCard(
      title: '페이퍼 세션',
      child: InkWell(
        key: const ValueKey('paper-session-card'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => _showDetail(context, ref),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _WalletMetric(
                    label: '현금',
                    value: formatUsd(wallet.cashUsd),
                    accent: AppColors.textPrimary,
                  ),
                ),
                Expanded(
                  child: _WalletMetric(
                    label: '보유',
                    value: '$holdingQty주',
                    accent: AppColors.textPrimary,
                  ),
                ),
                Expanded(
                  child: _WalletMetric(
                    label: '평가',
                    value: formatUsd(evalUsd),
                    accent: AppColors.info,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '미체결 $pendingCount건 · 체결 이력 ${fills.length}건',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const Text(
              'SOXL은 대상 미국 거래일의 종가로 정산합니다. LIMIT도 종가로 비교하며 장중 호가·슬리피지는 모사하지 않습니다. 다른 종목은 정산 대기입니다.',
            ),
            if (recentFills.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final fill in recentFills) _FillLine(fill: fill),
            ],
            const SizedBox(height: 8),
            const Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  '체결 이력·편차 보기',
                  style: TextStyle(color: AppColors.accent, fontSize: 12),
                ),
                Icon(Icons.chevron_right, color: AppColors.accent, size: 16),
              ],
            ),
          ],
        ),
      ),
    );
  }

  double? _latestClose(WidgetRef ref) {
    final state = ref
        .watch(dongpaStateProvider)
        .maybeWhen(data: (v) => v, orElse: () => null);
    if (state == null || state.prices.isEmpty) return null;
    return state.prices.last.close;
  }

  void _showDetail(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _PaperSessionDetailSheet(),
    );
  }
}

class _PaperSessionDetailSheet extends ConsumerWidget {
  const _PaperSessionDetailSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fills = ref
        .watch(paperFillHistoryProvider)
        .maybeWhen(data: (v) => v, orElse: () => const <PaperFillReport>[]);
    final deviation = ref
        .watch(paperDeviationProvider)
        .maybeWhen(data: (v) => v, orElse: () => const DeviationReport());
    final ordered = fills.reversed.toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          const Text(
            '페이퍼 체결 이력',
            key: ValueKey('paper-session-detail-title'),
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          if (ordered.isEmpty)
            const Text(
              '아직 체결된 페이퍼 주문이 없습니다.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            )
          else
            for (final fill in ordered) _FillDetailRow(fill: fill),
          if (!deviation.isEmpty) ...[
            const SizedBox(height: 24),
            const Text(
              '편차 리포트 (페이퍼 − 실계좌)',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '평균 절대편차 ${deviation.avgAbsDeviationPct.toStringAsFixed(3)}%',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 10),
            for (final e in deviation.entries) _DeviationRow(entry: e),
          ],
        ],
      ),
    );
  }
}

class _WalletMetric extends StatelessWidget {
  const _WalletMetric({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: accent,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _FillLine extends StatelessWidget {
  const _FillLine({required this.fill});

  final PaperFillReport fill;

  @override
  Widget build(BuildContext context) {
    final o = fill.order;
    final isBuy = o.side == 'buy';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        '${isBuy ? '매수' : '매도'} ${o.symbol} ${o.qty}주 @ ${formatUsd(fill.fillPrice)}',
        style: TextStyle(
          color: isBuy ? AppColors.buy : AppColors.sell,
          fontSize: 12,
        ),
      ),
    );
  }
}

class _FillDetailRow extends StatelessWidget {
  const _FillDetailRow({required this.fill});

  final PaperFillReport fill;

  @override
  Widget build(BuildContext context) {
    final o = fill.order;
    final isBuy = o.side == 'buy';
    final filledAt = o.filledAt;
    final dateLabel = filledAt == null
        ? '-'
        : '${filledAt.year}-${filledAt.month.toString().padLeft(2, '0')}-${filledAt.day.toString().padLeft(2, '0')}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${isBuy ? '매수' : '매도'} ${o.symbol} · ${o.method}',
                  style: TextStyle(
                    color: isBuy ? AppColors.buy : AppColors.sell,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$dateLabel · ${o.qty}주',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '\$${fill.fillPrice.toStringAsFixed(2)}',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviationRow extends StatelessWidget {
  const _DeviationRow({required this.entry});

  final DeviationEntry entry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '${entry.symbol} ${entry.side == 'buy' ? '매수' : '매도'}',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          Text(
            '페이퍼 \$${entry.paperFillPrice.toStringAsFixed(2)} · 실계좌 \$${entry.actualFillPrice.toStringAsFixed(2)} (${entry.deviationPct.toStringAsFixed(3)}%)',
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
