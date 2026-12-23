import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../domain/dongpa_v2/dongpa_v2_types.dart';
import '../../providers/currency_provider.dart';
import '../../providers/dongpa_v2_provider.dart';
import '../theme/colors.dart';
import '../widgets/currency_toggle_button.dart';
import '../widgets/money_text.dart';
import '../widgets/section_card.dart';
import 'ops_shared.dart';

class DongpaV2OperationView extends ConsumerWidget {
  const DongpaV2OperationView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(dongpaV2SettingsProvider);
    final state = ref.watch(dongpaV2StateProvider);
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    return ListView(
      key: const PageStorageKey('dongpa-v2-operation-view'),
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 40),
      children: [
        const _ShadowOnlyBanner(),
        const CurrencyRateCaption(),
        const SizedBox(height: 12),
        settings.when(
          loading: () => const _LoadingCard(title: 'V2 설정'),
          error: (error, _) => _ErrorCard(
            title: 'V2 설정 오류',
            message: '$error',
            onRetry: () => ref.invalidate(dongpaV2SettingsProvider),
          ),
          data: (value) => _SettingsCard(
            settings: value,
            currency: currency,
            usdKrwRate: usdKrwRate,
          ),
        ),
        const SizedBox(height: 12),
        state.when(
          loading: () => const _LoadingCard(title: 'V2 Shadow 계산'),
          error: (error, _) => _ErrorCard(
            title: 'V2 계산 차단',
            message: '$error',
            onRetry: () => ref.invalidate(dongpaV2StateProvider),
          ),
          data: (value) => _StateCards(
            state: value,
            currency: currency,
            usdKrwRate: usdKrwRate,
          ),
        ),
      ],
    );
  }
}

class _ShadowOnlyBanner extends StatelessWidget {
  const _ShadowOnlyBanner();

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '동파 V2 · Shadow only',
      trailing: const Icon(Icons.lock_outline, color: AppColors.warning),
      child: const Text(
        'V1 설정·원장·주문 경로와 완전히 분리되어 있습니다. '
        '아래 주문은 검증용 미리보기이며 브로커 제출이 구조적으로 금지됩니다.',
        key: ValueKey('dongpa-v2-shadow-only-message'),
        style: TextStyle(
          color: AppColors.textSecondary,
          fontSize: 13,
          height: 1.45,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.settings,
    required this.currency,
    required this.usdKrwRate,
  });

  final DongpaV2Settings settings;
  final DisplayCurrency currency;
  final double usdKrwRate;

  @override
  Widget build(BuildContext context) {
    final latest = settings.periods.last;
    return SectionCard(
      title: 'V2 유효일자 설정',
      trailing: Text(
        '${settings.periods.length}개 구간',
        style: const TextStyle(color: AppColors.info, fontSize: 12),
      ),
      child: Column(
        children: [
          AdvancedMetricRow('시작일', dateDash(settings.startDate)),
          AdvancedMetricRow(
            '초기자본 (${currency.code})',
            _displayMoney(settings.initialCapital, currency, usdKrwRate),
          ),
          AdvancedMetricRow('최근 적용일', dateDash(latest.effectiveDate)),
          AdvancedMetricRow('말수', '${latest.maxHorses}'),
          AdvancedMetricRow(
            '복리',
            '이익 ${percent(latest.profitCompoundRate)} · '
                '손실 ${percent(latest.lossCompoundRate)}',
          ),
          AdvancedMetricRow(
            '정기출금',
            '${percent(latest.monthlyWithdrawalRate)} · 매월 ${latest.monthlyWithdrawalDay}일',
          ),
          AdvancedMetricRow(
            '비용',
            '수수료 ${percent(latest.commissionRate)} · '
                'SEC ${percent(latest.secFeeRate)}',
          ),
          AdvancedMetricRow('조정주기', '${latest.renewalPeriod} 거래일'),
          AdvancedMetricRow(
            '공세',
            '매수 ${percent(latest.aggressiveBuyRate)} · '
                '매도 ${percent(latest.aggressiveSellRate)} · '
                '${latest.aggressiveHoldDays}일',
          ),
          AdvancedMetricRow(
            '안전',
            '매수 ${percent(latest.safeBuyRate)} · '
                '매도 ${percent(latest.safeSellRate)} · '
                '${latest.safeHoldDays}일',
          ),
          AdvancedMetricRow(
            '매도 트리거',
            settings.sellTargetPolicy == DongpaV2SellTargetPolicy.floorToCent
                ? '실제 LOC 주문가(센트 내림)와 통일'
                : '절삭 전 목표가로 재현',
          ),
          AdvancedMetricRow('현금 조정', '${settings.adjustments.length}건'),
        ],
      ),
    );
  }
}

class _StateCards extends StatelessWidget {
  const _StateCards({
    required this.state,
    required this.currency,
    required this.usdKrwRate,
  });

  final DongpaV2State state;
  final DisplayCurrency currency;
  final double usdKrwRate;

