import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/broker/broker_types.dart';
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../dongpa_parity/dongpa_order_tables.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/section_card.dart';

// ── 주문 준비 카드 ────────────────────────────────────────────────────────────

class OrderPrepCard extends ConsumerWidget {
  const OrderPrepCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref
        .watch(dongpaStateProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    final accountNo = ref
        .watch(activeBrokerRepositoryProvider)
        .maybeWhen(data: (repo) => repo?.accountNo, orElse: () => null);

    return SectionCard(
      title: 'Order Prep',
      child: state == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _OrderPrepHeader(
                  accountNo: accountNo,
                  orderCount: state.orderLines.length,
                  mergedCount: state.mergedOrderLines.length,
                ),
                const SizedBox(height: 12),
                _OrderPrepWarnings(lines: state.orderLines),
                const SizedBox(height: 12),
                _OrderPrepRows(lines: state.orderLines, accountNo: accountNo),
                const SizedBox(height: 12),
                _OrderPrepMergedRows(lines: state.mergedOrderLines),
                const SizedBox(height: 12),
                DongpaOrderTables(state: state),
              ],
            ),
    );
  }
}

class _OrderPrepHeader extends StatelessWidget {
  const _OrderPrepHeader({
    required this.accountNo,
    required this.orderCount,
    required this.mergedCount,
  });

  final String? accountNo;
  final int orderCount;
  final int mergedCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          _OrderPrepMetricRow('계좌', maskedBrokerAccount(accountNo)),
          const SizedBox(height: 6),
          _OrderPrepMetricRow('브로커 행', '$orderCount개'),
          const SizedBox(height: 6),
          _OrderPrepMetricRow('합산 주문', '$mergedCount개'),
        ],
      ),
    );
  }
}

class _OrderPrepWarnings extends StatelessWidget {
  const _OrderPrepWarnings({required this.lines});

  final List<DongpaOrderLine> lines;

