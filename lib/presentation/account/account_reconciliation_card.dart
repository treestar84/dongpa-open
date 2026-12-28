import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/broker_fields.dart';
import '../../core/date_format.dart';
import '../../data/account/resolve_unknown_orders.dart';
import '../../data/notifications/notification_navigation.dart';
import '../../domain/account/account_models.dart';
import '../../domain/account/operating_evidence.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../providers/account_read_provider.dart';
import '../../providers/account_reconciliation_provider.dart';
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/dongpa_operating_provider.dart';
import '../../providers/orders_provider.dart';
import '../operations/strategy_detail_screen.dart' show openStrategyDetail;
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import '../widgets/money_text.dart';

class AccountReconciliationCard extends ConsumerWidget {
  const AccountReconciliationCard({
    super.key,
    required this.snapshot,
    required this.onOpenOrders,
  });

  final AccountSnapshot snapshot;
  final VoidCallback onOpenOrders;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(accountReadProvider);
    if (!read.current || !identical(read.snapshot, snapshot)) {
      return _waiting('계좌 전체 조회를 다시 확인하세요.');
    }
    if (snapshot.environment != 'real') {
      return _waiting('모의 계좌입니다. 실제 회차와의 대사는 실전 계좌에서만 제공합니다.');
    }
    final result = ref.watch(dongpaAccountReconciliationProvider);
    // Listen to the AsyncValues too. Invalidating only the checkpoint can
    // retain the previous derived future until the next provider update.
    final checkpoint = ref.watch(dongpaOperatingCheckpointProvider);
    final journal = ref.watch(trackedOrdersProvider);
    if (checkpoint.isLoading || journal.isLoading || result.isLoading) {
      return _waiting('실제 회차와 주문 원장을 확인하고 있습니다.');
    }
    if (result.hasError || checkpoint.hasError || journal.hasError) {
      return _waiting('실제 원장 조회 실패 · 조회를 다시 시도하세요.');
    }
    final reconciliation = result.asData?.value;
    final adjust = TextButton.icon(
      icon: const Icon(Icons.fact_check_outlined),
      label: const Text('전략에서 실제 회차·잔액 조정'),
      onPressed: () {
        if (_current(ref)) {
          openStrategyDetail(context, ref, 'dongpa_soxl', initialSegment: 1);
        }
      },
    );
    if (reconciliation == null || checkpoint.asData?.value == null) {
      return _waiting(
        '실제 회차·잔액을 먼저 확인하세요. 시뮬레이션 보유와 미전송 주문은 실계좌 대사 대상이 아닙니다.',
        adjust,
      );
    }
    final orders = journal.requireValue;
    final unknown = summarizeUnknownOrders(orders);
    final evidence = reconciliation.evidence;
    final simulation = ref.watch(dongpaStateProvider);
    final lines = simulation.isLoading || simulation.hasError
        ? null
        : simulation.asData?.value.orderLines;
    final candidates = lines?.where((line) => line.qty > 0);
    return SectionCard(
      title: '동파 대사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('실계좌 조회 · ${localMinuteStamp(snapshot.fetchedAt)} (기기 시각)'),
          if (evidence != null)
            Text(
              '체결 조회 · 미국 동부 ${dateDash(evidence.window.first)} – ${dateDash(evidence.window.last)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 12),
          _ReconciliationPlainRow(
            '실제 원장 기준일',
            reconciliation.basisAsOf ?? '미확인',
          ),
          const Divider(height: 20),
          _ReconciliationStatusRow(
            label: 'SOXL 수량 대사',
            ok: reconciliation.holdingQtyMatched,
            value: reconciliation.holdingComparisonAvailable
                ? '실제 원장 ${reconciliation.localHoldingQty}주 · 계좌 ${reconciliation.accountHoldingQty}주 · 차이 ${reconciliation.holdingQtyDiff}'
                : '새 체결·회차를 확인하고 실제 원장을 확정하세요',
          ),
          if (evidence != null) ...[
            const SizedBox(height: 8),
            Text(
              '확정 회차 ${_shares(evidence.lotQty)} · 전략 외 ${_shares(evidence.outsideQty)} · 증권사 ${_shares(evidence.brokerQty)}',
            ),
            for (final reason in evidence.review)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _reason(reason, evidence),
                  style: const TextStyle(color: AppColors.warning),
                ),
              ),
          ],
          const Divider(height: 20),
          _ReconciliationStatusRow(
            label: '미체결 주문 대사',
            ok:
                reconciliation.pendingOrdersMatched &&
                !(evidence?.receipts.any(
                      (r) => r.status != ReceiptStatus.matched,
                    ) ??
                    false),
            value:
                '로컬 ${reconciliation.localOrderCount}개 · 계좌 ${reconciliation.accountPendingOrderCount}개 · 매칭 ${reconciliation.matchedOrderCount}개',
          ),
          if (evidence != null && evidence.receipts.isNotEmpty)
            _ReceiptList(
              key: ObjectKey(evidence),
              evidence: evidence,
              onOrder: (order) {
                if (!_current(ref) ||
                    !identical(
                      checkpoint,
                      ref.read(dongpaOperatingCheckpointProvider),
                    ) ||
                    !identical(
                      result,
                      ref.read(dongpaAccountReconciliationProvider),
                    )) {
                  return;
                }
                final active = ref.read(trackedOrdersProvider);
                if (active.isLoading ||
                    active.hasError ||
                    !identical(orders, active.asData?.value) ||
                    orders.where((o) => o.id == order.id).length != 1) {
                  return;
                }
                context.go(
                  Uri(
                    path: '/dashboard',
                    queryParameters: {
                      'section': 'orders',
                      'scope': notificationScope(snapshot.scopeKey!),
                      'order': order.id,
                      'from': 'account',
                    },
                  ).toString(),
                );
              },
            ),
          if (unknown.candidateCount > 0) ...[
            const Divider(height: 18),
            _ReconciliationPlainRow(
              '결과불명 주문',
              '${unknown.candidateCount}건 → 해소 ${unknown.resolvedCount}건',
            ),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('미체결·체결 내역 보기'),
            onPressed: () {
              if (_current(ref)) onOpenOrders();
            },
          ),
          adjust,
          const Divider(height: 18),
          const _ReconciliationPlainRow(
            '자산 비교',
            '비교 제외 · 계좌 전체 자산은 전략 자산과 범위가 다릅니다.',
          ),
          if (lines != null) ...[
            const SizedBox(height: 10),
            _ReconciliationPlainRow('예약/손절 확인', _reservationSummary(lines)),
          ],
          if (candidates != null && candidates.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              '시뮬레이션 주문 후보 (미전송)',
              style: TextStyle(
                color: AppColors.accentLight,
                fontWeight: FontWeight.w700,
              ),
            ),
            for (final line in candidates)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 8,
                  children: [
                    Text(line.orderType.startsWith('BUY') ? '매수' : '매도'),
                    Text(
                      'SOXL ${_orderMethod(line.orderType)} ${formatDongpaUnit(line)} × ${line.qty}주',
                    ),
                    Text(line.sourceDate),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  bool _current(WidgetRef ref) => ref
      .read(accountReadProvider)
      .isCurrent(snapshot, ref.read(orderClockProvider)());

  Widget _waiting(String message, [Widget? action]) => SectionCard(
    title: '동파 대사',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Text(message), ?action],
    ),
  );
}

