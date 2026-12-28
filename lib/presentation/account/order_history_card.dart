import 'package:flutter/material.dart';

import '../../core/date_format.dart';
import '../../domain/account/account_models.dart';
import '../../domain/account/order_history.dart';
import '../operations/pending_order_cancel_section.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import 'account_search_field.dart';

class OrderHistoryCard extends StatefulWidget {
  OrderHistoryCard.pending(
    List<PendingOrder> orders,
    DateTime at, {
    required this.current,
    this.historical = false,
  }) : history = OrderHistory.pending(orders, at),
       super(key: ValueKey((OrderHistoryKind.pending, orders, at)));

  OrderHistoryCard.fills(
    List<FilledOrder> orders,
    DateTime at, {
    required this.current,
    this.historical = false,
  }) : history = OrderHistory.fills(orders, at),
       super(key: ValueKey((OrderHistoryKind.fills, orders, at)));

  final OrderHistory history;
  final bool current, historical;
  @override
  State<OrderHistoryCard> createState() => _OrderHistoryCardState();
}

class _OrderHistoryCardState extends State<OrderHistoryCard>
    with AutomaticKeepAliveClientMixin {
  // The two sibling lists share one vertical scroll view. Moving to fills
  // must not reset a pending filter. Statement keys revoke both on refresh.
  @override
  bool get wantKeepAlive => true;

  static const page = 25;
  final search = TextEditingController();
  int limit = page;
  String? side;
  bool issuesOnly = false;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void _filter([VoidCallback? change]) => setState(() {
    change?.call();
    limit = page;
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final history = widget.history;
    final pending = history.kind == OrderHistoryKind.pending;
    final name = pending ? '미체결' : '체결';
    final prefix = 'account-${history.kind.name}';
    final count = history.rows.length;
    final issues = history.rows.where((r) => r.issues.isNotEmpty).length;
    final rows = history.select(
      query: search.text,
      side: side,
      issuesOnly: issuesOnly,
    );
    final current = widget.current && !widget.historical;
    final total = OrderHistory.total(rows, current: current);
    final visible = rows.length.clamp(0, limit);
    final filtered = search.text.isNotEmpty || side != null || issuesOnly;
    return SectionCard(
      title: pending
          ? '미체결 주문 ($count)'
          : widget.historical
          ? '체결 내역 (마지막 확인 · $count행)'
          : '체결 내역 (최근 30일 · 전체 $count건)',
      child: count == 0
          ? Text(
              pending ? '미체결 주문 없음' : '체결 내역 없음',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AccountSearchField(
                  fieldKey: ValueKey('$prefix-search'),
                  controller: search,
                  label: '$name 검색',
                  hint: '종목·거래소·주문번호·미국 거래일',
                  onChange: _filter,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final value in <String?>[null, 'buy', 'sell'])
                      ChoiceChip(
                        key: ValueKey('$prefix-${value ?? "all"}'),
                        label: Text(switch (value) {
                          'buy' => '매수만',
                          'sell' => '매도만',
                          _ => '전체',
                        }),
                        selected: side == value,
                        onSelected: (selected) =>
                            _filter(() => side = selected ? value : null),
                      ),
                    FilterChip(
                      key: ValueKey('$prefix-issues'),
                      label: Text('확인 필요 $issues행'),
                      selected: issuesOnly,
                      onSelected: (selected) =>
                          _filter(() => issuesOnly = selected),
                    ),
                  ],
                ),
                if (filtered)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: ValueKey('$prefix-reset'),
                      onPressed: () => _filter(() {
                        search.clear();
                        side = null;
                        issuesOnly = false;
                      }),
                      icon: const Icon(Icons.restart_alt),
                      label: Text('$name 조건 초기화'),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  '전체 $count행 · 결과 ${rows.length}행 · $visible행 표시',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                if (rows.isEmpty)
                  const Text('조건과 일치하는 행이 없습니다.')
                else if (total != null)
                  Text(
                    '${rows.first.symbol} · ${rows.first.exchange} · ${_direction(rows.first.side)} ${pending ? '잔량' : '체결 수량'} 합계 $total주',
                  )
                else
                  Text(
                    !current
                        ? '조회 전용 · 수량 합계 보류'
                        : rows.any((r) => r.issues.isNotEmpty)
                        ? '확인할 행이 있어 수량 합계를 보류합니다.'
                        : '같은 종목·거래소·방향의 유효한 수량만 합산합니다.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (!pending)
                  Text(
                    '증권사 조회 행 기준입니다. 주문 수·누적 체결·실현손익은 추정하지 않습니다.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                for (final row in rows.take(limit)) ...[
                  const Divider(height: 20),
                  _OrderHistoryTile(
                    key: ValueKey('$prefix-row-${row.index}'),
                    row: row,
                    current: current,
                  ),
                ],
                if (visible < rows.length)
                  OutlinedButton.icon(
                    key: ValueKey('$prefix-more'),
                    onPressed: () => setState(() => limit += page),
                    icon: const Icon(Icons.expand_more),
                    label: Text(
                      '$name ${(rows.length - visible).clamp(0, page)}행 더 보기',
                    ),
                  ),
              ],
            ),
    );
  }
}

