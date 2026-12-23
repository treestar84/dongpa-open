import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class PortfolioReviewButton extends StatelessWidget {
  const PortfolioReviewButton({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.compare_arrows),
    label: const Text('과거 운용 비교'),
    onPressed: () {
      final bundle = DefaultAssetBundle.of(context);
      final data = bundle.loadString('assets/research/index.json').then((
        text,
      ) async {
        final assets = (jsonDecode(text) as List).cast<String>();
        if (assets.isEmpty) throw const FormatException('공개된 비교 보고서가 없습니다.');
        return Future.wait(
          assets.map(
            (path) async =>
                jsonDecode(await bundle.loadString(path))
                    as Map<String, dynamic>,
          ),
        );
      });
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => _ReviewSheet(data: data),
      );
    },
  );
}

class _ReviewSheet extends StatefulWidget {
  const _ReviewSheet({required this.data});
  final Future<List<Map<String, dynamic>>> data;
  @override
  State<_ReviewSheet> createState() => _ReviewState();
}

class _ReviewState extends State<_ReviewSheet> {
  var reportIndex = 0;
  String? selection;
  final usd = NumberFormat.currency(
    locale: 'en_US',
    symbol: r'$',
    decimalDigits: 2,
  );
  String pct(num fraction) => '${(fraction * 100).toStringAsFixed(2)}%';

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: widget.data,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Text('검증 보고서를 불러올 수 없습니다.');
          final reports = snapshot.data;
          if (reports == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = reports[reportIndex];
          final display = data['display'] as Map;
          final labels = (display['labels'] as Map).cast<String, String>();
          final selected = selection ?? display['defaultCase'] as String;
          final month = DateTime.parse(data['through'] as String).month;
          final cost = display['feeComparison'] as Map?;
          final cases = data['cases'] as Map;
          final row = cases[selected] as Map;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('과거 운용 비교', style: Theme.of(context).textTheme.titleLarge),
              if (reports.length > 1)
                DropdownButtonFormField<int>(
                  initialValue: reportIndex,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '보고서 기준일'),
                  items: [
                    for (var i = 0; i < reports.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(reports[i]['through'] as String),
                      ),
                  ],
                  onChanged: (i) {
                    if (i != null) {
                      setState(() {
                        reportIndex = i;
                        selection = null;
                      });
                    }
                  },
                ),
              Text(
                '미국 ${data['start']} ~ ${data['through']} · ${data['sessions']}거래일',
              ),
              Text('같은 시작 금액 ${usd.format(data['initialUsd'])}로 계산한 모의 성과입니다.'),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: ValueKey(reportIndex),
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '비교할 운용 방식'),
                items: [
                  for (final e in labels.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => selection = value);
                },
              ),
              const SizedBox(height: 12),
              Text('비용 차감 후 수익률 ${pct(row['return'] as num)}'),
              Text('$month월 수익률 ${pct(row['monthReturn'] as num)}'),
              Text('고점에서 가장 크게 하락한 폭 ${pct(row['maxDrawdown'] as num)}'),
              Text('매수·매도 수수료 합계 ${usd.format(row['feesUsd'])}'),
              const Divider(height: 24),
              if (cost != null) ...[
                Text(
                  '수수료가 오르면 · ${labels[cost['baseCase']]}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final e in (cost['perSide'] as Map).entries)
                  Text(
                    '편도 ${pct(e.value as num)} → 기간 수익률 ${pct(cases[e.key]['return'] as num)}',
                  ),
              ],
              const SizedBox(height: 12),
              Text(display['assumptions'] as String),
            ],
          );
        },
      ),
    ),
  );
}