  @override
  Widget build(BuildContext context) {
    final warningLines = lines
        .where(
          (line) =>
              line.orderType == 'SELL_MOC' || line.reservationDate != null,
        )
        .toList();
    if (warningLines.isEmpty) {
      return const _OrderPrepNotice(
        icon: Icons.check_circle_outline,
        color: AppColors.statusOk,
        title: '브로커 경고 없음',
        detail: '손절/MOC 또는 예약 주문 확인 대상이 없습니다.',
      );
    }

    return Column(
      children: [
        for (var i = 0; i < warningLines.length; i++) ...[
          _OrderPrepNotice(
            icon: warningLines[i].orderType == 'SELL_MOC'
                ? Icons.priority_high
                : Icons.event_available_outlined,
            color: warningLines[i].orderType == 'SELL_MOC'
                ? AppColors.statusError
                : AppColors.warning,
            title: warningLines[i].orderType == 'SELL_MOC'
                ? '손절/MOC 확인'
                : '예약 주문 확인',
            detail: orderPrepReason(warningLines[i]),
          ),
          if (i < warningLines.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _OrderPrepRows extends StatelessWidget {
  const _OrderPrepRows({required this.lines, required this.accountNo});

  final List<DongpaOrderLine> lines;
  final String? accountNo;

  @override
  Widget build(BuildContext context) {
    return _OrderPrepPanel(
      title: '브로커 준비 행',
      trailing: _OrderPrepCopyActions(
        tsvKey: const ValueKey('operations-copy-broker-ready-orders'),
        csvKey: const ValueKey('operations-copy-broker-ready-orders-csv'),
        disabled: lines.isEmpty,
        onCopyTsv: () => _copyOrderPrepText(
          context,
          text: _orderPrepBrokerText(lines, accountNo: accountNo),
          message: '브로커 준비 행 TSV를 복사했습니다',
        ),
        onCopyCsv: () => _copyOrderPrepText(
          context,
          text: _orderPrepBrokerCsvText(lines, accountNo: accountNo),
          message: '브로커 준비 행 CSV를 복사했습니다',
        ),
      ),
      child: lines.isEmpty
          ? const Text(
              '오늘 준비할 브로커 주문 행이 없습니다',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          : Column(
              children: [
                for (var i = 0; i < lines.length; i++) ...[
                  _OrderPrepLineRow.broker(lines[i]),
                  if (i < lines.length - 1)
                    const Divider(height: 1, color: AppColors.border),
                ],
              ],
            ),
    );
  }
}

class _OrderPrepMergedRows extends StatelessWidget {
  const _OrderPrepMergedRows({required this.lines});

  final List<DongpaMergedOrderLine> lines;

  @override
  Widget build(BuildContext context) {
    return _OrderPrepPanel(
      title: '합산 주문 내역',
      trailing: _OrderPrepCopyActions(
        tsvKey: const ValueKey('operations-copy-merged-orders'),
        csvKey: const ValueKey('operations-copy-merged-orders-csv'),
        disabled: lines.isEmpty,
        onCopyTsv: () => _copyOrderPrepText(
          context,
          text: _orderPrepMergedText(lines),
          message: '병합 주문 행 TSV를 복사했습니다',
        ),
        onCopyCsv: () => _copyOrderPrepText(
          context,
          text: _orderPrepMergedCsvText(lines),
          message: '병합 주문 행 CSV를 복사했습니다',
        ),
      ),
      child: lines.isEmpty
          ? const Text(
              '병합할 주문 행이 없습니다',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          : Column(
              children: [
                for (var i = 0; i < lines.length; i++) ...[
                  _OrderPrepLineRow.merged(lines[i]),
                  if (i < lines.length - 1)
                    const Divider(height: 1, color: AppColors.border),
                ],
              ],
            ),
    );
  }
}

class _OrderPrepCopyActions extends StatelessWidget {
  const _OrderPrepCopyActions({
    required this.tsvKey,
    required this.csvKey,
    required this.disabled,
    required this.onCopyTsv,
    required this.onCopyCsv,
  });

  final Key tsvKey;
  final Key csvKey;
  final bool disabled;
  final VoidCallback onCopyTsv;
  final VoidCallback onCopyCsv;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: tsvKey,
          tooltip: 'TSV 복사',
          icon: const Icon(
            Icons.copy_all,
            size: 18,
            color: AppColors.textSecondary,
          ),
          onPressed: disabled ? null : onCopyTsv,
        ),
        IconButton(
          key: csvKey,
          tooltip: 'CSV 복사',
          icon: const Icon(
            Icons.table_rows_outlined,
            size: 18,
            color: AppColors.textSecondary,
          ),
          onPressed: disabled ? null : onCopyCsv,
        ),
      ],
    );
  }
}

class _OrderPrepPanel extends StatelessWidget {
  const _OrderPrepPanel({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: AppColors.accentLight,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _OrderPrepLineRow extends StatelessWidget {
  _OrderPrepLineRow.broker(DongpaOrderLine line)
    : orderType = line.orderType,
      price = formatDongpaUnit(line),
      qty = line.qty,
      dates = line.sourceDate,
      reason = orderPrepReason(line);

  _OrderPrepLineRow.merged(DongpaMergedOrderLine line)
    : orderType = line.orderType,
      price = formatDongpaUnit(line),
      qty = line.qty,
      dates = line.sourceDates.join(', '),
      reason = null;

  final String orderType;
  final String price;
  final int qty;
  final String dates;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final color = orderType.startsWith('BUY') ? AppColors.buy : AppColors.sell;
    const detailStyle = TextStyle(color: AppColors.textMuted, fontSize: 11);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              '${_orderPrepSide(orderType)} ${_orderPrepMethod(orderType)}',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SOXL  $price  ×  $qty주',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (reason case final detail?) ...[
                  const SizedBox(height: 2),
                  Text(detail, style: detailStyle),
                ],
                if (dates.isNotEmpty) Text('기준일 $dates', style: detailStyle),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderPrepNotice extends StatelessWidget {
  const _OrderPrepNotice({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderPrepMetricRow extends StatelessWidget {
  const _OrderPrepMetricRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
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
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

String _orderPrepAccountText(String? accountNo) =>
    maskedBrokerAccount(accountNo);

String _orderPrepSide(String orderType) =>
    orderType.startsWith('BUY') ? '매수' : '매도';

String orderPrepSubmitSide(String orderType) =>
    orderType.startsWith('BUY') ? 'buy' : 'sell';

String _orderPrepMethod(String orderType) =>
    orderType.endsWith('MOC') ? 'MOC' : 'LOC';

class OrderPrepCandidate {
  const OrderPrepCandidate({
    required this.id,
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.method,
    required this.line,
  });

  final String id;
  final String symbol;
  final String exchange;
  final String side;
  final String method;
  final DongpaOrderLine line;

  String get label =>
      '$symbol ${side == 'buy' ? '매수' : '매도'} $method ${formatDongpaUnit(line)} × ${line.qty}주';
}

List<OrderPrepCandidate> buildOrderPrepCandidates(List<DongpaOrderLine> lines) {
  return [
    for (var i = 0; i < lines.length; i++)
      OrderPrepCandidate(
        id: '$i-${lines[i].orderType}-${lines[i].price}-${lines[i].qty}-${lines[i].sourceDate}',
        symbol: 'SOXL',
        exchange: 'NASD',
        side: orderPrepSubmitSide(lines[i].orderType),
        method: _orderPrepMethod(lines[i].orderType),
        line: lines[i],
      ),
  ];
}

String orderPrepReason(DongpaOrderLine line) {
  if (line.orderType == 'BUY_LOC') {
    return line.stopLossDate == null
        ? '오늘 신규 매수 후보'
        : '오늘 신규 매수 후보, 손절일 ${line.stopLossDate}';
  }
  if (line.orderType == 'SELL_MOC') return '손절일 도래, MOC 확인 필요';
  if (line.reservationDate != null) {
    return '목표가 매도 예약 확인일 ${line.reservationDate}';
  }
  return '보유 포지션 목표가 매도';
}

String _orderPrepBrokerText(
  List<DongpaOrderLine> lines, {
  required String? accountNo,
}) {
  final rows = <String>[
    'account\tsymbol\tside\tmethod\tprice\tqty\treason\treservation_date\tstop_loss_date',
  ];
  for (final line in lines) {
    rows.add(
      [
        _orderPrepAccountText(accountNo),
        'SOXL',
        _orderPrepSide(line.orderType),
        _orderPrepMethod(line.orderType),
        line.brokerPrice,
        line.qty.toString(),
        orderPrepReason(line),
        line.reservationDate ?? '',
        line.stopLossDate ?? '',
      ].join('\t'),
    );
  }
  return rows.join('\n');
}

String _orderPrepBrokerCsvText(
  List<DongpaOrderLine> lines, {
  required String? accountNo,
}) {
  final rows = <List<String>>[
    [
      'account',
      'symbol',
      'side',
      'method',
      'price',
      'qty',
      'reason',
      'reservation_date',
      'stop_loss_date',
    ],
  ];
  for (final line in lines) {
    rows.add([
      _orderPrepAccountText(accountNo),
      'SOXL',
      _orderPrepSide(line.orderType),
      _orderPrepMethod(line.orderType),
      line.brokerPrice,
      line.qty.toString(),
      orderPrepReason(line),
      line.reservationDate ?? '',
      line.stopLossDate ?? '',
    ]);
  }
  return rows.map(_csvRow).join('\n');
}

String _orderPrepMergedText(List<DongpaMergedOrderLine> lines) {
  final rows = <String>['symbol\tside\tmethod\tprice\tqty\tsource_dates'];
  for (final line in lines) {
    rows.add(
      [
        'SOXL',
        _orderPrepSide(line.orderType),
        _orderPrepMethod(line.orderType),
        line.brokerPrice,
        line.qty.toString(),
        line.sourceDates.join(','),
      ].join('\t'),
    );
  }
  return rows.join('\n');
}

String _orderPrepMergedCsvText(List<DongpaMergedOrderLine> lines) {
  final rows = <List<String>>[
    ['symbol', 'side', 'method', 'price', 'qty', 'source_dates'],
  ];
  for (final line in lines) {
    rows.add([
      'SOXL',
      _orderPrepSide(line.orderType),
      _orderPrepMethod(line.orderType),
      line.brokerPrice,
      line.qty.toString(),
      line.sourceDates.join(','),
    ]);
  }
  return rows.map(_csvRow).join('\n');
}

String _csvRow(List<String> cells) => cells.map(_csvCell).join(',');

String _csvCell(String value) {
  final escaped = value.replaceAll('"', '""');
  final shouldQuote =
      escaped.contains(',') || escaped.contains('"') || escaped.contains('\n');
  return shouldQuote ? '"$escaped"' : escaped;
}

Future<void> _copyOrderPrepText(
  BuildContext context, {
  required String text,
  required String message,
}) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: AppColors.surfaceVariant,
      behavior: SnackBarBehavior.floating,
    ),
  );
}