String _direction(String? side) => switch (side) {
  'buy' => '매수',
  'sell' => '매도',
  _ => '구분 미확인',
};

String _issue(OrderRowIssue reason, bool pending) => switch (reason) {
  OrderRowIssue.identity => '원주문 식별 정보',
  OrderRowIssue.side => '매매 구분',
  OrderRowIssue.date => '미국 거래일',
  OrderRowIssue.time => '증권사 시각',
  OrderRowIssue.original => '원수량',
  OrderRowIssue.quantity => pending ? '잔량 범위' : '체결 수량 범위',
  OrderRowIssue.price => '단가',
  OrderRowIssue.duplicate => '중복·불명확한 원주문',
  OrderRowIssue.reused => '날짜가 다른 같은 취소 대상',
};

class _OrderHistoryTile extends StatelessWidget {
  const _OrderHistoryTile({
    super.key,
    required this.row,
    required this.current,
  });
  final OrderHistoryRow row;
  final bool current;
  String _shares(int? qty) => qty == null ? '미확인' : '$qty주';

  @override
  Widget build(BuildContext context) {
    final color = switch (row.side) {
      'buy' => AppColors.buy,
      'sell' => AppColors.sell,
      _ => AppColors.textSecondary,
    };
    final pending = row.pending;
    final price = row.price == null
        ? '단가 미확인'
        : 'USD ${row.price!.toStringAsFixed(2)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _SideTag(label: _direction(row.side), color: color),
            Text(
              row.symbol ?? '종목 미확인',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              row.exchange ?? '거래소 미확인',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '${pending != null ? '잔여' : '체결'} ${_shares(row.amount)} / 주문 ${_shares(row.original)} · $price',
        ),
        Text(
          '미국 거래일 ${displayTradingDate(row.date)} · 증권사 시각 ${row.time ?? '미확인'}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (row.orderNo != null)
          SelectableText(
            '원주문 ${row.orderNo}',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          const Text('원주문번호 미확인'),
        if (row.issues.isNotEmpty)
          Text(
            '확인 필요 · ${row.issues.map((issue) => _issue(issue, pending != null)).join(' · ')}',
            style: const TextStyle(color: AppColors.warning, fontSize: 12),
          ),
        if (current &&
            pending != null &&
            (row.issues.isEmpty ||
                pending.price == 0 &&
                    row.issues.length == 1 &&
                    row.issues.contains(OrderRowIssue.price)))
          PendingOrderCancelSection.forAccount(
            pending,
            key: ObjectKey(pending),
          ),
      ],
    );
  }
}

class _SideTag extends StatelessWidget {
  const _SideTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