String _shares(int? qty) => qty == null ? '미확인' : '$qty주';

String _reason(OperatingReview reason, OperatingEvidence e) => switch (reason) {
  OperatingReview.incomplete => '실계좌 전체 조회가 필요합니다.',
  OperatingReview.invalidCheckpoint => '실제 원장 기준일을 확인할 수 없습니다.',
  OperatingReview.outsideWindow => '원장 기준일이 체결 조회 범위보다 이전입니다.',
  OperatingReview.futureCheckpoint => '원장 기준일이 계좌 조회일보다 늦습니다.',
  OperatingReview.unknownFillDate => '거래일 미확인 체결 ${e.unknownDateCount}건',
  OperatingReview.laterFill => '원장 기준일 이후 체결 ${e.laterFillCount}건',
  OperatingReview.invalidHoldings => '보유 수량 또는 합계를 확인할 수 없습니다.',
  OperatingReview.invalidPendingQuantity => '미체결 원수량 또는 잔량을 확인할 수 없습니다.',
  OperatingReview.reducedRemaining => '원주문보다 잔량이 적습니다. 체결 내역을 확인하세요.',
  OperatingReview.partialJournal => '원장에 부분체결 주문이 있습니다.',
};

String _status(ReceiptStatus status) => switch (status) {
  ReceiptStatus.invalid => '번호·거래일 미확인',
  ReceiptStatus.ambiguous => '중복 · 연결 보류',
  ReceiptStatus.localOnly => '앱에만 있음',
  ReceiptStatus.brokerOnly => '증권사에만 있음',
  ReceiptStatus.conflict => '주문 정보 불일치',
  ReceiptStatus.partial => '원주문 확인 · 잔량 검토',
  ReceiptStatus.matched => '양쪽 확인',
};

String _field(ReceiptConflict conflict) => switch (conflict) {
  ReceiptConflict.venue => '거래소',
  ReceiptConflict.side => '매매 구분',
  ReceiptConflict.quantity => '원수량',
  ReceiptConflict.price => '단가',
  ReceiptConflict.remaining => '잔량',
};

class _ReceiptList extends StatefulWidget {
  const _ReceiptList({
    super.key,
    required this.evidence,
    required this.onOrder,
  });
  final OperatingEvidence evidence;
  final ValueChanged<TrackedOrder> onOrder;

  @override
  State<_ReceiptList> createState() => _ReceiptListState();
}

