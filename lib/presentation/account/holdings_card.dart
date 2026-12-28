import 'package:flutter/material.dart';

import '../../core/date_format.dart';
import '../../domain/account/account_models.dart';
import '../../domain/account/holdings.dart';
import '../../providers/currency_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/section_card.dart';
import 'account_money.dart';
import 'account_search_field.dart';

class HoldingsCard extends StatefulWidget {
  const HoldingsCard({
    super.key,
    required this.balance,
    required this.observedAt,
    required this.current,
    required this.money,
    this.embedded = false,
  });

  final AccountBalance balance;
  final DateTime? observedAt;
  final bool current;
  final bool embedded;
  final AccountMoney money;

  @override
  State<HoldingsCard> createState() => _HoldingsCardState();
}

class _HoldingsCardState extends State<HoldingsCard> {
  static const page = 15;
  final search = TextEditingController();
  var sort = HoldingSort.broker;
  var limit = page;
  late Holdings view;

  @override
  void initState() {
    super.initState();
    view = Holdings(widget.balance, current: widget.current);
  }

  @override
  void didUpdateWidget(HoldingsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.balance, widget.balance) ||
        oldWidget.observedAt != widget.observedAt ||
        oldWidget.current != widget.current) {
      view = Holdings(widget.balance, current: widget.current);
      _reset();
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void _reset() {
    search.clear();
    sort = HoldingSort.broker;
    limit = page;
  }

  @override
  Widget build(BuildContext context) {
    final rows = view.select(search.text, sort);
    final filtered = search.text.isNotEmpty || sort != HoldingSort.broker;
    final stamp = widget.observedAt;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.embedded)
          Text('보유 종목 (${view.rows.length})', style: _secondary),
        if (!widget.embedded && stamp != null)
          Text(
            '증권사 잔고 · ${localMinuteStamp(stamp)} (기기 시각)',
            style: _secondary,
          ),
        _Allocation(view, widget.money),
        if (view.rows.isNotEmpty) ...[
          widget.money.caption,
          const SizedBox(height: 16),
          AccountSearchField(
            fieldKey: const ValueKey('holding-search'),
            controller: search,
            label: '보유 종목 검색',
            hint: '종목 코드·이름·거래소',
            onChange: () => setState(() => limit = page),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (final order in HoldingSort.values)
                ChoiceChip(
                  key: ValueKey('holding-sort-${order.name}'),
                  label: Text(switch (order) {
                    HoldingSort.broker => '기본순',
                    HoldingSort.symbol => '종목순',
                    HoldingSort.valuation => '평가액 ↓',
                    HoldingSort.profit => '손익 ↓',
                  }),
                  selected: order == sort,
                  onSelected: (_) => setState(() {
                    sort = order;
                    limit = page;
                  }),
                ),
            ],
          ),
          Wrap(
            spacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '전체 ${view.rows.length}종목 중 ${rows.length}종목',
                style: _secondary,
              ),
              if (filtered || limit > page)
                TextButton(
                  onPressed: () => setState(_reset),
                  child: const Text('목록 초기화'),
                ),
            ],
          ),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('일치하는 보유 종목이 없습니다.'),
            ),
          for (final row in rows.take(limit))
            _HoldingRow(
              row: row,
              money: widget.money,
              fraction: view.share(row),
              current: widget.current,
            ),
          if (rows.length > limit)
            TextButton(
              onPressed: () => setState(() => limit += page),
              child: Text('보유 종목 더 보기 ($limit/${rows.length})'),
            ),
        ],
      ],
    );
    if (widget.embedded) return content;
    return SectionCard(title: '보유 종목 (${view.rows.length})', child: content);
  }
}

const _secondary = TextStyle(color: AppColors.textSecondary, fontSize: 13);
const _number = TextStyle(fontWeight: FontWeight.w700, fontSize: 18);

String _percent(double fraction) {
  final percent = fraction * 100;
  if (percent > 0 && percent < 0.1) return '0.1% 미만';
  if (percent < 100 && percent > 99.9) return '99.9% 초과';
  return '${percent.toStringAsFixed(1)}%';
}

class _Allocation extends StatelessWidget {
  const _Allocation(this.view, this.money);
  final Holdings view;
  final AccountMoney money;

