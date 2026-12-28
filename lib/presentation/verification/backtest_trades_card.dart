import 'package:flutter/material.dart';

import '../../core/date_format.dart';
import '../../domain/backtest/backtest_trade_book.dart';
import '../design_system/ds_components.dart';
import '../design_system/ds_motion.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart' show formatUsd, formatSignedUsd;
import 'lab_metrics.dart';

class BacktestTradesCard extends StatelessWidget {
  // The lab supplies a stable execution key. Standalone callers that swap a
  // book without a key must also lose filters, expansion and page state.
  BacktestTradesCard({Key? key, required this.book})
    : super(key: key ?? ObjectKey(book));
  final BacktestTradeBook book;

  @override
  Widget build(BuildContext context) => PageStorage(
    bucket: PageStorageBucket(),
    child: DsExpandable(
      title: '트레이드 목록',
      subtitle:
          '전체 ${book.rows.length}건 · 청산 ${book.closedCount}건 · 미청산 ${book.openCount}건${book.unverifiedCount > 0 ? " · 확인 필요 ${book.unverifiedCount}건" : ""}',
      children: [
        if (book.rows.isEmpty)
          const Text('트레이드 없음', style: labNote)
        else
          _Trades(book),
      ],
    ),
  );
}

class _Trades extends StatefulWidget {
  const _Trades(this.book);
  final BacktestTradeBook book;

  @override
  State<_Trades> createState() => _TradesState();
}

class _TradesState extends State<_Trades> {
  final _controller = TextEditingController();
  final _head = GlobalKey();
  TradeFilter filter = TradeFilter.all;
  TradeOrder order = TradeOrder.newest;
  int page = 0;
  bool _announcePage = false;
  late TradeSelection selection = widget.book.query();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _refresh({TradeFilter? status, TradeOrder? sort}) {
    setState(() {
      filter = status ?? filter;
      order = sort ?? order;
      page = 0;
      _announcePage = false;
      selection = widget.book.query(
        filter: filter,
        order: order,
        search: _controller.text,
      );
    });
  }

  void _changePage(int value) {
    setState(() {
      page = value;
      _announcePage = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final head = _head.currentContext;
      if (mounted && head != null) Scrollable.ensureVisible(head);
    });
  }

  @override
  Widget build(BuildContext context) {
    final total = selection.rows.length;
    final first = page * TradeSelection.pageSize;
    final last = (first + TradeSelection.pageSize).clamp(0, total);
    final amount = selection.realized;
    final end = widget.book.end;
    final count = selection.pageCount;
    final active =
        filter != TradeFilter.all ||
        order != TradeOrder.newest ||
        _controller.text.isNotEmpty ||
        page > 0;
    Widget pager(String name) => LabPager(
      name: name,
      index: page,
      count: count,
      noun: '페이지',
      onChanged: _changePage,
    );
    return Column(
      key: const ValueKey('backtest-lab-trades-table'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('lab-trade-query'),
          controller: _controller,
          onChanged: (_) => _refresh(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: '거래 검색',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '검색어 지우기',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _controller.clear();
                      _refresh();
                    },
                  ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          '진입·청산·예정일, 태그, 수량을 함께 검색할 수 있습니다. 예) 202603 SF 2주',
          style: labNote,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final value in TradeFilter.values)
              ChoiceChip(
                key: ValueKey('lab-trade-filter-${value.name}'),
                label: Text(switch (value) {
                  TradeFilter.all => '전체',
                  TradeFilter.closed => '청산',
                  TradeFilter.open => '미청산',
                  TradeFilter.due => '예정일 도래',
                  TradeFilter.unverified => '확인 필요',
                }),
                selected: filter == value,
                showCheckmark: false,
                onSelected: (_) => _refresh(status: value),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const Text('표시 순서', style: labNote),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final value in TradeOrder.values)
              ChoiceChip(
                key: ValueKey('lab-trade-order-${value.name}'),
                label: Text(switch (value) {
                  TradeOrder.newest => '최근 진입',
                  TradeOrder.oldest => '오래된 진입',
                  TradeOrder.highest => '손익 높은 순',
                  TradeOrder.lowest => '손익 낮은 순',
                }),
                selected: order == value,
                showCheckmark: false,
                onSelected: (_) => _refresh(sort: value),
              ),
          ],
        ),
        if (active)
          TextButton(
            key: const ValueKey('lab-trade-reset'),
            onPressed: () {
              _controller.clear();
              _refresh(status: TradeFilter.all, sort: TradeOrder.newest);
            },
            child: const Text('검색·정렬 초기화'),
          ),
        const SizedBox(height: 10),
        Semantics(
          liveRegion: true,
          child: Text(
            '전체 ${widget.book.rows.length}건 중 검색 결과 $total건',
            key: const ValueKey('lab-trade-matches'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        if (total == 0)
          const Text('조건에 맞는 거래가 없습니다.', style: labNote)
        else ...[
          const SizedBox(height: 8),
          if (amount != null)
            LabMetrics(
              rows: [
                (
                  '검색 결과 청산 ${selection.closedCount}건 실현손익',
                  formatSignedUsd(amount),
                ),
              ],
            )
          else if (selection.unverifiedCount > 0)
            Text(
              '확인 필요 ${selection.unverifiedCount}건이 포함되어 손익을 합산하지 않았습니다. 청산 필터로 확인된 거래만 볼 수 있습니다.',
              style: labNote.copyWith(color: AppColors.focusAmber),
            )
          else if (selection.closedCount > 0)
            const Text('계산할 수 있는 범위를 벗어나 손익 합계를 표시하지 않습니다.', style: labNote)
          else
            const Text('검색 결과에 청산 거래가 없습니다.', style: labNote),
          if (selection.openCount > 0)
            Text('미청산 ${selection.openCount}건은 실현손익에서 제외합니다.', style: labNote),
          if (end != null)
            Text(
              '실행 종료일 ${dateDash(end)} · 예정일이 도래해도 실제 청산 기록이 있어야 청산으로 집계합니다.',
              style: labNote,
            ),
          const Text('전체 성과에는 보유 중인 자산의 평가 변동도 포함됩니다.', style: labNote),
          const Divider(height: 24),
          Semantics(
            key: _head,
            liveRegion: _announcePage,
            child: Text(
              '현재 ${first + 1}–$last / $total건',
              key: const ValueKey('lab-trade-range'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (count > 1) pager('lab-trade-page'),
          if (count > 2)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: page > 0 ? () => _changePage(0) : null,
                  child: const Text('처음으로'),
                ),
                TextButton(
                  onPressed: page + 1 < count
                      ? () => _changePage(count - 1)
                      : null,
                  child: const Text('마지막으로'),
                ),
              ],
            ),
          for (final row in selection.page(page))
            _TradeRow(
              key: ValueKey('backtest-lab-trade-row-${row.index}'),
              row: row,
            ),
          if (count > 1) pager('lab-trade-bottom'),
        ],
      ],
    );
  }
}

