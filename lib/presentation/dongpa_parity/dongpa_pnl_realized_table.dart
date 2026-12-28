import 'package:flutter/material.dart';

import '../../data/dongpa/dongpa_table_projections.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';

class DongpaPnlSummaryAndRealizedTable extends StatefulWidget {
  const DongpaPnlSummaryAndRealizedTable({super.key, required this.records});

  final List<DongpaBoardRow> records;

  @override
  State<DongpaPnlSummaryAndRealizedTable> createState() =>
      _DongpaPnlSummaryAndRealizedTableState();
}

class _DongpaPnlSummaryAndRealizedTableState
    extends State<DongpaPnlSummaryAndRealizedTable> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final summary = buildPnlSummaryProjection(widget.records);
    final allRealized = buildRealizedTradeRows(widget.records);
    final realized = _showAll ? allRealized : allRealized.take(50).toList();
    return Column(
      key: const ValueKey('realized-pnl-table'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _PnlMetric(label: '총 실현손익', value: summary.totalRealizedPnl),
            _PnlMetric(
              label: '승률',
              text: '${summary.winRate.toStringAsFixed(1)}%',
            ),
            _PnlMetric(
              label: '승패',
              text:
                  '${summary.winCount}승 ${summary.flatCount}무 ${summary.lossCount}패',
            ),
            _PnlMetric(label: '거래 횟수', text: '${summary.tradeCount}회'),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          '실현손익 내역',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '표시 ${realized.length}건 / 전체 ${allRealized.length}건 · 체결가 USD',
          style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 8),
        if (realized.isEmpty)
          const Text(
            '완료된 거래 없음',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 32,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 36,
              columns: const [
                DataColumn(label: Text('매수일')),
                DataColumn(label: Text('매도일')),
                DataColumn(label: Text('모드')),
                DataColumn(label: Text('수량'), numeric: true),
                DataColumn(label: Text('매수가'), numeric: true),
                DataColumn(label: Text('매도가'), numeric: true),
                DataColumn(label: Text('실현손익'), numeric: true),
              ],
              rows: [
                for (final row in realized)
                  DataRow(
                    cells: [
                      DataCell(Text(row.buyDate)),
                      DataCell(Text(row.sellDate)),
                      DataCell(Text(row.mode)),
                      DataCell(
                        Text(
                          row.qty?.toString() ?? '-',
                          style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          _money(row.buyPrice),
                          style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          _money(row.sellPrice),
                          style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          _signed(row.realizedPnl),
                          style: TextStyle(
                            color: row.realizedPnl >= 0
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
        if (allRealized.length > realized.length) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('pnl-realized-show-all'),
            onPressed: () => setState(() => _showAll = true),
            icon: const Icon(Icons.expand_more_outlined, size: 16),
            label: Text(
              '실현손익 전체 보기 (${allRealized.length - realized.length}건 남음)',
            ),
          ),
        ],
      ],
    );
  }
}

class _PnlMetric extends StatelessWidget {
  const _PnlMetric({required this.label, this.value, this.text});

  final String label;
  final double? value;
  final String? text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 150,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 4),
          if (value != null)
            MoneyText(
              value!,
              colorize: true,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            )
          else
            Text(
              text ?? '-',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
        ],
      ),
    );
  }
}

String _money(double? value) =>
    value == null || !value.isFinite ? '-' : formatUsd(value);

String _signed(double value) => formatSignedUsd(value);
