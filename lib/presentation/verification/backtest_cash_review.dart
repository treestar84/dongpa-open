import 'package:flutter/material.dart';

import '../../core/date_format.dart';
import '../../domain/backtest/backtest_result_review.dart';
import '../../domain/backtest/backtest_scenario.dart';
import '../design_system/ds_components.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart' show formatUsd, formatSignedUsd;
import 'lab_metrics.dart';

String pathIssueMessage(BacktestPathIssue problem) => switch (problem) {
  BacktestPathIssue.missing => '기준점이나 일별 자료 수가 맞지 않습니다.',
  BacktestPathIssue.sessions => '거래일이 중복되거나 날짜와 순서가 맞지 않습니다.',
  BacktestPathIssue.range => '계산에 사용한 기간과 일별 결과가 맞지 않습니다.',
  BacktestPathIssue.initialCapital => '시작 자본이 없거나 서로 다릅니다.',
  BacktestPathIssue.value => '계산에 사용할 수 없는 금액이 있습니다.',
  BacktestPathIssue.cashFlows => '입출금의 날짜와 합계를 확인할 수 없습니다.',
  BacktestPathIssue.performance => '일별 잔액과 입출금으로 확인한 성과가 일치하지 않습니다.',
  BacktestPathIssue.summary => '일별 자료와 수익률·낙폭 요약이 일치하지 않습니다.',
};

class AccountPerformance extends StatelessWidget {
  const AccountPerformance({
    super.key,
    required this.cash,
    required this.result,
  });
  final BacktestCashStatement cash;
  final BacktestRunResult result;

  @override
  Widget build(BuildContext context) {
    final flows = cash.movements;
    return Column(
      key: const ValueKey('backtest-lab-cash-statement'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('계좌 잔액과 성과', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        LabMetrics(
          rows: [
            ('초기자본', formatUsd(cash.initial)),
            ('종료 평가액', formatUsd(cash.ending)),
            if (flows.isNotEmpty) ...[
              ('잔액 변화', formatSignedUsd(cash.balanceChange)),
              ('추가 입금', formatUsd(cash.deposits)),
              ('누적 출금', formatUsd(cash.withdrawals)),
              ('순입금', formatSignedUsd(cash.netDeposit)),
            ],
            ('입출금 제외 손익', formatSignedUsd(cash.profit)),
            if (flows.isNotEmpty)
              (
                '시간가중 수익률',
                labPercent(result.stats.totalReturnRate, signed: true),
              ),
          ],
        ),
        if (flows.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text(
            '손익은 잔액 변화에서 순입금을 뺀 금액입니다. 시간가중 수익률은 매일 거래 전 입금과 거래 후 출금을 반영한 수익률을 이어서 계산합니다.',
            style: labNote,
          ),
          PageStorage(
            bucket: PageStorageBucket(),
            child: DsExpandable(
              key: const ValueKey('backtest-lab-movements'),
              title: '입출금이 있었던 날',
              subtitle: '${flows.length}개 거래일 · 하루에 여러 번 입출금하면 합쳐서 표시',
              children: [_MovementDays(result: result, cash: cash)],
            ),
          ),
        ],
      ],
    );
  }
}

class _MovementDays extends StatefulWidget {
  const _MovementDays({required this.result, required this.cash});
  final BacktestRunResult result;
  final BacktestCashStatement cash;

  @override
  State<_MovementDays> createState() => _MovementDaysState();
}

class _MovementDaysState extends State<_MovementDays> {
  late final days = [
    for (final (index, point) in widget.result.series.equity.indexed)
      if (widget.cash.movements.containsKey(point.date)) index,
  ];
  late int selected = days.length - 1;
  @override
  Widget build(BuildContext context) {
    final raw = widget.result.series.equity;
    final i = days[selected];
    final current = raw[i];
    final prior = raw[i - 1].equity;
    final movement = widget.cash.movements[current.date]!;
    final start = prior + movement.deposit;
    final close = current.equity + movement.withdrawal;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              dateDash(current.date),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (days.length > 1)
              LabPager(
                name: 'cash-day',
                index: selected,
                count: days.length,
                noun: '입출금일',
                onChanged: (next) => setState(() => selected = next),
              ),
            const SizedBox(height: 8),
            LabMetrics(
              rows: [
                ('직전 잔액', formatUsd(prior)),
                ('거래 전 입금', formatUsd(movement.deposit)),
                ('거래 시작 금액', formatUsd(start)),
                ('거래 후 출금', formatUsd(movement.withdrawal)),
                ('마지막 잔액', formatUsd(current.equity)),
                ('출금 전 평가액', formatUsd(close)),
                ('하루 손익', formatSignedUsd(close - start)),
                (
                  '하루 수익률',
                  start == 0
                      ? '기준 금액 없음'
                      : labPercent(close / start - 1, signed: true),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '거래 시작 금액은 직전 잔액과 입금의 합계입니다. 마지막 잔액에 출금을 더한 뒤 거래 시작 금액과 비교합니다.',
              style: labNote,
            ),
          ],
        ),
      ),
    );
  }
}
