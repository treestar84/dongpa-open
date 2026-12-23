import 'package:flutter/material.dart';

import '../../data/dongpa/dongpa_table_projections.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../theme/colors.dart';

class DongpaRecordDenseTable extends StatelessWidget {
  const DongpaRecordDenseTable({super.key, required this.records});

  final List<DongpaBoardRow> records;

  @override
  Widget build(BuildContext context) => _RecordTable(
    key: const ValueKey('daily-operation-table'),
    title: '일별 운용 이력',
    subtitle: '최근 거래일부터 주문과 잔고를 표시합니다',
    columns: dongpaBoardDenseColumns,
    records: records.reversed.toList(),
  );
}

class DongpaRecordLedgerTable extends StatelessWidget {
  const DongpaRecordLedgerTable({super.key, required this.records});

  final List<DongpaBoardRow> records;

  @override
  Widget build(BuildContext context) => _RecordTable(
    key: const ValueKey('record-ledger-table'),
    title: '거래 원장 상세',
    subtitle: '최근 거래일부터 매매 내역을 표시합니다',
    columns: dongpaRecordLedgerColumns,
    records: records.reversed.toList(),
  );
}

class _RecordTable extends StatefulWidget {
  const _RecordTable({
    super.key,
    required this.title,
    required this.subtitle,
    required this.columns,
    required this.records,
  });

  final String title;
  final String subtitle;
  final List<DongpaRecordColumn> columns;
  final List<DongpaBoardRow> records;

  @override
  State<_RecordTable> createState() => _RecordTableState();
}

class _RecordTableState extends State<_RecordTable> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final displayed = _showAll
        ? widget.records
        : widget.records.take(50).toList();
    if (widget.records.isEmpty) {
      return Text(
        '${widget.title}: 표시할 원장 기록이 없습니다',
        style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.title,
          style: const TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '${widget.subtitle} · ${displayed.length}/${widget.records.length}행 표시',
          style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 32,
            dataRowMinHeight: 32,
            dataRowMaxHeight: 36,
            columns: [
              for (final column in widget.columns)
                DataColumn(label: Text(column.label)),
            ],
            rows: [
              for (final row in displayed)
                DataRow(
                  cells: [
                    for (final column in widget.columns)
                      DataCell(Text(column.valueFor(row))),
                  ],
                ),
            ],
          ),
        ),
        if (widget.records.length > displayed.length) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: ValueKey('${widget.key}-show-all'),
            onPressed: () => setState(() => _showAll = true),
            icon: const Icon(Icons.expand_more_outlined, size: 16),
            label: Text(
              '운용 원장 전체 보기 (${widget.records.length - displayed.length}행 남음)',
            ),
          ),
        ],
      ],
    );
  }
}
