import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/dongpa/ledger_review.dart';
import '../../providers/currency_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/review_controls.dart';

/// Used by both 복기 and the strategy's PNL 감사.
class LedgerPeriods extends ConsumerWidget {
  const LedgerPeriods({super.key, required this.review, this.onEvidence});
  final LedgerReview review;
  final ValueChanged<LedgerPeriod>? onEvidence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final fx = ref.watch(usdKrwRateProvider).rate;
    final invalid = review.entries
        .where((e) => e.kind == LedgerKind.invalid && e.hasExit)
        .length;
    Widget period(LedgerPeriod p) {
      final end = p.end;
      final entries = p.entries;
      final total = p.total.toDouble();
      final balance = end == null
          ? '관측 자산 미확인'
          : '${end.date} 관측 자산 ${formatUsdForCurrency(end.totalAssets, currency, usdKrwRate: fx)}';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  p.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                if (entries.isEmpty)
                  const ReviewHint('청산 없음')
                else if (!total.isFinite)
                  const ReviewHint('합계 미확인', warning: true)
                else
                  MoneyText(
                    total,
                    colorize: true,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
              ],
            ),
          ),
          ReviewHint(balance),
          if (entries.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ReviewHint(
                  '청산 ${entries.length}건 · ${p.wins}승 ${p.flats}무 ${p.losses}패',
                ),
                if (onEvidence != null)
                  TextButton(
                    key: ValueKey('exits-${p.label}'),
                    onPressed: () => onEvidence!(p),
                    child: const Text('청산 근거 ›'),
                  ),
              ],
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ReviewHint('매도 월과 진입 시즌 기준 · 자산은 각 구간의 마지막 계산일 기준입니다.'),
        if (review.seriesIssue != null)
          ReviewHint(review.seriesIssue!, warning: true),
        if (invalid > 0)
          ReviewHint('청산 기록 $invalid건 확인 필요 · 집계 제외', warning: true),
        for (final (label, items) in [
          ('월별 PNL', review.months),
          ('시즌 PNL', review.seasons),
        ]) ...[
          const SizedBox(height: 14),
          Text(
            label,
            style: const TextStyle(
              color: AppColors.accentLight,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 8),
          ReviewPages<LedgerPeriod>(
            key: ValueKey((review, label)),
            items: items,
            label: label,
            empty: '계산한 구간이 없습니다',
            size: 4,
            itemBuilder: period,
          ),
        ],
      ],
    );
  }
}
