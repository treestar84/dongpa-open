import 'package:flutter/material.dart';

import '../../data/dongpa/dongpa_table_projections.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';

class DongpaDailyPriceTable extends StatefulWidget {
  const DongpaDailyPriceTable({super.key, required this.priceData});

  final DongpaPriceData priceData;

  @override
  State<DongpaDailyPriceTable> createState() => _DongpaDailyPriceTableState();
}

class _DongpaDailyPriceTableState extends State<DongpaDailyPriceTable> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final allRows = buildDailyPriceRows(widget.priceData);
    final rows = _showAll ? allRows : allRows.take(30).toList();
    if (rows.isEmpty) {
      return const Text(
        'SOXL 종가 데이터가 없습니다',
        style: TextStyle(color: AppColors.textMuted, fontSize: 12),
      );
    }
    return Column(
      key: const ValueKey('soxl-price-table'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'SOXL 종가 데이터 - ${rows.length}/${allRows.length}일 표시',
          style: const TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 32,
            dataRowMinHeight: 32,
            dataRowMaxHeight: 36,
            columns: const [
              DataColumn(label: Text('날짜')),
              DataColumn(label: Text('종가'), numeric: true),
              DataColumn(label: Text('전일비'), numeric: true),
            ],
            rows: [
              for (final row in rows)
                DataRow(
                  cells: [
                    DataCell(Text(row.date)),
                    DataCell(
                      Text(
                        formatUsd(row.close),
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    DataCell(
                      Text(
                        row.diff == null ? '-' : formatSignedUsd(row.diff!),
                        style: TextStyle(
                          color: row.diff == null
                              ? AppColors.textMuted
                              : row.diff! >= 0
                              ? AppColors.positive
                              : AppColors.negative,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        if (allRows.length > rows.length) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('daily-price-show-all'),
            onPressed: () => setState(() => _showAll = true),
            icon: const Icon(Icons.expand_more_outlined, size: 16),
            label: Text('SOXL 종가 전체 보기 (${allRows.length - rows.length}일 남음)'),
          ),
        ],
      ],
    );
  }
}