  @override
  Widget build(BuildContext context) {
    final largest = view.largest;
    if (largest == null) {
      final reason = switch (view.issue!) {
        AllocationIssue.stale => '이전 또는 일부 조회입니다. 계좌를 다시 조회하세요.',
        AllocationIssue.empty => '보유 종목 없음',
        AllocationIssue.total => '증권사가 보고한 주식 평가액 합계를 확인할 수 없습니다.',
        AllocationIssue.identity => '종목이나 거래소를 확인할 수 없는 행이 있습니다.',
        AllocationIssue.duplicate => '같은 거래소에 동일한 종목이 여러 번 있습니다.',
        AllocationIssue.currency => '모든 보유 종목의 USD 기준을 확인할 수 없습니다.',
        AllocationIssue.quantity => '보유 수량 또는 주문 가능 수량을 확인하세요.',
        AllocationIssue.amount => '금액을 확인할 수 없는 종목이 있습니다.',
        AllocationIssue.mismatch => '종목별 평가액과 증권사 주식 합계가 일치하지 않습니다.',
        AllocationIssue.tooSmall => '보고 총액이나 종목 합계가 0.005달러 미만입니다.',
        AllocationIssue.relativeMismatch =>
          '종목 합계와 보고 총액의 차이가 보고 총액의 0.05% 이상입니다.',
      };
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          view.issue == AllocationIssue.empty ? reason : '비중 미표시 · $reason',
          style: _secondary,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${view.differsFromReported ? "증권사 보고" : "보유 주식"} ${money.currency.code} ${money.format(view.total!.toDouble())}',
            style: _number,
          ),
          const SizedBox(height: 4),
          Text(
            '최대 비중 · ${largest.symbol} (${largest.exchange}) ${_percent(view.share(largest)!)}',
          ),
          const SizedBox(height: 4),
          Text(
            view.differsFromReported
                ? '증권사 보고 금액과 차이가 1센트 미만입니다. 비중은 반올림 전 종목별 평가액 합계를 기준으로 계산합니다. 현금과 RP 제외 · 검색해도 기준은 같습니다.'
                : '전체 주식 평가액 ${formatUsd(view.total!.toDouble())} 기준 · 현금과 RP 제외 · 검색해도 기준은 같습니다.',
            style: _secondary,
          ),
        ],
      ),
    );
  }
}

class _HoldingRow extends StatelessWidget {
  const _HoldingRow({
    required this.row,
    required this.money,
    required this.fraction,
    required this.current,
  });
  final Holding row;
  final AccountMoney money;
  final double? fraction;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final pct = row.profitPercent;
    final ratio = fraction;
    final profit = row.profit?.toDouble();
    final label = row.position.name?.trim();
    final orderable = !row.hasOrderable
        ? '미제공'
        : row.validQuantity && row.exchange != null && row.symbol != null
        ? '${row.orderable}주'
        : '확인 필요';
    return Column(
      key: ValueKey('holding-row-${row.index}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 24, color: AppColors.border),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              '${row.symbol ?? "종목 미확인"} · ${row.exchange ?? "거래소 미확인"}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            if (ratio != null)
              Text(
                _percent(ratio),
                semanticsLabel:
                    '${row.symbol} ${row.exchange} 보유 비중 ${_percent(ratio)}',
                style: _number,
              ),
          ],
        ),
        if (label != null && label.isNotEmpty) Text(label, style: _secondary),
        if (ratio != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            // The adjacent number already announces the holding and the
            // amount. Avoid interpreting an allocation as task progress.
            child: ExcludeSemantics(
              child: LinearProgressIndicator(
                value: ratio,
                color: AppColors.accent,
                backgroundColor: AppColors.border,
              ),
            ),
          ),
        Text(
          '보유 ${row.shares == null ? "확인 필요" : "${row.shares}주"}',
          style: _secondary,
        ),
        if (current) Text('주문 가능 $orderable', style: _secondary),
        const SizedBox(height: 6),
        if (row.usd) ...[
          Text(
            '평가액 ${money.format(row.valuation?.toDouble())}',
            style: _number,
          ),
          Text(
            '평가손익 ${money.format(profit, signed: true)}${pct == null ? "" : " (${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(2)}%)"}',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: profit == null || profit == 0
                  ? AppColors.textSecondary
                  : profit > 0
                  ? AppColors.positive
                  : AppColors.negative,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '평균가 ${money.format(row.average?.toDouble())}',
            style: _secondary,
          ),
          Text(
            '현재가 ${row.hasCurrent ? money.format(row.current?.toDouble()) : '미제공'}',
            style: _secondary,
          ),
        ] else
          Text('통화 ${row.currency ?? "미확인"} · USD 금액 표시 보류', style: _secondary),
      ],
    );
  }
}