  @override
  Widget build(BuildContext context) {
    final latest = state.latest;
    if (latest == null) {
      return const SectionCard(
        title: 'V2 Shadow 계산',
        child: Text(
          '시작일 이후 가격 데이터가 없습니다.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }
    final buyCommission = latest.buyPosition?.buyCommission.toDouble() ?? 0;
    final sellFees = state.positions
        .where((position) => position.sellDate == latest.date)
        .fold<double>(
          0,
          (sum, position) => sum + (position.sellFees?.toDouble() ?? 0),
        );
    return Column(
      children: [
        SectionCard(
          title: 'V2 Shadow 현황',
          trailing: Text(
            dateDash(latest.date),
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
          child: Column(
            children: [
              AdvancedMetricRow('모드', _modeLabel(latest.mode)),
              AdvancedMetricRow(
                '시즌 / 거래일',
                '${latest.season} / ${latest.tradingDay}',
              ),
              AdvancedMetricRow(
                '전체시드 (${currency.code})',
                _displayMoney(latest.capital.toDouble(), currency, usdKrwRate),
              ),
              AdvancedMetricRow(
                '예수금 (${currency.code})',
                _displayMoney(
                  latest.cashBalance.toDouble(),
                  currency,
                  usdKrwRate,
                ),
              ),
              AdvancedMetricRow(
                '총자산 (${currency.code})',
                _displayMoney(
                  latest.totalAssets.toDouble(),
                  currency,
                  usdKrwRate,
                ),
              ),
              AdvancedMetricRow(
                '누적실현 (${currency.code})',
                _displayMoney(
                  latest.cumulativeRealizedPnl.toDouble(),
                  currency,
                  usdKrwRate,
                ),
              ),
              AdvancedMetricRow(
                '당일 매수 수수료 (${currency.code})',
                _displayMoney(buyCommission, currency, usdKrwRate),
              ),
              AdvancedMetricRow(
                '당일 매도 비용 (${currency.code})',
                _displayMoney(sellFees, currency, usdKrwRate),
              ),
              AdvancedMetricRow(
                '당일 출금 (${currency.code})',
                _displayMoney(
                  latest.totalWithdrawal.toDouble(),
                  currency,
                  usdKrwRate,
                ),
              ),
              AdvancedMetricRow(
                '당일 복리 반영 (${currency.code})',
                _displayMoney(
                  latest.compoundAmount?.toDouble() ?? 0,
                  currency,
                  usdKrwRate,
                ),
              ),
              AdvancedMetricRow('수익률', percent(latest.returnRate)),
              AdvancedMetricRow('MDD', percent(latest.maxDrawdown)),
              AdvancedMetricRow(
                '장전 / 장후 말수',
                '${latest.preBuyHorseCount} / ${latest.postSellHorseCount}',
              ),
              AdvancedMetricRow('보유수량', '${latest.holdingQty}주'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: 'V2 Shadow 주문',
          trailing: Text(
            '${state.shadowOrders.length}건 · 실행 불가',
            style: const TextStyle(color: AppColors.warning, fontSize: 12),
          ),
          child: state.shadowOrders.isEmpty
              ? const Text(
                  '생성된 주문 미리보기가 없습니다.',
                  style: TextStyle(color: AppColors.textSecondary),
                )
              : Column(
                  children: [
                    for (final order in state.shadowOrders)
                      _ShadowOrderRow(
                        order: order,
                        currency: currency,
                        usdKrwRate: usdKrwRate,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _ShadowOrderRow extends StatelessWidget {
  const _ShadowOrderRow({
    required this.order,
    required this.currency,
    required this.usdKrwRate,
  });

  final DongpaV2ShadowOrder order;
  final DisplayCurrency currency;
  final double usdKrwRate;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey(
        'dongpa-v2-shadow-order-${order.side}-${dateDash(order.sourceDate)}',
      ),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(
              '${order.side.toUpperCase()} ${order.orderType}',
              style: TextStyle(
                color: order.side == 'buy'
                    ? AppColors.marketUp
                    : AppColors.marketDown,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Expanded(
            child: Text(
              order.orderType == 'MOC'
                  ? '${order.qty}주 · 시장종가 '
                        '(매수 기준 ${_displayMoney(order.price.toDouble(), currency, usdKrwRate)})'
                  : '${order.qty}주 · 주문가 '
                        '${_displayMoney(order.price.toDouble(), currency, usdKrwRate)}',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const Icon(Icons.lock, size: 15, color: AppColors.textMuted),
        ],
      ),
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: title,
    child: const Center(child: CircularProgressIndicator()),
  );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    required this.title,
    required this.message,
    required this.onRetry,
  });

  final String title;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: title,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          message,
          style: const TextStyle(color: AppColors.statusError, fontSize: 12),
        ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: onRetry, child: const Text('다시 계산')),
      ],
    ),
  );
}

String _modeLabel(DongpaV2Mode mode) =>
    mode == DongpaV2Mode.aggressive ? '공세' : '안전';

String _displayMoney(
  double amountUsd,
  DisplayCurrency currency,
  double usdKrwRate,
) => formatUsdForCurrency(amountUsd, currency, usdKrwRate: usdKrwRate);
