import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/dongpa/ledger_review.dart';
import '../../providers/currency_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/review_controls.dart';
import '../widgets/section_card.dart';

typedef InspectLedger = void Function(String label, List<LedgerEntry> entries);

String preciseUsd(Decimal value) {
  // Don't turn a real, sub-cent discrepancy into a displayed zero.
  if (value != Decimal.zero && value.abs() < Decimal.parse('0.000001')) {
    return value < Decimal.zero ? '음수 · 절댓값 0.000001 미만' : '양수 · 0.000001 미만';
  }
  return value.toStringAsFixed(value.scale.clamp(2, 6));
}

class CostInspection extends StatelessWidget {
  const CostInspection({
    super.key,
    required this.review,
    required this.inspect,
  });
  final LedgerReview review;
  final InspectLedger inspect;

  @override
  Widget build(BuildContext context) {
    final c = review.costs;
    final unknown = c.problems.length - c.mismatches;
    final good = c.count - c.mismatches;
    return SectionCard(
      title: '청산 비용 대조 · USD',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c.count + unknown == 0)
            const ReviewHint('대조할 청산 기록이 없습니다')
          else ...[
            ReviewHint(
              '일치 $good건 · 차이 ${c.mismatches}건 · 확인 불가 $unknown건',
              warning: c.problems.isNotEmpty,
            ),
            if (c.count > 0) ...[
              const SizedBox(height: 8),
              ReviewMetric('매매 차액', preciseUsd(c.gross)),
              ReviewMetric('매수 수수료', preciseUsd(c.buyFees)),
              ReviewMetric('매도 수수료 + SEC', preciseUsd(c.sellFees)),
              ReviewMetric('건별 반올림 조정', preciseUsd(c.adjustment)),
              const Divider(color: AppColors.border),
              ReviewMetric('재계산 순손익', preciseUsd(c.recalculated)),
              ReviewMetric('기록 순손익', preciseUsd(c.recorded)),
              ReviewMetric(
                '기록 − 재계산',
                preciseUsd(c.difference),
                color: c.mismatches > 0 ? AppColors.warning : null,
              ),
              ReviewHint(
                '대조 가능한 ${c.count}건만 합산 · 매매 차액에서 양쪽 비용을 빼고 거래마다 센트 단위로 반올림합니다.',
              ),
            ],
            if (c.problems.isNotEmpty)
              OutlinedButton(
                key: const ValueKey('inspect-cost-issues'),
                onPressed: () => inspect('비용 차이·확인 불가', c.problems),
                child: Text('차이·확인 불가 ${c.problems.length}건 보기'),
              ),
            if (c.count > 0)
              TextButton(
                onPressed: () => inspect(
                  '비용 대조 가능',
                  review.closed.where((e) => e.cost != null).toList(),
                ),
                child: Text('대조 근거 ${c.count}건 보기'),
              ),
          ],
        ],
      ),
    );
  }
}

class ObservationInspection extends ConsumerStatefulWidget {
  const ObservationInspection({
    super.key,
    required this.review,
    required this.inspect,
  });
  final LedgerReview review;
  final InspectLedger inspect;
  @override
  ConsumerState<ObservationInspection> createState() => _ObservationState();
}

class _ObservationState extends ConsumerState<ObservationInspection> {
  int? days = 30;
  late LedgerWindow window = widget.review.window(days);
  late int index = window.rows.length - 1;
  void select(int value) => setState(() => index = value);

  @override
  Widget build(BuildContext context) {
    final rows = window.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final current = rows[index];
    final currency = ref.watch(displayCurrencyProvider);
    final fx = ref.watch(usdKrwRateProvider).rate;
    String amount(double n) =>
        formatUsdForCurrency(n, currency, usdKrwRate: fx);
    String delta(double a, double b) {
      final change = (b - a) / a * 100;
      if (!change.isFinite) return '미확인';
      return '${change > 0 ? '+' : ''}${change.toStringAsFixed(2)}%';
    }

    return SectionCard(
      title: '자산과 SOXL 함께 보기',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReviewChoices<int?>(
            labels: const {30: '30일', 90: '90일', null: '전체'},
            selected: days,
            onChanged: (value) => setState(() {
              days = value;
              window = widget.review.window(days);
              index = window.rows.length - 1;
            }),
          ),
          ReviewHint(
            '${rows.first.date} ~ ${rows.last.date} · 관측 ${rows.length}일',
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              IconButton(
                tooltip: '이전 관측일',
                icon: const Icon(Icons.chevron_left),
                onPressed: index > 0 ? () => select(index - 1) : null,
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    current.date,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '다음 관측일',
                icon: const Icon(Icons.chevron_right),
                onPressed: index < rows.length - 1
                    ? () => select(index + 1)
                    : null,
              ),
            ],
          ),
          ReviewMetric('관측 자산', amount(current.totalAssets)),
          ReviewMetric('SOXL 종가 · USD', formatUsd(current.closePrice!)),
          if (index > 0) ...[
            ReviewMetric(
              '첫날 대비 자산',
              delta(rows.first.totalAssets, current.totalAssets),
            ),
            ReviewMetric(
              '첫날 대비 종가',
              delta(rows.first.closePrice!, current.closePrice!),
            ),
          ],
          TextButton(
            key: const ValueKey('inspect-day'),
            onPressed: () => widget.inspect(
              '${current.date} 관측·청산',
              widget.review.entries
                  .where(
                    (e) =>
                        e.row.date == current.date ||
                        e.kind == LedgerKind.closed &&
                            e.row.sellDate == current.date,
                  )
                  .toList(),
            ),
            child: const Text('선택일 원장 보기'),
          ),
          const Divider(color: AppColors.border),
          if (rows.length < 2)
            const ReviewHint('관측일이 둘 이상이면 하락 구간을 표시합니다.')
          else if (window.trough == null)
            const ReviewHint('기간 내 고점 대비 하락 없음')
          else ...[
            ReviewMetric(
              '기간 최대 하락',
              '${(window.drawdown * 100).toStringAsFixed(2)}%',
              color: AppColors.negative,
            ),
            for (final (label, point) in [
              ('고점', window.peak),
              ('저점', window.trough),
              ('최초 회복', window.recovery),
            ])
              if (point == null)
                const ReviewHint('기간 안에 고점 회복을 관측하지 못했습니다.')
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => select(rows.indexOf(point)),
                    child: Text(
                      '$label · ${point.date} · ${amount(point.totalAssets)}',
                    ),
                  ),
                ),
          ],
          const ReviewHint(
            '자금 조정이 포함될 수 있는 단순 자산 변화입니다. 기간 내 계산일만 비교하며 관측 사이를 채우지 않습니다.',
          ),
        ],
      ),
    );
  }
}
