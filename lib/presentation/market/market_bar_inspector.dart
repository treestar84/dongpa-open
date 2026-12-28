import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../domain/market/market_models.dart';
import '../theme/colors.dart';
import 'market_format.dart';

String marketDayLabel(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String barChangePercent(double from, double to) {
  final base = Decimal.parse(from.toString());
  final delta = Decimal.parse(to.toString()) - base;
  final pct = (delta * Decimal.fromInt(100) / base).toDecimal(
    scaleOnInfinitePrecision: 8,
  );
  return '${pct > Decimal.zero ? '+' : ''}${pct.toStringAsFixed(2)}%';
}

class MarketBarInspector extends StatefulWidget {
  const MarketBarInspector({super.key, required this.bars});
  final List<MarketChartBar> bars;

  @override
  State<MarketBarInspector> createState() => _InspectorState();
}

class _InspectorState extends State<MarketBarInspector> {
  final _date = TextEditingController();
  late int _index = widget.bars.length - 1;
  String? _error;

  @override
  void dispose() {
    _date.dispose();
    super.dispose();
  }

  void _move(int index) {
    FocusScope.of(context).unfocus();
    setState(() {
      _date.clear();
      _error = null;
      _index = index;
    });
  }

  void _find() {
    final input = _date.text.trim();
    final format = RegExp(r'^(?:\d{4}-\d{2}-\d{2}|\d{8})$');
    if (!format.hasMatch(input)) {
      setState(() => _error = '날짜를 YYYY-MM-DD 또는 8자리 숫자로 입력하세요.');
      return;
    }
    final digits = input.replaceAll('-', '');
    final found = widget.bars.indexWhere(
      (bar) => marketDayLabel(bar.time).replaceAll('-', '') == digits,
    );
    if (found < 0) {
      setState(() => _error = '이 날짜에 해당하는 봉이 조회 범위에 없습니다.');
      return;
    }
    _move(found);
  }

  @override
  Widget build(BuildContext context) {
    final bars = widget.bars;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        if (bars.length > 1) ...[
          TextField(
            key: const ValueKey('market-bar-date'),
            controller: _date,
            keyboardType: TextInputType.datetime,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _find(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: '봉 날짜 찾기',
              hintText: marketDayLabel(bars.last.time),
              border: const OutlineInputBorder(),
              errorText: _error,
              errorMaxLines: 4,
              suffixIcon: IconButton(
                key: const ValueKey('market-bar-find'),
                tooltip: '입력한 날짜의 가격 확인',
                onPressed: _find,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                key: const ValueKey('market-bar-previous'),
                tooltip: '이전 봉',
                onPressed: _index > 0 ? () => _move(_index - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${_index + 1} / ${bars.length}'),
              IconButton(
                key: const ValueKey('market-bar-next'),
                tooltip: '다음 봉',
                onPressed: _index < bars.length - 1
                    ? () => _move(_index + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
              TextButton(
                key: const ValueKey('market-bar-latest'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => _move(bars.length - 1),
                child: const Text('최신 봉'),
              ),
            ],
          ),
        ],
        if (_error == null)
          BarReading(
            bar: bars[_index],
            previous: _index == 0 ? null : bars[_index - 1],
          ),
      ],
    );
  }
}

class BarReading extends StatelessWidget {
  const BarReading({super.key, required this.bar, this.previous});
  final MarketChartBar bar;
  final MarketChartBar? previous;

  @override
  Widget build(BuildContext context) {
    final prior = previous?.close;
    return Container(
      key: const ValueKey('market-bar-reading'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${marketDayLabel(bar.time)} · USD',
            key: const ValueKey('market-bar-selected'),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
          const SizedBox(height: 12),
          for (final (label, value) in [
            ('시가', marketPrice(bar.open)),
            ('고가', marketPrice(bar.high)),
            ('저가', marketPrice(bar.low)),
            ('종가', marketPrice(bar.close)),
            ('거래량', '${bar.volume}주'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 16,
                runSpacing: 2,
                children: [
                  Text(
                    label,
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 24),
          if (prior == null)
            const Text('조회 범위의 첫 봉 · 직전 종가 없음')
          else ...[
            Text('직전 종가 ${marketPrice(prior)} USD'),
            Text(
              '직전 봉 대비 ${barChangePercent(prior, bar.close)}',
              style: TextStyle(
                color: signedColor(bar.close - prior),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