class _ReceiptListState extends State<_ReceiptList> {
  int limit = 10;
  // The containing account list stores a double scroll offset. Expansion
  // state must not reuse that key or survive a new observation.
  final _bucket = PageStorageBucket();
  @override
  Widget build(BuildContext context) {
    final groups = widget.evidence.receipts;
    final count = groups
        .where((row) => row.status != ReceiptStatus.matched)
        .length;
    return PageStorage(
      bucket: _bucket,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Text(
            '원주문 ${groups.length}묶음 · 검토 $count묶음',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const Text('거래일과 원주문번호 기준 · 확인이 필요한 항목 먼저'),
          for (final row in groups.take(limit))
            _ReceiptTile(
              key: ObjectKey(row),
              row: row,
              last: widget.evidence.window.last,
              onOrder: widget.onOrder,
            ),
          if (groups.length > limit)
            TextButton(
              onPressed: () => setState(() => limit += 10),
              child: Text('원주문 더 보기 · $limit / ${groups.length}'),
            ),
        ],
      ),
    );
  }
}

class _ReceiptTile extends StatefulWidget {
  const _ReceiptTile({
    super.key,
    required this.row,
    required this.last,
    required this.onOrder,
  });
  final ReceiptEvidence row;
  final DateTime last;
  final ValueChanged<TrackedOrder> onOrder;

  @override
  State<_ReceiptTile> createState() => _ReceiptTileState();
}

class _ReceiptTileState extends State<_ReceiptTile> {
  int limit = 10;
  String _no(String? number) =>
      hasBrokerIdentifier(number) ? number! : '번호 미확인';
  String _date(String? raw) {
    final date = brokerDate(raw);
    return date == null || date.isAfter(widget.last)
        ? '거래일 미확인'
        : dateDash(date);
  }

  String _quote(
    String? venue,
    String side,
    int? qty,
    double price, {
    bool moc = false,
  }) {
    final market = hasBrokerIdentifier(venue) ? venue! : '거래소 미확인';
    final direction = switch (side) {
      'buy' => '매수',
      'sell' => '매도',
      _ => '방향 미확인',
    };
    final amount = moc
        ? '체결가 미정'
        : price.isFinite && price > 0
        ? 'USD $price'
        : '단가 미확인';
    return '$market · $direction ${_shares(qty)} · $amount';
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final total = row.local.length + row.pending.length;
    final count = '앱 ${row.local.length}건 · 증권사 ${row.pending.length}건';
    final local = row.local.firstOrNull;
    final broker = row.pending.firstOrNull;
    // The header names only the grouping key. All candidates are listed
    // separately below, including every duplicate with its own audit link.
    final day = _date(local?.recordedTradingDate ?? broker?.tradingDate);
    final no = _no(local?.orderNo ?? broker?.orderNo);
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: Text(
        _status(row.status),
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: row.status == ReceiptStatus.matched
              ? AppColors.statusOk
              : AppColors.warning,
        ),
      ),
      subtitle: Text('$day · $no\n$count'),
      children: [
        if (row.conflicts.isNotEmpty)
          Text(
            '확인 항목 · ${row.conflicts.map(_field).join(' · ')}',
            style: const TextStyle(color: AppColors.warning),
          ),
        for (final order in row.local.take(limit)) ...[
          const SizedBox(height: 8),
          Text(
            '앱 · ${_quote(order.exchange, order.side.name, order.qty > 0 && order.qty <= maxExactShares ? order.qty : null, order.price, moc: order.method == 'MOC')}',
          ),
          if (order.id.trim().isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.manage_search, size: 18),
                label: Text('실행 감사 열기 · ${order.id}'),
                onPressed: () => widget.onOrder(order),
              ),
            ),
        ],
        if (limit > row.local.length)
          for (final order in row.pending.take(limit - row.local.length)) ...[
            const SizedBox(height: 8),
            Text(
              '증권사 · ${_quote(order.exchange, order.side, exactShares(order.qty), order.price)}',
            ),
            Text('잔량 ${_shares(_remaining(order))}'),
          ],
        if (total > limit)
          TextButton(
            onPressed: () => setState(() => limit += 10),
            child: Text('이 묶음 더 보기 · $limit / $total'),
          ),
      ],
    );
  }

  int? _remaining(PendingOrder order) {
    final original = exactShares(order.qty),
        remaining = exactShares(order.remainingQty);
    return original == null || remaining == null || remaining > original
        ? null
        : remaining;
  }
}

class _ReconciliationStatusRow extends StatelessWidget {
  const _ReconciliationStatusRow({
    required this.label,
    required this.ok,
    required this.value,
  });

  final String label;
  final bool ok;
  final String value;

  @override
  Widget build(BuildContext context) {
    final color = ok ? AppColors.statusOk : AppColors.warning;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          ok ? Icons.check_circle_outline : Icons.info_outline,
          color: color,
          size: 18,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  color: AppColors.textSecondary,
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

class _ReconciliationPlainRow extends StatelessWidget {
  const _ReconciliationPlainRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      runSpacing: 4,
      spacing: 10,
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
    );
  }
}

String _orderMethod(String orderType) =>
    orderType.endsWith('MOC') ? 'MOC' : 'LOC';

String _reservationSummary(List<DongpaOrderLine> lines) {
  final moc = lines.where((line) => line.orderType == 'SELL_MOC').length;
  final reservations = lines
      .where((line) => line.reservationDate != null)
      .length;
  if (moc == 0 && reservations == 0) return '대상 없음';
  return 'MOC $moc개 · 예약 $reservations개';
}
