import 'package:flutter/material.dart';

import '../../domain/dongpa/dongpa_types.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';

class DongpaOrderTables extends StatelessWidget {
  const DongpaOrderTables({super.key, required this.state});

  final DongpaState state;

  @override
  Widget build(BuildContext context) {
    final sellOrders = state.orderLines
        .where((line) => line.orderType == 'SELL_LOC')
        .toList();
    return Column(
      key: const ValueKey('target-and-merged-orders'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '목표가 매도 후보',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        _TargetSellTable(rows: sellOrders),
        const Divider(height: 24, color: AppColors.border),
        const Text(
          '합산 주문',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        _MergedTable(rows: state.mergedOrderLines),
        if (state.boardSummary.todayStopLossCount > 0) ...[
          const SizedBox(height: 8),
          Text(
            '오늘 손절예정일 포지션 ${state.boardSummary.todayStopLossCount}건 - MOC 강제청산 확인',
            style: const TextStyle(color: AppColors.negative, fontSize: 11),
          ),
        ],
      ],
    );
  }
}

class _TargetSellTable extends StatelessWidget {
  const _TargetSellTable({required this.rows});

  final List<DongpaOrderLine> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return const Text(
        '목표가 매도 후보 없음',
        style: TextStyle(color: AppColors.textMuted, fontSize: 12),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowHeight: 32,
        dataRowMinHeight: 32,
        dataRowMaxHeight: 36,
        columns: const [
          DataColumn(label: Text('날짜')),
          DataColumn(label: Text('매도목표가'), numeric: true),
          DataColumn(label: Text('수량'), numeric: true),
          DataColumn(label: Text('손절예정일')),
          DataColumn(label: Text('모드')),
        ],
        rows: [
          for (final row in rows)
            DataRow(
              cells: [
                DataCell(Text(row.sourceDate)),
                DataCell(
                  Text(
                    formatDongpaUnit(row),
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                DataCell(
                  Text(
                    '${row.qty}',
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                DataCell(Text(row.stopLossDate ?? '-')),
                const DataCell(Text('LOC')),
              ],
            ),
        ],
      ),
    );
  }
}

class _MergedTable extends StatelessWidget {
  const _MergedTable({required this.rows});

  final List<DongpaMergedOrderLine> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return const Text(
        '오늘 주문 없음',
        style: TextStyle(color: AppColors.textMuted, fontSize: 12),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowHeight: 32,
        dataRowMinHeight: 32,
        dataRowMaxHeight: 36,
        columns: const [
          DataColumn(label: Text('구분')),
          DataColumn(label: Text('가격'), numeric: true),
          DataColumn(label: Text('수량'), numeric: true),
          DataColumn(label: Text('포함 날짜')),
        ],
        rows: [
          for (final row in rows)
            DataRow(
              cells: [
                DataCell(Text(_orderType(row.orderType))),
                DataCell(
                  Text(
                    formatDongpaUnit(row),
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                DataCell(
                  Text(
                    '${row.qty}',
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                DataCell(Text(row.sourceDates.join(', '))),
              ],
            ),
        ],
      ),
    );
  }
}

String _orderType(String value) => switch (value) {
  'BUY_LOC' => '매수LOC',
  'SELL_MOC' => '매도MOC',
  _ => '매도LOC',
};