class _TradeRow extends StatelessWidget {
  const _TradeRow({required super.key, required this.row});
  final ReviewedTrade row;

  String _reason(TradeIssue issue) => switch (issue) {
    TradeIssue.end => '실행 종료일을 확인할 수 없습니다.',
    TradeIssue.range => '진입일 또는 청산일이 실행 기간을 벗어났습니다.',
    TradeIssue.dates => '청산일 또는 예정일이 진입일보다 이릅니다.',
    TradeIssue.quantity => '진입 수량을 확인해야 합니다.',
    TradeIssue.price => '진입가 또는 청산가를 확인해야 합니다.',
    TradeIssue.incomplete => '청산일, 청산가와 손익 기록이 완전하지 않습니다.',
    TradeIssue.proceeds => '실현손익이 유효한 금액이 아닙니다.',
    TradeIssue.duration => '보유일이 진입일·청산일의 차이와 맞지 않습니다.',
  };

  String _money(double? price) => price == null
      ? '기록 없음'
      : price.isFinite && price > 0
      ? formatUsd(price)
      : '확인 필요';

  @override
  Widget build(BuildContext context) {
    final t = row.trade;
    final pnl = row.realized;
    final status = switch (row.status) {
      TradeStatus.closed => '청산 · ${formatSignedUsd(pnl!)}',
      TradeStatus.holding => '보유중',
      TradeStatus.due => '예정일 도래 · 미청산',
      TradeStatus.unverified => '기록 확인 필요',
    };
    final color = pnl == null
        ? (row.status == TradeStatus.holding
              ? AppColors.textPrimary
              : AppColors.focusAmber)
        : pnl > 0
        ? AppColors.marketUp
        : pnl < 0
        ? AppColors.marketDown
        : AppColors.textPrimary;
    final days = row.holdingDays;
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: ExpansionTile(
        expansionAnimationStyle: DsMotion.sheet(context),
        tilePadding: EdgeInsets.zero,
        title: Text(
          '#${row.index + 1} · ${t.tag.trim().isEmpty ? "태그 없음" : t.tag} · ${t.qty}주',
          style: DsTextStyles.sectionLabel,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${dateDash(t.entryDate)} 진입', style: labNote),
            Text(
              status,
              style: labNote.copyWith(
                color: color,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (row.issue case final issue?)
                Text(
                  _reason(issue),
                  style: labNote.copyWith(color: AppColors.focusAmber),
                ),
              const SizedBox(height: 8),
              LabMetrics(
                rows: [
                  ('진입일', dateDash(t.entryDate)),
                  ('진입 단가', _money(t.entryPrice)),
                  ('진입 수량', '${t.qty}주'),
                  (
                    '청산 예정일',
                    t.scheduledExitDate == null
                        ? '기록 없음'
                        : dateDash(t.scheduledExitDate!),
                  ),
                  (
                    '실제 청산일',
                    t.exitDate == null ? '기록 없음' : dateDash(t.exitDate!),
                  ),
                  if (!row.isOpen) ...[
                    ('청산 단가', _money(t.exitPrice)),
                    ('보유 기간', days == null ? '확인 필요' : '$days일'),
                    (
                      '비용 차감 후 실현손익',
                      pnl == null ? '확인 필요' : formatSignedUsd(pnl),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
            ],
          ),
        ],
      ),
    );
  }
}
