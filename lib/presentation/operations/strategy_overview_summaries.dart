import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../providers/bondief_provider.dart';
import '../../providers/bondsgov_provider.dart';
import '../../providers/breakout_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/dongpa_tqqq_provider.dart';
import '../../providers/gold_gld_provider.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';

Widget buildStrategyOverview(String strategyId) =>
    _StrategyOverview(strategyId: strategyId);

typedef _OverviewValues = ({
  int qty,
  String middleLabel,
  double? middle,
  String lastLabel,
  double? last,
});

class _StrategyOverview extends ConsumerWidget {
  const _StrategyOverview({required this.strategyId});
  final String strategyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (strategyId == dongpaV2StrategyId) {
      return const Text('shadow-only 검증 중, 실주문 없음');
    }
    final AsyncValue<_OverviewValues> value = switch (strategyId) {
      'dongpa_soxl' =>
        ref
            .watch(dongpaStateProvider)
            .whenData(
              (s) => (
                qty: s.holdingQty,
                middleLabel: '계산 실현손익',
                middle: s.totalRealizedPnl,
                lastLabel: '계산 총자산',
                last: s.totalAssets,
              ),
            ),
      'dongpa_tqqq' =>
        ref
            .watch(dongpaTqqqStateProvider)
            .whenData(
              (s) => (
                qty: s.holdingQty,
                middleLabel: '계산 실현손익',
                middle: s.totalRealizedPnl,
                lastLabel: '계산 총자산',
                last: s.totalAssets,
              ),
            ),
      'breakout_soxl' =>
        ref
            .watch(breakoutStateProvider)
            .whenData(
              (s) => (
                qty: s.holdingQty,
                middleLabel: '평단가',
                middle: s.holdingQty > 0 ? s.avgEntryPrice : null,
                lastLabel: '계산 총자산',
                last: s.totalAssets,
              ),
            ),
      'bond_sgov' =>
        ref
            .watch(bondSgovStateProvider)
            .whenData(
              (s) => (
                qty: s.holdingQty,
                middleLabel: '평단가',
                middle: s.holdingQty > 0 ? s.avgCost : null,
                lastLabel: '원장 배당 누계',
                last: s.totalDividends,
              ),
            ),
      'bond_ief' =>
        ref
            .watch(bondIefStateProvider)
            .whenData(
              (s) => (
                qty: s.holdingQty,
                middleLabel: '평단가',
                middle: s.holdingQty > 0 ? s.avgCost : null,
                lastLabel: '원장 평가금액',
                last: s.lastClose == null ? null : s.evaluationAmount,
              ),
            ),
      'gold_gld' =>
        ref
            .watch(goldGldStateProvider)
            .whenData(
              (s) => (
                qty: s.holdingQty,
                middleLabel: '평단가',
                middle: s.holdingQty > 0 ? s.avgCost : null,
                lastLabel: '원장 평가금액',
                last: s.lastClose == null ? null : s.evaluationAmount,
              ),
            ),
      _ => const AsyncError('지원하지 않는 전략', StackTrace.empty),
    };
    return value.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: LinearProgressIndicator(),
      ),
      error: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('전략 요약을 불러오지 못했습니다.'),
          TextButton(
            onPressed: () {
              switch (strategyId) {
                case 'dongpa_soxl':
                  ref.invalidate(dongpaStateProvider);
                case 'dongpa_tqqq':
                  ref.invalidate(dongpaTqqqStateProvider);
                case 'breakout_soxl':
                  ref.invalidate(breakoutStateProvider);
                case 'bond_sgov':
                  ref.invalidate(bondSgovStateProvider);
                case 'bond_ief':
                  ref.invalidate(bondIefStateProvider);
                case 'gold_gld':
                  ref.invalidate(goldGldStateProvider);
              }
            },
            child: const Text('다시 시도'),
          ),
        ],
      ),
      data: (data) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('계산·전략 원장 요약', style: DsTextStyles.sectionLabel),
          const SizedBox(height: 8),
          const Text('실제 보유·체결은 계좌 및 실행 감사에서 확인하세요.', style: DsTextStyles.body),
          const SizedBox(height: 24),
          _Metric(label: '원장 보유 수량', value: '${data.qty}주'),
          _Metric(label: data.middleLabel, value: _money(data.middle)),
          _Metric(label: data.lastLabel, value: _money(data.last)),
        ],
      ),
    );
  }

  String _money(double? value) => value == null
      ? '—'
      : NumberFormat.currency(symbol: r'$', decimalDigits: 2).format(value);
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: DsTextStyles.body),
        const SizedBox(height: 8),
        SelectableText(
          value,
          style: DsTextStyles.value.copyWith(
            fontSize: 24,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    ),
  );
}
